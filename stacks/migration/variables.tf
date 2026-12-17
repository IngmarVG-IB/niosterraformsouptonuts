variable "grid_template_path" {
  description = "Path to the grid template YAML that describes the REPLACEMENT grid. Generate a starting point from a live source grid with scripts/export-grid-template.sh, then edit it. Schema: docs/grid-template-schema.md."
  type        = string
  default     = "grid-template.yaml"
}

variable "admin_password" {
  description = "Initial NIOS admin password for every node in the replacement grid. Leave empty to auto-generate one (read it back with `terraform output -raw _admin_password`). Do NOT reuse the source grid's password — this is a clean, net-new deploy."
  type        = string
  default     = ""
  sensitive   = true
}

variable "grid_shared_secret" {
  description = "Grid shared secret / join token for the replacement grid. Leave empty to auto-generate (alphanumeric, NIOS requirement). Read it back with `terraform output -raw _grid_shared_secret` for HA pairing / member joins."
  type        = string
  default     = ""
  sensitive   = true
}

variable "only_roles" {
  description = "Build only the template members with these roles; empty (default) builds every member. Validation and the compatibility gate still cover the whole template. stacks/upgrade-lab uses [\"gm\"] to bring up the Grid Master alone before the backup restore."
  type        = set(string)
  default     = []
  validation {
    condition     = alltrue([for r in var.only_roles : contains(["gm", "gmc", "member", "reporting", "captive_portal"], r)])
    error_message = "only_roles may contain: gm, gmc, member, reporting, captive_portal."
  }
}
