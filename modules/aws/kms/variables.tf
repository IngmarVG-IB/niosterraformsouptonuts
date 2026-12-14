variable "pop_name" {
  description = "POP identifier."
  type        = string
}

variable "alias_name" {
  description = "KMS alias (without the alias/ prefix). Defaults to \"<pop_name>-nios\"."
  type        = string
  default     = ""
}

variable "key_administrators" {
  description = "IAM principal ARNs that can administer the key (rotate, delete, change policy)."
  type        = list(string)
  default     = []
}

variable "key_users" {
  description = "IAM principal ARNs that can use the key for encrypt/decrypt (defaults to the whole AWS account root)."
  type        = list(string)
  default     = []
}

variable "deletion_window_in_days" {
  description = "KMS key deletion window."
  type        = number
  default     = 30
}

variable "tags" {
  description = "Tags."
  type        = map(string)
  default     = {}
}
