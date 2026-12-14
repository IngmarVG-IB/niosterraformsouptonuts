# ============================================================================
# On-prem Proxmox POP — showcase env root.
#
# Wraps modules/proxmox/pop (HA GM pair + GMC + DNS/DHCP members + reporting),
# the hypervisor analog of examples/prod-ha-gm-plus-gmc. This root supplies the
# Proxmox provider config (providers.tf) and forwards inputs; the composition
# lives in the module.
#
# One-time operator prerequisites (see modules/proxmox/pop/README.md):
#   - vNIOS qcow2 uploaded and converted to a template VM (var.template_vm_id)
#   - "snippets" content type enabled on var.snippets_storage_pool
#   - MGMT/LAN1/HA bridges created on the PVE host(s)
# ============================================================================

module "pop" {
  source = "../../modules/proxmox/pop"

  pop_name = var.pop_name

  node_name_gm      = var.node_name_gm
  node_name_gmc     = var.node_name_gmc
  node_name_members = var.node_name_members

  storage_pool          = var.storage_pool
  snippets_storage_pool = var.snippets_storage_pool
  template_vm_id        = var.template_vm_id

  bridge_mgmt = var.bridge_mgmt
  bridge_lan1 = var.bridge_lan1
  bridge_ha   = var.bridge_ha
  vlan_mgmt   = var.vlan_mgmt
  vlan_lan1   = var.vlan_lan1
  vlan_ha     = var.vlan_ha

  gm_a_mgmt_ipv4_cidr = var.gm_a_mgmt_ipv4_cidr
  gm_a_mgmt_ipv4_gw   = var.gm_a_mgmt_ipv4_gw
  gm_a_lan1_ipv4_cidr = var.gm_a_lan1_ipv4_cidr
  gm_a_lan1_ipv4_gw   = var.gm_a_lan1_ipv4_gw
  gm_a_ha_ipv4_cidr   = var.gm_a_ha_ipv4_cidr

  gm_b_mgmt_ipv4_cidr = var.gm_b_mgmt_ipv4_cidr
  gm_b_mgmt_ipv4_gw   = var.gm_b_mgmt_ipv4_gw
  gm_b_lan1_ipv4_cidr = var.gm_b_lan1_ipv4_cidr
  gm_b_lan1_ipv4_gw   = var.gm_b_lan1_ipv4_gw
  gm_b_ha_ipv4_cidr   = var.gm_b_ha_ipv4_cidr

  gmc_mgmt_ipv4_cidr = var.gmc_mgmt_ipv4_cidr
  gmc_mgmt_ipv4_gw   = var.gmc_mgmt_ipv4_gw
  gmc_lan1_ipv4_cidr = var.gmc_lan1_ipv4_cidr
  gmc_lan1_ipv4_gw   = var.gmc_lan1_ipv4_gw

  standalone_nodes = var.standalone_nodes
  member_ip_config = var.member_ip_config

  licensing_mode = var.licensing_mode
  ntp_servers    = var.ntp_servers
}
