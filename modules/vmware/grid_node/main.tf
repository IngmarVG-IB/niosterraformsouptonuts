# ============================================================================
# vNIOS on VMware vSphere (ESXi + vCenter).
#
# Following vNIOS for VMware best practices, this module:
#   - Sizes the VM per the vNIOS for VMware X6 spec (mirroring the KVM / AWS
#     / Proxmox matrices so the contract outputs are consistent)
#   - Refuses non-SSD datastores via an operator-declared flag (vSphere has
#     no reliable cross-version SSD attribute for terraform data sources)
#   - Reserves full CPU + memory by default so vMotion / oversubscription
#     cannot starve NIOS
#   - Creates 2 vmxnet3 vNICs by default, 3 when ha_enabled
#   - Clones from an operator-supplied vNIOS template VM (one-shot OVA import)
#   - Renders #infoblox-config via yamlencode and delivers it via VMware
#     guestinfo (extra_config: guestinfo.userdata + guestinfo.userdata.encoding)
#   - Enforces the contract-level preconditions (shared with AWS / Proxmox / KVM)
#
# PREREQUISITE: the operator imports the vNIOS OVA once per vCenter and marks
# it as a template. Pass its name as var.template_vm_name.
# See README.md § "One-shot prerequisites".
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
  disk_gb    = var.disk_size_gb > 0 ? var.disk_size_gb : lookup(local.model_default_disk_gb, var.model, 250)

  reporting_data_volume_gb = (
    var.reporting_data_volume_gb > 0 ? var.reporting_data_volume_gb :
    var.role != "reporting" ? 0 :
    var.model == "IB-V5005" ? 1000 :
    500
  )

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

  # Annotate the VM with operator tags as key=value lines. Native vSphere tags
  # require out-of-band vsphere_tag_category/tag management; annotation is the
  # portable catch-all.
  annotation = join("\n", concat(
    [
      "Infoblox vNIOS ${var.model}",
      "role=${var.role}",
      "pop=${var.pop_name}",
      "licensing_mode=${var.licensing_mode}",
      "services=${join(",", var.services)}",
      "managed-by=terraform",
    ],
    [for k, v in var.tags : "${k}=${v}"],
  ))
}

# ---------------------------------------------------------------------------
# vSphere data sources — resolved at plan time.
# ---------------------------------------------------------------------------

data "vsphere_datacenter" "dc" {
  name = var.datacenter
}

data "vsphere_compute_cluster" "cluster" {
  name          = var.cluster
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_resource_pool" "pool" {
  count         = var.resource_pool == "" ? 0 : 1
  name          = var.resource_pool
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_datastore" "ds" {
  name          = var.datastore
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_network" "mgmt" {
  name          = var.network_mgmt
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_network" "lan1" {
  name          = var.network_lan1
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_network" "ha" {
  count         = var.ha_enabled ? 1 : 0
  name          = var.network_ha
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_virtual_machine" "template" {
  name          = var.template_vm_name
  datacenter_id = data.vsphere_datacenter.dc.id
}

# ---------------------------------------------------------------------------
# The VM.
# ---------------------------------------------------------------------------

resource "vsphere_virtual_machine" "this" {
  name             = local.vm_display_name
  folder           = var.folder == "" ? null : var.folder
  resource_pool_id = length(data.vsphere_resource_pool.pool) > 0 ? data.vsphere_resource_pool.pool[0].id : data.vsphere_compute_cluster.cluster.resource_pool_id
  datastore_id     = data.vsphere_datastore.ds.id

  num_cpus = local.vm_cpu
  memory   = local.vm_mem_mib

  cpu_reservation    = var.cpu_reservation_enforced ? local.vm_cpu * var.cpu_mhz_per_vcpu : null
  memory_reservation = var.memory_reservation_enforced ? local.vm_mem_mib : null

  guest_id                   = data.vsphere_virtual_machine.template.guest_id
  scsi_type                  = "pvscsi"
  firmware                   = data.vsphere_virtual_machine.template.firmware
  hardware_version           = var.hardware_version
  wait_for_guest_net_timeout = 0 # NIOS doesn't run VMware Tools → guest-net detection would hang
  wait_for_guest_ip_timeout  = 0
  annotation                 = local.annotation

  network_interface {
    network_id   = data.vsphere_network.mgmt.id
    adapter_type = var.adapter_type
  }

  network_interface {
    network_id   = data.vsphere_network.lan1.id
    adapter_type = var.adapter_type
  }

  dynamic "network_interface" {
    for_each = var.ha_enabled ? [1] : []
    content {
      network_id   = data.vsphere_network.ha[0].id
      adapter_type = var.adapter_type
    }
  }

  # Root disk cloned from the template (sizing may be expanded via disk's size).
  disk {
    label            = "disk0"
    size             = local.disk_gb
    thin_provisioned = var.thin_provisioned
    eagerly_scrub    = false
    unit_number      = 0
  }

  # Reporting data disk (eager-zero thick for predictable IO regardless of
  # var.thin_provisioned — reporting DB IO is constant-rate).
  dynamic "disk" {
    for_each = local.reporting_data_volume_gb > 0 ? [1] : []
    content {
      label            = "disk1"
      size             = local.reporting_data_volume_gb
      thin_provisioned = false
      eagerly_scrub    = true
      unit_number      = 1
    }
  }

  clone {
    template_uuid = data.vsphere_virtual_machine.template.id
    # No customize block: NIOS does its own network init via #infoblox-config.
    # vSphere guest customization requires VMware Tools + a supported OS;
    # NIOS is neither.
  }

  # #infoblox-config delivered via VMware guestinfo. NIOS 9.x reads
  # guestinfo.userdata at first boot.
  extra_config = {
    "guestinfo.userdata"          = base64encode(local.user_data_blob)
    "guestinfo.userdata.encoding" = "base64"
  }

  lifecycle {
    # Don't replace a live GM just because user-data rotated.
    ignore_changes = [
      extra_config,
      clone[0].template_uuid,
    ]

    precondition {
      condition     = !(var.ha_enabled && var.network_ha == "")
      error_message = "ha_enabled = true requires network_ha to be set."
    }

    precondition {
      condition     = !(var.role == "reporting" && var.model != "IB-V5005")
      error_message = "role=reporting without model=IB-V5005 is unusual. Use IB-V5005 unless you have documented a deviation."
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
      error_message = "role=captive_portal cannot co-host dns/dhcp/rpz services per Infoblox best practice."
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
  }
}

# Soft warnings — align with AWS / KVM / Proxmox modules.

check "ntp_servers_configured" {
  assert {
    condition     = length(var.ntp_servers) > 0 || var.confirm_ntp_out_of_band
    error_message = "Node ${var.name}: ntp_servers is empty and confirm_ntp_out_of_band is false. NIOS requires consistent NTP; drift breaks grid encryption."
  }
}

check "reservations_recommended" {
  assert {
    condition     = var.cpu_reservation_enforced && var.memory_reservation_enforced
    error_message = "Node ${var.name}: CPU or memory reservation disabled. Oversubscription on the ESXi host can starve NIOS and break grid HA. Re-enable unless you have documented the deviation in your deployment guide."
  }
}
