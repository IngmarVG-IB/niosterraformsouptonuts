# grid_topology tests

Terraform 1.6+ native tests for the `grid_topology` validator module. Pure-HCL —
no cloud creds, no apply. Exercise the module's preconditions and `check`
blocks at plan time.

## Run

```bash
cd modules/aws/grid_topology
terraform init -backend=false
terraform test
```

Expected output:

```
modules/aws/grid_topology/tests/grid_topology.tftest.hcl... pass
  run "ha_gm_plus_gmc_plus_members_passes"... pass
  run "lab_single_gm_no_gmc_passes_with_opt_out"... pass
  run "non_ha_gm_with_one_gmc_warns"... pass
  run "non_ha_gm_without_gmc_fails"... pass
  run "te4015_gm_over_250_members_fails"... pass
  run "reporting_cluster_heterogeneity_fails"... pass
```

The `*_fails` tests use `expect_failures` to assert the precondition on
`terraform_data.validation` trips with the specified input. A `_fails` test
that *passes* means the precondition correctly blocked a bad topology.

## Adding a new test

Follow the pattern in `grid_topology.tftest.hcl`:

- `command = plan` (no apply needed — preconditions evaluate at plan time).
- Specify the full `variables { ... }` block; defaults don't apply inside a
  test run's scope.
- For failure cases, include `expect_failures = [terraform_data.validation]`.
- For happy paths, add `assert` blocks against the module's outputs.

## Why this is the first test

Per the staff-SWE review of commit 49f8983, `grid_topology` was the cheapest
high-value module to test first: pure logic, no provider, exercises 7+
preconditions and checks that are easy to miswire. Tests here establish the
harness for the rest of the repo.
