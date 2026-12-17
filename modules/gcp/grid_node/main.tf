# ============================================================================
# vNIOS on Google Cloud Platform.
#
# Following the vNIOS for GCP docs, this module:
#   - Sizes the VM per the vNIOS GCP spec tables: N4 shapes for X6 models on
#     NIOS 9.0.7+, N1 shapes before 9.0.7 and for every X5 / CP model
#   - Picks the disk and NIC type the machine series needs: Hyperdisk
#     Balanced + gVNIC on N4, SSD persistent disk + VirtIO on N1
#   - Allocates nic0 = MGMT, nic1 = LAN1 and, when ha_enabled, nic2 = HA.
#     GCP requires each of the three NICs to sit in a different VPC; the
#     active node carries the VIP as a /32 alias IP on its HA NIC, and NIOS
#     moves that alias to the peer on failover (NIOS 9.0.4+)
#   - Attaches a reporting data disk on role = reporting (IB-V5005, NIOS 9.2.0+)
#   - Renders #infoblox-config via yamlencode and passes it as metadata.user-data
#   - Enforces the contract-level preconditions plus GCP-specific hard blocks
#
# IMAGE: operator provides var.image pointing at the Infoblox NIOS GCE image
# (public Marketplace image or a project-shared copy). N4 machine types need
# a gVNIC-enabled image (guest OS feature GVNIC).
# ============================================================================

locals {
  # NIOS version -> comparable integer (9.0.8 -> 90008).
  ver_parts = split(".", var.nios_version)
  ver_num   = try(tonumber(local.ver_parts[0]), 0) * 10000 + try(tonumber(local.ver_parts[1]), 0) * 100 + try(tonumber(local.ver_parts[2]), 0)

  # Model -> GCE machine type, from the vNIOS for GCP X6 and X5 spec tables.
  # X6 on NIOS 9.0.7+: the "Medium" N4 configuration. X6 before 9.0.7 and
  # every X5 / CP model: the N1 shape (X5 has no N4 row). IB-V5005 has
  # user-defined sizing; 16 vCPU / 128 GB matches the other platforms.
  model_to_machine_type_n4 = {
    "IB-V926"  = "n4-standard-8"
    "IB-V1516" = "n4-standard-16"
    "IB-V1526" = "n4-highmem-16"
    "IB-V2326" = "n4-standard-32"
    "IB-V4126" = "n4-standard-80"
    "IB-V5005" = "n4-highmem-16"
  }
  model_to_machine_type_n1 = {
    "IB-V926"  = "n1-highmem-8"
    "IB-V1516" = "n1-highmem-16"
    "IB-V1526" = "n1-highmem-16"
    "IB-V2326" = "n1-highmem-32"
    "IB-V4126" = "n1-highmem-64"
    "IB-V5005" = "n1-highmem-16"
    "IB-V825"  = "n1-highmem-2"
    "IB-V1425" = "n1-highmem-4"
    "IB-V2225" = "n1-highmem-8"
    "IB-V4015" = "n1-highmem-16"
    "IB-V4025" = "n1-highmem-16"
    "CP-V805"  = "n1-highmem-2"
    "CP-V1405" = "n1-highmem-4"
    "CP-V2205" = "n1-highmem-8"
  }

  use_n4 = local.ver_num >= 90007 && contains(keys(local.model_to_machine_type_n4), var.model)
  model_machine_type = (local.use_n4
    ? local.model_to_machine_type_n4[var.model]
    : lookup(local.model_to_machine_type_n1, var.model, "")
  )
  machine_type   = var.machine_type_override != "" ? var.machine_type_override : local.model_machine_type
  machine_series = split("-", local.machine_type)[0]
  series_is_n4   = local.machine_series == "n4"

  # N4 supports only Hyperdisk and gVNIC. N1 uses SSD persistent disk and
  # VirtIO (gVNIC also works on N1 with a gVNIC image; set nic_type).
  disk_type = var.disk_type != "" ? var.disk_type : (local.series_is_n4 ? "hyperdisk-balanced" : "pd-ssd")
  nic_type  = var.nic_type != "" ? var.nic_type : (local.series_is_n4 ? "GVNIC" : "VIRTIO_NET")

  # 500 GB is the fixed-image size on NIOS 9.0.1+ for every GCP model.
  disk_gb = var.disk_size_gb > 0 ? var.disk_size_gb : 500

  # Reporting data disk: 1000 GB on IB-V5005, 500 GB on any other
  # reporting-role node, 0 (not attached) otherwise. Docs minimum is 250 GB.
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

  # GCE labels must be lowercase [a-z0-9_-], ≤63 chars per key/value.
  common_labels = merge(var.tags, {
    "nios-pop"            = lower(var.pop_name)
    "nios-role"           = lower(var.role)
    "nios-model"          = lower(replace(var.model, "-", "_"))
    "nios-module"         = "grid_node"
    "nios-licensing-mode" = var.licensing_mode
  })

  # HA: the three NICs must be in three different VPC networks.
  ha_networks = var.ha_enabled ? [
    data.google_compute_subnetwork.mgmt[0].network,
    data.google_compute_subnetwork.data[0].network,
    data.google_compute_subnetwork.ha[0].network,
  ] : []

  cloud_platform_scope = contains(var.service_account_scopes, "https://www.googleapis.com/auth/cloud-platform") || contains(var.service_account_scopes, "cloud-platform")
}

# Subnet lookups, only for the HA three-VPC check.
data "google_compute_subnetwork" "mgmt" {
  count     = var.ha_enabled ? 1 : 0
  self_link = var.mgmt_subnet
}

data "google_compute_subnetwork" "data" {
  count     = var.ha_enabled ? 1 : 0
  self_link = var.data_subnet
}

data "google_compute_subnetwork" "ha" {
  count     = var.ha_enabled ? 1 : 0
  self_link = var.ha_subnet
}

# ---------------------------------------------------------------------------
# Reporting data disk (role = reporting only).
# ---------------------------------------------------------------------------

resource "google_compute_disk" "reporting" {
  count   = local.reporting_data_volume_gb > 0 ? 1 : 0
  project = var.project == "" ? null : var.project
  name    = "${local.vm_display_name}-reporting"
  zone    = var.zone
  type    = local.disk_type
  size    = local.reporting_data_volume_gb
  labels = merge(local.common_labels, {
    "nios-iface" = "reporting"
  })
}

# ---------------------------------------------------------------------------
# The instance. nic0 = MGMT (eth0), nic1 = LAN1 (eth1), nic2 = HA (eth2,
# only when ha_enabled).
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
      type  = local.disk_type
      labels = merge(local.common_labels, {
        "nios-iface" = "boot"
      })
    }
    auto_delete = true
  }

  dynamic "attached_disk" {
    for_each = google_compute_disk.reporting
    content {
      source      = attached_disk.value.self_link
      device_name = "reporting"
    }
  }

  # nic0 = MGMT (eth0)
  network_interface {
    subnetwork = var.mgmt_subnet
    nic_type   = local.nic_type

    dynamic "access_config" {
      for_each = var.enable_mgmt_public_ip ? [1] : []
      content {}
    }
  }

  # nic1 = LAN1 (eth1)
  network_interface {
    subnetwork = var.data_subnet
    nic_type   = local.nic_type
  }

  # nic2 = HA (eth2). The active node also carries the VIP as a /32 alias
  # IP. No external IP: NIOS doesn't support one on the HA NIC.
  dynamic "network_interface" {
    for_each = var.ha_enabled ? [1] : []
    content {
      subnetwork = var.ha_subnet
      nic_type   = local.nic_type

      dynamic "alias_ip_range" {
        for_each = var.ha_vip_floats_here ? [1] : []
        content {
          ip_cidr_range = var.ha_vip_address != "" ? "${var.ha_vip_address}/32" : "/32"
        }
      }
    }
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

  tags = distinct(concat(var.mgmt_network_tags, var.lan1_network_tags, var.ha_enabled ? var.ha_network_tags : []))

  labels = local.common_labels

  lifecycle {
    ignore_changes = [
      # Don't replace a live GM on user-data rotation or image republish.
      metadata["user-data"],
      boot_disk[0].initialize_params[0].image,
      # NIOS moves the VIP alias IP between the HA peers on failover; don't
      # move it back.
      network_interface[2].alias_ip_range,
    ]

    precondition {
      condition     = local.machine_type != ""
      error_message = "No GCP machine type is documented for model ${var.model}. Set machine_type_override (see the vNIOS for GCP X5/X6 spec tables)."
    }

    precondition {
      condition     = !local.series_is_n4 || local.ver_num >= 90007
      error_message = "N4 machine types need NIOS 9.0.7 or later (nios_version = ${var.nios_version}). Use an N1 machine type."
    }

    precondition {
      condition     = !local.series_is_n4 || local.disk_type == "hyperdisk-balanced" || local.disk_type == "hyperdisk-extreme"
      error_message = "N4 machine types support only Hyperdisk; set disk_type to hyperdisk-balanced (or leave it empty for the default)."
    }

    precondition {
      condition     = !local.series_is_n4 || local.nic_type == "GVNIC"
      error_message = "N4 machine types support only gVNIC; leave nic_type empty or set it to GVNIC (the image must be gVNIC-enabled)."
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

    # ---- Reporting ----

    precondition {
      condition     = var.role != "reporting" || local.ver_num >= 90200
      error_message = "The reporting appliance on GCP needs NIOS 9.2.0 or later (nios_version = ${var.nios_version})."
    }

    precondition {
      condition     = !(var.role == "reporting" && var.model != "IB-V5005" && var.machine_type_override == "")
      error_message = "role=reporting on GCP is documented for IB-V5005 only. Pick it, or set machine_type_override explicitly."
    }

    precondition {
      condition     = !(var.role == "reporting" && var.gridmaster_ip_addr == "")
      error_message = "role=reporting requires gridmaster_ip_addr to be set (pointing at the GM VIP). Reporting members NEVER run as a Grid Master."
    }

    precondition {
      condition     = !(var.role == "reporting" && var.ha_enabled)
      error_message = "Reporting members are not deployed as HA pairs."
    }

    # ---- HA ----

    precondition {
      condition     = !var.ha_enabled || local.ver_num >= 90004
      error_message = "Cloud HA on GCP needs NIOS 9.0.4 or later (nios_version = ${var.nios_version})."
    }

    precondition {
      condition     = !var.ha_enabled || length(distinct(local.ha_networks)) == 3
      error_message = "GCP HA needs the MGMT, LAN1 and HA subnets in three different VPC networks (GCP allows one NIC per VPC). Peer the LAN1 and HA VPCs."
    }

    precondition {
      condition     = !var.ha_enabled || local.cloud_platform_scope
      error_message = "GCP HA needs the \"Allow full access to all Cloud APIs\" access scope: add https://www.googleapis.com/auth/cloud-platform to service_account_scopes. Permissions come from the custom IAM role (modules/gcp/ha_iam)."
    }

    precondition {
      condition     = var.ha_vip_address == "" || var.ha_vip_floats_here
      error_message = "ha_vip_address is only used on the node with ha_vip_floats_here = true."
    }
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
