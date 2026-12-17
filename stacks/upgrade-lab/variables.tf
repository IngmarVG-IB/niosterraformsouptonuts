variable "grid_template_path" {
  description = "Path to the LAB grid template, generated from a Grid backup by scripts/lab-template-from-backup.sh and then edited (placement). Schema: docs/grid-template-schema.md."
  type        = string
  default     = "grid-template.yaml"
}

variable "lab_network_is_isolated" {
  description = "Set to true once you have checked that the lab network has no route to production and shares no L2 segment with it. After the restore the lab grid holds the production configuration: it would notify production's secondaries, run its scheduled backups and discovery jobs, and alert its monitoring if it could reach them. There is no default on purpose."
  type        = bool
}

variable "stage" {
  description = "Which part of the lab to build. \"gm\": the Grid Master only, the state the backup restore needs. \"members\": every member in the template; apply this after scripts/lab-restore-backup.sh has restored the backup and given the member objects their lab addresses."
  type        = string
  default     = "gm"
  validation {
    condition     = contains(["gm", "members"], var.stage)
    error_message = "stage must be \"gm\" or \"members\"."
  }
}

variable "admin_password" {
  description = "Initial NIOS admin password of the lab nodes. Leave empty to auto-generate one (read it back with `terraform output -raw _admin_password`). It is valid on the Grid Master only until the restore: after it the lab grid has production's admin accounts. Never reuse a production password here."
  type        = string
  default     = ""
  sensitive   = true
}

variable "grid_shared_secret" {
  description = "Grid shared secret the lab members join with. Leave empty to auto-generate (alphanumeric). scripts/lab-restore-backup.sh sets it on the restored lab grid, replacing production's secret there."
  type        = string
  default     = ""
  sensitive   = true
}

variable "tourniquet_grid_name" {
  description = "Name of the lab grid in the Tourniquet inventory that scripts/lab-restore-backup.sh writes."
  type        = string
  default     = "upgrade-lab"
  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9._-]*$", var.tourniquet_grid_name))
    error_message = "tourniquet_grid_name may hold letters, digits, dots, hyphens and underscores."
  }
}
