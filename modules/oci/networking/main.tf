# ============================================================================
# OCI Networking for a single vNIOS POP.
#
# Creates:
#   - VCN
#   - Internet Gateway + NAT Gateway (NAT only when enable_nat_gateway=true)
#   - Route tables: public (IGW) for MGMT; private (NAT or no-outbound) shared
#     across all data segments
#   - MGMT subnet (one, shared by all nodes)
#   - Data subnets (one per entry in var.data_subnets — see variables.tf)
#   - DHCP options
#   - NSGs: mgmt-nsg, data-nsg (one NSG shared across all data segments;
#     traffic between segments is controlled by the VCN's implicit local route)
# ============================================================================

# ---------------------------------------------------------------------------
# VCN
# ---------------------------------------------------------------------------

resource "oci_core_vcn" "this" {
  compartment_id = var.compartment_ocid
  cidr_blocks    = [var.vcn_cidr]
  display_name   = "${var.pop_name}-vcn"
  dns_label      = substr(replace(var.pop_name, "-", ""), 0, 15)
  freeform_tags  = var.tags
}

# ---------------------------------------------------------------------------
# Gateways
# ---------------------------------------------------------------------------

resource "oci_core_internet_gateway" "this" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "${var.pop_name}-igw"
  enabled        = true
  freeform_tags  = var.tags
}

resource "oci_core_nat_gateway" "this" {
  count          = var.enable_nat_gateway ? 1 : 0
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "${var.pop_name}-ngw"
  freeform_tags  = var.tags
}

# ---------------------------------------------------------------------------
# Route tables
# ---------------------------------------------------------------------------

resource "oci_core_route_table" "mgmt" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "${var.pop_name}-rt-mgmt"

  route_rules {
    network_entity_id = oci_core_internet_gateway.this.id
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
  }

  freeform_tags = var.tags
}

# Single private route table shared by all data segments. All segments are
# inside the same VCN; inter-segment traffic routes via the implicit local
# route and never leaves the VCN.
resource "oci_core_route_table" "data" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "${var.pop_name}-rt-data"

  dynamic "route_rules" {
    for_each = var.enable_nat_gateway ? [1] : []
    content {
      network_entity_id = oci_core_nat_gateway.this[0].id
      destination       = "0.0.0.0/0"
      destination_type  = "CIDR_BLOCK"
    }
  }

  freeform_tags = var.tags
}

# ---------------------------------------------------------------------------
# DHCP options
# ---------------------------------------------------------------------------

resource "oci_core_dhcp_options" "this" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "${var.pop_name}-dhcp"

  options {
    type               = "DomainNameServer"
    server_type        = length(var.custom_dns_servers) > 0 ? "CustomDnsServer" : "VcnLocalPlusInternet"
    custom_dns_servers = var.custom_dns_servers
  }

  options {
    type                = "SearchDomain"
    search_domain_names = [var.dns_search_domain]
  }

  freeform_tags = var.tags
}

# ---------------------------------------------------------------------------
# MGMT subnet (one per POP, shared by all nodes)
# ---------------------------------------------------------------------------

resource "oci_core_subnet" "mgmt" {
  compartment_id             = var.compartment_ocid
  vcn_id                     = oci_core_vcn.this.id
  cidr_block                 = var.mgmt_subnet_cidr
  display_name               = "${var.pop_name}-subnet-mgmt"
  dns_label                  = "mgmt"
  prohibit_public_ip_on_vnic = var.mgmt_subnet_private
  route_table_id             = oci_core_route_table.mgmt.id
  dhcp_options_id            = oci_core_dhcp_options.this.id
  security_list_ids          = [oci_core_vcn.this.default_security_list_id]
  freeform_tags              = merge(var.tags, { "nios-segment" = "mgmt" })
}

# ---------------------------------------------------------------------------
# Data subnets — one per entry in var.data_subnets.
#
# dns_label is constructed from the segment key. OCI requires dns_label to
# be ≤ 15 chars and alphanumeric only; we truncate and sanitise here.
# ---------------------------------------------------------------------------

resource "oci_core_subnet" "data" {
  for_each = var.data_subnets

  compartment_id             = var.compartment_ocid
  vcn_id                     = oci_core_vcn.this.id
  cidr_block                 = each.value
  display_name               = "${var.pop_name}-subnet-${each.key}"
  dns_label                  = substr(replace(each.key, "-", ""), 0, 15)
  prohibit_public_ip_on_vnic = true
  route_table_id             = oci_core_route_table.data.id
  dhcp_options_id            = oci_core_dhcp_options.this.id
  security_list_ids          = [oci_core_vcn.this.default_security_list_id]
  freeform_tags              = merge(var.tags, { "nios-segment" = each.key })
}

# ---------------------------------------------------------------------------
# NSG: MGMT
# ---------------------------------------------------------------------------

resource "oci_core_network_security_group" "mgmt" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "${var.pop_name}-nsg-mgmt"
  freeform_tags  = var.tags
}

resource "oci_core_network_security_group_security_rule" "mgmt_ingress_https" {
  network_security_group_id = oci_core_network_security_group.mgmt.id
  direction                 = "INGRESS"
  protocol                  = "6"
  description               = "NIOS Grid Manager UI + API (HTTPS)"

  source      = "0.0.0.0/0"
  source_type = "CIDR_BLOCK"

  tcp_options {
    destination_port_range {
      min = 443
      max = 443
    }
  }
}

resource "oci_core_network_security_group_security_rule" "mgmt_ingress_ssh" {
  for_each                  = toset(var.admin_ingress_cidrs)
  network_security_group_id = oci_core_network_security_group.mgmt.id
  direction                 = "INGRESS"
  protocol                  = "6"
  description               = "Admin SSH"

  source      = each.value
  source_type = "CIDR_BLOCK"

  tcp_options {
    destination_port_range {
      min = 22
      max = 22
    }
  }
}

resource "oci_core_network_security_group_security_rule" "mgmt_egress_all" {
  network_security_group_id = oci_core_network_security_group.mgmt.id
  direction                 = "EGRESS"
  protocol                  = "all"
  description               = "Allow all outbound from MGMT"
  destination               = "0.0.0.0/0"
  destination_type          = "CIDR_BLOCK"
}

# ---------------------------------------------------------------------------
# NSG: Data (LAN1) — shared across all data segments.
# ---------------------------------------------------------------------------

resource "oci_core_network_security_group" "data" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "${var.pop_name}-nsg-data"
  freeform_tags  = var.tags
}

resource "oci_core_network_security_group_security_rule" "data_ingress_dns_udp" {
  network_security_group_id = oci_core_network_security_group.data.id
  direction                 = "INGRESS"
  protocol                  = "17"
  description               = "DNS UDP"
  source                    = var.vcn_cidr
  source_type               = "CIDR_BLOCK"

  udp_options {
    destination_port_range {
      min = 53
      max = 53
    }
  }
}

resource "oci_core_network_security_group_security_rule" "data_ingress_dns_tcp" {
  network_security_group_id = oci_core_network_security_group.data.id
  direction                 = "INGRESS"
  protocol                  = "6"
  description               = "DNS TCP"
  source                    = var.vcn_cidr
  source_type               = "CIDR_BLOCK"

  tcp_options {
    destination_port_range {
      min = 53
      max = 53
    }
  }
}

resource "oci_core_network_security_group_security_rule" "data_ingress_grid_comms" {
  network_security_group_id = oci_core_network_security_group.data.id
  direction                 = "INGRESS"
  protocol                  = "6"
  description               = "NIOS grid communications (VPN tunnel)"
  source                    = var.vcn_cidr
  source_type               = "CIDR_BLOCK"

  tcp_options {
    destination_port_range {
      min = 1194
      max = 1194
    }
  }
}

resource "oci_core_network_security_group_security_rule" "data_egress_all" {
  network_security_group_id = oci_core_network_security_group.data.id
  direction                 = "EGRESS"
  protocol                  = "all"
  description               = "Allow all outbound from data plane"
  destination               = "0.0.0.0/0"
  destination_type          = "CIDR_BLOCK"
}
