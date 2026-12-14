# ============================================================================
# Phase-2 stack variables — split across files by subsystem for navigability.
# This file carries the core "grid object" inputs (network views, zones,
# networks). Other subsystems live in:
#
#   variables-licensing.tf      — member/pool licenses + Flex Grid Activation
#   variables-dns-guardrails.tf — MMDNS + DNSSEC guardrail inputs
#   variables-backup.tf         — NIOS Scheduled Backup (grid:scheduledbackup)
#   variables-upgrade.tf        — grid:upgrade_group + DHCP failover sizing
# ============================================================================

variable "network_views" {
  description = "List of extra network views to create."
  type        = list(string)
  default     = []
}

variable "auth_zones" {
  description = "Authoritative forward zones: map of fqdn → { view = <network-view>, comment }"
  type = map(object({
    view    = optional(string, "default")
    comment = optional(string, "Managed by Terraform.")
  }))
  default = {}
}

variable "ipv4_networks" {
  description = "IPv4 networks to create for DHCP/IPAM: map of CIDR → { view, comment }"
  type = map(object({
    view    = optional(string, "default")
    comment = optional(string, "Managed by Terraform.")
  }))
  default = {}
}
