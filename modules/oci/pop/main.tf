# ============================================================================
# OCI POP — orchestrates networking + all vNIOS grid nodes for a single POP.
#
# Accepts a flat var.nodes list keyed by oracle_role. The module handles:
#   T2  Per-node LAN1 subnet routing: oracle_role → segment → subnet OCID
#   T4  Conditional GM: POPs with no gm node join via external_gm_ip
#   T5  Oracle role mapping: oracle_role → NIOS grid role + services list
#
# Topology examples by tier:
#   tier-0 (IAD): gm + gmc + dns/dhcp/m/epri/ipri/nst/rpt nodes
#   tier-1 (SJC): gmc + dns/dhcp/m/nst/rpt nodes  (gmc joins IAD GM)
#   tier-2 (AMS…): dns/dhcp/m nodes only            (no GM/GMC)
#   tier-3 (FRA…): dns/m nodes only                 (no GM/GMC)
# ============================================================================

module "networking" {
  source = "../networking"

  compartment_ocid    = var.compartment_ocid
  pop_name            = var.pop_name
  vcn_cidr            = var.vcn_cidr
  mgmt_subnet_cidr    = var.mgmt_subnet_cidr
  data_subnets        = var.data_subnets
  mgmt_subnet_private = var.mgmt_subnet_private
  enable_nat_gateway  = var.enable_nat_gateway
  admin_ingress_cidrs = var.admin_ingress_cidrs
  custom_dns_servers  = var.custom_dns_servers
  dns_search_domain   = var.dns_search_domain
  tags                = local.common_tags
}

locals {
  common_tags = merge(var.tags, {
    "nios-pop"        = var.pop_name
    "nios-managed_by" = "terraform"
  })

  # T5 — Oracle role → NIOS grid role.
  # "nst" (Network Security Technology in Oracle's taxonomy) deploys as a
  # standard NIOS member; confirm services with Oracle networking team.
  oracle_to_nios_role = {
    "gm"    = "gm"
    "gmc"   = "gmc"
    "m"     = "member"
    "dns"   = "member"
    "dhcp4" = "member"
    "dhcp6" = "member"
    "epri"  = "member"
    "ipri"  = "member"
    "nst"   = "member"
    "rpt"   = "reporting"
  }

  # T5 — Oracle role → NIOS services list.
  oracle_to_services = {
    "gm"    = ["dns", "dhcp"]
    "gmc"   = ["dns", "dhcp"]
    "m"     = ["dns", "dhcp"]
    "dns"   = ["dns"]
    "dhcp4" = ["dhcp"]
    "dhcp6" = ["dhcp"]
    "epri"  = ["dns"]
    "ipri"  = ["dns"]
    "nst"   = [] # TBD — confirm with Oracle; no services assumed safe
    "rpt"   = ["reporting"]
  }

  # T2 — Oracle role → LAN1 subnet segment (matches keys in var.data_subnets).
  oracle_to_segment = {
    "gm"    = "core"
    "gmc"   = "core"
    "nst"   = "nst"
    "rpt"   = "reporting"
    "m"     = "members"
    "dns"   = "members"
    "dhcp4" = "members"
    "dhcp6" = "members"
    "epri"  = "members"
    "ipri"  = "members"
  }

  # T4 — Resolve the effective Grid Master LAN1 IP.
  # If this POP contains a gm node, use its lan1_ip directly from var.nodes
  # (input-time value; avoids output-time circular dependency).
  # If no local GM, fall back to var.external_gm_ip.
  gm_node_list = [for n in var.nodes : n if lookup(local.oracle_to_nios_role, lookup(n, "oracle_role", "m"), "member") == "gm"]
  effective_gm_ip = (
    length(local.gm_node_list) > 0
    ? local.gm_node_list[0].lan1_ip
    : var.external_gm_ip
  )

  # Normalise each node object: fill optional fields with safe defaults,
  # resolve NIOS role / services / segment, and determine whether IPv6
  # should be rendered (active flag + non-empty address).
  resolved_nodes = {
    for n in var.nodes : n.name => {
      name         = n.name
      oracle_role  = lookup(n, "oracle_role", "m")
      nios_role    = lookup(local.oracle_to_nios_role, lookup(n, "oracle_role", "m"), "member")
      services     = lookup(n, "services", lookup(local.oracle_to_services, lookup(n, "oracle_role", "m"), []))
      model        = lookup(n, "model", var.default_model)
      fault_domain = lookup(n, "fault_domain", "")
      mgmt_ip      = lookup(n, "mgmt_ip", "")
      lan1_ip      = lookup(n, "lan1_ip", "")
      # IPv6 — MGMT
      mgmt_ipv6        = lookup(n, "mgmt_ipv6", "")
      mgmt_ipv6_gw     = lookup(n, "mgmt_ipv6_gw", "")
      mgmt_ipv6_prefix = lookup(n, "mgmt_ipv6_prefix", 64)
      mgmt_ipv6_active = lookup(n, "mgmt_ipv6_active", true)
      # IPv6 — LAN1
      lan1_ipv6        = lookup(n, "lan1_ipv6", "")
      lan1_ipv6_gw     = lookup(n, "lan1_ipv6_gw", "")
      lan1_ipv6_prefix = lookup(n, "lan1_ipv6_prefix", 64)
      lan1_ipv6_active = lookup(n, "lan1_ipv6_active", true)
      # Segment: explicit override wins; otherwise derived from oracle_role
      data_segment = lookup(
        n, "data_subnet_segment",
        lookup(local.oracle_to_segment, lookup(n, "oracle_role", "m"), "members")
      )
    }
  }
}

# ---------------------------------------------------------------------------
# All grid nodes — single for_each over the resolved nodes map.
# ---------------------------------------------------------------------------

module "node" {
  for_each = local.resolved_nodes

  source = "../grid_node"

  name       = each.value.name
  pop_name   = var.pop_name
  role       = each.value.nios_role
  model      = each.value.model
  services   = each.value.services
  image_ocid = var.image_ocid

  compartment_ocid    = var.compartment_ocid
  availability_domain = var.availability_domain
  fault_domain        = each.value.fault_domain

  mgmt_subnet_ocid = module.networking.mgmt_subnet_ocid
  # T2 — route each node to the correct LAN1 subnet segment.
  data_subnet_ocid = module.networking.data_subnet_ocids[each.value.data_segment]

  mgmt_nsg_ocids = [module.networking.mgmt_nsg_ocid]
  lan1_nsg_ocids = [module.networking.data_nsg_ocid]

  mgmt_private_ip = each.value.mgmt_ip
  lan1_private_ip = each.value.lan1_ip

  # T3 — IPv6
  mgmt_ipv6        = each.value.mgmt_ipv6
  mgmt_ipv6_gw     = each.value.mgmt_ipv6_gw
  mgmt_ipv6_prefix = each.value.mgmt_ipv6_prefix
  mgmt_ipv6_active = each.value.mgmt_ipv6_active
  lan1_ipv6        = each.value.lan1_ipv6
  lan1_ipv6_gw     = each.value.lan1_ipv6_gw
  lan1_ipv6_prefix = each.value.lan1_ipv6_prefix
  lan1_ipv6_active = each.value.lan1_ipv6_active

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
  # T4 — GMs pass empty string (is_gm = true inside grid_node); all others
  # point at local GM or external GM resolved above.
  gridmaster_ip_addr = each.value.nios_role == "gm" ? "" : local.effective_gm_ip
  licensing_mode     = var.licensing_mode
  ntp_servers        = var.ntp_servers
  tags               = local.common_tags
}
