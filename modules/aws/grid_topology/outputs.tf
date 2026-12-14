output "total_member_count" {
  description = "Total grid members (HA pair counts as 2)."
  value       = local.total_member_count
}

output "gmc_count" {
  description = "Number of Grid Master Candidates."
  value       = length(local.gmc_nodes)
}

output "reporting_count" {
  description = "Number of reporting members."
  value       = length(local.reporting_nodes)
}

output "gmc_azs" {
  description = "Distinct AZs where GMCs are placed."
  value       = local.gmc_azs
}
