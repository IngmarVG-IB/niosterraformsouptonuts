# ============================================================================
# vNIOS on Microsoft Hyper-V (Windows Server 2019 / 2022).
#
# Following vNIOS for Hyper-V best practices, this module:
#   - Sizes the VM per the vNIOS matrix (mirroring AWS / KVM / Proxmox)
#   - Enforces static memory (no dynamic memory)
#   - Blocks GM/GMC role placement by default (Hyper-V not recommended for the
#     GM tier) — overridable via gm_role_allowed
#   - Creates 2–4 vNICs (MGMT, LAN1, optional HA, optional LAN2 per install
#     guide)
#   - Clones the root VHDX from an operator-supplied base VHDX
#   - Attaches a separate reporting data VHDX on role = "reporting"
#   - Renders #infoblox-config via yamlencode, writes it to a local file; the
#     operator builds a cidata.iso and passes its path via var.cidata_iso_path
#     for the module to attach as a DVD drive
#
# PREREQUISITE: operator imports the vNIOS VHDX once per Hyper-V host, then
# builds a cidata.iso from the user_data body before each apply:
#
#   # On a Linux host with cloud-utils installed:
#   cloud-localds nios-gm-a.iso nios-gm-a-user-data
#   # Or with mkisofs/genisoimage:
#   genisoimage -output nios-gm-a.iso -volid cidata -joliet -rock nios-gm-a-user-data meta-data
#
# Then copies the ISO to the Hyper-V host and passes its path.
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

  # Hyper-V memory in bytes.
  model_to_mem_bytes = {
    "IB-V926"  = 32 * 1024 * 1024 * 1024
    "IB-V1516" = 64 * 1024 * 1024 * 1024
    "IB-V1526" = 128 * 1024 * 1024 * 1024
    "IB-V2326" = 256 * 1024 * 1024 * 1024
    "IB-V4126" = 384 * 1024 * 1024 * 1024
    "IB-V5005" = 128 * 1024 * 1024 * 1024
    "IB-V1425" = 32 * 1024 * 1024 * 1024
    "IB-V2225" = 64 * 1024 * 1024 * 1024
    "IB-V4025" = 128 * 1024 * 1024 * 1024
    "TE-V1425" = 32 * 1024 * 1024 * 1024
    "TE-V2225" = 64 * 1024 * 1024 * 1024
    "TE-V4025" = 128 * 1024 * 1024 * 1024
    "CP-V1405" = 32 * 1024 * 1024 * 1024
    "CP-V2205" = 64 * 1024 * 1024 * 1024
    "CP-V4005" = 128 * 1024 * 1024 * 1024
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

  vm_cpu       = lookup(local.model_to_cpu, var.model, 16)
  vm_mem_bytes = lookup(local.model_to_mem_bytes, var.model, 68719476736)
  disk_gb      = var.disk_size_gb > 0 ? var.disk_size_gb : lookup(local.model_default_disk_gb, var.model, 250)
  disk_bytes   = local.disk_gb * 1024 * 1024 * 1024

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

  # Notes field holds tags as key=value lines (Hyper-V has no native tag map).
  notes = join("\n", concat(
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
# Write the rendered #infoblox-config to a local file so the operator can
# build the cidata.iso from it. Skipped when user_data_output_path is empty.
# ---------------------------------------------------------------------------

resource "local_file" "user_data" {
  count           = var.user_data_output_path == "" ? 0 : 1
  filename        = var.user_data_output_path
  content         = local.user_data_blob
  file_permission = "0600"
}

# ---------------------------------------------------------------------------
# Root VHDX — copied from the operator-supplied base VHDX.
# ---------------------------------------------------------------------------

resource "hyperv_vhd" "root" {
  path     = "${var.vm_path}\\${local.vm_display_name}-root.vhdx"
  source   = var.base_vhdx_path
  vhd_type = "Dynamic"
}

# Reporting data VHDX (dynamic — NIOS formats on first boot).
resource "hyperv_vhd" "reporting_data" {
  count    = local.reporting_data_volume_gb > 0 ? 1 : 0
  path     = "${var.vm_path}\\${local.vm_display_name}-reporting.vhdx"
  size     = local.reporting_data_bytes
  vhd_type = "Dynamic"
}

# ---------------------------------------------------------------------------
# The VM.
# ---------------------------------------------------------------------------

resource "hyperv_machine_instance" "this" {
  name                   = local.vm_display_name
  generation             = 2
  processor_count        = local.vm_cpu
  static_memory          = true
  memory_startup_bytes   = local.vm_mem_bytes
  memory_minimum_bytes   = local.vm_mem_bytes
  memory_maximum_bytes   = local.vm_mem_bytes
  dynamic_memory         = !var.disable_dynamic_memory
  automatic_start_action = "StartIfRunning"
  automatic_stop_action  = "Save"
  checkpoint_type        = "Disabled" # NIOS state shouldn't be snapshotted silently
  notes                  = local.notes

  network_adaptors {
    name        = "mgmt"
    switch_name = var.switch_mgmt
    vlan_access = true
  }

  network_adaptors {
    name        = "lan1"
    switch_name = var.switch_lan1
    vlan_access = true
  }

  dynamic "network_adaptors" {
    for_each = var.ha_enabled && var.switch_ha != "" ? [1] : []
    content {
      name        = "ha"
      switch_name = var.switch_ha
      vlan_access = true
    }
  }

  dynamic "network_adaptors" {
    for_each = var.switch_lan2 != "" ? [1] : []
    content {
      name        = "lan2"
      switch_name = var.switch_lan2
      vlan_access = true
    }
  }

  hard_disk_drives {
    controller_type     = "Scsi"
    controller_number   = 0
    controller_location = 0
    path                = hyperv_vhd.root.path
  }

  dynamic "hard_disk_drives" {
    for_each = local.reporting_data_volume_gb > 0 ? [1] : []
    content {
      controller_type     = "Scsi"
      controller_number   = 0
      controller_location = 1
      path                = hyperv_vhd.reporting_data[0].path
    }
  }

  dynamic "dvd_drives" {
    for_each = var.cidata_iso_path == "" ? [] : [1]
    content {
      controller_number   = 0
      controller_location = 2
      path                = var.cidata_iso_path
    }
  }

  lifecycle {
    precondition {
      condition     = var.disable_dynamic_memory || var.acknowledge_dynamic_memory_enabled
      error_message = "Hyper-V dynamic memory must be disabled for vNIOS. Either keep disable_dynamic_memory = true or flip acknowledge_dynamic_memory_enabled = true after opening an Infoblox support case."
    }

    precondition {
      condition     = !contains(["gm", "gmc"], var.role) || var.gm_role_allowed
      error_message = "vNIOS on Hyper-V is NOT recommended for GM/GMC per Infoblox best practice. Override via gm_role_allowed = true only with an open support case."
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

    precondition {
      condition     = !(var.ha_enabled && var.switch_ha == "")
      error_message = "ha_enabled = true requires switch_ha to be set."
    }
  }
}

check "ntp_servers_configured" {
  assert {
    condition     = length(var.ntp_servers) > 0 || var.confirm_ntp_out_of_band
    error_message = "Node ${var.name}: ntp_servers is empty and confirm_ntp_out_of_band is false."
  }
}
