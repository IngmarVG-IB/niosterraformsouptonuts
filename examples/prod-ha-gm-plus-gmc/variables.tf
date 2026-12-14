variable "region" {
  description = "AWS region for this POP."
  type        = string
  default     = "us-east-1"
}

variable "pop_name" {
  description = "Short POP identifier."
  type        = string
  default     = "use1"
}

variable "availability_zones" {
  description = "AZs (exactly 3 recommended for best-practice topology)."
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b", "us-east-1c"]
}

variable "vpc_cidr" {
  description = "Super-CIDR for the POP's VPC."
  type        = string
  default     = "10.64.0.0/16"
}

variable "mgmt_ingress_cidrs" {
  description = "CIDRs allowed to reach Grid Manager / WAPI (TCP 443) on MGMT, LAN1 and the HA VIP. Required; /0 ranges are rejected."
  type        = list(string)
}

variable "admin_ssh_cidrs" {
  description = "CIDRs allowed SSH. Keep tight."
  type        = list(string)
  default     = []
}

variable "ami_source" {
  description = "byol | payg | private_ami"
  type        = string
  default     = "byol"
}

variable "nios_version_prefix" {
  description = "NIOS AMI name-filter prefix."
  type        = string
  default     = "9.0"
}

variable "private_ami_id" {
  description = "Used only when ami_source = \"private_ami\"."
  type        = string
  default     = ""
}

variable "mgmt_access_mode" {
  description = "private | public_eip | bastion_ssm"
  type        = string
  default     = "bastion_ssm"
  validation {
    condition     = contains(["private", "public_eip", "bastion_ssm"], var.mgmt_access_mode)
    error_message = "mgmt_access_mode must be one of: private, public_eip, bastion_ssm."
  }
}

variable "enable_vip_eip" {
  description = "EIP-float the Grid Master VIP. Requires enable_eip_floating on the IAM module."
  type        = bool
  default     = false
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
  description = "Email address for CloudWatch → SNS → email alerts (optional)."
  type        = string
  default     = ""
}

variable "transit_gateway_id" {
  description = "Optional TGW to attach this VPC to."
  type        = string
  default     = ""
}

variable "extra_default_tags" {
  description = "Additional default tags applied to every AWS resource by the provider."
  type        = map(string)
  default     = {}
}

variable "licensing_mode" {
  description = "Grid licensing model. Leave at \"static\" (default) for the standard per-member licensing flow. Set to \"flex\" or \"flex_msp\" only if you have a Flex Grid Activation entitlement — and see docs/flex-licensing.md + examples/flex-grid/ first. static and flex CANNOT be mixed within a grid."
  type        = string
  default     = "static"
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
