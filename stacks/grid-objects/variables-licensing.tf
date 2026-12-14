# ============================================================================
# Licensing inputs: static per-member + pool licenses + Flex Grid Activation.
#
# Static path (most deployments): populate member_licenses (per-hardware-ID)
# and optionally pool_licenses (grid-wide dynamic pool). Both are obtained
# from support.infoblox.com after phase-1 brings the grid up on temp_license.
#
# FLEX path (expert): populate flex_grid_activation with the activation key
# from the Infoblox License Portal. Cannot be combined with pool_licenses —
# the stack enforces mutual exclusion via terraform_data.validation.
# ============================================================================

variable "member_licenses" {
  description = "Map of member host_name → { license_string = <string from support portal> }. Installed with WAPI fileop update_licenses (uploaded as a license file); NIOS matches it to the member it was issued for."
  type = map(object({
    license_string = string
  }))
  default = {}
}

variable "pool_licenses" {
  description = "Map of pool name → { license_string, type }. Installed with WAPI fileop update_licenses; the license string itself determines the pool type. Mutually exclusive with flex_grid_activation."
  type = map(object({
    license_string = string
    type           = string # e.g. "vnios", "dns", "dhcp", "cloud_api"
  }))
  default = {}
}

# ---- FLEX Grid Activation (expert opt-in) ----
# Leave empty unless you're on the FLEX path. Static deployments don't use
# these. See docs/flex-licensing.md.

variable "flex_grid_activation" {
  description = "Flex Grid Activation license string from the Infoblox License Portal. Empty = not a FLEX deployment (default). Installed with WAPI fileop update_licenses, like pool licenses."
  type        = string
  default     = ""
  sensitive   = true
}

variable "flex_grid_activation_ms" {
  description = "Set true if flex_grid_activation is a Managed Services variant. Labels the install in the apply output (FLEX_GRID_ACTIVATION_MS vs FLEX_GRID_ACTIVATION); the license string itself determines the type. Only meaningful when flex_grid_activation is non-empty."
  type        = bool
  default     = false
}
