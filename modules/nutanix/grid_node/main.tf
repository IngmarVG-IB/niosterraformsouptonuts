# ============================================================================
# vNIOS on Nutanix AHV.
#
# Following vNIOS for Nutanix AHV best practices, this module:
#   - Sizes the VM per the vNIOS matrix (mirroring KVM / VMware / AWS)
#   - Clones the root disk from an operator-registered Prism image
#   - Creates 2 or 3 vNICs (MGMT, LAN1, optional HA)
#   - Attaches a separate reporting data disk on role = "reporting"
#   - Renders #infoblox-config via yamlencode and delivers it through
#     Prism's guest_customization_cloud_init_user_data (base64)
#   - Enforces the contract-level preconditions
#
# PREREQUISITE: operator registers the vNIOS qcow2 in Prism's image service
# (Prism UI → Images → +Add Image, or via nutanix_image resource). Pass
# the image's display name via var.image_name.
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
    "IB-V926"  = 32768
    "IB-V1516" = 65536
    "IB-V1526" = 131072
    "IB-V2326" = 262144
    "IB-V4126" = 393216
    "IB-V5005" = 131072
    "IB-V1425" = 32768
    "IB-V2225" = 65536
    "IB-V4025" = 131072
    "TE-V1425" = 32768
    "TE-V2225" = 65536
    "TE-V4025" = 131072
    "CP-V1405" = 32768
    "CP-V2205" = 65536
    "CP-V4005" = 131072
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
  # Nutanix vdisk sizes are in MiB.
  disk_mib = local.disk_gb * 1024

  reporting_data_volume_gb = (
    var.reporting_data_volume_gb > 0 ? var.reporting_data_volume_gb :
    var.role != "reporting" ? 0 :
    var.model == "IB-V5005" ? 1000 :
    500
  )
  reporting_data_mib = local.reporting_data_volume_gb * 1024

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

  description = join(" | ", concat(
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
# Data lookups.
# ---------------------------------------------------------------------------

data "nutanix_cluster" "target" {
  name = var.cluster_name
}

data "nutanix_image" "vnios" {
  image_name = var.image_name
}

# ---------------------------------------------------------------------------
# The VM.
# ---------------------------------------------------------------------------

resource "nutanix_virtual_machine" "this" {
  name                 = local.vm_display_name
  description          = local.description
  cluster_uuid         = data.nutanix_cluster.target.id
  num_vcpus_per_socket = 1
  num_sockets          = local.vm_cpu
  memory_size_mib      = local.vm_mem_mib

  nic_list {
    subnet_uuid = var.subnet_mgmt
  }

  nic_list {
    subnet_uuid = var.subnet_lan1
  }

  dynamic "nic_list" {
    for_each = var.ha_enabled && var.subnet_ha != "" ? [1] : []
    content {
      subnet_uuid = var.subnet_ha
    }
  }

  # Root disk cloned from the Prism image.
  disk_list {
    data_source_reference = {
      kind = "image"
      uuid = data.nutanix_image.vnios.id
    }
    disk_size_mib = local.disk_mib
    device_properties {
      device_type = "DISK"
      disk_address = {
        adapter_type = "SCSI"
        device_index = 0
      }
    }
  }

  # Reporting data disk.
  dynamic "disk_list" {
    for_each = local.reporting_data_volume_gb > 0 ? [1] : []
    content {
      disk_size_mib = local.reporting_data_mib
      device_properties {
        device_type = "DISK"
        disk_address = {
          adapter_type = "SCSI"
          device_index = 1
        }
      }
    }
  }

  guest_customization_cloud_init_user_data = base64encode(local.user_data_blob)

  lifecycle {
    precondition {
      condition     = !(var.ha_enabled && var.subnet_ha == "")
      error_message = "ha_enabled = true requires subnet_ha to be set."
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

check "ntp_servers_configured" {
  assert {
    condition     = length(var.ntp_servers) > 0 || var.confirm_ntp_out_of_band
    error_message = "Node ${var.name}: ntp_servers is empty and confirm_ntp_out_of_band is false."
  }
}
