# ============================================================================
# vNIOS on Red Hat OpenShift via KubeVirt (OpenShift Virtualization).
#
# Following vNIOS best practices and the Hybrid Multi-Cloud Integrations
# solution note, this module:
#   - Clones a root DataVolume from an operator-supplied source PVC
#   - Attaches an optional reporting data volume
#   - Declares a VirtualMachine CRD (kubevirt.io/v1) with runStrategy=Always
#   - Wires 2–3 interfaces via Multus/OVN-K NetworkAttachmentDefinitions
#   - Delivers #infoblox-config via cloudInitNoCloud userData volume
#   - Pins to labeled nodes via nodeSelector + tolerations (optional)
#
# PREREQUISITE: operator uploads the vNIOS qcow2 into a PVC in var.namespace
# (virtctl image-upload pvc or equivalent), and creates the NAD resources
# for MGMT / LAN1 / HA.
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

  model_to_mem_gib = {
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
  vm_mem_gib = lookup(local.model_to_mem_gib, var.model, 64)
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

  common_labels = merge(var.tags, {
    "app.kubernetes.io/managed-by"    = "terraform"
    "app.kubernetes.io/component"     = "vnios"
    "infoblox.com/pop"                = var.pop_name
    "infoblox.com/role"               = var.role
    "infoblox.com/model"              = lower(var.model)
    "infoblox.com/licensing-mode"     = var.licensing_mode
    "vm.kubevirt.io/template.version" = "nios"
  })

  interfaces_base = [
    {
      name   = "mgmt"
      bridge = {}
      # model: virtio (default)
    },
    {
      name   = "lan1"
      bridge = {}
    },
  ]

  interfaces = var.ha_enabled ? concat(local.interfaces_base, [{
    name   = "ha"
    bridge = {}
  }]) : local.interfaces_base

  networks_base = [
    {
      name   = "mgmt"
      multus = { networkName = var.network_mgmt_nad }
    },
    {
      name   = "lan1"
      multus = { networkName = var.network_lan1_nad }
    },
  ]

  networks = var.ha_enabled ? concat(local.networks_base, [{
    name   = "ha"
    multus = { networkName = var.network_ha_nad }
  }]) : local.networks_base
}

# ---------------------------------------------------------------------------
# Root DataVolume (cloned from the operator-uploaded source PVC).
# ---------------------------------------------------------------------------

resource "kubernetes_manifest" "root_datavolume" {
  manifest = {
    apiVersion = "cdi.kubevirt.io/v1beta1"
    kind       = "DataVolume"
    metadata = {
      name      = "${local.vm_display_name}-root"
      namespace = var.namespace
      labels    = local.common_labels
    }
    spec = {
      source = {
        pvc = {
          namespace = var.namespace
          name      = var.image_pvc
        }
      }
      pvc = {
        accessModes      = [var.storage_access_mode]
        storageClassName = var.storage_class == "" ? null : var.storage_class
        resources = {
          requests = {
            storage = "${local.disk_gb}Gi"
          }
        }
      }
    }
  }
}

# Reporting data volume (empty / unformatted — NIOS formats on first boot).
resource "kubernetes_manifest" "reporting_datavolume" {
  count = local.reporting_data_volume_gb > 0 ? 1 : 0
  manifest = {
    apiVersion = "cdi.kubevirt.io/v1beta1"
    kind       = "DataVolume"
    metadata = {
      name      = "${local.vm_display_name}-reporting"
      namespace = var.namespace
      labels    = local.common_labels
    }
    spec = {
      source = {
        blank = {}
      }
      pvc = {
        accessModes      = [var.storage_access_mode]
        storageClassName = var.storage_class == "" ? null : var.storage_class
        resources = {
          requests = {
            storage = "${local.reporting_data_volume_gb}Gi"
          }
        }
      }
    }
  }
}

# ---------------------------------------------------------------------------
# The VirtualMachine.
# ---------------------------------------------------------------------------

resource "kubernetes_manifest" "virtual_machine" {
  manifest = {
    apiVersion = "kubevirt.io/v1"
    kind       = "VirtualMachine"
    metadata = {
      name      = local.vm_display_name
      namespace = var.namespace
      labels    = local.common_labels
    }
    spec = {
      runStrategy = "Always"
      template = {
        metadata = {
          labels = local.common_labels
        }
        spec = merge(
          {
            domain = {
              cpu = {
                cores   = local.vm_cpu
                sockets = 1
                threads = 1
                # dedicatedCpuPlacement: true — add via op-level patch when
                # running on performance-profiled OpenShift nodes.
              }
              memory = {
                guest = "${local.vm_mem_gib}Gi"
              }
              resources = {
                requests = {
                  memory = "${local.vm_mem_gib}Gi"
                  cpu    = "${local.vm_cpu}"
                }
              }
              devices = {
                interfaces = local.interfaces
                disks = concat(
                  [
                    {
                      name = "root"
                      disk = { bus = "virtio" }
                    },
                    {
                      name = "cloudinit"
                      disk = { bus = "virtio" }
                    },
                  ],
                  local.reporting_data_volume_gb > 0 ? [{
                    name = "reporting"
                    disk = { bus = "virtio" }
                  }] : [],
                )
              }
            }
            networks = local.networks
            volumes = concat(
              [
                {
                  name = "root"
                  dataVolume = {
                    name = "${local.vm_display_name}-root"
                  }
                },
                {
                  name = "cloudinit"
                  cloudInitNoCloud = {
                    userData = local.user_data_blob
                  }
                },
              ],
              local.reporting_data_volume_gb > 0 ? [{
                name = "reporting"
                dataVolume = {
                  name = "${local.vm_display_name}-reporting"
                }
              }] : [],
            )
          },
          length(var.node_selector) > 0 ? { nodeSelector = var.node_selector } : {},
          length(var.tolerations) > 0 ? { tolerations = var.tolerations } : {},
        )
      }
    }
  }

  depends_on = [
    kubernetes_manifest.root_datavolume,
    kubernetes_manifest.reporting_datavolume,
  ]

  lifecycle {
    precondition {
      condition     = !(var.ha_enabled && var.network_ha_nad == "")
      error_message = "ha_enabled = true requires network_ha_nad to be set."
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
