# ============================================================================
# NIOS Scheduled Backup (grid.scheduled_backup) inputs.
#
# Configures the grid's DB backup schedule + optional reporting backup via
# WAPI (backup.tf). The phase-1 backup_s3 module already provisions the S3
# bucket + IAM user; these variables tell NIOS how to deliver backups to
# that destination (via an SCP gateway) or to a traditional SCP/FTP target.
# See docs/backup-automation.md.
# ============================================================================

variable "backup_type" {
  description = "NIOS Scheduled Backup transport. \"local\" keeps backups on-box. \"scp\" / \"ftp\" send backups to a remote server (typical AWS path: an EC2 instance mounting the backup_s3 bucket via s3fs/rclone so the effective storage is S3). \"none\" (default) skips configuring backup entirely — use when you handle backups out-of-band."
  type        = string
  default     = "none"
  validation {
    condition     = contains(["none", "local", "scp", "ftp"], var.backup_type)
    error_message = "backup_type must be one of: none, local, scp, ftp. (WAPI 2.12 scheduled_backup has no native S3 value — use scp + an S3 gateway for AWS.)"
  }
}

variable "backup_server" {
  description = "Remote backup server (IP/FQDN). Required when backup_type is scp or ftp."
  type        = string
  default     = ""
}

variable "backup_user" {
  description = "Remote backup account username. Required when backup_type is scp or ftp."
  type        = string
  default     = ""
}

variable "backup_password" {
  description = "Remote backup account password. Required when backup_type is scp or ftp."
  type        = string
  default     = ""
  sensitive   = true
}

variable "backup_path" {
  description = "Remote directory for backup files."
  type        = string
  default     = "/nios-backup"
}

variable "backup_frequency" {
  description = "\"Daily\" (default), \"Weekly\", or \"Hourly\"."
  type        = string
  default     = "Daily"
  validation {
    condition     = contains(["Daily", "Weekly", "Hourly"], var.backup_frequency)
    error_message = "backup_frequency must be Daily, Weekly, or Hourly."
  }
}

variable "backup_hour_of_day" {
  description = "Hour of day (0-23) to run backup. Only meaningful for Daily and Weekly."
  type        = number
  default     = 2
  validation {
    condition     = var.backup_hour_of_day >= 0 && var.backup_hour_of_day <= 23 && floor(var.backup_hour_of_day) == var.backup_hour_of_day
    error_message = "backup_hour_of_day must be a whole number from 0 to 23."
  }
}

variable "backup_minute_of_hour" {
  description = "Minute (0-59), sent as minutes_past_hour. Avoid :00 on busy grids to stagger load against other ops."
  type        = number
  default     = 37
  validation {
    condition     = var.backup_minute_of_hour >= 0 && var.backup_minute_of_hour <= 59 && floor(var.backup_minute_of_hour) == var.backup_minute_of_hour
    error_message = "backup_minute_of_hour must be a whole number from 0 to 59."
  }
}

variable "backup_weekday" {
  description = "Day of week (0=Sun, 6=Sat) for Weekly frequency, sent as SUNDAY..SATURDAY."
  type        = number
  default     = 0
  validation {
    condition     = contains([0, 1, 2, 3, 4, 5, 6], var.backup_weekday)
    error_message = "backup_weekday must be 0 (Sunday) to 6 (Saturday)."
  }
}

variable "backup_keep_local_copy" {
  description = "Keep a local copy even when sending to a remote target. Recommended true for SCP/FTP — if the remote is unavailable at backup time, the local copy remains."
  type        = bool
  default     = true
}

variable "enable_reporting_backup" {
  description = "Include reporting (Splunk app) data in the scheduled grid backup (scheduled_backup.splunk_app_data). WAPI 2.12 has no separate reporting backup; this uses the same transport, schedule and credentials."
  type        = bool
  default     = false
}
