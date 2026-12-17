# ============================================================================
# Upgrade lab: a lab copy of a production grid, built from its backup, to
# rehearse an upgrade on (docs/upgrade-rehearsal.md).
#
#   1. scripts/lab-template-from-backup.sh  backup -> lab grid template
#   2. terraform apply                      (stage = "gm")  the Grid Master
#   3. scripts/lab-restore-backup.sh        forced restore, lab addresses
#   4. terraform apply -var stage=members   the members boot and join
#   5. tourniquet                           assess, then run the upgrade
#
# This stack adds the lab rules and the staged build; the VMs themselves come
# from stacks/migration (one clean vNIOS VM per template member), so the lab
# runs on whatever platform that stack targets.
#
# Why two stages: the restore replaces the Grid Master's database, and with it
# the grid name, the shared secret and the admin accounts. Members that joined
# before the restore would be cut off, so they are built after it.
# ============================================================================

locals {
  raw = yamldecode(file(var.grid_template_path))

  members = [for m in try(local.raw.members, []) : {
    name        = m.name
    host_name   = try(m.host_name, "")
    role        = m.role
    ha_enabled  = try(m.ha_enabled, false)
    lan1_cidr   = try(m.lan1_ipv4_cidr, "")
    address     = try(split("/", m.lan1_ipv4_cidr)[0], "")
    subnet_mask = try(cidrnetmask(m.lan1_ipv4_cidr), "")
    gateway     = try(m.lan1_ipv4_gateway, "")
  }]

  gms = [for m in local.members : m if m.role == "gm"]

  # The lab is one flat subnet: every LAN1 address in the same network.
  lab_networks = distinct([
    for m in local.members : try("${cidrhost(m.lan1_cidr, 0)}/${split("/", m.lan1_cidr)[1]}", "invalid")
  ])
}

# ---------------------------------------------------------------------------
# Lab rules. They fail the plan before anything is built.
# ---------------------------------------------------------------------------
resource "terraform_data" "lab_rules" {
  lifecycle {
    precondition {
      condition     = var.lab_network_is_isolated
      error_message = "Set lab_network_is_isolated = true only after checking that the lab network has no route to production and shares no L2 segment with it. The restored lab grid holds production's configuration and would act on it (zone transfers and notifies, scheduled backups, discovery, alerts) if it could reach production."
    }

    precondition {
      condition     = length(local.gms) == 1
      error_message = "The lab template must hold exactly one member with role \"gm\" (found ${length(local.gms)}). The lab Grid Master is one standalone node, also when production runs an HA Grid Master."
    }

    precondition {
      condition     = alltrue([for m in local.members : !m.ha_enabled])
      error_message = "HA members are not built by this stack yet (${join(", ", [for m in local.members : m.name if m.ha_enabled])}). Remove them from the lab template: they stay offline in the lab grid."
    }

    precondition {
      condition     = alltrue([for m in local.members : m.host_name != ""])
      error_message = "Every lab member needs host_name, its member host name in the backup (missing on: ${join(", ", [for m in local.members : m.name if m.host_name == ""])}). scripts/lab-restore-backup.sh matches the restored member objects by it."
    }

    precondition {
      condition     = alltrue([for m in local.members : m.address != "" && m.gateway != ""])
      error_message = "Every lab member needs lan1_ipv4_cidr and lan1_ipv4_gateway (missing on: ${join(", ", [for m in local.members : m.name if m.address == "" || m.gateway == ""])})."
    }

    precondition {
      condition     = length(local.lab_networks) == 1 && !contains(local.lab_networks, "invalid")
      error_message = "The lab is one flat subnet: every lan1_ipv4_cidr must be in the same network (found ${join(", ", local.lab_networks)})."
    }

    precondition {
      condition     = length(distinct([for m in local.members : m.address])) == length(local.members)
      error_message = "Two lab members share a LAN1 address."
    }

    precondition {
      condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", try(local.raw.grid.nios_version, "")))
      error_message = "grid.nios_version must name the release of the backup (such as 9.0.8). The lab Grid Master has to run that release for the restore, so the vNIOS template has to be that release."
    }
  }
}

module "grid" {
  source = "../migration"

  grid_template_path = var.grid_template_path
  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
  only_roles         = var.stage == "gm" ? ["gm"] : []

  depends_on = [terraform_data.lab_rules]
}
