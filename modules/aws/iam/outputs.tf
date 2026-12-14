output "instance_profile_name" {
  description = "Name of the NIOS instance profile to pass to aws_instance.iam_instance_profile."
  value       = aws_iam_instance_profile.nios_node.name
}

output "instance_profile_arn" {
  description = "ARN of the NIOS instance profile."
  value       = aws_iam_instance_profile.nios_node.arn
}

output "role_name" {
  description = "Name of the NIOS IAM role."
  value       = aws_iam_role.nios_node.name
}

output "role_arn" {
  description = "ARN of the NIOS IAM role."
  value       = aws_iam_role.nios_node.arn
}
