output "compatible" {
  description = "True when the target platform can host every member with no hard blockers."
  value       = module.compat.compatible
}

output "summary" {
  description = "Human-readable compatibility report."
  value       = module.compat.summary
}

output "violations" {
  description = "Hard blockers (each with a FIX). Empty when compatible."
  value       = module.compat.violations
}

output "advisories" {
  description = "Soft warnings to plan for."
  value       = module.compat.advisories
}
