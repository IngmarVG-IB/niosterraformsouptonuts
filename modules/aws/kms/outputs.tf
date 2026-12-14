output "key_id" {
  description = "CMK key ID."
  value       = aws_kms_key.this.key_id
}

output "key_arn" {
  description = "CMK ARN (pass to modules/aws/grid_node kms_key_id)."
  value       = aws_kms_key.this.arn
}

output "alias_name" {
  description = "CMK alias (alias/... form)."
  value       = aws_kms_alias.this.name
}
