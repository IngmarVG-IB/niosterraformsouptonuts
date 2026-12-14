output "vcn_id" { value = oci_core_vcn.this.id }
output "vcn_cidr" { value = oci_core_vcn.this.cidr_blocks[0] }

output "mgmt_subnet_ocid" { value = oci_core_subnet.mgmt.id }
output "mgmt_nsg_ocid" { value = oci_core_network_security_group.mgmt.id }

# Map of segment name → subnet OCID, matching the keys in var.data_subnets.
# The pop module indexes into this map using each node's resolved segment name.
output "data_subnet_ocids" {
  value = { for k, s in oci_core_subnet.data : k => s.id }
}

output "data_nsg_ocid" { value = oci_core_network_security_group.data.id }
output "internet_gateway_id" { value = oci_core_internet_gateway.this.id }
output "nat_gateway_id" { value = length(oci_core_nat_gateway.this) > 0 ? oci_core_nat_gateway.this[0].id : null }
