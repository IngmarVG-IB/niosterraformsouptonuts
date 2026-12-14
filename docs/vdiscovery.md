# vDiscovery: don't fight discovered objects

NIOS vDiscovery and UDDI's cloud discovery populate IPAM automatically from
cloud-provider APIs (AWS / Azure / GCP). Terraform resources in this repo
must not compete with discovered objects for ownership. This doc codifies
the rule and the common failure modes it prevents.

## The rule

> **Read-only for discovered objects; declarative only for things Terraform
> created.**

Terraform's job in this repo:

- **Create** network views, auth zones, IPv4 networks, DHCP ranges that
  the operator declared in phase-2 inputs.
- **Install** licenses, backup config, upgrade groups.
- **Read** discovered host records (via `infoblox_host_record` data source,
  or direct WAPI) for informational use — e.g., emitting them as outputs
  so downstream tooling can consume them.

Not Terraform's job:

- **Manage** host records that vDiscovery created. Those have
  EAs like `Cloud API Owned: True` and a `cloud_info` block; NIOS rejects
  normal WAPI writes against them, and if your provider version doesn't
  honor the rejection, you get plan-churn on every apply.
- **Delete** discovered objects. vDiscovery re-creates them on the next
  poll cycle, and you end up with orphan WAPI errors between polls.

## Failure modes the rule prevents

### 1. Plan-time churn on every apply

The infobloxopen provider reads a host record, sees the `Cloud API Owned`
EA, and tries to "normalize" it by overwriting the discovered metadata.
NIOS rejects the write; the provider retries on the next plan; state never
settles. Symptom: every `terraform plan` shows the same handful of
`~ update in-place` diffs on records nobody declared.

### 2. Fighting owners after a UDDI enable

UDDI runs its OWN cloud discovery once connected. If you enable UDDI on a
grid that already has NIOS-side vDiscovery tasks, both systems try to own
the same discovered records, each re-writing what the other changed. No
records disappear but the timestamps flap and the reporting DB fills up
with noise.

Resolution: **pick one discovery source before enabling UDDI.** If UDDI is
the new source of truth:

1. NIOS UI → Cloud → vDiscovery Tasks → disable all tasks.
2. Let NIOS's last-discovered TTL age out (24h default — check Grid →
   Grid Properties → Cloud Platform → Cloud Properties).
3. Apply `stacks/uddi-integration/`.
4. UDDI console → Admin → Connected Clouds → enable AWS/Azure/GCP sync.

### 3. Terraform deleting what discovery re-creates

An operator adds a host record via `infoblox_host_record`, later deletes
the Terraform declaration, `terraform apply` deletes the WAPI object.
Next vDiscovery cycle re-creates it with different EAs; no direct harm,
but the audit trail is misleading (the record appears to have been
"manually" re-added after Terraform removed it).

Resolution: don't declare host records in Terraform for instances/VMs
that vDiscovery will find anyway. Let discovery own that class of object.
Terraform owns zones/networks/ranges — the schema that discovery POPULATES
into, not the leaves.

## Practical separations

| Object class           | Discovery owns? | Terraform owns? |
|------------------------|-----------------|-----------------|
| `network_view`         | no              | yes             |
| `auth_zone`            | no              | yes             |
| `ipv4_network`         | shared (Terraform creates the empty network; discovery populates it) | yes, structurally |
| `range`                | no              | yes             |
| `host_record`          | **yes**         | no (use data source for reads) |
| `a_record` / `ptr_record` | yes for dynamic cloud DNS; no for static admin-owned | yes, for static only |
| `fixed_address`        | no              | yes             |
| `grid` / `member`      | no (phase-1)    | yes (via user-data, not WAPI) |
| `license:gridwide`     | no              | yes (phase-2)   |
| `grid.scheduled_backup` (struct on `grid`) | no | yes (phase-2) |
| `upgradegroup`         | no              | yes (phase-2)   |

## Writing discovery-aware Terraform

When Terraform needs to reference a discovered object (say, the host
record for an AWS instance), use a **data source** not a resource:

```hcl
data "infoblox_host_record" "ec2_i_0abc" {
  network_view = "default"
  fqdn         = "i-0abc.aws.example.com"
}

output "ec2_host_ip" {
  value = data.infoblox_host_record.ec2_i_0abc.ipv4_address
}
```

This reads but doesn't claim ownership. If discovery later updates the
record, the next `terraform apply` sees the new value via the data source
— no churn, no conflict.

## Disabling vDiscovery tasks via Terraform

Possible but currently out of scope for this repo. WAPI object
`discoverytaskport` / `discoverytask` lets you PATCH tasks to `enabled:
false`, but we'd be re-opening the exact "Terraform fighting discovery"
problem the rule warns against. Disable in the NIOS UI when needed.

## Related

- `docs/uddi-integration.md` — the UDDI enable flow; read the "vDiscovery
  ordering" caveat before flipping bidirectional sync.
- `stacks/grid-objects/main.tf` — phase-2 creates only the four object
  classes Terraform owns (views, zones, networks, ranges); everything
  else is intentionally excluded.
