# ============================================================================
# Tests for modules/aws/grid_topology.
#
# Run:  terraform -chdir=modules/aws/grid_topology init && terraform test
#
# These tests are pure-HCL — no AWS credentials, no apply, no cloud resources.
# They exercise the module's preconditions and check blocks at plan time.
# Every `run "<name>"` block is an assertion that the validator behaves as
# documented for a specific topology shape.
# ============================================================================

# --- Happy path ---------------------------------------------------------------

run "ha_gm_plus_gmc_plus_members_passes" {
  command = plan

  variables {
    pop_name      = "use1"
    ha_gm_enabled = true
    gm_model      = "IB-V1516"
    gm_az         = "us-east-1a"
    gm_services   = ["grid"]
    standalone_nodes = [
      { name = "gmc-a", role = "gmc", model = "IB-V1516", az = "us-east-1b" },
      { name = "mem-a", role = "member", model = "IB-V926", az = "us-east-1a", services = ["dns", "dhcp"] },
      { name = "mem-b", role = "member", model = "IB-V926", az = "us-east-1b", services = ["dns", "dhcp"] },
    ]
  }

  assert {
    condition     = output.total_member_count == 5
    error_message = "HA pair (2) + GMC + 2 members = 5 total members; got ${output.total_member_count}"
  }

  assert {
    condition     = output.gmc_count == 1
    error_message = "Expected exactly 1 GMC; got ${output.gmc_count}"
  }
}

run "lab_single_gm_no_gmc_passes_with_opt_out" {
  command = plan

  variables {
    pop_name      = "lab"
    ha_gm_enabled = false
    gm_model      = "IB-V926"
    gm_az         = "us-east-1a"
    allow_no_gmc  = true
    standalone_nodes = [
      { name = "mem-a", role = "member", model = "IB-V926", az = "us-east-1a" },
    ]
  }

  assert {
    condition     = output.total_member_count == 2
    error_message = "1 GM + 1 member = 2 total members; got ${output.total_member_count}"
  }
}

# --- Soft warnings (check blocks) ---------------------------------------------

run "non_ha_gm_with_one_gmc_warns" {
  command = plan

  variables {
    pop_name      = "use1"
    ha_gm_enabled = false
    gm_model      = "IB-V1516"
    gm_az         = "us-east-1a"
    standalone_nodes = [
      { name = "gmc-a", role = "gmc", model = "IB-V1516", az = "us-east-1b" },
      { name = "mem-a", role = "member", model = "IB-V926", az = "us-east-1a" },
    ]
  }

  # One GMC passes the hard precondition but trips the "only one GMC" warning.
  expect_failures = [
    check.gm_ha_or_multiple_gmc,
  ]
}

# --- Hard failures (preconditions) --------------------------------------------

run "non_ha_gm_without_gmc_fails" {
  command = plan

  variables {
    pop_name      = "use1"
    ha_gm_enabled = false
    gm_model      = "IB-V1516"
    gm_az         = "us-east-1a"
    standalone_nodes = [
      { name = "mem-a", role = "member", model = "IB-V926", az = "us-east-1a" },
    ]
    # allow_no_gmc defaults to false — precondition should trip.
  }

  expect_failures = [
    terraform_data.validation,
  ]
}

run "te4015_gm_over_250_members_fails" {
  command = plan

  variables {
    pop_name      = "use1"
    ha_gm_enabled = false
    gm_model      = "TE-4015"
    gm_az         = "us-east-1a"
    allow_no_gmc  = true
    standalone_nodes = [
      for i in range(260) : {
        name  = "mem-${i}"
        role  = "member"
        model = "IB-V926"
        az    = "us-east-1a"
      }
    ]
  }

  # 261 members also (correctly) trips the >20-member ARB-review warning.
  expect_failures = [
    terraform_data.validation,
    check.grid_member_count_review,
  ]
}

run "reporting_cluster_heterogeneity_fails" {
  command = plan

  variables {
    pop_name      = "use1"
    ha_gm_enabled = true
    gm_model      = "IB-V1516"
    gm_az         = "us-east-1a"
    standalone_nodes = [
      { name = "gmc-a", role = "gmc", model = "IB-V1516", az = "us-east-1b" },
      { name = "rpt-a", role = "reporting", model = "IB-V5005", az = "us-east-1c" },
      { name = "rpt-b", role = "reporting", model = "IB-V5005", az = "us-east-1c" },
    ]
    # Mixed instance types across the reporting cluster — heterogeneity
    # precondition should trip.
    reporting_instance_types = {
      "rpt-a" = "r5.4xlarge"
      "rpt-b" = "r5.8xlarge"
    }
  }

  expect_failures = [
    terraform_data.validation,
  ]
}
