# ============================================================================
# Grid-wide topology validator. Purely declarative — this module provisions
# NO AWS resources. It uses a terraform_data marker to hang lifecycle.precondition
# blocks on, plus standalone check blocks for soft warnings.
#
# Each rule encodes a common NIOS grid-design best practice and names the
# practice it enforces.
# ============================================================================

locals {
  gm_count           = var.ha_gm_enabled ? 2 : 1
  total_member_count = length(var.standalone_nodes) + local.gm_count

  gmc_nodes       = [for n in var.standalone_nodes : n if n.role == "gmc"]
  reporting_nodes = [for n in var.standalone_nodes : n if n.role == "reporting"]

  # Distinct AZs the GMC(s) live in (used for "GMC must be in a different
  # datacenter than the GM" best practice).
  gmc_azs           = distinct([for n in local.gmc_nodes : n.az])
  gmc_in_gm_az_only = length(local.gmc_nodes) > 0 && length(local.gmc_azs) == 1 && local.gmc_azs[0] == var.gm_az

  # GM is running a data-plane service (dns/dhcp/rpz/etc.) AND is on a model
  # that best-practice recommends offloading. Intersection non-empty => warn.
  gm_runs_data_plane = length(setintersection(toset(var.gm_services), toset(["dns", "dhcp", "rpz", "dtc", "dns_ip"]))) > 0
  gm_is_large_model  = contains(var.gm_service_offload_models, var.gm_model)

  # Reporting cluster homogeneity — all reporting members should share an
  # instance type. The check compares the set of unique values in the map.
  reporting_unique_shapes = distinct(values(var.reporting_instance_types))
  reporting_homogeneous   = length(var.reporting_instance_types) <= 1 || length(local.reporting_unique_shapes) == 1
}

# ----------------------------------------------------------------------------
# Hard preconditions — fail the apply.
# ----------------------------------------------------------------------------
resource "terraform_data" "validation" {
  input = {
    pop                = var.pop_name
    total_members      = local.total_member_count
    gm_model           = var.gm_model
    gm_az              = var.gm_az
    gmc_count          = length(local.gmc_nodes)
    reporting_count    = length(local.reporting_nodes)
    reporting_shapes   = local.reporting_unique_shapes
    validated_at_epoch = null # forces no drift
  }

  lifecycle {
    # Best practice: TE-4015 GM has a hard 250-member cap.
    precondition {
      condition     = !(var.gm_model == "TE-4015" && local.total_member_count > var.te4015_hard_member_cap)
      error_message = "Best-practice cap: TE-4015 GM supports up to ${var.te4015_hard_member_cap} members; this grid has ${local.total_member_count}. Bump the GM to TE-4025 or larger, or split the grid into multiple Grid Masters."
    }

    # Best practice: reporting cluster members must share an EC2 instance type.
    precondition {
      condition     = local.reporting_homogeneous
      error_message = "Reporting cluster members must all run the same instance type per Infoblox best practice. Detected heterogeneous shapes: ${jsonencode(var.reporting_instance_types)}. Align models/instance_type_overrides, or deploy as independent reporting members (not a cluster)."
    }

    # Best practice: standalone GM (not HA) must have at least one GMC for DR.
    # Lab / POC grids can set allow_no_gmc = true to suppress.
    precondition {
      condition     = var.allow_no_gmc || var.ha_gm_enabled || length(local.gmc_nodes) >= 1
      error_message = "A non-HA Grid Master requires at least one GMC for disaster recovery. Either enable HA on the GM (ha_pair module), add a node with role=\"gmc\" to the standalone_nodes list, or set allow_no_gmc=true if this is a lab / POC / ephemeral grid."
    }
  }
}

# ----------------------------------------------------------------------------
# Soft warnings — emit via `check` blocks, do not fail the apply.
# ----------------------------------------------------------------------------

check "grid_member_count_review" {
  assert {
    condition     = local.total_member_count <= var.max_members_warn_threshold
    error_message = "Grid has ${local.total_member_count} members (threshold ${var.max_members_warn_threshold}). Infoblox best practice: designs with >20 members warrant an Architecture Review Board (ARB) design review with Infoblox before production rollout."
  }
}

check "gm_services_on_large_model" {
  assert {
    condition     = !(local.gm_runs_data_plane && local.gm_is_large_model)
    error_message = "GM is a ${var.gm_model} and gm_services includes data-plane services (${jsonencode(var.gm_services)}). Infoblox best practice: on IB-V1425/V1516/V1526/V2225/V2326/V4025/V4126 GMs, offload DNS/DHCP to dedicated members and keep the GM focused on grid management. Proceed only if you have a sizing plan showing headroom."
  }
}

check "gmc_placement_different_az" {
  assert {
    condition     = length(local.gmc_nodes) == 0 || !local.gmc_in_gm_az_only
    error_message = "All GMCs share the GM's AZ (${var.gm_az}). Infoblox best practice: place at least one GMC in a different AZ (or region) so an AZ failure that takes out the GM doesn't also take out the GMC. Update the GMC node's az field."
  }
}

# Zero GMCs on a non-HA GM is the hard precondition above; this soft warning
# covers the one-GMC case only, so a bad topology isn't reported twice.
check "gm_ha_or_multiple_gmc" {
  assert {
    condition     = var.allow_no_gmc || var.ha_gm_enabled || length(local.gmc_nodes) != 1
    error_message = "Non-HA GM with only one GMC is a fragile design. Infoblox best practice: either run an HA GM pair, or provide at least 2 GMCs for DR redundancy. Current: ha_gm_enabled=${var.ha_gm_enabled}, gmc_count=${length(local.gmc_nodes)}. Suppress with allow_no_gmc=true for labs."
  }
}

check "dtc_on_gm" {
  assert {
    condition     = !contains(var.gm_services, "dtc")
    error_message = "GM has dtc (DNS Traffic Control) in its services list. DTC is CPU-intensive and Infoblox best practice places it on dedicated members, not the GM — a DTC-heavy GM degrades grid-management responsiveness. Move DTC to a member node."
  }
}

check "network_insight_probe_count_review" {
  assert {
    condition     = var.network_insight_probe_count <= var.network_insight_probe_warn_threshold
    error_message = "Grid declares ${var.network_insight_probe_count} Network Insight probes (threshold ${var.network_insight_probe_warn_threshold}). Infoblox best practice: >20 probes warrants an ARB design review to size the NI member and plan discovery pipeline capacity."
  }
}

# Capacity headroom: Infoblox best practice is to size the GM so ≥1/3 of its
# object capacity is free at deployment. When expected_object_count is set,
# compare against the model's approximate capacity.
locals {
  gm_object_capacity = lookup(var.gm_object_capacity_map, var.gm_model, 0)
  capacity_headroom_min_free = (
    local.gm_object_capacity > 0 && var.expected_object_count > 0
    ? ceil(local.gm_object_capacity * var.capacity_headroom_floor_fraction)
    : 0
  )
  capacity_free_at_deploy = local.gm_object_capacity - var.expected_object_count
}

check "gm_capacity_headroom" {
  assert {
    condition = (
      var.expected_object_count == 0 ||
      local.gm_object_capacity == 0 ||
      local.capacity_free_at_deploy >= local.capacity_headroom_min_free
    )
    error_message = "GM ${var.gm_model} has approximate capacity of ${local.gm_object_capacity} objects; expected deployment uses ${var.expected_object_count}, leaving ${local.capacity_free_at_deploy} free. Infoblox best practice: ≥${floor(var.capacity_headroom_floor_fraction * 100)}%% free at deployment (${local.capacity_headroom_min_free} here) to accommodate growth, dual-stack, and discovery-driven object creation. Consider a larger GM model or split the grid."
  }
}
