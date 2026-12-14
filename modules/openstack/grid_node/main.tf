# ============================================================================
# vNIOS on OpenStack (KVM-backed Nova).
#
# Following vNIOS for OpenStack best practices, this module:
#   - Sizes via operator-created Nova flavors (we don't auto-create since the
#     flavor is Cloud-wide policy)
#   - Boots from a volume (Cinder) cloned from a Glance image — lets the
#     root disk size follow the vNIOS spec independent of the flavor
#   - Creates 2 or 3 Neutron ports (MGMT, LAN1, optional HA) with
#     port-security disabled on data NICs so NIOS can source from secondary IPs
#   - Optional reporting data volume on role = "reporting"
#   - Delivers #infoblox-config via user_data (config_drive=true)
#   - Enforces the contract-level preconditions
#
# PREREQUISITES:
#   1. Upload the vNIOS qcow2 to Glance (`openstack image create …`).
#   2. Create Nova flavors sized per vNIOS model, or pass flavor names via
#      var.flavor_name / var.flavor_map.
#   3. Create Cinder volume type var.volume_type pointing at an SSD backend.
# ============================================================================

locals {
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

  effective_flavor = var.flavor_name != "" ? var.flavor_name : lookup(var.flavor_map, var.model, "")
  disk_gb          = var.disk_size_gb > 0 ? var.disk_size_gb : lookup(local.model_default_disk_gb, var.model, 250)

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

  combined_tags = concat(
    [
      "nios-pop=${var.pop_name}",
      "nios-role=${var.role}",
      "nios-model=${var.model}",
      "nios-module=grid_node",
      "nios-licensing-mode=${var.licensing_mode}",
    ],
    [for k, v in var.tags : "${k}=${v}"],
  )
}

# ---------------------------------------------------------------------------
# Neutron ports (port-security disabled on data NICs).
# ---------------------------------------------------------------------------

data "openstack_networking_network_v2" "mgmt" {
  name = var.network_mgmt
}

data "openstack_networking_network_v2" "lan1" {
  name = var.network_lan1
}

data "openstack_networking_network_v2" "ha" {
  count = var.ha_enabled ? 1 : 0
  name  = var.network_ha
}

resource "openstack_networking_port_v2" "mgmt" {
  name                  = "${local.vm_display_name}-mgmt"
  network_id            = data.openstack_networking_network_v2.mgmt.id
  admin_state_up        = true
  security_group_ids    = var.mgmt_security_groups
  port_security_enabled = true
  tags                  = local.combined_tags
}

resource "openstack_networking_port_v2" "lan1" {
  name                  = "${local.vm_display_name}-lan1"
  network_id            = data.openstack_networking_network_v2.lan1.id
  admin_state_up        = true
  security_group_ids    = var.port_security_on_data_nics ? var.lan1_security_groups : null
  port_security_enabled = var.port_security_on_data_nics
  tags                  = local.combined_tags
}

resource "openstack_networking_port_v2" "ha" {
  count                 = var.ha_enabled ? 1 : 0
  name                  = "${local.vm_display_name}-ha"
  network_id            = data.openstack_networking_network_v2.ha[0].id
  admin_state_up        = true
  security_group_ids    = var.port_security_on_data_nics ? var.ha_security_groups : null
  port_security_enabled = var.port_security_on_data_nics
  tags                  = local.combined_tags
}

# ---------------------------------------------------------------------------
# Root volume (Cinder). Boot-from-volume gives us disk-size control.
# ---------------------------------------------------------------------------

resource "openstack_blockstorage_volume_v3" "root" {
  name              = "${local.vm_display_name}-root"
  size              = local.disk_gb
  image_id          = data.openstack_images_image_v2.vnios.id
  volume_type       = var.volume_type == "" ? null : var.volume_type
  availability_zone = var.availability_zone == "" ? null : var.availability_zone
  metadata = {
    "nios-pop"  = var.pop_name
    "nios-role" = var.role
  }
}

data "openstack_images_image_v2" "vnios" {
  name        = var.image_name
  most_recent = true
}

# Reporting data volume.
resource "openstack_blockstorage_volume_v3" "reporting_data" {
  count             = local.reporting_data_volume_gb > 0 ? 1 : 0
  name              = "${local.vm_display_name}-reporting-data"
  size              = local.reporting_data_volume_gb
  volume_type       = var.volume_type == "" ? null : var.volume_type
  availability_zone = var.availability_zone == "" ? null : var.availability_zone
  metadata = {
    "nios-pop"   = var.pop_name
    "nios-role"  = var.role
    "nios-iface" = "reporting-data"
  }
}

# ---------------------------------------------------------------------------
# The instance.
# ---------------------------------------------------------------------------

resource "openstack_compute_instance_v2" "this" {
  name              = local.vm_display_name
  flavor_name       = local.effective_flavor
  availability_zone = var.availability_zone == "" ? null : var.availability_zone
  config_drive      = true
  user_data         = local.user_data_blob
  tags              = local.combined_tags

  block_device {
    uuid                  = openstack_blockstorage_volume_v3.root.id
    source_type           = "volume"
    destination_type      = "volume"
    boot_index            = 0
    delete_on_termination = false
  }

  network {
    port = openstack_networking_port_v2.mgmt.id
  }

  network {
    port = openstack_networking_port_v2.lan1.id
  }

  dynamic "network" {
    for_each = var.ha_enabled ? [1] : []
    content {
      port = openstack_networking_port_v2.ha[0].id
    }
  }

  lifecycle {
    precondition {
      condition     = local.effective_flavor != ""
      error_message = "Either var.flavor_name must be set, or var.flavor_map must contain an entry for var.model (${var.model})."
    }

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

resource "openstack_compute_volume_attach_v2" "reporting_data" {
  count       = local.reporting_data_volume_gb > 0 ? 1 : 0
  instance_id = openstack_compute_instance_v2.this.id
  volume_id   = openstack_blockstorage_volume_v3.reporting_data[0].id
}

check "ntp_servers_configured" {
  assert {
    condition     = length(var.ntp_servers) > 0 || var.confirm_ntp_out_of_band
    error_message = "Node ${var.name}: ntp_servers is empty and confirm_ntp_out_of_band is false."
  }
}
