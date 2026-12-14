output "bucket_name" { value = aws_s3_bucket.this.bucket }
output "bucket_arn" { value = aws_s3_bucket.this.arn }
output "iam_user_name" { value = aws_iam_user.backup.name }

output "backup_credentials_secret_arn" {
  description = "Secrets Manager secret holding {access_key_id, secret_access_key, bucket, region}. Wire into NIOS Scheduled Backup."
  value       = aws_secretsmanager_secret.backup_creds.arn
}
