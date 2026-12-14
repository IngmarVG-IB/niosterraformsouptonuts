# ============================================================================
# Upgrade + DHCP operational inputs.
#
# Upgrade groups (WAPI `upgradegroup`) segregate members so a NIOS upgrade
# doesn't take out an entire service tier at once — see docs/upgrade-
# orchestration.md. DHCP failover range sizing is an operational guardrail
# that warns when ranges aren't large enough to survive a failover-peer loss.
# ============================================================================

variable "upgrade_groups" {
  description = "List of upgrade groups to create-or-update. Each group holds a subset of members that upgrade together. The order of the list determines the upgrade sequence via upgrade_dependent_group wiring (entry N depends on entry N-1). The built-in \"Default\" group always exists and receives any member not explicitly listed here; don't redeclare it. See docs/upgrade-orchestration.md."
  type = list(object({
    name                         = string
    members                      = list(string)                     # member FQDNs (host_name)
    distribution_policy          = optional(string, "SEQUENTIALLY") # SIMULTANEOUSLY | SEQUENTIALLY
    upgrade_policy               = optional(string, "SEQUENTIALLY")
    comment                      = optional(string, "Managed by Terraform (stacks/grid-objects).")
    upgrade_dependent_group      = optional(string) # overrides the default list-order chaining
    distribution_dependent_group = optional(string)
    time_zone                    = optional(string) # not supported: read-only in WAPI, see validation
  }))
  default = []
  validation {
    condition = alltrue([
      for g in var.upgrade_groups :
      contains(["SEQUENTIALLY", "SIMULTANEOUSLY"], g.distribution_policy) &&
      contains(["SEQUENTIALLY", "SIMULTANEOUSLY"], g.upgrade_policy)
    ])
    error_message = "upgrade_groups policies must be SEQUENTIALLY or SIMULTANEOUSLY (case sensitive)."
  }
  validation {
    condition     = length(distinct([for g in var.upgrade_groups : g.name])) == length(var.upgrade_groups)
    error_message = "upgrade_groups names must be unique."
  }
  validation {
    condition     = alltrue([for g in var.upgrade_groups : g.name != "Default"])
    error_message = "Do not redeclare the built-in \"Default\" group. Members not listed in an explicit group automatically belong to Default."
  }
  validation {
    condition     = alltrue([for g in var.upgrade_groups : g.name != "Grid Master"])
    error_message = "Do not redeclare the built-in \"Grid Master\" group; NIOS manages it."
  }
  validation {
    condition     = alltrue([for g in var.upgrade_groups : g.time_zone == null])
    error_message = "upgrade_groups[*].time_zone is read-only in WAPI and cannot be set; remove it. Upgrade times follow each member's time zone."
  }
  validation {
    condition     = alltrue(flatten([for g in var.upgrade_groups : [for m in g.members : length(split(".", m)) > 1]]))
    error_message = "upgrade_groups[*].members must be member FQDNs (host_name), e.g. \"dns1.example.com\", not short names."
  }
}

# ---- DHCP Failover ranges (sizing guard) ----
# Best practice: DHCP failover ranges should be ≥33% larger than the
# expected concurrent subscriber count so that a failure of one failover
# peer leaves the surviving peer with enough address space to serve all
# clients from its half of the split-scope. validation.tf computes range
# size from start_ip / end_ip via 32-bit dotted-quad arithmetic and warns
# when capacity < 1.33 × expected_subscribers.

variable "dhcp_failover_ranges" {
  description = "List of DHCP ranges used with failover, each annotated with expected subscriber count. The stack emits a soft warning when capacity (range size) isn't at least 33%% larger than expected_subscribers. Leave empty if you're not using DHCP failover or want to skip the check."
  type = list(object({
    name                 = string
    start_ip             = string
    end_ip               = string
    expected_subscribers = number
  }))
  default = []
}
