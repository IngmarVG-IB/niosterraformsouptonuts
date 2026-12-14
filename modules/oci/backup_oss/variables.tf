variable "compartment_ocid" {
  type = string
}

variable "tenancy_ocid" {
  description = "Tenancy OCID — required for IAM dynamic group (always root compartment)."
  type        = string
}

variable "pop_name" {
  type = string
}

variable "bucket_name" {
  description = "OSS bucket name. Must be unique within the namespace."
  type        = string
}

variable "storage_tier" {
  description = "Standard or InfrequentAccess."
  type        = string
  default     = "Standard"
  validation {
    condition     = contains(["Standard", "InfrequentAccess"], var.storage_tier)
    error_message = "storage_tier must be Standard or InfrequentAccess."
  }
}

variable "enable_versioning" {
  type    = bool
  default = true
}

variable "retention_days" {
  description = "Object retention lock duration in days. 0 = no lock."
  type        = number
  default     = 0
}

variable "expiry_days" {
  description = "Lifecycle rule: delete backup objects older than N days. 0 = disabled."
  type        = number
  default     = 90
}

variable "region" {
  description = "OCI region identifier (e.g. us-ashburn-1). Used to build the S3-compat endpoint output."
  type        = string
}

variable "tags" {
  type    = map(string)
  default = {}
}
