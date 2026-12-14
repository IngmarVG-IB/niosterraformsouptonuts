# Plan-only tests for modules/aws/security (mock provider, no AWS calls).
# Run: terraform -chdir=modules/aws/security init && terraform -chdir=modules/aws/security test

mock_provider "aws" {}
variables {
  pop_name           = "use1"
  vpc_id             = "vpc-1"
  vpc_cidr           = "10.64.0.0/16"
  mgmt_ingress_cidrs = ["10.1.0.0/16"]
}
run "operator_cidrs_pass" { command = plan }
run "mgmt_any_cidr_rejected" {
  command = plan
  variables { mgmt_ingress_cidrs = ["0.0.0.0/0"] }
  expect_failures = [var.mgmt_ingress_cidrs]
}
run "mgmt_empty_rejected" {
  command = plan
  variables { mgmt_ingress_cidrs = [] }
  expect_failures = [var.mgmt_ingress_cidrs]
}
run "ssh_any_cidr_rejected" {
  command = plan
  variables { admin_ssh_cidrs = ["::/0"] }
  expect_failures = [var.admin_ssh_cidrs]
}
