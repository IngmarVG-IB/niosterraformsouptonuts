# ============================================================================
# Migration compatibility validator — any-to-any pre-flight.
#
# Given the source grid's topology (roles/services/HA/models) and a chosen
# target platform, decide whether every member can be redeployed there, and
# emit actionable errors (hard fails) + advisories (soft warns) for the combos
# that can't. This is the "verify any-to-any migration is possible" gate.
#
# Migration is always a clean REDEPLOY (docs/platform-migration.md), so the
# SOURCE platform almost never constrains the move — what matters is whether
# the TARGET platform can host each member's role/services/HA. This module
# encodes the same limitations the per-platform grid_node modules enforce,
# following two principles: fail fast on unsupported combinations, and treat
# documented vNIOS platform limitations as non-negotiable.
# ============================================================================

locals {
  # -------------------------------------------------------------------------
  # Capability matrix. Every entry carries the SAME attributes (Terraform
  # requires a consistent object type across map values).
  #
  #   supported      platform is a valid vNIOS target
  #   ha             any HA is available
  #   ha_kind        "vrrp" (L2 VRRP pair) | "cloud" (cloud-construct HA) | "none"
  #   ha_min_version minimum NIOS for HA (cloud HA landed in 9.0.4 on AWS and
  #                  Azure, 9.1.0 on OCI); "" = n/a
  #   reporting      the reporting role is supported
  #   reporting_min_version minimum NIOS for the reporting role (GCP: 9.2.0); "" = n/a
  #   dhcp_local     can serve DHCP to clients resident ON this platform
  #   dhcp_blocked   vNIOS on this platform does not run DHCP at all
  #   gm_ok          recommended to host GM/GMC
  #   anycast        native NIOS anycast available
  #   arm_risk       instance shapes can silently resolve to unsupported ARM
  # -------------------------------------------------------------------------
  caps = {
    vmware    = { supported = true, ha = true, ha_kind = "vrrp", ha_min_version = "", reporting = true, reporting_min_version = "", dhcp_local = true, dhcp_blocked = false, gm_ok = true, anycast = true, arm_risk = false }
    proxmox   = { supported = true, ha = true, ha_kind = "vrrp", ha_min_version = "", reporting = true, reporting_min_version = "", dhcp_local = true, dhcp_blocked = false, gm_ok = true, anycast = true, arm_risk = false }
    kvm       = { supported = true, ha = true, ha_kind = "vrrp", ha_min_version = "", reporting = true, reporting_min_version = "", dhcp_local = true, dhcp_blocked = false, gm_ok = true, anycast = true, arm_risk = false }
    openstack = { supported = true, ha = true, ha_kind = "vrrp", ha_min_version = "", reporting = true, reporting_min_version = "", dhcp_local = true, dhcp_blocked = false, gm_ok = true, anycast = true, arm_risk = false }
    nutanix   = { supported = true, ha = true, ha_kind = "vrrp", ha_min_version = "", reporting = true, reporting_min_version = "", dhcp_local = true, dhcp_blocked = false, gm_ok = true, anycast = true, arm_risk = false }
    openshift = { supported = true, ha = true, ha_kind = "vrrp", ha_min_version = "", reporting = true, reporting_min_version = "", dhcp_local = true, dhcp_blocked = false, gm_ok = true, anycast = true, arm_risk = false }
    hyperv    = { supported = true, ha = true, ha_kind = "vrrp", ha_min_version = "", reporting = true, reporting_min_version = "", dhcp_local = true, dhcp_blocked = false, gm_ok = false, anycast = true, arm_risk = false }
    aws       = { supported = true, ha = true, ha_kind = "cloud", ha_min_version = "9.0.4", reporting = true, reporting_min_version = "", dhcp_local = false, dhcp_blocked = false, gm_ok = true, anycast = false, arm_risk = true }
    azure     = { supported = true, ha = true, ha_kind = "cloud", ha_min_version = "9.0.4", reporting = true, reporting_min_version = "", dhcp_local = false, dhcp_blocked = true, gm_ok = true, anycast = false, arm_risk = true }
    oci       = { supported = true, ha = true, ha_kind = "cloud", ha_min_version = "9.1.0", reporting = true, reporting_min_version = "", dhcp_local = false, dhcp_blocked = false, gm_ok = true, anycast = false, arm_risk = false }
    gcp       = { supported = true, ha = true, ha_kind = "cloud", ha_min_version = "9.0.4", reporting = true, reporting_min_version = "9.2.0", dhcp_local = false, dhcp_blocked = false, gm_ok = true, anycast = false, arm_risk = false }
  }

  tp    = lower(var.target_platform)
  known = contains(keys(local.caps), local.tp)
  cap   = local.known ? local.caps[local.tp] : local.caps["vmware"] # placeholder when unknown; the unknown-platform precondition fires first

  # NIOS version → comparable integer (9.0.8 -> 90008).
  ver_parts   = split(".", var.nios_version)
  ver_num     = try(tonumber(local.ver_parts[0]), 0) * 10000 + try(tonumber(local.ver_parts[1]), 0) * 100 + try(tonumber(local.ver_parts[2]), 0)
  ha_min_num  = local.cap.ha_min_version == "" ? 0 : (try(tonumber(split(".", local.cap.ha_min_version)[0]), 0) * 10000 + try(tonumber(split(".", local.cap.ha_min_version)[1]), 0) * 100 + try(tonumber(split(".", local.cap.ha_min_version)[2]), 0))
  rpt_min_num = local.cap.reporting_min_version == "" ? 0 : (try(tonumber(split(".", local.cap.reporting_min_version)[0]), 0) * 10000 + try(tonumber(split(".", local.cap.reporting_min_version)[1]), 0) * 100 + try(tonumber(split(".", local.cap.reporting_min_version)[2]), 0))

  # -------------------------------------------------------------------------
  # HARD violations — the migration cannot proceed as specified.
  # -------------------------------------------------------------------------
  hard = local.known ? flatten([for m in var.members : concat(
    # Reporting role on a platform that doesn't support it.
    (m.role == "reporting" && !local.cap.reporting) ? [
      "${m.name} (reporting): target '${local.tp}' does not support the reporting role. FIX: host the reporting member on a supporting platform, or drop the reporting role."
    ] : [],

    # Reporting role, but the target NIOS version predates it (GCP: 9.2.0).
    (m.role == "reporting" && local.cap.reporting && local.rpt_min_num > 0 && local.ver_num < local.rpt_min_num) ? [
      "${m.name} (reporting): '${local.tp}' reporting requires NIOS >= ${local.cap.reporting_min_version}, but nios_version=${var.nios_version}. FIX: target NIOS >= ${local.cap.reporting_min_version}, or host the reporting member on another platform."
    ] : [],

    # HA requested but the platform has no HA at all.
    (m.ha_enabled && !local.cap.ha) ? [
      "${m.name} (ha_enabled): target '${local.tp}' has no NIOS HA support. FIX: set ha_enabled=false and use protocol-level redundancy instead (2+ DNS/DHCP members across zones + a DHCP failover association)."
    ] : [],

    # Cloud HA but the target NIOS version predates cloud-HA support.
    (m.ha_enabled && local.cap.ha && local.cap.ha_kind == "cloud" && local.ha_min_num > 0 && local.ver_num < local.ha_min_num) ? [
      "${m.name} (ha_enabled): '${local.tp}' cloud HA requires NIOS >= ${local.cap.ha_min_version}, but nios_version=${var.nios_version}. FIX: target NIOS >= ${local.cap.ha_min_version}, or set ha_enabled=false and use protocol-level redundancy."
    ] : [],

    # DHCP service where the platform's vNIOS can't run DHCP at all (Azure).
    (contains(m.services, "dhcp") && local.cap.dhcp_blocked) ? [
      "${m.name} (dhcp): vNIOS on '${local.tp}' does not run the DHCP service (enable_dhcp is rejected). FIX: keep this member's DHCP role on a DHCP-capable platform, or front the subnet with a DHCP relay served by a non-'${local.tp}' member."
    ] : [],

    # GM/GMC on a platform not recommended for that role (Hyper-V), no override.
    (contains(["gm", "gmc"], m.role) && !local.cap.gm_ok && !var.allow_hyperv_gm) ? [
      "${m.name} (${m.role}): '${local.tp}' is not recommended as Grid Master / Candidate per Infoblox best practice. FIX: host the GM/GMC on another platform, or set allow_hyperv_gm=true to override with a support caveat."
    ] : [],
  )]) : []

  # -------------------------------------------------------------------------
  # SOFT advisories — the migration works but there are caveats to plan for.
  # -------------------------------------------------------------------------
  soft = local.known ? concat(
    flatten([for m in var.members : concat(
      # DHCP that can only be relay-fed on this platform (AWS/Azure-none/OCI/GCP).
      (contains(m.services, "dhcp") && !local.cap.dhcp_local && !local.cap.dhcp_blocked) ? [
        "${m.name} (dhcp): '${local.tp}' can't serve DHCP to clients resident on '${local.tp}'; it works only via a relay/IP-helper to on-prem clients. Verify your scopes are relay-fed before cutover."
      ] : [],
      # GM/GMC on Hyper-V allowed only by override.
      (contains(["gm", "gmc"], m.role) && !local.cap.gm_ok && var.allow_hyperv_gm) ? [
        "${m.name} (${m.role}): running GM/GMC on '${local.tp}' is enabled only via allow_hyperv_gm; Infoblox does not recommend it."
      ] : [],
      # Reporting on a non-IB-V5005 model.
      (m.role == "reporting" && m.model != "" && m.model != "IB-V5005") ? [
        "${m.name} (reporting): model '${m.model}' is not the dedicated reporting appliance IB-V5005; confirm the sizing is intentional."
      ] : [],
    )]),
    # Platform-global advisories.
    local.tp == "nutanix" ? ["nutanix: NEVER let AHV convert the source VMs — always redeploy a clean vNIOS qcow2. Converting an OVA/VMDK ends badly (docs/platform-migration.md)."] : [],
    local.tp == "hyperv" ? ["hyperv: disable dynamic memory (module default), and expect a longer first boot (KASLR delay on some builds)."] : [],
    local.tp == "vmware" ? ["vmware: prefer NIOS VRRP HA over vMotion/VMware-HA for the GM pair; VMware-HA failover disrupts DNS/DHCP service."] : [],
    contains(["aws", "azure", "gcp", "oci"], local.tp) ? ["${local.tp}: public-cloud vNIOS uses cloud HA constructs (not on-host VRRP) — spread members across AZs/regions and use DHCP failover."] : [],
    local.cap.arm_risk ? ["${local.tp}: pin x86 instance shapes; ARM families (Graviton/Ampere/Epsv5-ARM) are not on the vNIOS support matrix."] : [],
    (var.source_platform != "" && lower(var.source_platform) == local.tp) ? ["source_platform equals target_platform ('${local.tp}') — that's an in-place refresh, not a cross-platform migration. Confirm this is intended."] : [],
  ) : []

  compatible = local.known && length(local.hard) == 0

  summary = local.known ? join("\n", concat(
    ["Migration compatibility: ${var.source_platform != "" ? "${var.source_platform} -> " : ""}${local.tp}  =>  ${local.compatible ? "COMPATIBLE" : "BLOCKED"}"],
    length(local.hard) > 0 ? concat(["", "BLOCKERS (${length(local.hard)}):"], [for v in local.hard : "  - ${v}"]) : [],
    length(local.soft) > 0 ? concat(["", "ADVISORIES (${length(local.soft)}):"], [for w in local.soft : "  - ${w}"]) : [],
  )) : "Unknown target_platform '${var.target_platform}'. Supported: ${join(", ", sort(keys(local.caps)))}."
}

# ---------------------------------------------------------------------------
# Hard gate — fail the plan/apply with the full blocker list + fixes.
# ---------------------------------------------------------------------------
resource "terraform_data" "compat" {
  input = local.summary

  lifecycle {
    precondition {
      condition     = local.known
      error_message = "Unknown target_platform '${var.target_platform}'. Supported: ${join(", ", sort(keys(local.caps)))}."
    }

    precondition {
      condition     = length(local.hard) == 0
      error_message = "Incompatible migration to '${var.target_platform}':\n${join("\n", [for v in local.hard : "  - ${v}"])}"
    }
  }
}

# ---------------------------------------------------------------------------
# Soft gate — surface advisories as plan-time warnings (non-blocking).
# ---------------------------------------------------------------------------
check "migration_advisories" {
  assert {
    condition     = length(local.soft) == 0
    error_message = "Migration advisories for '${var.target_platform}':\n${join("\n", [for w in local.soft : "  - ${w}"])}"
  }
}
