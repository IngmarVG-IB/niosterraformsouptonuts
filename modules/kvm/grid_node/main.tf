# ============================================================================
# vNIOS on libvirt/KVM.
#
# Following vNIOS for KVM best practices, this module:
#   - Sizes the VM per the vNIOS for KVM X6 spec (same matrix as AWS / Proxmox)
#   - Enforces SSD-backed storage (validation on var.storage_pool_is_ssd)
#   - Pins RAM by default (no ballooning) via memory_backing = "locked"
#   - Allocates 2 virtio NICs or 3 when ha_enabled
#   - Adds a separate reporting data volume on role = "reporting"
#   - Renders #infoblox-config via yamlencode and attaches it as a
#     libvirt_cloudinit_disk ISO
#   - Enforces the contract-level preconditions (shared with AWS / Proxmox)
#
# PREREQUISITE: the operator has uploaded the vNIOS qcow2 as a libvirt_volume
# (the "base" image) once per host. Pass its id as var.base_volume_id; each
# node clones its root volume from it. See README § "Base volume workflow".
# ============================================================================

locals {
  model_to_cpu = {
    "IB-V926"  = 8
    "IB-V1516" = 16
    "IB-V1526" = 16
    "IB-V2326" = 32
    "IB-V4126" = 48
    "IB-V5005" = 16
    "IB-V1425" = 8
    "IB-V2225" = 16
    "IB-V4025" = 32
    "TE-V1425" = 8
    "TE-V2225" = 16
    "TE-V4025" = 32
    "CP-V1405" = 8
    "CP-V2205" = 16
    "CP-V4005" = 32
  }

  model_to_mem_mib = {
    "IB-V926"  = 32 * 1024
    "IB-V1516" = 64 * 1024
    "IB-V1526" = 128 * 1024
    "IB-V2326" = 256 * 1024
    "IB-V4126" = 384 * 1024
    "IB-V5005" = 128 * 1024
    "IB-V1425" = 32 * 1024
    "IB-V2225" = 64 * 1024
    "IB-V4025" = 128 * 1024
    "TE-V1425" = 32 * 1024
    "TE-V2225" = 64 * 1024
    "TE-V4025" = 128 * 1024
    "CP-V1405" = 32 * 1024
    "CP-V2205" = 64 * 1024
    "CP-V4005" = 128 * 1024
  }

  model_default_disk_gb = {
    "IB-V926"  = 250
    "IB-V1516" = 250
    "IB-V1526" = 250
    "IB-V2326" = 250
    "IB-V4126" = 500
    "IB-V5005" = 250
    "IB-V1425" = 250
    "IB-V2225" = 250
    "IB-V4025" = 250
    "TE-V1425" = 250
    "TE-V2225" = 250
    "TE-V4025" = 250
    "CP-V1405" = 500
    "CP-V2205" = 500
    "CP-V4005" = 500
  }

  vm_cpu     = lookup(local.model_to_cpu, var.model, 16)
  vm_mem_mib = lookup(local.model_to_mem_mib, var.model, 65536)
  disk_bytes = (var.disk_size_gb > 0 ? var.disk_size_gb : lookup(local.model_default_disk_gb, var.model, 250)) * 1024 * 1024 * 1024

  reporting_data_volume_gb = (
    var.reporting_data_volume_gb > 0 ? var.reporting_data_volume_gb :
    var.role != "reporting" ? 0 :
    var.model == "IB-V5005" ? 1000 :
    500
  )
  reporting_data_bytes = local.reporting_data_volume_gb * 1024 * 1024 * 1024

  licensing_mode_flex   = contains(["flex", "flex_msp"], var.licensing_mode)
  flex_activation_token = var.licensing_mode == "flex_msp" ? "flex_grid_ms" : "flex_grid"

  effective_temp_licenses = (
    length(var.temp_licenses) > 0 ? var.temp_licenses :
    var.role == "reporting" ? ["nios", "reporting"] :
    !local.licensing_mode_flex ? ["nios", "enterprise", "dns", "dhcp", "cloud"] :
    var.role == "gm" ? ["nios", "enterprise", local.flex_activation_token] :
    ["nios", "enterprise"]
  )

  is_gm = var.role == "gm" && var.gridmaster_ip_addr == ""

  user_data_config = merge(
    {
      remote_console_enabled = "y"
      default_admin_password = var.admin_password
    },
    local.licensing_mode_flex ? { hardware_type = "IB-FLEX" } : {},
    {
      temp_license = join(" ", concat(["nios", var.model], [for t in local.effective_temp_licenses : t if t != "nios"]))
    },
    length(var.ntp_servers) > 0 ? { ntp_servers = var.ntp_servers } : {},
    var.lan1_ipv4_cidr != "" ? {
      lan1 = merge({
        v4_addr    = split("/", var.lan1_ipv4_cidr)[0]
        v4_netmask = cidrnetmask(var.lan1_ipv4_cidr)
        v4_gw      = var.lan1_ipv4_gateway
      }, var.lan1_vlan_id != 0 ? { v4_vlan_id = var.lan1_vlan_id } : {})
    } : {},
    var.mgmt_ipv4_cidr != "" ? {
      mgmt = {
        v4_addr    = split("/", var.mgmt_ipv4_cidr)[0]
        v4_netmask = cidrnetmask(var.mgmt_ipv4_cidr)
        v4_gw      = var.mgmt_ipv4_gateway
      }
    } : {},
    local.is_gm ? {} : {
      gridmaster = merge(
        { ip_addr = var.gridmaster_ip_addr },
        var.grid_shared_secret != "" ? { token = var.grid_shared_secret } : {},
        var.grid_master_certificate != "" ? { certificate = var.grid_master_certificate } : {},
        var.grid_join_interface != "lan1" ? { join_intf = var.grid_join_interface } : {},
      )
    },
  )

  user_data_blob  = "#infoblox-config\n${yamlencode(local.user_data_config)}"
  vm_display_name = "${var.pop_name}-${var.name}"

  # XSLT overlays that inject <memoryBacking> into the generated domain XML.
  # libvirt_domain's typed schema doesn't expose memoryBacking directly, so
  # we patch the XML via the provider's xml.xslt feature. The XSLT body is
  # a constant; the conditional just picks which fragment (or none) applies.
  memory_backing_xslt_locked = <<-XSLT
    <?xml version="1.0"?>
    <xsl:stylesheet version="1.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
      <xsl:output omit-xml-declaration="yes" indent="yes"/>
      <xsl:template match="@*|node()">
        <xsl:copy><xsl:apply-templates select="@*|node()"/></xsl:copy>
      </xsl:template>
      <xsl:template match="/domain">
        <xsl:copy>
          <xsl:apply-templates select="@*"/>
          <memoryBacking><locked/></memoryBacking>
          <xsl:apply-templates select="node()"/>
        </xsl:copy>
      </xsl:template>
    </xsl:stylesheet>
  XSLT

  memory_backing_xslt_hugepages = <<-XSLT
    <?xml version="1.0"?>
    <xsl:stylesheet version="1.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
      <xsl:output omit-xml-declaration="yes" indent="yes"/>
      <xsl:template match="@*|node()">
        <xsl:copy><xsl:apply-templates select="@*|node()"/></xsl:copy>
      </xsl:template>
      <xsl:template match="/domain">
        <xsl:copy>
          <xsl:apply-templates select="@*"/>
          <memoryBacking><hugepages/></memoryBacking>
          <xsl:apply-templates select="node()"/>
        </xsl:copy>
      </xsl:template>
    </xsl:stylesheet>
  XSLT

  memory_backing_xslt = (
    var.memory_backing == "locked" ? local.memory_backing_xslt_locked :
    var.memory_backing == "hugepages" ? local.memory_backing_xslt_hugepages :
    null
  )
}

# ---------------------------------------------------------------------------
# Root disk — cloned from the operator-supplied base volume.
# ---------------------------------------------------------------------------
resource "libvirt_volume" "root" {
  name           = "${local.vm_display_name}-root.qcow2"
  pool           = var.storage_pool
  base_volume_id = var.base_volume_id
  size           = local.disk_bytes
  format         = "qcow2"
}

# ---------------------------------------------------------------------------
# Reporting data volume (optional).
# ---------------------------------------------------------------------------
resource "libvirt_volume" "reporting_data" {
  count  = local.reporting_data_volume_gb > 0 ? 1 : 0
  name   = "${local.vm_display_name}-reporting.qcow2"
  pool   = var.storage_pool
  size   = local.reporting_data_bytes
  format = "qcow2"
}

# ---------------------------------------------------------------------------
# Cloud-init disk — ISO attached to the VM with our #infoblox-config.
# ---------------------------------------------------------------------------
resource "libvirt_cloudinit_disk" "this" {
  name      = "${local.vm_display_name}-cloudinit.iso"
  pool      = var.storage_pool
  user_data = local.user_data_blob
  # network_config left unset — #infoblox-config carries the per-interface
  # config. Letting cloud-init try to manage networking too would conflict
  # with NIOS's internal interface bootstrap.
}

# ---------------------------------------------------------------------------
# The VM.
# ---------------------------------------------------------------------------
resource "libvirt_domain" "this" {
  name        = local.vm_display_name
  vcpu        = local.vm_cpu
  memory      = local.vm_mem_mib
  description = "Infoblox vNIOS ${var.model} — role=${var.role} — managed by Terraform."
  qemu_agent  = false # vNIOS doesn't ship qemu-guest-agent

  cpu {
    mode = var.cpu_mode
  }

  # Memory backing via XSLT overlay (locked / hugepages). Default pageable
  # when memory_backing = "default".
  dynamic "xml" {
    for_each = local.memory_backing_xslt == null ? [] : [1]
    content {
      xslt = local.memory_backing_xslt
    }
  }

  # ---- Disks ----
  disk { volume_id = libvirt_volume.root.id }
  dynamic "disk" {
    for_each = local.reporting_data_volume_gb > 0 ? [1] : []
    content {
      volume_id = libvirt_volume.reporting_data[0].id
    }
  }

  # ---- Cloud-init ISO ----
  cloudinit = libvirt_cloudinit_disk.this.id

  # ---- MGMT NIC (eth0) ----
  network_interface {
    network_name = var.bridge_mode == "network" ? var.network_mgmt : null
    bridge       = var.bridge_mode == "bridge" ? var.network_mgmt : null
    mac          = var.mac_mgmt == "" ? null : var.mac_mgmt
  }

  # ---- LAN1 NIC (eth1) ----
  network_interface {
    network_name = var.bridge_mode == "network" ? var.network_lan1 : null
    bridge       = var.bridge_mode == "bridge" ? var.network_lan1 : null
    mac          = var.mac_lan1 == "" ? null : var.mac_lan1
  }

  # ---- HA NIC (eth2) — only when ha_enabled ----
  dynamic "network_interface" {
    for_each = var.ha_enabled ? [1] : []
    content {
      network_name = var.bridge_mode == "network" ? var.network_ha : null
      bridge       = var.bridge_mode == "bridge" ? var.network_ha : null
      mac          = var.mac_ha == "" ? null : var.mac_ha
    }
  }

  running   = true
  autostart = true

  # Serial + virtio consoles + VNC for console access during bootstrap.
  console {
    type        = "pty"
    target_type = "serial"
    target_port = "0"
  }
  console {
    type        = "pty"
    target_type = "virtio"
    target_port = "1"
  }
  graphics {
    type        = "vnc"
    listen_type = "address"
    autoport    = true
  }

  lifecycle {
    ignore_changes = [
      cloudinit, # don't churn a live GM on user-data rotation
    ]

    precondition {
      condition     = !(var.ha_enabled && var.network_ha == "")
      error_message = "ha_enabled = true requires network_ha to be set."
    }

    precondition {
      condition     = !(var.role == "reporting" && var.model != "IB-V5005")
      error_message = "role=reporting without model=IB-V5005 is unusual."
    }

    precondition {
      condition     = !(var.role == "reporting" && var.gridmaster_ip_addr == "")
      error_message = "role=reporting requires gridmaster_ip_addr. Reporting members NEVER run as a Grid Master."
    }

    precondition {
      condition = !(
        var.role == "captive_portal" &&
        length(setintersection(toset(var.services), toset(["dns", "dhcp", "rpz"]))) > 0
      )
      error_message = "role=captive_portal cannot co-host dns/dhcp/rpz services."
    }

    precondition {
      condition = !(
        contains(["flex", "flex_msp"], var.licensing_mode) &&
        (contains(var.temp_licenses, "sw_tp") || contains(var.temp_licenses, "tp_sub"))
      )
      error_message = "IB-FLEX is incompatible with DNS Infrastructure Protection (sw_tp / tp_sub). See docs/dns-infrastructure-protection.md."
    }

    precondition {
      condition     = var.mgmt_ipv4_cidr == "" || var.mgmt_ipv4_gateway != ""
      error_message = "mgmt_ipv4_cidr is set but mgmt_ipv4_gateway is empty."
    }

    precondition {
      condition     = var.lan1_ipv4_cidr == "" || var.lan1_ipv4_gateway != ""
      error_message = "lan1_ipv4_cidr is set but lan1_ipv4_gateway is empty."
    }

    precondition {
      condition     = var.cpu_mode != "custom" || var.cpu_model != ""
      error_message = "cpu_mode = \"custom\" requires cpu_model to be set."
    }
  }
}

check "ntp_servers_configured" {
  assert {
    condition     = length(var.ntp_servers) > 0 || var.confirm_ntp_out_of_band
    error_message = "Node ${var.name}: ntp_servers is empty and confirm_ntp_out_of_band is false."
  }
}
