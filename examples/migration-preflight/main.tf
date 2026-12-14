# ============================================================================
# Migration pre-flight — any-to-any compatibility check.
#
# Point it at a grid template + a target platform and run `terraform plan`
# (no providers, no apply, no infra touched). It hard-fails with actionable
# fixes if the target can't host the grid, and prints advisories otherwise.
#
#   terraform init
#   terraform plan -var target_platform=gcp     # see it BLOCK
#   terraform plan -var target_platform=proxmox # see it PASS
#
# See docs/migration-compatibility.md for the full matrix.
# ============================================================================

locals {
  raw = yamldecode(file(var.grid_template_path))

  members = [for m in local.raw.members : {
    name       = m.name
    role       = m.role
    services   = try(m.services, [])
    model      = try(m.model, "")
    ha_enabled = try(m.ha_enabled, false)
  }]

  target = var.target_platform != "" ? var.target_platform : try(local.raw.target.platform, "")
}

module "compat" {
  source = "../../modules/migration_compat"

  target_platform = local.target
  source_platform = var.source_platform
  nios_version    = var.nios_version
  allow_hyperv_gm = var.allow_hyperv_gm
  members         = local.members
}
