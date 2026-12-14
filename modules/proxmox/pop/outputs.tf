output "gm_a_vm_id" {
  description = "Proxmox VM ID of gm-a."
  value       = module.gm_a.vm_id
}

output "gm_b_vm_id" {
  description = "Proxmox VM ID of gm-b."
  value       = module.gm_b.vm_id
}

output "gmc_vm_id" {
  description = "Proxmox VM ID of the GMC."
  value       = module.gmc.vm_id
}

output "gm_lan1_private_ip" {
  description = "gm-a's LAN1 IP without CIDR mask. Use this as the grid-contact address until HA pairing elects a floating VIP."
  value       = module.gm_a.lan1_private_ip
}

output "node_ips" {
  description = "Map of node name → LAN1 IP (without CIDR)."
  value = merge(
    {
      "gm-a"  = module.gm_a.lan1_private_ip
      "gm-b"  = module.gm_b.lan1_private_ip
      "gmc-a" = module.gmc.lan1_private_ip
    },
    { for k, m in module.standalone : k => m.lan1_private_ip },
  )
}

output "vm_ids" {
  description = "Map of node name → Proxmox VM ID."
  value = merge(
    {
      "gm-a"  = module.gm_a.vm_id
      "gm-b"  = module.gm_b.vm_id
      "gmc-a" = module.gmc.vm_id
    },
    { for k, m in module.standalone : k => m.vm_id },
  )
}

output "_admin_password" {
  description = "NIOS admin password for initial login. CHANGE IMMEDIATELY."
  value       = random_password.admin.result
  sensitive   = true
}

output "_grid_shared_secret" {
  description = "Grid shared secret used for member joins and HA pairing."
  value       = random_password.grid_shared_secret.result
  sensitive   = true
}
