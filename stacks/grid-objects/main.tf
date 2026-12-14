# ============================================================================
# Phase-2: Grid objects.
#
# Runs AFTER phase-1 (envs/aws-pop-<pop>/) brings up the infra and the Grid
# has formed on temp_license. This stack:
#   1. Bootstraps the "Terraform Internal ID" EA (bootstrap.tf).
#   2. Installs permanent licenses obtained from support.infoblox.com.
#   3. Creates network views, authoritative zones, DHCP networks.
#
# The infoblox provider speaks WAPI against the Grid Master VIP.
#
# IMPORTANT: run with `-parallelism=1`. NIOS WAPI serializes at the grid lock
# and concurrent writes produce spurious 500s. See ./README.md for the full
# list of operational caveats around this provider.
#
# SECURITY NOTE: every local-exec below passes sensitive / user-controlled
# strings (license keys, passwords, member names) through the `environment`
# block rather than interpolating into the command text, and uses
# `jq -n --arg` to build JSON bodies. This is deliberate: interpolating
# directly into a shell heredoc is a command-injection vector if any value
# contains `"`, `$`, backticks, or newlines. Don't regress this pattern.
# ============================================================================

# --- Network views ---
#
# infobloxopen/infoblox v3 schema: NIOS attributes live in a `nios` block.
# State from v2 (same type name) is upgraded in place by the provider.

resource "infoblox_network_view" "this" {
  for_each = toset(var.network_views)
  nios = {
    name    = each.value
    comment = "Managed by Terraform (stacks/grid-objects)."
  }

  depends_on = [null_resource.terraform_internal_id_ea]
}

# --- Authoritative forward zones ---

resource "infoblox_zone_auth" "this" {
  for_each = var.auth_zones
  nios = {
    fqdn    = each.key
    view    = each.value.view
    comment = each.value.comment
  }

  depends_on = [null_resource.terraform_internal_id_ea]
}

# --- IPv4 networks (DHCP / IPAM) ---
#
# v3 renamed infoblox_ipv4_network -> infoblox_network and cidr -> network.
# migrate-v2.tf moves existing v2 state across; no object is recreated.

resource "infoblox_network" "this" {
  for_each = var.ipv4_networks
  nios = {
    network      = each.key
    network_view = each.value.view
    comment      = each.value.comment
  }

  # network_view is a plain string, so without the explicit dependency Terraform
  # may create a network before its view ("Network View <name> not found") or
  # delete the view, and with it its networks, first.
  depends_on = [null_resource.terraform_internal_id_ea, infoblox_network_view.this]
}

# ============================================================================
# Permanent-license install (static per-member + dynamic pool)
#
# No first-class license resource exists in infobloxopen/terraform-provider-
# infoblox (provider issue #191). We call WAPI directly: the license string is
# uploaded as a license file (fileop uploadinit + upload) and installed with
# fileop update_licenses, which matches it to the member it was issued for.
# A rejected license ("Invalid license") fails the apply. The triggers key on
# the license sha so a replaced string re-runs the install.
#
# If/when the newer `infobloxopen/terraform-provider-nios` provider exposes
# first-class license resources, migrate these blocks — see ./README.md.
# ============================================================================

resource "null_resource" "member_license_install" {
  for_each = var.member_licenses

  triggers = {
    member         = each.key
    license_sha256 = sha256(each.value.license_string)
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      IB_MEMBER  = each.key
      IB_LICENSE = each.value.license_string
    }
    command = <<-EOT
      set -euo pipefail
      source "${path.module}/../../scripts/lib/wapi.sh"
      echo "installing license for member $IB_MEMBER"
      wapi_install_license "$IB_LICENSE"
    EOT
  }

  depends_on = [null_resource.terraform_internal_id_ea]
}

resource "null_resource" "flex_grid_activation_install" {
  count = var.flex_grid_activation == "" ? 0 : 1

  triggers = {
    license_sha256 = sha256(var.flex_grid_activation)
    type           = var.flex_grid_activation_ms ? "FLEX_GRID_ACTIVATION_MS" : "FLEX_GRID_ACTIVATION"
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      IB_LICENSE = var.flex_grid_activation
      IB_TYPE    = self.triggers.type
    }
    command = <<-EOT
      set -euo pipefail
      source "${path.module}/../../scripts/lib/wapi.sh"
      echo "installing $IB_TYPE license"
      wapi_install_license "$IB_LICENSE"
    EOT
  }

  depends_on = [null_resource.terraform_internal_id_ea]
}

resource "null_resource" "pool_license_install" {
  for_each = var.pool_licenses

  triggers = {
    pool           = each.key
    type           = each.value.type
    license_sha256 = sha256(each.value.license_string)
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      IB_LICENSE = each.value.license_string
      IB_TYPE    = each.value.type
    }
    command = <<-EOT
      set -euo pipefail
      source "${path.module}/../../scripts/lib/wapi.sh"
      echo "installing $IB_TYPE pool license"
      wapi_install_license "$IB_LICENSE"
    EOT
  }

  depends_on = [null_resource.terraform_internal_id_ea]
}
