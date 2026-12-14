terraform {
  required_version = ">= 1.6.0"
  # Provider-free: the compatibility check uses only built-in terraform_data,
  # so `terraform init` + `terraform plan` run offline with no plugins.
}
