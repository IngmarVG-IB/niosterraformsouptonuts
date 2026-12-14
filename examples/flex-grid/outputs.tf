output "gm_lan1_ip" { value = module.gm.lan1_private_ip }
output "member_lan1_ip" { value = module.member.lan1_private_ip }

output "_admin_password" {
  description = "Initial NIOS admin password — change on first login."
  value       = random_password.admin.result
  sensitive   = true
}

output "_grid_shared_secret" {
  description = "Shared Grid token used by members to join."
  value       = random_password.grid_shared_secret.result
  sensitive   = true
}
