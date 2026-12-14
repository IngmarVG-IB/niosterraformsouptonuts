# Passthrough outputs from the pop module.

output "vpc_id" { value = module.pop.vpc_id }
output "mgmt_subnet_ids" { value = module.pop.mgmt_subnet_ids }
output "data_subnet_ids" { value = module.pop.data_subnet_ids }
output "gm_vip_private_ip" { value = module.pop.gm_vip_private_ip }
output "gm_vip_eip" { value = module.pop.gm_vip_eip }
output "node_ips" { value = module.pop.node_ips }
output "bastion_instance_id" { value = module.pop.bastion_instance_id }
output "route53_zone_id" { value = module.pop.route53_zone_id }
output "backup_bucket_name" { value = module.pop.backup_bucket_name }
output "backup_credentials_secret_arn" { value = module.pop.backup_credentials_secret_arn }
output "cw_alarm_sns_topic_arn" { value = module.pop.cw_alarm_sns_topic_arn }

output "_admin_password" {
  description = "NIOS admin password for initial login. CHANGE IMMEDIATELY."
  value       = module.pop._admin_password
  sensitive   = true
}

output "_grid_shared_secret" {
  description = "Grid shared secret used for member joins."
  value       = module.pop._grid_shared_secret
  sensitive   = true
}
