output "vpc_id" { value = module.vpc.vpc_id }
output "vpc_cidr" { value = module.vpc.vpc_cidr }
output "mgmt_subnet_ids" { value = module.vpc.mgmt_subnet_ids }
output "data_subnet_ids" { value = module.vpc.data_subnet_ids }

output "gm_vip_private_ip" {
  description = "Grid Master floating VIP (secondary private IP on node-A's HA ENI)."
  value       = module.gm_pair.vip_private_ip
}

output "gm_vip_eip" {
  description = "Grid Master public EIP (empty unless enable_vip_eip=true)."
  value       = module.gm_pair.vip_eip
}

output "node_ips" {
  description = "Map of node-name → LAN1 private IP."
  value = merge(
    {
      "gm-a" = module.gm_pair.node_a_lan1_private_ip
      "gm-b" = module.gm_pair.node_b_lan1_private_ip
    },
    { for k, m in module.standalone : k => m.lan1_private_ip },
  )
}

output "bastion_instance_id" {
  description = "Bastion EC2 instance ID (empty unless mgmt_access_mode=bastion_ssm). Connect with aws ssm start-session --target <id>."
  value       = try(module.bastion[0].instance_id, "")
}

output "_admin_password" {
  description = "NIOS admin password for initial login. CHANGE IMMEDIATELY."
  value       = random_password.admin.result
  sensitive   = true
}

output "_grid_shared_secret" {
  description = "Grid shared secret used for member joins."
  value       = random_password.grid_shared_secret.result
  sensitive   = true
}

output "route53_zone_id" {
  description = "Private hosted zone ID (empty unless enable_route53_internal)."
  value       = try(module.route53_internal[0].zone_id, "")
}

output "backup_bucket_name" {
  description = "S3 bucket for NIOS Scheduled Backup (empty unless enable_backup_s3)."
  value       = try(module.backup_s3[0].bucket_name, "")
}

output "backup_credentials_secret_arn" {
  description = "Secrets Manager ARN holding the backup IAM user's access key."
  value       = try(module.backup_s3[0].backup_credentials_secret_arn, "")
}

output "cw_alarm_sns_topic_arn" {
  description = "SNS topic for NIOS CW alarms (empty unless enable_cw_alarms)."
  value       = try(module.monitoring[0].sns_topic_arn, "")
}
