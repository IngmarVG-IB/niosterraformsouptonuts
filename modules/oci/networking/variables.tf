variable "compartment_ocid" {
  description = "OCI compartment OCID."
  type        = string
}

variable "pop_name" {
  description = "POP identifier used as resource name prefix."
  type        = string
}

variable "vcn_cidr" {
  description = "VCN CIDR block. Must be large enough to contain the MGMT subnet plus all data_subnets."
  type        = string
}

variable "mgmt_subnet_cidr" {
  description = "MGMT subnet CIDR (must fall within vcn_cidr)."
  type        = string
}

# data_subnets is a map of segment name → CIDR. Well-known segment names used
# by the Oracle IP plan and referenced by the pop module:
#
#   members   — /27 shared by dns, dhcp4, dhcp6, m, epri, ipri nodes
#   core      — /29 reserved for gm and gmc LAN1
#   nst       — /29 reserved for nst nodes
#   reporting — /29 reserved for rpt nodes
#
# Tier-2/3 POPs that have only member nodes may omit the core/nst/reporting
# segments entirely. Any segment key is valid; the pop module routes nodes
# to segments by oracle_role.
variable "data_subnets" {
  description = "Map of segment name → CIDR for LAN1-side subnets."
  type        = map(string)
  validation {
    condition     = length(var.data_subnets) > 0
    error_message = "data_subnets must contain at least one entry (e.g. { members = \"100.x.x.x/27\" })."
  }
}

variable "mgmt_subnet_private" {
  description = "Prohibit public IPs on the MGMT subnet. Set false when MGMT is internet-reachable (most Oracle deployments)."
  type        = bool
  default     = false
}

variable "enable_nat_gateway" {
  description = "Attach a NAT gateway so private instances can reach the internet for licensing/updates."
  type        = bool
  default     = true
}

variable "admin_ingress_cidrs" {
  description = "CIDRs allowed SSH (22) into MGMT NSG. Use corporate egress IPs."
  type        = list(string)
  default     = []
}

variable "custom_dns_servers" {
  description = "Custom DNS servers for DHCP options. Empty = VcnLocalPlusInternet."
  type        = list(string)
  default     = []
}

variable "dns_search_domain" {
  description = "DNS search domain injected via DHCP."
  type        = string
  default     = "nios.internal"
}

variable "tags" {
  description = "Freeform tags applied to all resources."
  type        = map(string)
  default     = {}
}
