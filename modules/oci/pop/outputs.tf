output "vcn_id" { value = module.networking.vcn_id }
output "mgmt_subnet_ocid" { value = module.networking.mgmt_subnet_ocid }

output "data_subnet_ocids" {
  description = "Map of segment name → subnet OCID."
  value       = module.networking.data_subnet_ocids
}

output "node_instance_ids" {
  description = "Map of node name → OCI instance OCID."
  value       = { for k, v in module.node : k => v.instance_id }
}

output "node_mgmt_ips" {
  description = "Map of node name → MGMT private IPv4."
  value       = { for k, v in module.node : k => v.mgmt_private_ip }
}

output "node_lan1_ips" {
  description = "Map of node name → LAN1 private IPv4."
  value       = { for k, v in module.node : k => v.lan1_private_ip }
}

output "gm_lan1_ip" {
  description = "LAN1 IP of the GM node in this POP, or empty string when this POP has no GM."
  value       = length(local.gm_node_list) > 0 ? local.gm_node_list[0].lan1_ip : ""
}

output "_admin_password" {
  value     = var.admin_password
  sensitive = true
}

output "_grid_shared_secret" {
  value     = var.grid_shared_secret
  sensitive = true
}
