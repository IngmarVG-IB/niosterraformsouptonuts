output "instance_id" {
  description = "Bastion EC2 instance ID. Connect via: aws ssm start-session --target <id>"
  value       = aws_instance.bastion.id
}

output "security_group_id" {
  description = "Bastion security group ID (no inbound rules — SSM-only)."
  value       = aws_security_group.bastion.id
}
