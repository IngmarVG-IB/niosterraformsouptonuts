terraform {
  required_version = ">= 1.6.0"
  # No providers — uses only the built-in terraform_data resource, so this
  # module (and the migration-preflight example) run offline with no plugins.
}
