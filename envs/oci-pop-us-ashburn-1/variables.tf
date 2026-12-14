# ---- OCI Auth ----
variable "tenancy_ocid" { type = string }
variable "user_ocid" { type = string }
variable "fingerprint" { type = string }
variable "private_key" {
  type      = string
  sensitive = true
}

# ---- Placement ----
variable "compartment_ocid" { type = string }
variable "availability_domain" { type = string }
variable "image_ocid" { type = string }

# ---- Networking ----
variable "vcn_cidr" { type = string }
variable "mgmt_subnet_cidr" { type = string }
variable "data_subnets" { type = map(string) }
variable "admin_ingress_cidrs" {
  type    = list(string)
  default = []
}
variable "enable_nat_gateway" {
  type    = bool
  default = true
}

# ---- Nodes ----
variable "nodes" {
  type    = list(any)
  default = []
}
variable "default_model" {
  type    = string
  default = "IB-V926"
}
variable "external_gm_ip" {
  type    = string
  default = ""
}

# ---- NIOS Bootstrap ----
variable "admin_password" {
  type      = string
  sensitive = true
}
variable "grid_shared_secret" {
  type      = string
  sensitive = true
}
variable "licensing_mode" {
  type    = string
  default = "static"
}
variable "ntp_servers" {
  type    = list(string)
  default = ["169.254.169.254", "0.pool.ntp.org"]
}

# ---- Backup ----
variable "enable_backup_oss" {
  type    = bool
  default = true
}
variable "backup_bucket_name" {
  type    = string
  default = "nios-backups-ash1"
}
variable "backup_expiry_days" {
  type    = number
  default = 90
}
