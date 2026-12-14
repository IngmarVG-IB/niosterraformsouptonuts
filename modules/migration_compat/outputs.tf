output "compatible" {
  description = "True when the target platform can host every member (no hard blockers) and is a recognized platform."
  value       = local.compatible
}

output "violations" {
  description = "Hard blockers — each with an actionable FIX. Empty when the migration is compatible."
  value       = local.hard
}

output "advisories" {
  description = "Soft warnings — the migration works but plan for these caveats."
  value       = local.soft
}

output "summary" {
  description = "Human-readable compatibility report (COMPATIBLE/BLOCKED + blockers + advisories)."
  value       = local.summary
}
