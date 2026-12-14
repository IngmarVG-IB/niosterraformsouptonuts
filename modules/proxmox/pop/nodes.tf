# ============================================================================
# Default node list for a Proxmox POP.
#
# Override by passing var.standalone_nodes from the caller. The GM pair and
# GMC are always present (not in this list); reporting and DNS/DHCP members
# are driven by whatever the caller supplies.
# ============================================================================

locals {
  default_standalone_nodes = [
    {
      name     = "mem-dns-a"
      role     = "member"
      services = ["dns", "dhcp"]
      model    = "IB-V926"
    },
    {
      name     = "mem-dns-b"
      role     = "member"
      services = ["dns", "dhcp"]
      model    = "IB-V926"
    },
    {
      # Reporting member. IB-V5005 is Infoblox's dedicated reporting
      # appliance; modules/proxmox/grid_node auto-attaches a 1000 GiB
      # reporting data disk for this model.
      name     = "rpt-a"
      role     = "reporting"
      services = ["reporting"]
      model    = "IB-V5005"
    },
  ]

  effective_standalone_nodes = length(var.standalone_nodes) > 0 ? var.standalone_nodes : local.default_standalone_nodes
  standalone_nodes_map       = { for n in local.effective_standalone_nodes : n.name => n }
}
