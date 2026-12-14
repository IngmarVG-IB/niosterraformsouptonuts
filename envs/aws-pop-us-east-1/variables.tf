variable "vpc_cidr" {
  type    = string
  default = "10.64.0.0/16"
}
variable "mgmt_ingress_cidrs" { type = list(string) }
variable "admin_ssh_cidrs" {
  type    = list(string)
  default = []
}
variable "ami_source" {
  type    = string
  default = "byol"
}
variable "mgmt_access_mode" {
  type    = string
  default = "bastion_ssm"
}
variable "enable_vip_eip" {
  type    = bool
  default = false
}
variable "enable_backup_s3" {
  type    = bool
  default = true
}
variable "enable_kms_cmk" {
  type    = bool
  default = false
}
variable "enable_cw_alarms" {
  type    = bool
  default = true
}
variable "enable_route53_internal" {
  type    = bool
  default = true
}
variable "enable_nat_gateway" {
  type    = bool
  default = false
}
variable "alarm_email" {
  type    = string
  default = ""
}
variable "transit_gateway_id" {
  type    = string
  default = ""
}
variable "licensing_mode" {
  type    = string
  default = "static"
}

variable "ha_formation" {
  description = "How the GM HA pair is formed: \"wapi\" (terraform apply runs the WAPI sequence from this host) or \"manual\". See docs/aws-ha-architecture.md."
  type        = string
  default     = "wapi"
}

variable "wapi_tls_insecure" {
  description = "Skip TLS verification for the HA formation WAPI calls (fresh vNIOS only has a self-signed certificate). Default false; with ha_formation = \"wapi\" set this or wapi_ca_cert_file."
  type        = bool
  default     = false
}

variable "wapi_ca_cert_file" {
  description = "PEM CA bundle to verify NIOS certificates during HA formation."
  type        = string
  default     = ""
}
