output "node_ips" {
  description = "Map of node name → LAN1 IP (CIDR mask stripped)."
  value       = module.pop.node_ips
}

output "vm_ids" {
  description = "Map of node name → Proxmox VM ID."
  value       = module.pop.vm_ids
}

output "gm_lan1_private_ip" {
  description = "gm-a's LAN1 IP — the grid-contact address until HA pairing elects a VIP."
  value       = module.pop.gm_lan1_private_ip
}

output "admin_password" {
  description = "Initial NIOS admin password. CHANGE after first login."
  value       = module.pop._admin_password
  sensitive   = true
}

output "grid_shared_secret" {
  description = "Grid shared secret for member joins / HA pairing."
  value       = module.pop._grid_shared_secret
  sensitive   = true
}
