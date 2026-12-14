# ============================================================================
# OCI Object Storage bucket for NIOS grid backups.
#
# NIOS supports OCI Object Storage as a backup destination via the S3
# compatibility API (https://<namespace>.compat.objectstorage.<region>.oraclecloud.com).
# This module creates the bucket, a customer-managed key policy (optional),
# and the IAM dynamic group + policy that allow the NIOS instance to write
# backups without static credentials.
#
# See docs/backup-automation.md for WAPI configuration.
# ============================================================================

resource "oci_objectstorage_bucket" "backups" {
  compartment_id = var.compartment_ocid
  namespace      = data.oci_objectstorage_namespace.this.namespace
  name           = var.bucket_name
  access_type    = "NoPublicAccess"
  storage_tier   = var.storage_tier
  versioning     = var.enable_versioning ? "Enabled" : "Disabled"

  dynamic "retention_rules" {
    for_each = var.retention_days > 0 ? [1] : []
    content {
      display_name = "nios-backup-retention"
      duration {
        time_amount = var.retention_days
        time_unit   = "DAYS"
      }
      time_rule_locked = null
    }
  }

  freeform_tags = var.tags
}

data "oci_objectstorage_namespace" "this" {
  compartment_id = var.compartment_ocid
}

# ---------------------------------------------------------------------------
# Lifecycle rule: auto-expire old backups
# ---------------------------------------------------------------------------

resource "oci_objectstorage_object_lifecycle_policy" "backups" {
  count     = var.expiry_days > 0 ? 1 : 0
  namespace = data.oci_objectstorage_namespace.this.namespace
  bucket    = oci_objectstorage_bucket.backups.name

  rules {
    name        = "expire-old-backups"
    is_enabled  = true
    action      = "DELETE"
    time_amount = var.expiry_days
    time_unit   = "DAYS"
    object_name_filter {
      inclusion_prefixes = ["nios-backup-"]
    }
  }
}

# ---------------------------------------------------------------------------
# Dynamic group: instances in the backup compartment
# ---------------------------------------------------------------------------

resource "oci_identity_dynamic_group" "nios_backup" {
  compartment_id = var.tenancy_ocid
  name           = "${var.pop_name}-nios-backup-dg"
  description    = "vNIOS instances allowed to write backups to OSS"
  matching_rule  = "ALL {instance.compartment.id = '${var.compartment_ocid}'}"
  freeform_tags  = var.tags
}

# ---------------------------------------------------------------------------
# IAM policy: allow dynamic group to manage the backup bucket
# ---------------------------------------------------------------------------

resource "oci_identity_policy" "nios_backup" {
  compartment_id = var.compartment_ocid
  name           = "${var.pop_name}-nios-backup-policy"
  description    = "Allow vNIOS to write/read backup objects in OSS"
  statements = [
    "Allow dynamic-group ${oci_identity_dynamic_group.nios_backup.name} to manage objects in compartment id ${var.compartment_ocid} where target.bucket.name='${oci_objectstorage_bucket.backups.name}'",
  ]
  freeform_tags = var.tags
}
