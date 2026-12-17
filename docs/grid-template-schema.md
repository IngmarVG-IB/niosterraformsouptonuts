# Grid template schema (`grid-template.yaml`)

The grid template is a platform-agnostic YAML description of a **replacement
grid** for a platform migration. It is produced from a live source grid by
[`scripts/export-grid-template.sh`](../scripts/export-grid-template.sh), edited
by the operator, and consumed by [`stacks/migration/`](../stacks/migration/) to
provision one clean vNIOS VM per member. See the workflow in
[`platform-migration.md`](platform-migration.md).

The same format describes an **upgrade lab**:
[`scripts/lab-template-from-backup.sh`](../scripts/lab-template-from-backup.sh)
writes one from a Grid backup and [`stacks/upgrade-lab/`](../stacks/upgrade-lab/)
builds it. See [`upgrade-rehearsal.md`](upgrade-rehearsal.md).

It is deliberately close to the [`nodes` list schema](node-list-schema.md) used
by the `pop` modules, but self-contained (carries grid-level + placement info)
so a single file drives an entire migration.

## Top-level shape

```yaml
schema_version: 1          # required; must be 1

grid:                      # grid-level settings
  name: string             # informational
  pop_name: string         # required; 2-16 chars [a-z0-9-]; VM name/tag prefix
  licensing_mode: string   # static | flex | flex_msp   (default: static)
  nios_version: string     # target NIOS version (default 9.0.8); gates the
                           #   cloud-HA min-version check in the compatibility
                           #   validator (AWS/Azure cloud HA needs >= 9.0.4)
  ntp_servers: [string]    # applied to every node

target:                    # where to build the replacement
  platform: string         # required; "proxmox" (the target stacks/migration builds)
  proxmox: { ... }         # platform placement defaults (see below)

members: [ ... ]           # required; one entry per grid member
```

## `target.proxmox` (placement defaults)

Applied to every member unless overridden by that member's `target:` block.

| Key | Required | Purpose |
|-----|----------|---------|
| `node_name` | yes | Proxmox cluster node to place VMs on |
| `storage_pool` | yes | SSD-backed pool for VM disks (vNIOS requires SSD storage) |
| `snippets_storage_pool` | no (default `local`) | pool with "snippets" content type for cloud-init |
| `template_vm_id` | yes (unless per-member) | vNIOS template VM to clone |
| `bridge_mgmt` / `bridge_lan1` | yes | bridges for MGMT / LAN1 |
| `bridge_ha` | if any HA member | bridge for the HA NIC (L2-adjacent across peers) |
| `vlan_mgmt` / `vlan_lan1` / `vlan_ha` | no (default 0 = untagged) | VLAN tags |

## `members[]`

| Key | Required | Notes |
|-----|----------|-------|
| `name` | yes | unique; becomes `<pop_name>-<name>` VM name |
| `host_name` | upgrade lab only | the member's host name in the backup; `scripts/lab-restore-backup.sh` matches the restored member object by it. Ignored by `stacks/migration` |
| `role` | yes | `gm` \| `gmc` \| `member` \| `reporting` \| `captive_portal` |
| `services` | no (default `[]`) | logical tag list (`dns`, `dhcp`, `reporting`, …) |
| `model` | yes | `IB-V926` \| `IB-V1516` \| `IB-V5005` \| … |
| `ha_enabled` | no (default false) | `true` on both members of an HA GM pair |
| `ha_peer` | no | name of the paired node (informational; both point at each other) |
| `mgmt_ipv4_cidr` / `mgmt_ipv4_gateway` | no | MGMT IP; empty = DHCP |
| `lan1_ipv4_cidr` / `lan1_ipv4_gateway` | yes on the GM | LAN1 IP; the primary GM's LAN1 is the grid-join contact |
| `ha_ipv4_cidr` | if `ha_enabled` | HA interface IP |
| `target` | no | per-member overrides of any `target.proxmox` key (e.g. `{ node_name: "pve2" }`) |

## Rules the migration stack enforces (preconditions)

- `schema_version == 1`.
- `target.platform == "proxmox"` (other platforms: swap the module `source`;
  see [`stacks/migration/README.md`](../stacks/migration/README.md)).
- `grid.pop_name` matches `^[a-z0-9-]{2,16}$`.
- at least one member with `role: gm`.
- the **primary GM** (lowest-sorted `role: gm` name, e.g. `gm-a`) has a
  `lan1_ipv4_cidr`, which is the address every other member joins against.
- every member resolves Proxmox placement (`node_name`, `storage_pool`,
  `bridge_mgmt`, `bridge_lan1`) from `target.proxmox` or its own `target:`.
- every `ha_enabled` member resolves a `bridge_ha`.

Per-member best-practice guards (reporting ≠ GM, captive-portal dedicated,
FLEX + DNS-IP incompatible, gateway-required-with-CIDR) are enforced by
`modules/proxmox/grid_node` itself.

## GM identification

An HA GM pair is **two** `role: gm` members (both `ha_enabled: true`). Both boot
with an empty gridmaster reference. NIOS treats HA peers symmetrically, and you
pair them in the GUI post-boot. The stack picks the lowest-sorted GM name as the
"primary" and uses its LAN1 IP as the join contact for the GMC and all members.

## Minimal example

```yaml
schema_version: 1
grid:
  pop_name: "dc1-proxmox"
  licensing_mode: "static"
target:
  platform: "proxmox"
  proxmox:
    node_name: "pve1"
    storage_pool: "local-lvm"
    template_vm_id: 9000
    bridge_mgmt: "vmbr0"
    bridge_lan1: "vmbr1"
members:
  - name: "gm"
    role: "gm"
    services: ["grid"]
    model: "IB-V1516"
    lan1_ipv4_cidr: "10.20.0.10/24"
    lan1_ipv4_gateway: "10.20.0.1"
```

A full HA example ships as
[`stacks/migration/grid-template.example.yaml`](../stacks/migration/grid-template.example.yaml).

## Related

- [`platform-migration.md`](platform-migration.md) — the migration runbook.
- [`upgrade-rehearsal.md`](upgrade-rehearsal.md) — the upgrade-lab runbook.
- [`node-list-schema.md`](node-list-schema.md) — the `pop`-module node list.
- [`grid_node_contract.md`](grid_node_contract.md) — the cross-platform module contract.
