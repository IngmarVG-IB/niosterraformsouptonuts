# ============================================================================
# vNIOS on Oracle Cloud Infrastructure.
#
# Following vNIOS for OCI best practices AND an earlier OCI lab deployment
# ("OCIadmin", not public), this module:
#
#   - Sizes the VM per the proven OCI flex-shape configuration (e.g.,
#     IB-V1516 = 6 OCPUs / 64 GB — the OCIadmin lab-validated profile)
#   - Uses VM.Standard3.Flex by default
#   - Allocates the MGMT VNIC as the primary VNIC at launch, then attaches
#     LAN1 as a secondary VNIC after the instance is running (Terraform's
#     dependency graph handles the ordering automatically — the attachment
#     depends_on the instance)
#   - Renders #infoblox-config via yamlencode including EXPLICIT mgmt/lan1
#     network stanzas (v4_addr, v4_netmask, v4_gw) — derived from data-source
#     subnet lookups. This is required for NIOS on OCI per the OCIadmin
#     launch scripts; without it the appliance may not configure its
#     interfaces correctly on first boot.
#   - Delivers the payload via metadata.user_data (base64)
#   - Optional reporting data volume on role = "reporting"
#
# ⚠ CRITICAL POST-APPLY STEP: After `terraform apply`, the instance MUST
# be rebooted for the LAN1 VNIC attachment to take effect inside NIOS.
# Run: oci compute instance action --action RESET --instance-id <id>
# or reboot from the OCI Console. This is an OCI platform constraint
# documented in the OCIadmin constraints doc.
#
# NIOS supports cloud HA on OCI from 9.1.0 (cloud-API VIP failover, not
# VRRP); 9.0.x has no OCI HA, so keep ha_enabled = false below 9.1.0.
# ⚠ HA ON OCI IS UNVALIDATED IN THIS REPO. The third-VNIC + floating-IP pattern is
# modeled from Infoblox's vNIOS for OCI documentation, but no reference implementation
# exists. Test in a scratch environment before committing to HA on OCI.
# ============================================================================

locals {
  # Model → OCPUs. Proven values from OCIadmin lab deployments.
  # 1 OCPU = 2 vCPUs on OCI Flex shapes.
  # IB-V1516 is pinned at 6 OCPUs (12 vCPU) per OCIadmin's validated profile
  # — not 8 (16 vCPU) as the raw X6 spec suggests, because the NIOS appliance
  # does not meaningfully use the extra cores and OCI bills by OCPU.
  model_to_ocpus = {
    "IB-V926"  = 4
    "IB-V1516" = 6 # OCIadmin-validated; X6 spec says 8 but 6 is sufficient
    "IB-V1526" = 8
    "IB-V2326" = 16
    "IB-V4126" = 24
    "IB-V5005" = 8
    "IB-V1425" = 4
    "IB-V2225" = 6
    "IB-V4025" = 16
    "TE-V1425" = 4
    "TE-V2225" = 6
    "TE-V4025" = 16
    "CP-V1405" = 4
    "CP-V2205" = 8
    "CP-V4005" = 16
  }

  model_to_memory_gbs = {
    "IB-V926"  = 32
    "IB-V1516" = 64
    "IB-V1526" = 128
    "IB-V2326" = 256
    "IB-V4126" = 384
    "IB-V5005" = 128
    "IB-V1425" = 32
    "IB-V2225" = 64
    "IB-V4025" = 128
    "TE-V1425" = 32
    "TE-V2225" = 64
    "TE-V4025" = 128
    "CP-V1405" = 32
    "CP-V2205" = 64
    "CP-V4005" = 128
  }

  # Boot volume: the NIOS Marketplace image on OCI ships with a 500 GB boot
  # volume. Setting a smaller value than the image's native size will be
  # rejected by OCI at launch. 500 is the safe default for all models.
  model_default_disk_gb = {
    "IB-V926"  = 500
    "IB-V1516" = 500
    "IB-V1526" = 500
    "IB-V2326" = 500
    "IB-V4126" = 500
    "IB-V5005" = 500
    "IB-V1425" = 500
    "IB-V2225" = 500
    "IB-V4025" = 500
    "TE-V1425" = 500
    "TE-V2225" = 500
    "TE-V4025" = 500
    "CP-V1405" = 500
    "CP-V2205" = 500
    "CP-V4005" = 500
  }

  shape     = var.shape_override == "" ? "VM.Standard3.Flex" : var.shape_override
  ocpus     = var.ocpus_override > 0 ? var.ocpus_override : lookup(local.model_to_ocpus, var.model, 6)
  memory_gb = var.memory_gbs_override > 0 ? var.memory_gbs_override : lookup(local.model_to_memory_gbs, var.model, 64)
  disk_gb   = var.boot_volume_size_gbs > 0 ? var.boot_volume_size_gbs : lookup(local.model_default_disk_gb, var.model, 500)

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

  # Derive v4 mgmt/lan1 network params from subnet data sources. OCI subnet
  # gateway is always the first usable IP in the CIDR (e.g., 10.0.1.1 for
  # 10.0.1.0/24). The OCIadmin launch scripts do exactly this computation.
  mgmt_gateway = cidrhost(data.oci_core_subnet.mgmt.cidr_block, 1)
  mgmt_netmask = cidrnetmask(data.oci_core_subnet.mgmt.cidr_block)
  lan1_gateway = cidrhost(data.oci_core_subnet.data.cidr_block, 1)
  lan1_netmask = cidrnetmask(data.oci_core_subnet.data.cidr_block)

  # IPv6 config stanzas.  Only rendered when an address is provided AND
  # the *_ipv6_active flag is true. The "Inactive" column in the Oracle IP
  # plan corresponds to active=false; TBD addresses also set active=false.
  mgmt_ipv6_stanza = (
    var.mgmt_ipv6 != "" && var.mgmt_ipv6_active && var.mgmt_ipv6_gw != ""
    ? { v6_addr = var.mgmt_ipv6, v6_prefix = var.mgmt_ipv6_prefix, v6_gw = var.mgmt_ipv6_gw }
    : null
  )
  lan1_ipv6_stanza = (
    var.lan1_ipv6 != "" && var.lan1_ipv6_active && var.lan1_ipv6_gw != ""
    ? { v6_addr = var.lan1_ipv6, v6_prefix = var.lan1_ipv6_prefix, v6_gw = var.lan1_ipv6_gw }
    : null
  )

  # #infoblox-config body. Includes explicit mgmt/lan1 network stanzas
  # per the OCIadmin reference — NIOS on OCI requires these for proper
  # first-boot interface configuration.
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
    # MGMT interface — v4 always rendered; v6 rendered when active + populated.
    var.mgmt_private_ip != "" ? {
      mgmt = merge(
        {
          v4_addr    = var.mgmt_private_ip
          v4_netmask = local.mgmt_netmask
          v4_gw      = local.mgmt_gateway
        },
        local.mgmt_ipv6_stanza != null ? local.mgmt_ipv6_stanza : {}
      )
    } : {},
    # LAN1 interface — rendered when a static IPv4 is provided.
    var.lan1_private_ip != "" ? {
      lan1 = merge(
        {
          v4_addr    = var.lan1_private_ip
          v4_netmask = local.lan1_netmask
          v4_gw      = local.lan1_gateway
        },
        local.lan1_ipv6_stanza != null ? local.lan1_ipv6_stanza : {}
      )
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

  common_tags = merge(var.tags, {
    "nios-pop"            = var.pop_name
    "nios-role"           = var.role
    "nios-model"          = var.model
    "nios-module"         = "grid_node"
    "nios-services"       = join(",", var.services)
    "nios-licensing-mode" = var.licensing_mode
  })
}

# ---------------------------------------------------------------------------
# Subnet data sources — used to derive netmask / gateway for cloud-init.
# ---------------------------------------------------------------------------

data "oci_core_subnet" "mgmt" {
  subnet_id = var.mgmt_subnet_ocid
}

data "oci_core_subnet" "data" {
  subnet_id = var.data_subnet_ocid
}

# ---------------------------------------------------------------------------
# The instance. Primary VNIC = MGMT (eth0).
# ---------------------------------------------------------------------------

resource "oci_core_instance" "this" {
  compartment_id      = var.compartment_ocid
  availability_domain = var.availability_domain
  fault_domain        = var.fault_domain == "" ? null : var.fault_domain
  shape               = local.shape
  display_name        = local.vm_display_name

  shape_config {
    ocpus         = local.ocpus
    memory_in_gbs = local.memory_gb
  }

  source_details {
    source_type             = "image"
    source_id               = var.image_ocid
    boot_volume_size_in_gbs = local.disk_gb
    boot_volume_vpus_per_gb = var.boot_volume_vpus_per_gb
  }

  create_vnic_details {
    subnet_id              = var.mgmt_subnet_ocid
    assign_public_ip       = false
    nsg_ids                = var.mgmt_nsg_ocids
    skip_source_dest_check = false
    private_ip             = var.mgmt_private_ip == "" ? null : var.mgmt_private_ip
    hostname_label         = "${var.pop_name}-${var.name}-mgmt"
    display_name           = "${local.vm_display_name}-mgmt"
  }

  metadata = {
    user_data = base64encode(local.user_data_blob)
  }

  freeform_tags = local.common_tags

  lifecycle {
    # Don't replace a live GM on user-data rotation or image republish.
    ignore_changes = [
      metadata["user_data"],
      source_details[0].source_id,
    ]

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
  }
}

# ---------------------------------------------------------------------------
# LAN1 VNIC (eth1). Attached AFTER the instance is running.
#
# ⚠ OCI PLATFORM CONSTRAINT: NIOS requires a reboot after LAN1 attachment
# for the interface to become visible inside the appliance. After the initial
# `terraform apply`, run:
#
#   oci compute instance action --action RESET \
#     --instance-id $(terraform output -raw instance_id) \
#     --wait-for-state RUNNING --max-wait-seconds 300
#
# Or reboot from the OCI Console → Compute → Instances → <instance> → Reboot.
# Subsequent applies (which don't recreate the VNIC attachment) do NOT need
# another reboot.
# ---------------------------------------------------------------------------

resource "oci_core_vnic_attachment" "lan1" {
  instance_id  = oci_core_instance.this.id
  display_name = "${local.vm_display_name}-lan1"
  nic_index    = 0

  create_vnic_details {
    subnet_id              = var.data_subnet_ocid
    assign_public_ip       = false
    nsg_ids                = var.lan1_nsg_ocids
    skip_source_dest_check = true # NIOS may source traffic on secondary IPs
    private_ip             = var.lan1_private_ip == "" ? null : var.lan1_private_ip
    hostname_label         = "${var.pop_name}-${var.name}-lan1"
    display_name           = "${local.vm_display_name}-lan1"
  }
}

# ---------------------------------------------------------------------------
# HA VNIC (eth2) — only when ha_enabled.
#
# ⚠ UNVALIDATED: HA on OCI has not been proven end-to-end. The third-VNIC
# + floating-IP pattern is extrapolated from the Infoblox vNIOS for OCI docs
# and the AWS cloud-HA model. Test in a scratch environment first. The OCIadmin reference
# repo deploys only standalone (non-HA) instances.
# ---------------------------------------------------------------------------

resource "oci_core_vnic_attachment" "ha" {
  count        = var.ha_enabled ? 1 : 0
  instance_id  = oci_core_instance.this.id
  display_name = "${local.vm_display_name}-ha"
  nic_index    = 0

  create_vnic_details {
    subnet_id              = var.data_subnet_ocid
    assign_public_ip       = false
    nsg_ids                = var.ha_nsg_ocids
    skip_source_dest_check = true
    display_name           = "${local.vm_display_name}-ha"
  }
}

# Floating VIP: extra private IP on the HA VNIC of the active peer. NIOS
# reassigns it to the surviving peer on failover via the OCI API.
resource "oci_core_private_ip" "ha_vip" {
  count        = var.ha_enabled && var.ha_vip_floats_here ? 1 : 0
  vnic_id      = oci_core_vnic_attachment.ha[0].vnic_id
  display_name = "${local.vm_display_name}-ha-vip"
}

# ---------------------------------------------------------------------------
# Reporting data volume (separate block volume on role = reporting).
# ---------------------------------------------------------------------------

resource "oci_core_volume" "reporting_data" {
  count               = local.reporting_data_volume_gb > 0 ? 1 : 0
  compartment_id      = var.compartment_ocid
  availability_domain = var.availability_domain
  display_name        = "${local.vm_display_name}-reporting-data"
  size_in_gbs         = local.reporting_data_volume_gb
  vpus_per_gb         = var.boot_volume_vpus_per_gb
  freeform_tags = merge(local.common_tags, {
    "nios-iface" = "reporting-data"
  })
}

resource "oci_core_volume_attachment" "reporting_data" {
  count           = local.reporting_data_volume_gb > 0 ? 1 : 0
  attachment_type = "paravirtualized"
  instance_id     = oci_core_instance.this.id
  volume_id       = oci_core_volume.reporting_data[0].id
  device          = "/dev/oracleoci/oraclevdb"
}

# ---------------------------------------------------------------------------
# Data lookups for secondary VNIC private IPs.
# ---------------------------------------------------------------------------

data "oci_core_vnic" "lan1" {
  vnic_id = oci_core_vnic_attachment.lan1.vnic_id
}

data "oci_core_vnic" "ha" {
  count   = var.ha_enabled ? 1 : 0
  vnic_id = oci_core_vnic_attachment.ha[0].vnic_id
}

# ---------------------------------------------------------------------------
# Soft warnings.
# ---------------------------------------------------------------------------

check "ntp_servers_configured" {
  assert {
    condition     = length(var.ntp_servers) > 0 || var.confirm_ntp_out_of_band
    error_message = "Node ${var.name}: ntp_servers is empty and confirm_ntp_out_of_band is false. NIOS requires consistent NTP; drift breaks grid encryption."
  }
}

# Warn if static IPs are not set — OCI DHCP assignment may not match what
# NIOS expects, especially when the cloud-init payload omits the mgmt/lan1
# network stanzas.
check "static_ips_recommended" {
  assert {
    condition     = var.mgmt_private_ip != "" && var.lan1_private_ip != ""
    error_message = "Node ${var.name}: mgmt_private_ip and/or lan1_private_ip not set. On OCI, static IPs are strongly recommended — the #infoblox-config cloud-init payload needs explicit v4_addr/v4_netmask/v4_gw for each interface. Without them NIOS may not configure its interfaces correctly on first boot."
  }
}
