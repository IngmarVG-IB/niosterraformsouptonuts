# Any-to-any migration compatibility

Migration between platforms is always a clean **redeploy**
([platform-migration.md](platform-migration.md)), so the *source* platform
almost never blocks a move; you export the data and rebuild on the target. What
constrains a migration is whether the **target** platform can host each member's
role, services, and HA mode.

[`modules/migration_compat`](../modules/migration_compat/) encodes that as a
capability matrix and **fails fast with a fix** for any member that can't be
redeployed on the chosen target. Run it as a pre-flight
([`examples/migration-preflight`](../examples/migration-preflight/)) before you
build anything; `stacks/migration` also runs it so an apply can't provision an
incompatible topology.

```bash
cd examples/migration-preflight
terraform init
terraform plan -var target_platform=gcp      # BLOCKED, with fixes
terraform plan -var target_platform=proxmox  # COMPATIBLE
```

This matrix follows two principles: fail fast on unsupported combinations, and
treat documented vNIOS platform limitations as non-negotiable. It mirrors the
preconditions each per-platform `grid_node` module already enforces.

## Target capability matrix

| Target | NIOS HA | Reporting role | Serve DHCP to local clients | GM / GMC | Native anycast | Notes |
|--------|---------|----------------|-----------------------------|----------|----------------|-------|
| vmware | ✔ VRRP (L2) | ✔ | ✔ | ✔ | ✔ | prefer NIOS HA over VMware-HA |
| proxmox | ✔ VRRP (L2) | ✔ | ✔ | ✔ | ✔ | qualified on NIOS 9.0.8 |
| kvm | ✔ VRRP (L2) | ✔ | ✔ | ✔ | ✔ | |
| openstack | ✔ VRRP (L2) | ✔ | ✔ | ✔ | ✔ | |
| nutanix | ✔ VRRP (L2) | ✔ | ✔ | ✔ | ✔ | never let AHV *convert* VMs |
| openshift | ✔ VRRP (L2) | ✔ | ✔ | ✔ | ✔ | KubeVirt |
| hyperv | ✔ VRRP (L2) | ✔ | ✔ | ⚠ not recommended | ✔ | disable dynamic memory; boot delay |
| aws | ✔ cloud (≥ 9.0.4) | ✔ | relay only | ✔ | ✖ | x86 only (no ARM) |
| azure | ✔ cloud (≥ 9.0.4) | ✔ | ✖ no DHCP | ✔ | ✖ | Premium SSD |
| oci | ✔ cloud | ✔ | relay only | ✔ | ✖ | 500 GB boot volume |
| gcp | ✖ none | ✖ | ✖ (relay to on-prem only) | ✔ (no HA) | ✖ | LAN1+MGMT only |

Legend: ✔ supported · ✖ blocked (hard fail) · ⚠ allowed only with an explicit override · "relay only" = advisory, not a blocker.

## Blockers and their fixes

The validator emits one line per incompatible member. Each blocker and its fix:

| Blocker | Fires when target is | Fix |
|---------|----------------------|-----|
| **Reporting role not supported** | gcp | Host the reporting member on any other platform, or drop the reporting role. |
| **No NIOS HA on this platform** | gcp | Set `ha_enabled=false`; use protocol-level redundancy (2+ DNS/DHCP members across zones + a DHCP failover association). |
| **Cloud HA needs a newer NIOS** | aws, azure (NIOS < 9.0.4) | Target NIOS ≥ 9.0.4, or set `ha_enabled=false`. |
| **DHCP service not available** | azure | Keep the DHCP role on a DHCP-capable platform, or front the subnet with a relay served by a non-Azure member. |
| **GM/GMC not recommended** | hyperv | Host GM/GMC on another platform, or set `allow_hyperv_gm=true` to override (with a support caveat). |
| **Unknown target platform** | (typo) | Use one of: aws, azure, gcp, oci, vmware, proxmox, kvm, openstack, nutanix, hyperv, openshift. |

## Advisories (non-blocking)

These don't stop a migration but should shape the design:

- **Relay-only DHCP** (aws, oci, gcp): vNIOS there can't serve DHCP to clients
  resident on that platform, only via relay/IP-helper to on-prem clients.
- **ARM shapes** (aws, azure): pin x86 instance types; ARM (Graviton/Ampere/
  Epsv5-ARM) isn't on the vNIOS support matrix.
- **Nutanix conversion**: never let AHV convert the source OVA/VMDK; redeploy a
  clean qcow2.
- **Hyper-V**: disable dynamic memory; expect a longer first boot.
- **VMware**: prefer NIOS VRRP HA over vMotion/VMware-HA for the GM pair.
- **Public cloud HA**: uses cloud constructs, not on-host VRRP, so spread members
  across AZs/regions and use DHCP failover.
- **Reporting model**: reporting role on a non-IB-V5005 model; confirm sizing.

## Worked examples (from the example template)

The HA-GM + GMC + 2× DNS/DHCP + reporting template
([`grid-template.example.yaml`](../stacks/migration/grid-template.example.yaml)):

| Target | Result | Why |
|--------|--------|-----|
| proxmox / kvm / vmware / nutanix / openstack / openshift | **COMPATIBLE** | full capability |
| oci | **COMPATIBLE** (advisories) | DHCP is relay-only |
| aws | **COMPATIBLE** (advisories) | relay-only DHCP + pin x86 |
| gcp | **BLOCKED** | GM pair needs HA (unsupported) + reporting unsupported |
| azure | **BLOCKED** | the two DHCP members can't run DHCP on Azure |
| hyperv | **BLOCKED** (unless `allow_hyperv_gm`) | GM pair + GMC on Hyper-V |

## Extending the matrix

The capability map lives in [`modules/migration_compat/main.tf`](../modules/migration_compat/main.tf)
(`local.caps`). When Infoblox changes platform support (e.g. a future NIOS lifts
a limitation), update the one map entry and the doc row. Keep it aligned with
the per-platform `grid_node` preconditions.

## Related

- [platform-migration.md](platform-migration.md) — the migration runbook.
- [grid-template-schema.md](grid-template-schema.md) — template format (`grid.nios_version` feeds the HA version gate).
- [modules/migration_compat/README.md](../modules/migration_compat/README.md).
