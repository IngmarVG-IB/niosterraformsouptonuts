# ============================================================================
# NIOS upgrade groups (WAPI object `upgradegroup`).
#
# For each entry in var.upgrade_groups we create-or-update via WAPI. The
# list's index defines the upgrade order: group N depends on group N-1
# via upgrade_dependent_group (unless the operator supplies an explicit
# value). Dependent-group references by NAME require the referenced group
# to exist first, so we process the list in a single serial bash loop
# inside one null_resource rather than parallel for_each.
#
# The built-in "Default" and "Grid Master" groups are not touched: NIOS
# manages them, and any member not explicitly placed in another group belongs
# to Default. Leave at least one member in Default: a scheduled upgrade does not
# finish on its own when Default is empty, so the apply warns if it ends up empty.
#
# Groups removed from var.upgrade_groups are not deleted from the grid.
#
# Why this is in phase-2: upgrade groups reference member host_names, which
# only exist after phase-1 brings up the grid and members join it.
#
# SECURITY: group config flows through a single IB_GROUPS_JSON environment
# variable (built via jsonencode on the Terraform side) that the bash loop
# iterates. Nothing is interpolated into the shell command text — values
# are always read via jq from JSON, so they can't break out of the JSON
# context or inject shell. See the security note at the top of main.tf.
# ============================================================================

locals {
  # Resolve dependent-group defaults: entry N depends on entry N-1 unless
  # the operator overrode it.
  upgrade_groups_ordered = [
    for i, g in var.upgrade_groups : merge(g, {
      # coalesce() fails when every argument is null or "", which is always the
      # case for the first group, so use explicit conditionals.
      resolved_upgrade_dep      = g.upgrade_dependent_group != null ? g.upgrade_dependent_group : (i > 0 ? var.upgrade_groups[i - 1].name : "")
      resolved_distribution_dep = g.distribution_dependent_group != null ? g.distribution_dependent_group : (i > 0 ? var.upgrade_groups[i - 1].name : "")
    })
  ]
}

resource "null_resource" "upgrade_groups" {
  count = length(var.upgrade_groups) > 0 ? 1 : 0

  triggers = {
    config_sha = sha256(jsonencode(local.upgrade_groups_ordered))
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      IB_GROUPS_JSON = jsonencode(local.upgrade_groups_ordered)
    }
    command = <<-EOT
      set -euo pipefail
      source "${path.module}/../../scripts/lib/wapi.sh"

      echo "$IB_GROUPS_JSON" | jq -c '.[]' | while read -r group; do
        # Build the WAPI body from the group JSON with jq, so no field value is
        # interpolated into shell. Optional fields only when non-empty.
        # time_zone is read-only on upgradegroup and is never sent.
        body=$(echo "$group" | jq -c '
          {
            name:                  .name,
            comment:               .comment,
            distribution_policy:   .distribution_policy,
            upgrade_policy:        .upgrade_policy,
            members:               (.members | map({member: .}))
          }
          + (if (.resolved_upgrade_dep // "") != ""
             then {upgrade_dependent_group: .resolved_upgrade_dep}
             else {} end)
          + (if (.resolved_distribution_dep // "") != ""
             then {distribution_dependent_group: .resolved_distribution_dep}
             else {} end)
        ')

        name=$(echo "$group" | jq -r '.name')
        name_q=$(jq -rn --arg n "$name" '$n | @uri')

        ref=$(wapi GET "upgradegroup?name=$name_q&_return_fields=name" | jq -r '.[0]._ref // empty')

        if [ -n "$ref" ]; then
          echo "updating upgradegroup '$name': $ref"
          wapi PUT "$ref" "$body" >/dev/null
        else
          echo "creating upgradegroup '$name'"
          wapi POST upgradegroup "$body" >/dev/null
        fi
      done

      default_members=$(wapi GET 'upgradegroup?name=Default&_return_fields=members' | jq '.[0].members | length')
      if [ "$default_members" = "0" ]; then
        echo "WARNING: the Default upgrade group has no members. A scheduled upgrade does not finish on its own when Default is empty; leave at least one member out of the groups above." >&2
      fi
    EOT
  }

  depends_on = [null_resource.terraform_internal_id_ea]
}
