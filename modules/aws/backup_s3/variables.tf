variable "pop_name" {
  description = "POP identifier."
  type        = string
}

variable "bucket_name" {
  description = "Explicit bucket name. Leave empty to auto-generate \"<pop_name>-nios-backup-<account-id>\"."
  type        = string
  default     = ""
}

variable "kms_key_arn" {
  description = "Optional CMK ARN for server-side encryption. Empty = AWS-managed SSE-S3."
  type        = string
  default     = ""
}

variable "noncurrent_version_retention_days" {
  description = "Days to retain non-current (previous) object versions."
  type        = number
  default     = 90
}

variable "tags" {
  description = "Tags."
  type        = map(string)
  default     = {}
}
