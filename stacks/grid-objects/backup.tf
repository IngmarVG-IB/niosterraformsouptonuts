# ============================================================================
# NIOS Scheduled Backup configuration.
#
# Sets the grid's scheduled backup: the `scheduled_backup` struct on the
# singleton `grid` object (there is no standalone scheduled-backup object in
# WAPI). One PUT on the grid replaces the whole struct with the values below.
# Reporting data is not a separate backup in WAPI 2.12: enable_reporting_backup
# sets splunk_app_data, which includes the reporting data in this backup.
#
# No first-class Terraform resource exists for this (see stacks/grid-objects
# README §1); we use null_resource + curl against WAPI. Idempotent: re-apply
# is a no-op unless inputs change (triggers key on a sha256 of the config).
#
# SECURITY: sensitive + user-controlled inputs (passwords, usernames, server
# names, path strings) flow through `environment = {}` and are injected into
# the JSON body via `jq -n --arg`, never via string interpolation into the
# command text. See the security note at the top of main.tf.
# ============================================================================

locals {
  backup_is_remote = contains(["scp", "ftp"], var.backup_type)
  backup_enabled   = var.backup_type != "none"

  backup_type_wapi = {
    local = "LOCAL"
    scp   = "SCP"
    ftp   = "FTP"
  }

  backup_frequency_wapi = {
    Daily  = "DAILY"
    Weekly = "WEEKLY"
    Hourly = "HOURLY"
  }

  backup_weekday_wapi = ["SUNDAY", "MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY"]

  # The scheduled_backup struct as WAPI expects it. Remote fields only for scp/ftp.
  scheduled_backup = merge(
    {
      enable            = true
      backup_type       = local.backup_type_wapi[var.backup_type == "none" ? "local" : var.backup_type]
      backup_frequency  = local.backup_frequency_wapi[var.backup_frequency]
      weekday           = local.backup_weekday_wapi[var.backup_weekday]
      hour_of_day       = var.backup_hour_of_day
      minutes_past_hour = var.backup_minute_of_hour
      nios_data         = true
      splunk_app_data   = var.enable_reporting_backup
    },
    local.backup_is_remote ? {
      backup_server   = var.backup_server
      username        = var.backup_user
      path            = var.backup_path
      keep_local_copy = var.backup_keep_local_copy
    } : {}
  )
}

# Guard: if backup_type is remote, credentials + server must be set.
resource "terraform_data" "backup_config_check" {
  count = local.backup_enabled ? 1 : 0

  input = {
    backup_type  = var.backup_type
    server_set   = var.backup_server != ""
    user_set     = var.backup_user != ""
    password_set = var.backup_password != ""
  }

  lifecycle {
    precondition {
      condition = (
        !local.backup_is_remote ||
        (var.backup_server != "" && var.backup_user != "" && var.backup_password != "")
      )
      error_message = "backup_type=${var.backup_type} requires backup_server, backup_user, and backup_password to be set. Either supply them, switch to backup_type=local for on-box retention only, or set backup_type=none to skip scheduled-backup configuration entirely."
    }
  }
}

# ---------------------------------------------------------------------------
# Grid scheduled backup (grid.scheduled_backup)
# ---------------------------------------------------------------------------
resource "null_resource" "scheduled_backup_db" {
  count = local.backup_enabled ? 1 : 0

  triggers = {
    config_sha   = sha256(jsonencode(local.scheduled_backup))
    password_sha = sha256(var.backup_password)
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      IB_SCHEDULED_BACKUP = jsonencode(local.scheduled_backup)
      IB_IS_REMOTE        = tostring(local.backup_is_remote)
      IB_BACKUP_PASSWORD  = var.backup_password
    }
    command = <<-EOT
      set -euo pipefail
      source "${path.module}/../../scripts/lib/wapi.sh"

      # The password is write-only and added here, never logged.
      if [ "$IB_IS_REMOTE" = "true" ]; then
        sb=$(printf '%s' "$IB_SCHEDULED_BACKUP" | jq -c --arg p "$IB_BACKUP_PASSWORD" '. + {password: $p}')
      else
        sb=$IB_SCHEDULED_BACKUP
      fi
      body=$(jq -cn --argjson sb "$sb" '{scheduled_backup: $sb}')

      grid_ref=$(wapi GET 'grid?_return_fields=name' | jq -r '.[0]._ref')
      echo "setting scheduled_backup on $grid_ref"
      wapi PUT "$grid_ref" "$body" >/dev/null
    EOT
  }

  depends_on = [
    null_resource.terraform_internal_id_ea,
    terraform_data.backup_config_check,
  ]
}
