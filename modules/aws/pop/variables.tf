variable "pop_name" {
  description = "Short POP identifier (2-16 chars, lowercase alnum + hyphens). Used as a Name/tag prefix across every AWS resource in the POP."
  type        = string
}

variable "availability_zones" {
  description = "AZs for the POP (exactly 3 recommended for best-practice topology: HA GM pair in AZ-0, GMC in AZ-1, reporting in AZ-2)."
  type        = list(string)
}

variable "vpc_cidr" {
  description = "Super-CIDR for the POP's VPC (/16 recommended)."
  type        = string
  default     = "10.64.0.0/16"
}

variable "mgmt_ingress_cidrs" {
  description = "CIDRs allowed to reach Grid Manager / WAPI (TCP 443) on the MGMT, LAN1 and HA (VIP) ENIs. Required, no default; /0 ranges are rejected. With ha_formation = \"wapi\" the host running terraform apply must be inside this list."
  type        = list(string)
}

variable "admin_ssh_cidrs" {
  description = "CIDRs allowed SSH (TCP 22, key auth only on vNIOS for AWS). Empty = no SSH ingress. /0 ranges are rejected."
  type        = list(string)
  default     = []
}

variable "ami_source" {
  description = "byol | payg | private_ami"
  type        = string
  default     = "byol"
}

variable "nios_version_prefix" {
  description = "NIOS AMI name-filter prefix (e.g. \"9.0\")."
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
  description = "EIP-float the Grid Master VIP. Requires enable_eip_floating on the IAM module (wired automatically when true)."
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

variable "licensing_mode" {
  description = "Grid licensing model. Leave at \"static\" (default) for the standard per-member licensing flow. Set to \"flex\" or \"flex_msp\" only if you have a Flex Grid Activation entitlement. static and flex CANNOT be mixed within a grid."
  type        = string
  default     = "static"
}

variable "ha_formation" {
  description = "How the GM HA pair is formed: \"wapi\" (default; terraform apply runs modules/aws/ha_pair/scripts/form-ha.sh from the local host, which needs HTTPS reach to the nodes' LAN1 addresses and the VIP) or \"manual\" (both nodes boot standalone; follow docs/aws-ha-architecture.md)."
  type        = string
  default     = "wapi"
}

variable "wapi_tls_insecure" {
  description = "Skip TLS verification for the HA formation WAPI calls. Default false. A fresh vNIOS only has a self-signed certificate, so with ha_formation = \"wapi\" set either this or wapi_ca_cert_file; plan fails otherwise."
  type        = bool
  default     = false
}

variable "wapi_ca_cert_file" {
  description = "PEM CA bundle to verify NIOS certificates during HA formation (must match the IP being called)."
  type        = string
  default     = ""
}

variable "enable_cloud_api_endpoints" {
  description = "Create the EC2 (and, in us-east-1, IAM) interface endpoints NIOS cloud HA needs, in the GM pair's AZ. About 0.01 USD per hour each. Disable only if the data subnets have another path to the AWS APIs."
  type        = bool
  default     = true
}
