# ============================================================================
# Grid-objects stack best-practice guardrails.
#
# Enforces rules that depend on phase-2 inputs (MMDNS primary list, DNSSEC
# zone list) — things the phase-1 grid_topology module can't see. Hard rules
# live on a terraform_data precondition; soft rules are `check` blocks that
# emit warnings.
# ============================================================================

locals {
  mmdns_primary_count = length(var.mmdns_primaries)

  # Group primaries by region to detect region collisions.
  mmdns_regions_used = length(var.mmdns_primary_regions) == 0 ? [] : distinct(values(var.mmdns_primary_regions))
  mmdns_has_region_collision = (
    length(var.mmdns_primary_regions) > 1 &&
    length(var.mmdns_primary_regions) != length(local.mmdns_regions_used)
  )

  dnssec_zone_count = length(var.dnssec_signed_zones)
}

resource "terraform_data" "validation" {
  input = {
    mmdns_primary_count = local.mmdns_primary_count
    dnssec_zone_count   = local.dnssec_zone_count
    flex_installed      = var.flex_grid_activation != ""
    pool_license_count  = length(var.pool_licenses)
  }

  lifecycle {
    # MMDNS hard cap: at most 5 primaries per zone.
    precondition {
      condition     = local.mmdns_primary_count <= 5
      error_message = "Infoblox MMDNS hard limit: at most 5 primaries per zone. Declared: ${local.mmdns_primary_count}. Trim mmdns_primaries or split the zone."
    }

    # DNSSEC: GM must be primary for every signed zone. We can't verify the
    # actual NS configuration from here (that lives in auth_zones / zone_auth
    # primary-association WAPI calls, not cleanly surfaced), so we require the
    # operator to assert it.
    precondition {
      condition     = local.dnssec_zone_count == 0 || var.gm_is_primary_for_dnssec
      error_message = "DNSSEC-signed zones are declared (${local.dnssec_zone_count}) but gm_is_primary_for_dnssec is false. Infoblox best practice: the Grid Master must be the primary name server for every signed zone (signing keys live on the GM). Verify your auth_zones config assigns the GM as primary, then set gm_is_primary_for_dnssec = true."
    }

    # IB-FLEX + pool licensing is explicitly incompatible: pool licenses
    # cannot be assigned to IB-FLEX members. Folded into this resource as an
    # inline precondition — a separate resource guarded only by `count` reads
    # as dead code.
    precondition {
      condition     = !(var.flex_grid_activation != "" && length(var.pool_licenses) > 0)
      error_message = "IB-FLEX and pool licenses are mutually exclusive per Infoblox best practice: pool licenses cannot be assigned to IB-FLEX members. You set flex_grid_activation AND have ${length(var.pool_licenses)} pool license(s) configured. Pick one path — static with pool_licenses, OR FLEX with flex_grid_activation. See docs/flex-licensing.md § \"Hard rules\"."
    }
  }
}

# Soft warnings.

check "mmdns_region_distribution" {
  assert {
    condition     = !local.mmdns_has_region_collision
    error_message = "Two or more MMDNS primaries share a region: ${jsonencode(var.mmdns_primary_regions)}. Infoblox best practice recommends one MMDNS primary per region so a regional outage doesn't take out multiple primaries simultaneously."
  }
}

check "dnssec_object_inflation" {
  assert {
    condition     = local.dnssec_zone_count == 0
    error_message = "DNSSEC signing is enabled on ${local.dnssec_zone_count} zone(s). Expect zone object count to inflate 4-5× due to signed records (RRSIG, NSEC/NSEC3, DNSKEY). For INTERNAL zones where authoritative + recursive run on the same devices, Infoblox explicitly discourages DNSSEC signing — the operational cost (zone resigning on every update, key management, monitoring) outweighs the security benefit. Reserve DNSSEC for zones you serve externally to resolvers you don't control. See docs/reporting-deployment.md for sizing."
  }
}

# (flex_pool_exclusion is folded into terraform_data.validation above.)

# ---- DHCP failover range sizing ----
# Each range's capacity (size) should be ≥ 1.33 × expected_subscribers so
# that if one failover peer fails, the surviving peer's half of the split
# scope still has enough free leases for all subscribers.
#
# HCL has no native IPv4→int primitive, so we do the 32-bit dotted-quad
# conversion manually: each octet × 256^(3-i), summed. This handles
# arbitrary spans (any prefix length); the previous /24-only math
# silently under-counted ranges that crossed the 3rd octet boundary.

locals {
  dhcp_range_capacity_checks = [
    for r in var.dhcp_failover_ranges : {
      name                 = r.name
      expected_subscribers = r.expected_subscribers
      approx_size = (
        (tonumber(element(split(".", r.end_ip), 0)) * 16777216 +
          tonumber(element(split(".", r.end_ip), 1)) * 65536 +
          tonumber(element(split(".", r.end_ip), 2)) * 256 +
        tonumber(element(split(".", r.end_ip), 3))) -
        (tonumber(element(split(".", r.start_ip), 0)) * 16777216 +
          tonumber(element(split(".", r.start_ip), 1)) * 65536 +
          tonumber(element(split(".", r.start_ip), 2)) * 256 +
        tonumber(element(split(".", r.start_ip), 3))) + 1
      )
      min_required = ceil(r.expected_subscribers * 1.33)
    }
  ]

  dhcp_undersized_ranges = [
    for c in local.dhcp_range_capacity_checks :
    c if c.approx_size < c.min_required
  ]
}

check "dhcp_failover_range_capacity" {
  assert {
    condition     = length(local.dhcp_undersized_ranges) == 0
    error_message = "DHCP failover range(s) are under-sized per Infoblox best practice (need ≥1.33× expected subscribers so surviving peer can serve all clients after failover): ${jsonencode(local.dhcp_undersized_ranges)}. Grow the range or reduce expected_subscribers."
  }
}
