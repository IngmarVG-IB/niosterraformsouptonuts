# ============================================================================
# Proxmox POP composition: HA GM pair + GMC + members + optional reporting.
# Mirrors modules/aws/pop's structure without the cloud-specific pieces
# (VPC, IAM, KMS, backup_s3, monitoring, Route53).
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
# HA GM pair — two grid_node instances on the same Proxmox node, sharing
# bridge_ha. NIOS VRRP runs between them; the operator completes HA pairing
# in the NIOS GUI post-boot.
# ---------------------------------------------------------------------------
module "gm_a" {
  source = "../grid_node"

  name     = "gm-a"
  pop_name = var.pop_name
  role     = "gm"
  model    = "IB-V1516"
  services = ["grid"]

  node_name             = var.node_name_gm
  storage_pool          = var.storage_pool
  snippets_storage_pool = var.snippets_storage_pool
  template_vm_id        = var.template_vm_id

  bridge_mgmt = var.bridge_mgmt
  bridge_lan1 = var.bridge_lan1
  bridge_ha   = var.bridge_ha
  vlan_mgmt   = var.vlan_mgmt
  vlan_lan1   = var.vlan_lan1
  vlan_ha     = var.vlan_ha

  ha_enabled = true

  mgmt_ipv4_cidr    = var.gm_a_mgmt_ipv4_cidr
  mgmt_ipv4_gateway = var.gm_a_mgmt_ipv4_gw
  lan1_ipv4_cidr    = var.gm_a_lan1_ipv4_cidr
  lan1_ipv4_gateway = var.gm_a_lan1_ipv4_gw
  ha_ipv4_cidr      = var.gm_a_ha_ipv4_cidr

  licensing_mode     = var.licensing_mode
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

  node_name             = var.node_name_gm
  storage_pool          = var.storage_pool
  snippets_storage_pool = var.snippets_storage_pool
  template_vm_id        = var.template_vm_id

  bridge_mgmt = var.bridge_mgmt
  bridge_lan1 = var.bridge_lan1
  bridge_ha   = var.bridge_ha
  vlan_mgmt   = var.vlan_mgmt
  vlan_lan1   = var.vlan_lan1
  vlan_ha     = var.vlan_ha

  ha_enabled = true

  mgmt_ipv4_cidr    = var.gm_b_mgmt_ipv4_cidr
  mgmt_ipv4_gateway = var.gm_b_mgmt_ipv4_gw
  lan1_ipv4_cidr    = var.gm_b_lan1_ipv4_cidr
  lan1_ipv4_gateway = var.gm_b_lan1_ipv4_gw
  ha_ipv4_cidr      = var.gm_b_ha_ipv4_cidr

  licensing_mode     = var.licensing_mode
  ntp_servers        = var.ntp_servers
  admin_password     = random_password.admin.result
  grid_shared_secret = random_password.grid_shared_secret.result
  # gm-b is still role=gm — NIOS treats HA peers as symmetric; the UI-side
  # pairing designates one as active. Leave gridmaster_ip_addr empty.
}

# ---------------------------------------------------------------------------
# GMC — standalone node, different Proxmox node for fault isolation.
# ---------------------------------------------------------------------------
module "gmc" {
  source = "../grid_node"

  name     = "gmc-a"
  pop_name = var.pop_name
  role     = "gmc"
  model    = "IB-V1516"
  services = ["grid"]

  node_name             = var.node_name_gmc
  storage_pool          = var.storage_pool
  snippets_storage_pool = var.snippets_storage_pool
  template_vm_id        = var.template_vm_id

  bridge_mgmt = var.bridge_mgmt
  bridge_lan1 = var.bridge_lan1
  vlan_mgmt   = var.vlan_mgmt
  vlan_lan1   = var.vlan_lan1

  ha_enabled = false

  mgmt_ipv4_cidr    = var.gmc_mgmt_ipv4_cidr
  mgmt_ipv4_gateway = var.gmc_mgmt_ipv4_gw
  lan1_ipv4_cidr    = var.gmc_lan1_ipv4_cidr
  lan1_ipv4_gateway = var.gmc_lan1_ipv4_gw

  licensing_mode     = var.licensing_mode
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

  # Default to the GM's Proxmox node if the operator didn't override.
  node_name             = lookup(var.node_name_members, each.key, var.node_name_gm)
  storage_pool          = var.storage_pool
  snippets_storage_pool = var.snippets_storage_pool
  template_vm_id        = var.template_vm_id

  bridge_mgmt = var.bridge_mgmt
  bridge_lan1 = var.bridge_lan1
  vlan_mgmt   = var.vlan_mgmt
  vlan_lan1   = var.vlan_lan1

  ha_enabled = false

  mgmt_ipv4_cidr    = try(var.member_ip_config[each.key].mgmt_cidr, "")
  mgmt_ipv4_gateway = try(var.member_ip_config[each.key].mgmt_gw, "")
  lan1_ipv4_cidr    = try(var.member_ip_config[each.key].lan1_cidr, "")
  lan1_ipv4_gateway = try(var.member_ip_config[each.key].lan1_gw, "")

  licensing_mode     = var.licensing_mode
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

  # Proxmox has no AZ concept; we encode the distinct-Proxmox-node placement
  # as synthetic AZ labels so the validator can still spot "GMC in same
  # location as GM." gm_az is the node hosting the HA pair; each standalone
  # maps to the node it runs on (or the GM node when unspecified).
  ha_gm_enabled = true
  gm_model      = "IB-V1516"
  gm_az         = var.node_name_gm
  gm_services   = ["grid"]

  standalone_nodes = concat(
    [
      {
        name     = "gmc-a"
        role     = "gmc"
        model    = "IB-V1516"
        az       = var.node_name_gmc
        services = ["grid"]
      },
    ],
    [for n in local.effective_standalone_nodes : {
      name     = n.name
      role     = n.role
      model    = n.model
      az       = lookup(var.node_name_members, n.name, var.node_name_gm)
      services = n.services
    }],
  )
}
