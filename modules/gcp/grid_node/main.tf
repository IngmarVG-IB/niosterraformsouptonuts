# ============================================================================
# vNIOS on Google Cloud Platform.
#
# Following vNIOS for GCP best practices, this module:
#   - Sizes the VM per the vNIOS GCP matrix (n2-standard / n2-highmem families)
#   - Uses pd-ssd boot disks by default (vNIOS requires SSD storage)
#   - Allocates exactly 2 NICs (nic0 = MGMT, nic1 = LAN1) — GCP has no HA NIC
#     because NIOS HA is not supported on GCP
#   - Renders #infoblox-config via yamlencode and passes it as metadata.user-data
#   - Enforces the contract-level preconditions plus GCP-specific hard blocks:
#       - ha_enabled must be false (platform + NIOS both reject)
#       - role != reporting (GCP reporting not supported)
#       - DHCP for GCE-resident clients rejected
#
# IMAGE: operator provides var.image pointing at the Infoblox NIOS GCE image
# (public Marketplace image or a project-shared copy). No one-shot tf
# resource — image access is governed by the GCP project's Marketplace
# subscription (separate from this module).
# ============================================================================

locals {
  # Model → GCE machine type.
  #   n2-standard = 4 GiB per vCPU
  #   n2-highmem  = 8 GiB per vCPU
  # Pick the family that matches the vNIOS spec's memory-per-vCPU ratio.
  model_to_machine_type = {
    "IB-V926"  = "n2-standard-8"
    "IB-V1516" = "n2-standard-16"
    "IB-V1526" = "n2-highmem-16"
    "IB-V2326" = "n2-highmem-32"
    "IB-V4126" = "n2-highmem-48"
    "IB-V1425" = "n2-standard-8"
    "IB-V2225" = "n2-standard-16"
    "IB-V4025" = "n2-highmem-16"
    "TE-V1425" = "n2-standard-8"
    "TE-V2225" = "n2-standard-16"
    "TE-V4025" = "n2-highmem-16"
    "CP-V1405" = "n2-standard-8"
    "CP-V2205" = "n2-standard-16"
    "CP-V4005" = "n2-highmem-16"
  }

  model_default_disk_gb = {
    "IB-V926"  = 250
    "IB-V1516" = 250
    "IB-V1526" = 250
    "IB-V2326" = 250
    "IB-V4126" = 500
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

  machine_type = var.machine_type_override == "" ? lookup(local.model_to_machine_type, var.model, "n2-standard-16") : var.machine_type_override
  disk_gb      = var.disk_size_gb > 0 ? var.disk_size_gb : lookup(local.model_default_disk_gb, var.model, 250)

  licensing_mode_flex   = contains(["flex", "flex_msp"], var.licensing_mode)
  flex_activation_token = var.licensing_mode == "flex_msp" ? "flex_grid_ms" : "flex_grid"

  # GCP has no reporting. Default token set omits reporting entirely.
  effective_temp_licenses = (
    length(var.temp_licenses) > 0 ? var.temp_licenses :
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

  # GCE labels must be lowercase [a-z0-9_-], ≤63 chars per key/value.
  common_labels = merge(var.tags, {
    "nios-pop"            = lower(var.pop_name)
    "nios-role"           = lower(var.role)
    "nios-model"          = lower(replace(var.model, "-", "_"))
    "nios-module"         = "grid_node"
    "nios-licensing-mode" = var.licensing_mode
  })
}

# ---------------------------------------------------------------------------
# The instance. Two NICs: nic0 = MGMT (eth0), nic1 = LAN1 (eth1).
# No HA NIC — NIOS HA is not supported on GCP.
# ---------------------------------------------------------------------------

resource "google_compute_instance" "this" {
  project      = var.project == "" ? null : var.project
  name         = local.vm_display_name
  machine_type = local.machine_type
  zone         = var.zone

  can_ip_forward = var.enable_ip_forwarding

  boot_disk {
    initialize_params {
      image = var.image
      size  = local.disk_gb
      type  = var.disk_type
      labels = merge(local.common_labels, {
        "nios-iface" = "boot"
      })
    }
    auto_delete = true
  }

  # nic0 = MGMT (eth0)
  network_interface {
    subnetwork = var.mgmt_subnet

    dynamic "access_config" {
      for_each = var.enable_mgmt_public_ip ? [1] : []
      content {}
    }
  }

  # nic1 = LAN1 (eth1)
  network_interface {
    subnetwork = var.data_subnet
  }

  metadata = {
    # GCE's cloud-init integration reads `user-data` (kebab-case) from the
    # instance metadata. The NIOS cloud-init parser accepts the same
    # #infoblox-config body across all clouds.
    user-data = local.user_data_blob
  }

  service_account {
    email  = var.service_account_email
    scopes = var.service_account_scopes
  }

  tags = distinct(concat(var.mgmt_network_tags, var.lan1_network_tags))

  labels = local.common_labels

  lifecycle {
    # Don't replace a live GM on user-data rotation or image republish.
    ignore_changes = [
      metadata["user-data"],
      boot_disk[0].initialize_params[0].image,
    ]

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

    # No reporting-role / reporting-without-GM preconditions — reporting on
    # GCP is blocked at variable validation (var.role rejects "reporting").
  }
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
