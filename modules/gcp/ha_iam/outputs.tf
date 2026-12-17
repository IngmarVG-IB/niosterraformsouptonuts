output "service_account_email" {
  description = "Service account email to pass to both HA nodes' service_account_email."
  value       = local.sa_email
}

output "role_id" {
  description = "Full ID of the custom HA role (projects/<project>/roles/<role_id>)."
  value       = google_project_iam_custom_role.ha.id
}
