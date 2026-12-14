# ============================================================================
# Declarative node list for this POP.
#
# One HA Grid Master pair in AZ-0, a GMC in AZ-1, two DNS/DHCP members across
# AZ-0/AZ-1, and a reporting appliance in AZ-2.
#
# Edit this list to deviate. See docs/node-list-schema.md for the full schema.
# ============================================================================

locals {
  default_temp_licenses = ["nios", "enterprise", "dns", "dhcp", "cloud"]

  nodes = [
    {
      name          = "gmc-a"
      role          = "gmc"
      services      = ["grid"]
      model         = "IB-V1516"
      az            = var.availability_zones[1] # different AZ from GM pair per best practice
      ha_enabled    = false
      temp_licenses = local.default_temp_licenses
    },
    {
      name          = "mem-dns-a"
      role          = "member"
      services      = ["dns", "dhcp"]
      model         = "IB-V926"
      az            = var.availability_zones[0]
      ha_enabled    = false
      temp_licenses = local.default_temp_licenses
    },
    {
      name          = "mem-dns-b"
      role          = "member"
      services      = ["dns", "dhcp"]
      model         = "IB-V926"
      az            = var.availability_zones[1]
      ha_enabled    = false
      temp_licenses = local.default_temp_licenses
    },
    {
      # IB-V5005 is Infoblox's dedicated reporting appliance. The grid_node
      # module auto-provisions a separate 1000 GB reporting DATA volume on
      # /dev/sdf for this model — see docs/reporting-deployment.md for the
      # operational caveats (retention, sizing, licensing, port exposure).
      #
      # Reporting nodes need only nios + reporting tokens. The `enterprise`
      # token is for DNS/DHCP-serving grid members; reporting is a grid-wide
      # licensed capability and does not use it.
      name          = "rpt-a"
      role          = "reporting"
      services      = ["reporting"]
      model         = "IB-V5005"
      az            = var.availability_zones[2]
      ha_enabled    = false
      temp_licenses = ["nios", "reporting"]
    },
  ]

  standalone_nodes = { for n in local.nodes : n.name => n }
}
