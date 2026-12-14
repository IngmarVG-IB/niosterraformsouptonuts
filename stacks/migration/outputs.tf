output "node_ips" {
  description = "Map of member name → LAN1 IP (CIDR mask stripped). Empty string where the member uses DHCP."
  value       = { for k, m in module.node : k => m.lan1_private_ip }
}

output "vm_ids" {
  description = "Map of member name → Proxmox VM ID."
  value       = { for k, m in module.node : k => m.vm_id }
}

output "compatibility_summary" {
  description = "Any-to-any migration compatibility report for the template's target platform."
  value       = module.compat.summary
}

output "gm_contact_ip" {
  description = "Primary GM's LAN1 IP — the address non-GM members join against, and the WAPI endpoint to point scripts/import-grid-data.sh at once the grid forms."
  value       = local.gm_contact_ip
}

output "primary_gm" {
  description = "Name of the member treated as the primary GM (lowest-sorted role=gm member)."
  value       = local.gm_primary
}

output "_admin_password" {
  description = "NIOS admin password for the replacement grid. CHANGE after first login. Supplied via var.admin_password, or auto-generated when that was empty."
  value       = local.admin_password
  sensitive   = true
}

output "_grid_shared_secret" {
  description = "Grid shared secret for HA pairing and member joins on the replacement grid."
  value       = local.grid_shared_secret
  sensitive   = true
}
