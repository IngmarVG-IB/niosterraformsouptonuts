variable "project" {
  description = "GCP project ID that holds the vNIOS instances."
  type        = string
}

variable "role_id" {
  description = "Custom role ID (letters, digits, underscores, dots; 3-64 chars)."
  type        = string
  default     = "vniosHa"
  validation {
    condition     = can(regex("^[a-zA-Z0-9_.]{3,64}$", var.role_id))
    error_message = "role_id must be 3-64 letters, digits, underscores or dots."
  }
}

variable "service_account_id" {
  description = "Account ID of the service account both HA nodes run as. Empty = don't create one; bind the role to existing_service_account_email instead."
  type        = string
  default     = "vnios-ha"
}

variable "existing_service_account_email" {
  description = "Bind the HA role to this existing service account instead of creating one (set service_account_id = \"\")."
  type        = string
  default     = ""
}

variable "extra_permissions" {
  description = "Extra permissions for the same custom role. The vNIOS docs say predefined roles break HA formation, so anything else the service account needs goes in this one role, not in a second binding."
  type        = list(string)
  default     = []
}
