# ============================================================================
# IAM for vNIOS HA on GCP (NIOS 9.0.4+).
#
# One custom role with the permissions NIOS checks and uses during failover,
# bound at project level to the service account both HA nodes run as. The
# vNIOS for GCP docs: HA formation supports only custom roles (predefined
# Google roles such as Compute Instance Admin fail NIOS's permission check),
# and the role's launch stage must be General Availability.
#
# NIOS reads instances, subnets and the project IAM policy to validate the
# setup, and calls compute.instances.updateNetworkInterface to move the VIP
# alias IP to the surviving node.
# ============================================================================

locals {
  ha_permissions = [
    "compute.addresses.use",
    "compute.instances.get",
    "compute.instances.list",
    "compute.instances.updateNetworkInterface",
    "compute.subnetworks.use",
    "iam.roles.get",
    "resourcemanager.projects.getIamPolicy",
  ]

  create_sa = var.service_account_id != ""
  sa_email  = local.create_sa ? google_service_account.ha[0].email : var.existing_service_account_email
}

resource "google_project_iam_custom_role" "ha" {
  project     = var.project
  role_id     = var.role_id
  title       = "vNIOS HA"
  description = "Permissions NIOS needs to form a vNIOS HA pair and move the VIP alias IP on failover."
  stage       = "GA"
  permissions = distinct(concat(local.ha_permissions, var.extra_permissions))
}

resource "google_service_account" "ha" {
  count        = local.create_sa ? 1 : 0
  project      = var.project
  account_id   = var.service_account_id
  display_name = "vNIOS HA pair"
}

resource "google_project_iam_member" "ha" {
  project = var.project
  role    = google_project_iam_custom_role.ha.id
  member  = "serviceAccount:${local.sa_email}"

  lifecycle {
    precondition {
      condition     = local.sa_email != ""
      error_message = "Set service_account_id (create one) or existing_service_account_email."
    }
  }
}
