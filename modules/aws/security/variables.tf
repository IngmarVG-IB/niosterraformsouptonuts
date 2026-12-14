variable "pop_name" {
  description = "POP identifier used as name/tag prefix."
  type        = string
}

variable "vpc_id" {
  description = "VPC ID in which to create the security groups."
  type        = string
}

variable "vpc_cidr" {
  description = "Primary VPC CIDR. Used as the allow-scope for intra-VPC service traffic (DNS, DHCP, NTP)."
  type        = string
}

variable "mgmt_ingress_cidrs" {
  description = "CIDRs permitted to reach Grid Manager / WAPI on TCP 443: on the MGMT ENI, the LAN1 ENI and the HA ENI (which carries the HA VIP). vNIOS on AWS serves the GUI and WAPI on LAN1 / the VIP unless the MGMT port is enabled in NIOS. Required, no default; any /0 range is rejected."
  type        = list(string)
  validation {
    condition     = length(var.mgmt_ingress_cidrs) > 0
    error_message = "mgmt_ingress_cidrs must not be empty: list the operator networks allowed to reach Grid Manager / WAPI (TCP 443)."
  }
  validation {
    condition     = alltrue([for c in var.mgmt_ingress_cidrs : !endswith(c, "/0")])
    error_message = "mgmt_ingress_cidrs must not include a /0 range (0.0.0.0/0, ::/0). The NIOS MGMT interface is an admin surface; restrict to operator networks (VPN, DX, office egress). If you truly need public admission, fork the module and remove this guard."
  }
}

variable "admin_ssh_cidrs" {
  description = "CIDRs permitted to SSH (TCP 22) to NIOS on the MGMT, LAN1 and HA ENIs (vNIOS on AWS accepts SSH on the LAN1 address and the VIP; key auth only). Empty (default) = no SSH ingress at all. Any /0 range is rejected."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for c in var.admin_ssh_cidrs : !endswith(c, "/0")])
    error_message = "admin_ssh_cidrs must not include a /0 range (0.0.0.0/0, ::/0). Restrict SSH to operator networks."
  }
}

variable "dns_client_cidrs" {
  description = "CIDRs permitted to query DNS (UDP/TCP 53) against the LAN1 interface. Defaults to intra-VPC only."
  type        = list(string)
  default     = null # falls back to [vpc_cidr]
}

variable "dhcp_client_cidrs" {
  description = "CIDRs permitted to reach DHCP (UDP 67/68) on LAN1. Defaults to intra-VPC only."
  type        = list(string)
  default     = null
}

variable "enable_api_proxy" {
  description = "Open TCP 8787 (Infoblox API Proxy) on LAN1 to mgmt_ingress_cidrs. Set true if using the AWS API Proxy feature."
  type        = bool
  default     = false
}

variable "enable_reporting_ports" {
  description = "Open reporting ports (7000/7089/7887/8000/8089/9185/9997) on LAN1 to the VPC. Enable only when an IB-V5005 reporting member is deployed."
  type        = bool
  default     = false
}

variable "enable_multi_grid_master" {
  description = "Open Multi-Grid-Master ports (TCP 21195-21320) on LAN1 to mgmt_ingress_cidrs."
  type        = bool
  default     = false
}

variable "extra_ingress_lan1" {
  description = "List of additional ingress rules to attach to the LAN1 SG (for deviation from defaults)."
  type = list(object({
    description     = string
    from_port       = number
    to_port         = number
    protocol        = string
    cidr_blocks     = optional(list(string), [])
    security_groups = optional(list(string), [])
    self            = optional(bool, false)
  }))
  default = []
}

variable "tags" {
  description = "Tags applied to every resource in this module."
  type        = map(string)
  default     = {}
}
