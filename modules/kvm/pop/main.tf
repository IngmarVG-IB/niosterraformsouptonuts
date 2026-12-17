# ============================================================================
# KVM POP composition: HA GM pair + GMC + members + optional reporting.
# Mirrors modules/proxmox/pop's structure without the Proxmox-specific
# pieces (cluster node placement, snippets storage, template VM IDs).
#
# On a single libvirt host everything runs on the same hypervisor; on a
# multi-host setup the operator uses separate provider aliases at the
# caller level and re-invokes this module per host. The synthetic AZ
# labels (var.placement_*) let the cloud-agnostic grid_topology validator
# keep operating meaningfully.
# ============================================================================

resource "random_password" "admin" {
  length  = 24
  special = true
  # NIOS 9.2.0 rejects cloud-init admin passwords without at least one
  # lower, upper, digit and symbol, with symbols from !@#$%^&*(); 9.0.9
  # asks for 16+ characters on the next change. ignore_changes keeps these
  # newer settings from replacing (rotating) passwords already generated.
  min_lower        = 1
  min_upper        = 1
  min_numeric      = 1
  min_special      = 1
  override_special = "!@#$%^&*()"
  lifecycle {
    ignore_changes = [min_lower, min_upper, min_numeric, min_special, override_special]
  }
}

resource "random_password" "grid_shared_secret" {
  length  = 32
  special = false # NIOS shared-secret must be alphanumeric
}

# ---------------------------------------------------------------------------
# HA GM pair — two grid_node instances sharing network_ha for L2-adjacent
# VRRP. Operator completes HA pairing in the NIOS GUI post-boot.
# ---------------------------------------------------------------------------
module "gm_a" {
  source = "../grid_node"

  name     = "gm-a"
  pop_name = var.pop_name
  role     = "gm"
  model    = "IB-V1516"
  services = ["grid"]

  storage_pool   = var.storage_pool
  base_volume_id = var.base_volume_id

  network_mgmt = var.network_mgmt
  network_lan1 = var.network_lan1
  network_ha   = var.network_ha
  bridge_mode  = var.bridge_mode

  ha_enabled = true

  mgmt_ipv4_cidr    = var.gm_a_mgmt_ipv4_cidr
  mgmt_ipv4_gateway = var.gm_a_mgmt_ipv4_gw
  lan1_ipv4_cidr    = var.gm_a_lan1_ipv4_cidr
  lan1_ipv4_gateway = var.gm_a_lan1_ipv4_gw
  ha_ipv4_cidr      = var.gm_a_ha_ipv4_cidr

  licensing_mode     = var.licensing_mode
  memory_backing     = var.memory_backing
  cpu_mode           = var.cpu_mode
  ntp_servers        = var.ntp_servers
  admin_password     = random_password.admin.result
  grid_shared_secret = random_password.grid_shared_secret.result
  # gridmaster_ip_addr stays empty → this is the GM.
}

module "gm_b" {
  source = "../grid_node"

  name     = "gm-b"
  pop_name = var.pop_name
  role     = "gm"
  model    = "IB-V1516"
  services = ["grid"]

  storage_pool   = var.storage_pool
  base_volume_id = var.base_volume_id

  network_mgmt = var.network_mgmt
  network_lan1 = var.network_lan1
  network_ha   = var.network_ha
  bridge_mode  = var.bridge_mode

  ha_enabled = true

  mgmt_ipv4_cidr    = var.gm_b_mgmt_ipv4_cidr
  mgmt_ipv4_gateway = var.gm_b_mgmt_ipv4_gw
  lan1_ipv4_cidr    = var.gm_b_lan1_ipv4_cidr
  lan1_ipv4_gateway = var.gm_b_lan1_ipv4_gw
  ha_ipv4_cidr      = var.gm_b_ha_ipv4_cidr

  licensing_mode     = var.licensing_mode
  memory_backing     = var.memory_backing
  cpu_mode           = var.cpu_mode
  ntp_servers        = var.ntp_servers
  admin_password     = random_password.admin.result
  grid_shared_secret = random_password.grid_shared_secret.result
  # gm-b is still role=gm — NIOS treats HA peers as symmetric; the UI-side
  # pairing designates one as active. Leave gridmaster_ip_addr empty.
}

# ---------------------------------------------------------------------------
# GMC — standalone node. On a multi-host setup, wire via provider alias at
# the caller; within a single libvirt host the GMC is still useful as a
# grid-config standby even without physical fault isolation.
# ---------------------------------------------------------------------------
module "gmc" {
  source = "../grid_node"

  name     = "gmc-a"
  pop_name = var.pop_name
  role     = "gmc"
  model    = "IB-V1516"
  services = ["grid"]

  storage_pool   = var.storage_pool
  base_volume_id = var.base_volume_id

  network_mgmt = var.network_mgmt
  network_lan1 = var.network_lan1
  bridge_mode  = var.bridge_mode

  ha_enabled = false

  mgmt_ipv4_cidr    = var.gmc_mgmt_ipv4_cidr
  mgmt_ipv4_gateway = var.gmc_mgmt_ipv4_gw
  lan1_ipv4_cidr    = var.gmc_lan1_ipv4_cidr
  lan1_ipv4_gateway = var.gmc_lan1_ipv4_gw

  licensing_mode     = var.licensing_mode
  memory_backing     = var.memory_backing
  cpu_mode           = var.cpu_mode
  ntp_servers        = var.ntp_servers
  admin_password     = random_password.admin.result
  grid_shared_secret = random_password.grid_shared_secret.result
  # The GMC joins via the GM's LAN1; use gm_a's LAN1 as the grid contact.
  gridmaster_ip_addr = split("/", var.gm_a_lan1_ipv4_cidr)[0]
}

# ---------------------------------------------------------------------------
# Standalone members + reporting.
# ---------------------------------------------------------------------------
module "standalone" {
  source   = "../grid_node"
  for_each = local.standalone_nodes_map

  name     = each.value.name
  pop_name = var.pop_name
  role     = each.value.role
  services = each.value.services
  model    = each.value.model

  storage_pool   = var.storage_pool
  base_volume_id = var.base_volume_id

  network_mgmt = var.network_mgmt
  network_lan1 = var.network_lan1
  bridge_mode  = var.bridge_mode

  ha_enabled = false

  mgmt_ipv4_cidr    = try(var.member_ip_config[each.key].mgmt_cidr, "")
  mgmt_ipv4_gateway = try(var.member_ip_config[each.key].mgmt_gw, "")
  lan1_ipv4_cidr    = try(var.member_ip_config[each.key].lan1_cidr, "")
  lan1_ipv4_gateway = try(var.member_ip_config[each.key].lan1_gw, "")

  licensing_mode     = var.licensing_mode
  memory_backing     = var.memory_backing
  cpu_mode           = var.cpu_mode
  ntp_servers        = var.ntp_servers
  admin_password     = random_password.admin.result
  grid_shared_secret = random_password.grid_shared_secret.result
  gridmaster_ip_addr = split("/", var.gm_a_lan1_ipv4_cidr)[0]
}

# ---------------------------------------------------------------------------
# Grid-wide topology validation (reused from AWS — it's cloud-agnostic).
# ---------------------------------------------------------------------------
module "grid_topology" {
  source = "../../aws/grid_topology"

  pop_name = var.pop_name

  # libvirt has no AZ concept; we encode the operator's logical placement
  # hints as synthetic AZ labels so the validator can still spot "GMC in
  # same location as GM" when the operator has declared multi-host intent.
  ha_gm_enabled = true
  gm_model      = "IB-V1516"
  gm_az         = var.placement_gm
  gm_services   = ["grid"]

  standalone_nodes = concat(
    [
      {
        name     = "gmc-a"
        role     = "gmc"
        model    = "IB-V1516"
        az       = var.placement_gmc
        services = ["grid"]
      },
    ],
    [for n in local.effective_standalone_nodes : {
      name     = n.name
      role     = n.role
      model    = n.model
      az       = lookup(var.placement_members, n.name, var.placement_gm)
      services = n.services
    }],
  )
}
