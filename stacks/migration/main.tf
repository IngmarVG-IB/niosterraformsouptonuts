# ============================================================================
# Migration stack — template-driven provisioning of a REPLACEMENT grid.
#
# This is the "run to provision the replacement grid" half of the migration
# workflow (docs/platform-migration.md). It reads an operator-edited grid
# template (docs/grid-template-schema.md) and stands up one clean, net-new
# vNIOS VM per member — the redeploy-not-convert model the platform-migration
# runbook prescribes. It does NOT touch or convert the source grid.
#
# Target platform: Proxmox VE (the VMware→Proxmox case). Because every
# per-platform grid_node module conforms to docs/grid_node_contract.md, moving
# the same template to KVM / VMware / AWS is a one-line `source` swap on the
# module block below — see README.md § "Retargeting another platform".
#
# Data (DNS/DHCP/IPAM records) is NOT provisioned here — it is carried across
# with scripts/export-grid-data.sh + scripts/import-grid-data.sh after this
# grid forms. Keeping topology (Terraform) separate from data (CSV) mirrors
# the phase-1 / phase-2 split in the rest of the repo.
# ============================================================================

locals {
  raw = yamldecode(file(var.grid_template_path))

  # Target-platform placement defaults. Per-member `target:` blocks override.
  px = try(local.raw.target.proxmox, {})

  # Normalize every member into an identical object shape so the for_each map
  # has a single consistent element type (Terraform rejects maps whose values
  # have differing attribute sets). Missing optional keys collapse to defaults.
  members = { for m in local.raw.members : m.name => {
    name              = m.name
    role              = m.role
    services          = try(m.services, [])
    model             = m.model
    ha_enabled        = try(m.ha_enabled, false)
    mgmt_ipv4_cidr    = try(m.mgmt_ipv4_cidr, "")
    mgmt_ipv4_gateway = try(m.mgmt_ipv4_gateway, "")
    lan1_ipv4_cidr    = try(m.lan1_ipv4_cidr, "")
    lan1_ipv4_gateway = try(m.lan1_ipv4_gateway, "")
    ha_ipv4_cidr      = try(m.ha_ipv4_cidr, "")

    # Placement: per-member target.* overrides fall back to target.proxmox.*.
    node_name      = try(m.target.node_name, local.px.node_name, "")
    storage_pool   = try(m.target.storage_pool, local.px.storage_pool, "")
    template_vm_id = try(m.target.template_vm_id, local.px.template_vm_id, 0)
    bridge_mgmt    = try(m.target.bridge_mgmt, local.px.bridge_mgmt, "")
    bridge_lan1    = try(m.target.bridge_lan1, local.px.bridge_lan1, "")
    bridge_ha      = try(m.target.bridge_ha, local.px.bridge_ha, "")
    vlan_mgmt      = try(m.target.vlan_mgmt, local.px.vlan_mgmt, 0)
    vlan_lan1      = try(m.target.vlan_lan1, local.px.vlan_lan1, 0)
    vlan_ha        = try(m.target.vlan_ha, local.px.vlan_ha, 0)
  } }

  # GM identification. An HA GM pair is two role=gm members; both boot with
  # gridmaster_ip_addr="" (NIOS treats HA peers symmetrically). Every non-GM
  # node joins via the primary GM's LAN1 IP. Primary = lowest-sorted GM name
  # (gm-a before gm-b), matching modules/proxmox/pop.
  gm_names   = toset([for k, m in local.members : k if m.role == "gm"])
  gm_primary = length(local.gm_names) > 0 ? sort(tolist(local.gm_names))[0] : ""
  gm_contact_ip = (
    local.gm_primary != "" && local.members[local.gm_primary].lan1_ipv4_cidr != ""
    ? split("/", local.members[local.gm_primary].lan1_ipv4_cidr)[0]
    : ""
  )

  ntp_servers    = try(local.raw.grid.ntp_servers, ["0.pool.ntp.org", "1.pool.ntp.org", "2.pool.ntp.org"])
  licensing_mode = try(local.raw.grid.licensing_mode, "static")
  pop_name       = try(local.raw.grid.pop_name, "")

  admin_password     = var.admin_password != "" ? var.admin_password : one(random_password.admin[*].result)
  grid_shared_secret = var.grid_shared_secret != "" ? var.grid_shared_secret : one(random_password.grid_shared_secret[*].result)
}

# Generate secrets only when the operator didn't supply them.
resource "random_password" "admin" {
  count   = var.admin_password == "" ? 1 : 0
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
  count   = var.grid_shared_secret == "" ? 1 : 0
  length  = 32
  special = false # NIOS shared-secret must be alphanumeric
}

# ---------------------------------------------------------------------------
# Template validation — fail fast with actionable messages before Proxmox is
# touched. Mirrors the terraform_data.validation pattern in stacks/grid-objects.
# ---------------------------------------------------------------------------
resource "terraform_data" "validation" {
  lifecycle {
    precondition {
      condition     = try(local.raw.schema_version, 0) == 1
      error_message = "grid template schema_version must be 1 (see docs/grid-template-schema.md)."
    }

    precondition {
      condition     = try(local.raw.target.platform, "") == "proxmox"
      error_message = "stacks/migration provisions the Proxmox target. target.platform is \"${try(local.raw.target.platform, "unset")}\". For KVM/VMware/AWS, swap the module source in main.tf — every grid_node module shares docs/grid_node_contract.md. See README.md § Retargeting another platform."
    }

    precondition {
      condition     = can(regex("^[a-z0-9-]{2,16}$", local.pop_name))
      error_message = "grid.pop_name must be 2-16 chars, lowercase alnum + hyphens (got \"${local.pop_name}\")."
    }

    precondition {
      condition     = length(local.gm_names) > 0
      error_message = "grid template must declare at least one member with role = \"gm\"."
    }

    precondition {
      condition     = local.gm_contact_ip != ""
      error_message = "the primary GM (${local.gm_primary}) has no lan1_ipv4_cidr. Members can't join without a GM contact IP. Set lan1_ipv4_cidr on the GM member(s)."
    }

    precondition {
      condition     = alltrue([for k, m in local.members : m.node_name != "" && m.storage_pool != "" && m.bridge_mgmt != "" && m.bridge_lan1 != ""])
      error_message = "every member needs Proxmox placement (node_name, storage_pool, bridge_mgmt, bridge_lan1). Set target.proxmox.* defaults or per-member target.* overrides in the grid template."
    }

    precondition {
      condition     = alltrue([for k, m in local.members : (!m.ha_enabled) || m.bridge_ha != ""])
      error_message = "HA members need bridge_ha for the VRRP interface. Set target.proxmox.bridge_ha (must be L2-adjacent across HA peers)."
    }
  }
}

# ---------------------------------------------------------------------------
# Any-to-any compatibility gate. Fails the plan (before Proxmox is touched)
# if the target platform can't host any member's role/services/HA, with a
# fix for each blocker. Provider-free. Run examples/migration-preflight to
# test other targets without provisioning. See docs/migration-compatibility.md.
# ---------------------------------------------------------------------------
module "compat" {
  source = "../../modules/migration_compat"

  target_platform = try(local.raw.target.platform, "")
  nios_version    = try(local.raw.grid.nios_version, "9.0.8")
  members = [for k, m in local.members : {
    name       = m.name
    role       = m.role
    services   = m.services
    model      = m.model
    ha_enabled = m.ha_enabled
  }]
}

# ---------------------------------------------------------------------------
# One clean vNIOS VM per template member.
#
# To retarget: change `source` to ../../modules/<platform>/grid_node and swap
# the platform-specific placement inputs (node_name/storage_pool/bridge_* are
# Proxmox-shaped). The contract inputs (name/role/model/ha_enabled/*_ipv4_cidr/
# admin_password/grid_shared_secret/gridmaster_ip_addr) are identical on every
# platform per docs/grid_node_contract.md.
# ---------------------------------------------------------------------------
module "node" {
  source = "../../modules/proxmox/grid_node"
  # var.only_roles (empty = every member) lets a caller stage the build, e.g.
  # the Grid Master alone before a backup restore (stacks/upgrade-lab).
  for_each = {
    for k, m in local.members : k => m
    if length(var.only_roles) == 0 || contains(var.only_roles, m.role)
  }

  name           = each.value.name
  pop_name       = local.pop_name
  role           = each.value.role
  services       = each.value.services
  model          = each.value.model
  licensing_mode = local.licensing_mode
  ha_enabled     = each.value.ha_enabled

  # Proxmox placement (platform-specific).
  node_name             = each.value.node_name
  storage_pool          = each.value.storage_pool
  template_vm_id        = each.value.template_vm_id
  snippets_storage_pool = try(local.px.snippets_storage_pool, "local")

  bridge_mgmt = each.value.bridge_mgmt
  bridge_lan1 = each.value.bridge_lan1
  bridge_ha   = each.value.ha_enabled ? each.value.bridge_ha : ""
  vlan_mgmt   = each.value.vlan_mgmt
  vlan_lan1   = each.value.vlan_lan1
  vlan_ha     = each.value.vlan_ha

  # IPs (contract inputs — same on every platform).
  mgmt_ipv4_cidr    = each.value.mgmt_ipv4_cidr
  mgmt_ipv4_gateway = each.value.mgmt_ipv4_gateway
  lan1_ipv4_cidr    = each.value.lan1_ipv4_cidr
  lan1_ipv4_gateway = each.value.lan1_ipv4_gateway
  ha_ipv4_cidr      = each.value.ha_ipv4_cidr

  ntp_servers        = local.ntp_servers
  admin_password     = local.admin_password
  grid_shared_secret = local.grid_shared_secret

  # GM members boot standalone; everyone else joins via the primary GM's LAN1.
  gridmaster_ip_addr = contains(local.gm_names, each.key) ? "" : local.gm_contact_ip
}
