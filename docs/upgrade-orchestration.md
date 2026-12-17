# Upgrade orchestration with auto-created upgrade groups

NIOS upgrades run through **upgrade groups** (WAPI object `upgradegroup`): named sets of
members that upgrade together. The built-in `Grid Master` and `Default` groups always exist. Additional groups let you control the order and
concurrency of an upgrade so an NIOS point release doesn't take out your whole DNS tier at
once.

`stacks/grid-objects/upgrade-groups.tf` creates or updates groups via WAPI from the declarative
`upgrade_groups` variable. The group order in the list drives the upgrade order:
group N's `upgrade_dependent_group` defaults to group N-1's name, so NIOS serializes the
distribution and upgrade phases in the order you declared.

This repo only manages the group definitions. Upgrades and hotfixes themselves (uploading
the image, distribution, test upgrade, upgrade) are run outside this repo, through Grid
Manager or your own tooling, once the groups exist.

## Upgrade order recommended by Infoblox

1. **Grid Master** (built-in `Grid Master` group; NIOS always upgrades the GM first. You
   can't declare it).
2. **Grid Master Candidate(s)** — upgrade early so DR coverage is preserved while the
   rest of the grid upgrades.
3. **Service members** (DNS/DHCP) — SEQUENTIALLY within the group so no more than
   one is offline for the upgrade window at any moment.
4. **Captive Portal / DTC / Network Insight members** — separate group per service so
   their upgrade doesn't cascade onto DNS members.
5. **`Default`** — everything not listed above. Leave at least one member here: a scheduled
   upgrade does not finish on its own when `Default` is empty, and the apply warns if it is.

Don't create a custom group for reporting members; NIOS handles the reporting member's
upgrade in its built-in group handling.

## Minimal configuration

In `stacks/grid-objects/licenses.auto.tfvars`:

```hcl
upgrade_groups = [
  {
    name    = "grid_masters_standby"
    members = ["gmc-a.nios.example.com"]
    comment = "GMC upgrades after the GM, before service members."
  },
  {
    name                = "dns_dhcp_members"
    members             = ["mem-dns-a.nios.example.com", "mem-dns-b.nios.example.com"]
    distribution_policy = "SEQUENTIALLY"
    upgrade_policy      = "SEQUENTIALLY"
    comment             = "Members upgrade one at a time to avoid service outage."
  },
]
```

`members` are member FQDNs (the member `host_name`), not short names; validation rejects a
name without a dot. `Grid Master` and `Default` can't be redeclared, and `time_zone` can't be
set (it is read-only in WAPI).

Apply:

```bash
cd stacks/grid-objects
terraform apply -parallelism=1
```

Each group is created or updated in list order inside a single serialized bash loop (not
parallel `for_each`), because the `upgrade_dependent_group` fields reference group **names**
that have to exist first.

## Auto-derivation from the phase-1 node list

If you'd rather not hand-maintain the member list, read it out of phase-1 via
`terraform_remote_state`:

```hcl
# In stacks/grid-objects/ somewhere — a locals file you add for your POP.
data "terraform_remote_state" "pop" {
  backend = "s3"
  config = {
    bucket = "niosterraformsouptonuts-123456789012"
    key    = "niosterraformsouptonuts/use1/stack-1-infra.tfstate"
    region = "us-east-1"
  }
}

locals {
  pop_nodes = data.terraform_remote_state.pop.outputs.node_ips # map name → ip
  pop_node_names = keys(local.pop_nodes)

  # Upgrade groups need member FQDNs. Set this to the domain your member
  # host_names use (node name + domain = host_name).
  member_domain = "nios.example.com"

  # Classify by name prefix — works because the showcase names members
  # with role prefixes (mem-, gmc-, rpt-). Reporting members are left out:
  # NIOS handles them in its built-in group handling.
  derived_upgrade_groups = [
    {
      name    = "grid_masters_standby"
      members = [for n in local.pop_node_names : "${n}.${local.member_domain}" if startswith(n, "gmc-")]
      comment = "Auto-derived: all role=gmc members."
    },
    {
      name                = "dns_dhcp_members"
      members             = [for n in local.pop_node_names : "${n}.${local.member_domain}" if startswith(n, "mem-")]
      distribution_policy = "SEQUENTIALLY"
      upgrade_policy      = "SEQUENTIALLY"
      comment             = "Auto-derived: all role=member service members."
    },
  ]
}
```

Then pass `upgrade_groups = local.derived_upgrade_groups` to the grid-objects stack (or
declare this in-stack and drop the variable). The remote-state lookup keeps the list in sync
with whatever phase-1 deployed. If every member lands in a derived group, keep one out so
`Default` is not empty.

## Policy fields

| Field                          | Meaning                                                                     |
|--------------------------------|-----------------------------------------------------------------------------|
| `distribution_policy`          | How members in this group receive the upgrade binary: `SIMULTANEOUSLY` (all at once, network-heavy but fast) or `SEQUENTIALLY` (one after another, slow but gentle on WAN links). |
| `upgrade_policy`               | How members in this group actually apply the upgrade: `SIMULTANEOUSLY` (all offline at once — only OK for non-service groups) or `SEQUENTIALLY` (rolling, recommended for service tiers). |
| `distribution_dependent_group` | Wait for this group to finish distributing before this one distributes. Defaults to the previous entry in `upgrade_groups`. |
| `upgrade_dependent_group`      | Wait for this group to finish upgrading before this one upgrades. Defaults to the previous entry. |
| `time_zone`                    | Read-only in WAPI. Setting it in `upgrade_groups` fails validation; upgrade times follow each member's time zone. |

WAPI also has `upgrade_time` and `distribution_time` on `upgradegroup`; this stack does not
set them.

## Running an upgrade

Upgrade-group definitions are *infrastructure*: they only configure *how* NIOS upgrades
once an upgrade runs. This repo does not upload images, distribute, test or start upgrades
or hotfixes. Run those outside this repo (Grid Manager, or your own tooling following the
Infoblox upgrade guide) after the groups exist. NIOS then walks the upgrade groups in the
dependency order you defined.

To run the upgrade on a copy of the grid first, see [upgrade-rehearsal.md](upgrade-rehearsal.md):
a lab grid built from a production backup, upgraded with Tourniquet.

### Upgrade paths and image choice (9.0.9, 9.1.0, 9.2.0)

From the release notes, as of December 2026:

| Target | Supported sources |
|--------|-------------------|
| 9.0.9 | 9.0.8 and earlier 9.0.x |
| 9.1.0 | 9.0.8 and earlier 9.0.x; 8.6.5 and earlier 8.6.x |
| 9.2.0 | 9.1.0; 9.0.8 and earlier 9.0.x; 8.6.5 and earlier 8.6.x |

- **9.0.9 is not a listed source for 9.1.0 or 9.2.0.** A grid on 9.0.9 waits for a later
  release that adds the path. If you plan to go to 9.1 or 9.2 soon, go there from 9.0.8.
- **9.0.9 changes image signing.** NIOS 9.0.9 only accepts packages signed with the new
  keys. There are two 9.0.9 upgrade images: the `rev1` image if the December 2026 security
  hotfix is installed, the plain one if it isn't. The wrong one fails the upgrade. In a
  Multi-Grid Manager setup, upgrade the Multi-Grid Master first.
- **From 9.1.0 there are two images**, `nios.bin` and `nios-with-ti.bin`. A grid with a
  Threat Insight or IB-FLEX license needs `nios-with-ti.bin`, or distribution fails.
- **A test upgrade is mandatory** when upgrading from 9.1.0 to a later release.
- **9.1.0 prerequisites:** admin usernames may contain only letters, digits, `-` and `_`,
  and must start with a letter (the test upgrade fails otherwise). TLS 1.0/1.1 must be off.
  Records with a TTL above 2^31-1 and BFD authentication both fail the upgrade. On 9.2.0, so
  do unknown records of type 59 and 60.
- **After an upgrade the SSH host key changes**, so clear the old key from `known_hosts`
  before running `scripts/join-member-via-mgmt-ssh.sh`.

## Verification

Keep the password off the command line: put it in a 0600 curl config file once
(`printf` is a shell builtin, so the password does not reach a process argv), then pass
`--config`. Verify TLS with the GM's CA bundle or a pinned key, not `-k`.

```bash
( umask 077; printf 'user = "admin:%s"\n' "$PW" > ./nios.curlrc )

curl -sS --fail-with-body --config ./nios.curlrc --cacert "$NIOS_CA_CERT" \
  "https://$GM_VIP/wapi/v2.12/upgradegroup?_return_fields=name,distribution_policy,upgrade_policy,members,upgrade_dependent_group" \
  | jq .
```

You'll see the built-in `Grid Master` and `Default` groups plus whatever you created.
Re-apply the stack to update group membership when the node list changes.

## Gotchas

- **Renaming a group in `upgrade_groups` creates a new one.** WAPI can rename a group (a
  PUT of `name` works), but this stack looks groups up by `name`, so a changed name creates
  a new group and leaves the old one behind. Either rename the group on the grid first and
  then change the variable, or delete the stale group by hand.
- **Groups removed from `upgrade_groups` are not deleted.** Delete them by hand if you no
  longer want them.
- **Removing a member from an explicit group puts it back in `Default`**, not unassigned.
  If a member should upgrade last, keep it in `Default` deliberately. Keep at least one
  member there: a scheduled upgrade does not finish on its own when `Default` is empty.
- **First apply after member changes** may briefly put the member in the wrong group if the
  list ordering changes and a dependent_group reference is updated before the preceding
  group. Run apply twice if you see an odd interim state.

## Related

- [upgrade-rehearsal.md](upgrade-rehearsal.md) — rehearse the upgrade on a lab copy of production.
- `stacks/grid-objects/README.md` — phase-2 operational reference.
- `stacks/grid-objects/upgrade-groups.tf` — the implementation.
- [Infoblox Upgrade Groups (NIOS docs)](https://docs.infoblox.com/space/nios90/280667234/Managing+Upgrade+Groups)
