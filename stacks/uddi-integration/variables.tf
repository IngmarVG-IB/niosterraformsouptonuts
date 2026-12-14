variable "uddi_csp_url" {
  description = "UDDI CSP API endpoint for your account (per the UDDI console's API endpoint field). Typical form: https://csp.example-ddi.com/api — operator-supplied; we don't hardcode it because it's account/region-specific."
  type        = string
}

variable "uddi_api_key_secret_arn" {
  description = "AWS Secrets Manager ARN holding the UDDI User API Key. The secret's value is the raw key string — no JSON wrapper. Rotate by writing a new secret version; the null_resource trigger keys on secret_version_id so re-apply re-binds."
  type        = string
}

variable "uddi_tenant_id" {
  description = "UDDI tenant / customer identifier. Shown in the UDDI console's Admin → About page."
  type        = string
}

variable "grid_display_name" {
  description = "Human-readable name UDDI will use for the registered NIOS grid. Defaults to the grid's internal name; override when multiple grids need distinguishable labels in the UDDI UI."
  type        = string
  default     = ""
}

variable "sync_scope" {
  description = "Optional filter for what UDDI can see on the NIOS side. Empty = all default-view objects. Populate with view/zone names to narrow sync scope (useful during initial rollout or multi-tenant grids)."
  type = object({
    network_views = optional(list(string), [])
    auth_zones    = optional(list(string), [])
  })
  default = {}
}

variable "enable_bidirectional_sync" {
  description = "When true, UDDI can push policy changes BACK to NIOS (DNS zones, DHCP ranges, etc.). When false, NIOS is the source of truth and UDDI is read-only. Default false — start read-only until you've validated the integration end-to-end."
  type        = bool
  default     = false
}
