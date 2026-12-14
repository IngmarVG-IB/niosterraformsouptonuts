output "gm_a_domain_uuid" {
  description = "libvirt domain UUID of gm-a."
  value       = module.gm_a.domain_uuid
}

output "gm_b_domain_uuid" {
  description = "libvirt domain UUID of gm-b."
  value       = module.gm_b.domain_uuid
}

output "gmc_domain_uuid" {
  description = "libvirt domain UUID of the GMC."
  value       = module.gmc.domain_uuid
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

output "domain_uuids" {
  description = "Map of node name → libvirt domain UUID."
  value = merge(
    {
      "gm-a"  = module.gm_a.domain_uuid
      "gm-b"  = module.gm_b.domain_uuid
      "gmc-a" = module.gmc.domain_uuid
    },
    { for k, m in module.standalone : k => m.domain_uuid },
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
