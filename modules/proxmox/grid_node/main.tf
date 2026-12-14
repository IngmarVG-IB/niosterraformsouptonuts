# ============================================================================
# vNIOS on Proxmox VE.
#
# Per the vNIOS for Proxmox install guide and its Best Practices and
# Recommendations page, this module:
#   - Sizes the VM per the X6 spec (vCPU/RAM map mirrors modules/aws/grid_node)
#   - Enforces SSD storage (variables.tf validation)
#   - Sets multiqueue to min(vCPU, 8) per NIC for concurrent traffic
#   - Disables the Proxmox host firewall on data interfaces (required)
#   - Allocates 2 vNICs (MGMT + LAN1) or 3 (add HA) based on ha_enabled
#   - Adds a separate reporting-data disk on role = "reporting" (auto-sized)
#   - Renders the #infoblox-config cloud-init blob via yamlencode (same
#     pattern as modules/aws/grid_node) and uploads it as a Proxmox snippet
#   - Enforces the contract-level preconditions (reporting ≠ GM, captive
#     portal is dedicated, FLEX + DNS-IP incompatible)
#
# PREREQUISITE: the operator must have uploaded the vNIOS qcow2 image to
# Proxmox as a VM template (manual one-shot: Datacenter → Nodes → local →
# Upload qcow2, then `qm importdisk` + mark as template), and var.snippets_
# storage_pool must have the "snippets" content type enabled (Datacenter →
# Storage → Edit). These are host-level setup steps this module cannot
# automate. See README § "Template workflow".
# ============================================================================

locals {
  # Model → vCPU / RAM mirror modules/aws/grid_node's PAYG matrix.
  model_to_cpu = {
    "IB-V926"  = 8
    "IB-V1516" = 16
    "IB-V1526" = 16
    "IB-V2326" = 32
    "IB-V4126" = 48
    "IB-V5005" = 16 # reporting appliance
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
    "IB-V5005" = 250 # root stays small; reporting DATA lives on a separate disk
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
  nic_queues = var.multiqueue > 0 ? var.multiqueue : min(local.vm_cpu, 8)

  reporting_data_volume_gb = (
    var.reporting_data_volume_gb > 0 ? var.reporting_data_volume_gb :
    var.role != "reporting" ? 0 :
    var.model == "IB-V5005" ? 1000 :
    500
  )

  # Licensing-mode / role matrix — auto-derive token set unless overridden.
  # Mirrors modules/aws/grid_node.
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

  # Build the #infoblox-config body as a map and yamlencode it. Field names
  # follow the vNIOS for KVM install guide's #infoblox-config shape (same
  # format as Proxmox since Proxmox is KVM underneath).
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

  proxmox_tags = concat(
    [
      "nios",
      "nios-pop-${var.pop_name}",
      "nios-role-${var.role}",
      "nios-model-${lower(var.model)}",
    ],
    var.tags,
  )
}

# ---------------------------------------------------------------------------
# Cloud-init user-data snippet.
#
# bpg/proxmox's proxmox_virtual_environment_file uploads a file to a
# Proxmox storage pool with the "snippets" content type enabled. The VM's
# initialization block then references it by file_id.
# ---------------------------------------------------------------------------
resource "proxmox_virtual_environment_file" "user_data" {
  content_type = "snippets"
  datastore_id = var.snippets_storage_pool
  node_name    = var.node_name

  source_raw {
    data      = local.user_data_blob
    file_name = "${local.vm_display_name}.user-data.yaml"
  }
}

# ---------------------------------------------------------------------------
# The VM.
# ---------------------------------------------------------------------------
resource "proxmox_virtual_environment_vm" "this" {
  name        = local.vm_display_name
  node_name   = var.node_name
  vm_id       = var.vm_id == 0 ? null : var.vm_id
  description = "Infoblox vNIOS ${var.model} — role=${var.role} — managed by Terraform."
  tags        = local.proxmox_tags

  # QEMU guest agent disabled — vNIOS doesn't ship qemu-guest-agent, so
  # enabling it would make Terraform wait on agent probes that never
  # respond during create.
  agent {
    enabled = false
  }

  operating_system {
    type = "l26" # Linux 2.6+ kernel; covers all vNIOS builds
  }

  # ---- Clone from the vNIOS template (preferred workflow) ----
  # Operator converts the uploaded qcow2 into a template VM once; each
  # grid_node clone populates virtio0 with the template's content. When
  # template_vm_id is 0, the VM boots empty and the operator imports the
  # disk content out-of-band — discouraged but supported.
  dynamic "clone" {
    for_each = var.template_vm_id == 0 ? [] : [1]
    content {
      vm_id = var.template_vm_id
      full  = var.template_full_clone
    }
  }

  cpu {
    cores = local.vm_cpu
    type  = var.cpu_type
    numa  = var.numa_enabled
    # cpu.affinity was added to bpg/proxmox after 0.55 and the field name
    # has moved across releases; we don't set it from the module to avoid
    # coupling to a specific provider version. If you need NUMA pinning,
    # set it via `qm set <vmid> --affinity <cpulist>` on the Proxmox host
    # after provisioning, or patch this block for your version. The
    # cpu_affinity_numa_node variable is preserved as a doc/signaling hook.
  }

  memory {
    dedicated = local.vm_mem_mib
    # floating deliberately omitted — static memory, no ballooning.
  }

  # ---- Root disk ----
  # The operator must have previously cloned the vNIOS template's disk onto
  # this VM via `qm importdisk <vmid> <qcow2> <pool>` (or equivalent). This
  # block reserves the virtio0 slot + sizes it; the content comes from the
  # template. See README § "Template workflow".
  disk {
    interface    = "virtio0"
    datastore_id = var.storage_pool
    size         = local.disk_gb
    discard      = "on"
    ssd          = true
    iothread     = true
  }

  # ---- Reporting data disk (optional; /dev/vdb inside vNIOS) ----
  dynamic "disk" {
    for_each = local.reporting_data_volume_gb > 0 ? [1] : []
    content {
      interface    = "virtio1"
      datastore_id = var.storage_pool
      size         = local.reporting_data_volume_gb
      discard      = "on"
      ssd          = true
      iothread     = true
    }
  }

  # ---- MGMT NIC (net0 → eth0) ----
  network_device {
    bridge   = var.bridge_mgmt
    model    = "virtio"
    vlan_id  = var.vlan_mgmt == 0 ? null : var.vlan_mgmt
    firewall = var.enable_proxmox_firewall_on_mgmt
    queues   = local.nic_queues
  }

  # ---- LAN1 NIC (net1 → eth1) ----
  network_device {
    bridge   = var.bridge_lan1
    model    = "virtio"
    vlan_id  = var.vlan_lan1 == 0 ? null : var.vlan_lan1
    firewall = !var.disable_proxmox_firewall_on_data # false — required by the vNIOS for Proxmox best practices
    queues   = local.nic_queues
  }

  # ---- HA NIC (net2 → eth2) — only when ha_enabled ----
  dynamic "network_device" {
    for_each = var.ha_enabled ? [1] : []
    content {
      bridge   = var.bridge_ha
      model    = "virtio"
      vlan_id  = var.vlan_ha == 0 ? null : var.vlan_ha
      firewall = !var.disable_proxmox_firewall_on_data
      queues   = local.nic_queues
    }
  }

  # ---- Cloud-init — point at the snippet we uploaded above ----
  initialization {
    datastore_id      = var.storage_pool
    user_data_file_id = proxmox_virtual_environment_file.user_data.id
  }

  started = true

  lifecycle {
    # Don't silently churn a live GM on user-data rotation. Matches AWS
    # grid_node's default. Operators who need replacement-on-change can
    # add a replace_triggered_by + trigger null_resource in a follow-up.
    ignore_changes = [
      initialization,
    ]

    precondition {
      condition     = !(var.ha_enabled && var.bridge_ha == "")
      error_message = "ha_enabled = true requires bridge_ha to be set. Pick a bridge that is L2-adjacent to the peer Proxmox host for VRRP to work."
    }

    precondition {
      condition     = !(var.role == "reporting" && var.model != "IB-V5005")
      error_message = "role=reporting without model=IB-V5005 is unusual. IB-V5005 is the dedicated Infoblox reporting appliance."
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
      error_message = "role=captive_portal cannot co-host dns/dhcp/rpz services. Move those to a separate member."
    }

    precondition {
      condition = !(
        contains(["flex", "flex_msp"], var.licensing_mode) &&
        (contains(var.temp_licenses, "sw_tp") || contains(var.temp_licenses, "tp_sub"))
      )
      error_message = "IB-FLEX is incompatible with DNS Infrastructure Protection (sw_tp / tp_sub). Remove those tokens or switch licensing_mode to \"static\". See docs/dns-infrastructure-protection.md."
    }

    precondition {
      condition     = var.mgmt_ipv4_cidr == "" || var.mgmt_ipv4_gateway != ""
      error_message = "mgmt_ipv4_cidr is set but mgmt_ipv4_gateway is empty — NIOS won't have a default route on MGMT. Supply the gateway or clear mgmt_ipv4_cidr to fall back to DHCP."
    }

    precondition {
      condition     = var.lan1_ipv4_cidr == "" || var.lan1_ipv4_gateway != ""
      error_message = "lan1_ipv4_cidr is set but lan1_ipv4_gateway is empty. Supply the gateway or clear lan1_ipv4_cidr."
    }
  }
}

# Soft warning — mirrors AWS grid_node: empty NTP without acknowledgement.
check "ntp_servers_configured" {
  assert {
    condition     = length(var.ntp_servers) > 0 || var.confirm_ntp_out_of_band
    error_message = "Node ${var.name}: ntp_servers is empty and confirm_ntp_out_of_band is false. NIOS requires consistent NTP across all members; drift breaks grid encryption."
  }
}
