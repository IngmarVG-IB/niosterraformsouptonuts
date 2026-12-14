variable "pop_name" {
  description = "POP identifier (e.g. \"ash1\"). Used as name/tag prefix across all resources."
  type        = string
}

variable "compartment_ocid" {
  description = "OCI compartment OCID."
  type        = string
}

variable "availability_domain" {
  description = "OCI availability domain name."
  type        = string
}

variable "image_ocid" {
  description = "OCID of the vNIOS Marketplace / custom image. Region-specific."
  type        = string
}

# ---- Networking passthrough ----

variable "vcn_cidr" { type = string }
variable "mgmt_subnet_cidr" { type = string }
variable "data_subnets" { type = map(string) }
variable "mgmt_subnet_private" {
  type    = bool
  default = false
}
variable "enable_nat_gateway" {
  type    = bool
  default = true
}
variable "admin_ingress_cidrs" {
  type    = list(string)
  default = []
}
variable "custom_dns_servers" {
  type    = list(string)
  default = []
}
variable "dns_search_domain" {
  type    = string
  default = "nios.internal"
}

# ---- Node list ----
#
# All nodes in this POP — GM, GMC, members, reporting, nst — in a single list.
# The pop module maps oracle_role to NIOS grid role + services + LAN1 subnet segment.
#
# Required fields per node:
#   name        — unique within the POP (e.g. "gm-1", "dns-1")
#   oracle_role — one of: gm, gmc, m, dns, dhcp4, dhcp6, epri, ipri, nst, rpt
#   model       — IB-V926, IB-V1516, IB-V5005, etc.
#   mgmt_ip     — static IPv4 for MGMT VNIC
#   lan1_ip     — static IPv4 for LAN1 VNIC
#
# Optional fields per node:
#   mgmt_ipv6        — IPv6 address for MGMT (empty or omit if not assigned)
#   mgmt_ipv6_gw     — IPv6 gateway for MGMT subnet
#   mgmt_ipv6_active — false when IP plan marks MGMT IPv6 as "Inactive" (default true)
#   lan1_ipv6        — IPv6 address for LAN1 (empty or "TBD" maps to inactive)
#   lan1_ipv6_gw     — IPv6 gateway for LAN1 subnet
#   lan1_ipv6_active — false when IP plan marks LAN1 IPv6 as TBD/Inactive (default true)
#   fault_domain     — OCI fault domain (empty = OCI picks)
#   data_subnet_segment — override the auto-derived LAN1 subnet segment name

variable "nodes" {
  description = "All vNIOS nodes in this POP. See variable description for required/optional fields."
  type        = list(any)
  default     = []
}

variable "default_model" {
  description = "Fallback model when a node object omits the model key."
  type        = string
  default     = "IB-V926"
}

# ---- External GM (required for tier-1/2/3 POPs that have no local GM) ----

variable "external_gm_ip" {
  description = "Grid Master LAN1 IP to join. Used when no gm node is present in var.nodes."
  type        = string
  default     = ""
}

# ---- NIOS bootstrap ----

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
variable "tags" {
  type    = map(string)
  default = {}
}
