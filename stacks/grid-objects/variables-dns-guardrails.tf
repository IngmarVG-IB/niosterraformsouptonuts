# ============================================================================
# DNS guardrails: MMDNS and DNSSEC.
#
# Both are declarative inputs that drive plan-time checks in validation.tf.
# They do NOT provision zone/primary associations themselves — those are
# day-2 NIOS configuration via the infoblox provider or the NIOS UI.
# ============================================================================

# ---- MMDNS (Multi-Master DNS) guardrails ----
# Best practice: at most 5 primaries per zone, each in a different region.

variable "mmdns_primaries" {
  description = "List of member host_names designated as MMDNS primaries. Infoblox caps MMDNS at 5 primaries per zone; the stack fails the apply if exceeded. Leave empty if you're not using MMDNS."
  type        = list(string)
  default     = []
}

variable "mmdns_primary_regions" {
  description = "Optional map of MMDNS primary host_name → region/AZ string. When set, the stack warns if two primaries share a region (MMDNS recommends one primary per region)."
  type        = map(string)
  default     = {}
}

# ---- DNSSEC guardrails ----
# Best practice: signed zones must have the GM as primary name server. The
# WAPI provider does not enforce this; we require the operator to assert it.

variable "dnssec_signed_zones" {
  description = "Zones (FQDNs) that will be DNSSEC-signed. The stack warns about the 4-5× object inflation and fails if gm_is_primary_for_dnssec is not true."
  type        = list(string)
  default     = []
}

variable "gm_is_primary_for_dnssec" {
  description = "Confirm the GM will be the primary name server for every DNSSEC-signed zone in dnssec_signed_zones. Infoblox best practice requires this for signing. Set true if your auth_zones config ensures it; otherwise leave false and resolve the mismatch before signing."
  type        = bool
  default     = false
}
