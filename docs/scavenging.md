# DNS / DHCP scavenging best practices

Infoblox best practice turns scavenging **on** for both DNS and DHCP on any long-lived grid.
Without it, the database accumulates stale records indefinitely — dead IPAM entries, expired
leases that linger as host objects, DNS A records for decommissioned hosts. At grid scale this
grows memory footprint, slows WAPI queries, and confuses IP assignment.

This repo does not currently configure scavenging via Terraform — it's a grid-level setting
that fits naturally in phase-2 (stacks/grid-objects) but has enough operational nuance that
automating it without knowing your retention window would do more harm than good. The
guidance below is what to set manually in the NIOS UI after the grid is up.

## DNS scavenging

Location: **Data Management → DNS → right-click a view → Edit → Queries**

Recommended defaults:

| Setting                                 | Recommended         |
|-----------------------------------------|---------------------|
| Enable automatic scavenging             | Yes                 |
| Last-queried age threshold              | 90 days             |
| Last-refreshed age threshold            | 30 days             |
| Reclamation interval                    | Daily (off-peak)    |
| Target zones                            | All or specific set |

Notes:

- Scavenging removes records that haven't been queried or refreshed within the thresholds.
  Bump thresholds up (365 days) for zones with seasonal traffic (holiday e-commerce, academic
  calendars).
- **Don't** scavenge zones that contain manually-created records you want to preserve —
  either exclude the zone, or mark individual records with `scavenging_settings.exclude = true`.
- Scavenging on a zone with 100k+ records is I/O-heavy on first run. Schedule off-peak.

## DHCP lease scavenging

Location: **Data Management → DHCP → Grid → Grid DHCP Properties → General → Advanced**

Recommended defaults:

| Setting                                    | Recommended |
|--------------------------------------------|-------------|
| Enable lease scavenging                    | Yes         |
| Retain leases for N days after expiration  | 14 days     |
| Retain "free" ABANDONED leases             | 7 days      |

Notes:

- Default NIOS behavior is to retain expired leases indefinitely for audit/reporting. On a
  grid with many short-lived clients (guest Wi-Fi, mobile networks), this explodes the DHCP
  database.
- Scavenged lease data is **removed from the operational database** — if reporting needs it,
  make sure reporting ingests before the scavenge window.

## Host record / fixed-address cleanup

Neither DNS nor DHCP scavenging touches **host records** or **fixed addresses** (they're
permanent IPAM objects). Clean those up operationally (decommission process, periodic audit
script) — not via scavenging.

## Reporting interaction

If reporting is enabled (`role = "reporting"` IB-V5005), **set reporting retention shorter
than or equal to the scavenging window**. Otherwise reports reference scavenged records that
no longer exist in DNS/DHCP and investigations hit a dead end.

## Related

- [reporting-deployment.md](reporting-deployment.md) — retention sizing.
- [node-list-schema.md](node-list-schema.md) — where reporting nodes are declared.
