output "node_a_instance_id" { value = module.node_a.instance_id }
output "node_b_instance_id" { value = module.node_b.instance_id }

output "node_a_mgmt_private_ip" { value = module.node_a.mgmt_private_ip }
output "node_b_mgmt_private_ip" { value = module.node_b.mgmt_private_ip }

output "node_a_lan1_private_ip" { value = module.node_a.lan1_private_ip }
output "node_b_lan1_private_ip" { value = module.node_b.lan1_private_ip }

output "node_a_ha_eni_id" { value = module.node_a.ha_eni_id }
output "node_b_ha_eni_id" { value = module.node_b.ha_eni_id }

output "vip_private_ip" {
  description = "Floating VIP private IP. Allocated as a secondary IP on node-A's HA ENI at creation and captured once, so it stays correct after NIOS moves the VIP to node-B on failover."
  value       = local.vip
}

output "vip_eip" {
  description = "Floating public EIP (empty unless enable_vip_eip=true)."
  value       = try(aws_eip.vip[0].public_ip, "")
}

output "router_id" {
  description = "VRRP router_id used for the pair."
  value       = local.router_id
}

output "dns_resolvers" {
  description = "DNS resolvers set on the grid / HA member for cloud HA."
  value       = local.dns_resolvers
}

output "member_host_name" {
  description = "host_name given to the pair's member object (empty = factory name kept on a GM pair)."
  value       = local.member_host_name
}

output "node_a_ha_private_ip" { value = module.node_a.ha_private_ip }
output "node_b_ha_private_ip" { value = module.node_b.ha_private_ip }
