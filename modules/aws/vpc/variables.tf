variable "pop_name" {
  description = "Short identifier for this POP (e.g. \"use1\", \"usw2\", \"euw1\"). Used as a name/tag prefix."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9-]{2,16}$", var.pop_name))
    error_message = "pop_name must be 2-16 chars, lowercase alnum + hyphens."
  }
}

variable "vpc_cidr" {
  description = "Super-CIDR for the VPC. /20 or larger recommended (we carve 2 subnets per AZ)."
  type        = string
  default     = "10.64.0.0/16"
  validation {
    condition     = can(cidrnetmask(var.vpc_cidr))
    error_message = "vpc_cidr must be a valid IPv4 CIDR."
  }
}

variable "availability_zones" {
  description = "List of AZ names to use (e.g. [\"us-east-1a\",\"us-east-1b\",\"us-east-1c\"]). Must exist in the chosen region."
  type        = list(string)
  validation {
    condition     = length(var.availability_zones) >= 1 && length(var.availability_zones) <= 6
    error_message = "Provide between 1 and 6 AZs."
  }
}

variable "enable_internet_gateway" {
  description = "Create an IGW and a default route 0.0.0.0/0 → IGW on the MGMT subnets (only when mgmt_access_mode requires public egress)."
  type        = bool
  default     = true
}

variable "enable_nat_gateway" {
  description = "Create per-AZ NAT gateways for private egress from the data (LAN1/HA) subnets. Pricey; off by default."
  type        = bool
  default     = false
}

variable "single_nat_gateway" {
  description = "When enable_nat_gateway=true, share a single NAT across all AZs instead of one per AZ. Cheaper, less resilient."
  type        = bool
  default     = false
}

variable "transit_gateway_id" {
  description = "If set, attach this VPC to the given Transit Gateway and propagate via default association. Leave empty to skip."
  type        = string
  default     = ""
}

variable "transit_gateway_subnet_strategy" {
  description = "Which subnet tier to use for the TGW attachment ENIs: \"mgmt\" or \"data\"."
  type        = string
  default     = "mgmt"
  validation {
    condition     = contains(["mgmt", "data"], var.transit_gateway_subnet_strategy)
    error_message = "transit_gateway_subnet_strategy must be \"mgmt\" or \"data\"."
  }
}

variable "peer_cidrs" {
  description = "CIDRs of other POPs' VPCs (or on-prem ranges) that this VPC will peer with via TGW or VPC peering. The module emits a precondition if this VPC's CIDR exactly matches one of them, and a soft warning if any peer is a strict subnet of this VPC (or vice versa). For full cross-state overlap detection, run scripts/check-cidr-overlap.sh against every POP's tfstate — HCL cannot natively express arbitrary CIDR overlap."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for p in var.peer_cidrs : can(cidrnetmask(p))])
    error_message = "Every entry in peer_cidrs must be a valid IPv4 CIDR."
  }
}

variable "tags" {
  description = "Tags applied to every resource in this module."
  type        = map(string)
  default     = {}
}

variable "enable_ec2_interface_endpoint" {
  description = "Create an EC2 API interface endpoint (com.amazonaws.<region>.ec2, private DNS on) in the data subnets. NIOS cloud HA calls the EC2 API to move the VIP on failover; without a NAT gateway this endpoint is the only way the data subnets reach it. About 0.01 USD per hour per AZ."
  type        = bool
  default     = false
}

variable "enable_iam_interface_endpoint" {
  description = "Create the IAM interface endpoint (com.amazonaws.iam, private DNS on). NIOS validates its instance role through the IAM API when HA is saved. Only offered in us-east-1; elsewhere give the data subnets internet egress (NAT) for iam.amazonaws.com."
  type        = bool
  default     = false
}

variable "interface_endpoint_azs" {
  description = "AZs whose data subnet gets an endpoint ENI. Empty (default) = every AZ in availability_zones. One AZ (the HA pair's) is enough for NIOS and cheaper; the endpoint is then not AZ-redundant."
  type        = list(string)
  default     = []
}
