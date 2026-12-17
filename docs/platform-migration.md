# Platform migration (redeploy): VMware → Proxmox and beyond

How to move an Infoblox NIOS grid from one platform to another (VMware →
Proxmox, VMware → Nutanix AHV, physical → virtual, on-prem → cloud) with zero
or minimal service downtime, using this repo's tooling.

## The one rule: redeploy, never convert

**There is no "migration" of a NIOS VM between platforms. Every platform move
is a clean redeploy of net-new members into the grid.** Don't run a
hypervisor's VM-conversion tooling (VMware → AHV conversion, `qm importovf` of
a live vNIOS OVA, V2V converters) against a vNIOS appliance.

Why not:

- The appliance image changes form between platforms: OVA/VMDK on VMware,
  QCOW2 on KVM/Proxmox/AHV, VHDX on Hyper-V. Converting the container isn't the
  same as Infoblox shipping a build for it.
- Conversion tools can't see inside the appliance to guarantee the disks, boot,
  and internal state come across intact. When it goes wrong it goes wrong
  quietly, and you find out in production.
- A redeploy is the supported path, and it's the one every other move already
  uses (P2V, cloud lift, DR rebuild). Treat a platform migration the same way.

Every migration then has the same shape: stand up clean replacement members,
join them to the grid (or to a new grid), move the data, cut traffic over, and
decommission the source. This repo automates the redeploy and the data move.
The cutover is an operational sequence you drive.

## Two migration shapes

| Shape | When | Data move | Downtime tool |
|-------|------|-----------|---------------|
| **Extend-then-shrink** (preferred) | Source grid stays reachable and you can add members to it | None; new members join the *existing* grid and replicate automatically | Protocol-level redundancy (multiple DNS/DHCP members) carries service the whole time |
| **New-grid + data reload** | You're building a separate grid (air-gapped move, major version jump, clean break) | CSV export → import (`scripts/export-grid-data.sh` / `import-grid-data.sh`) | Protocol redundancy + planned cutover |

Both are redeploys. Extend-then-shrink is lower risk because the data never
leaves the grid: you add Proxmox members to the running grid, let them
replicate, retire the VMware members, and migrate the GM role last. Reach for
new-grid + data reload when you can't (or don't want to) join the two worlds.

This is how large VMware→Proxmox migrations are run in the field: bring up the
passive HA GM peer on Proxmox with the same IP and rejoin it, then do the active
peer, then each member one at a time.

## Tooling map

| Step | Tool |
|------|------|
| Pre-flight: is this source → target combo even possible? | [`examples/migration-preflight`](../examples/migration-preflight/) / [`modules/migration_compat`](../modules/migration_compat/); hard-fails incompatible combos with fixes ([matrix](migration-compatibility.md)) |
| Snapshot source topology → editable template | [`scripts/export-grid-template.sh`](../scripts/export-grid-template.sh) → `grid-template.yaml` ([schema](grid-template-schema.md)) |
| Provision the clean replacement members | [`stacks/migration/`](../stacks/migration/) (Proxmox target; source-swappable), or the platform's `pop` / env root directly |
| Export grid data (DNS/DHCP/IPAM) as CSV | [`scripts/export-grid-data.sh`](../scripts/export-grid-data.sh) |
| Import grid data into the replacement | [`scripts/import-grid-data.sh`](../scripts/import-grid-data.sh) |
| Re-register permanent licenses (new HW IDs) | [`scripts/collect-license-artifacts.sh`](../scripts/collect-license-artifacts.sh) → [`stacks/grid-objects/`](../stacks/grid-objects/) |
| Grid-object config (views/zones/backups/upgrade groups) | [`stacks/grid-objects/`](../stacks/grid-objects/) |

## Minimizing / eliminating downtime

### 1. Protocol-level redundancy is the safety net

If the NIOS architecture is designed right, DNS/DHCP stays up during the move
because of protocol-level redundancy, not the hypervisor. The showcase
topologies in this repo already run multiple DNS/DHCP members precisely so any
one can be rebuilt without an outage:

- **DNS:** clients point at two or more resolvers. Take one member out, rebuild
  it on Proxmox, put it back, repeat. Anycast (`docs/anycast-dns.md`) makes
  this seamless where you run it.
- **DHCP:** run a DHCP failover association across two members
  (`stacks/grid-objects` `dhcp_failover_ranges`) so leases survive a member
  rebuild.
- **GM:** the GM/GMC and HA pair carry the control plane. Data-plane service
  (DNS/DHCP answers) doesn't depend on the GM being up moment to moment.

Rebuild members one at a time behind this redundancy and the data plane never
goes dark.

### 2. Bring the VM up on a TEST IP first, then swap

This trick avoids the most common migration failure: a member that boots fine
but can't reach the network, because the *virtualized* networking layer
(bridge/VLAN/port group) isn't actually wired the way you think. It has bitten
plenty of migrations.

1. Deploy the replacement member with a **spare/test IP in the same subnet** it
   will ultimately own. In the grid template, set the node's `*_ipv4_cidr` to
   the test address.
2. Boot it and verify the virtualized network path. Can the rest of the network
   reach it on the test IP? Can it reach the GM, gateway, and NTP?
3. Once the path is proven, **change the IP to the real one** (edit the node in
   `grid-template.yaml`, `terraform apply`) and let it join or take over. Now
   you're swapping an address you *know* works instead of gambling on first
   boot.

That's how you catch a Proxmox bridge/VLAN mistake before it becomes an outage.

### 3. Grid backup / restore (GM replacement, same topology)

To replace the **Grid Master itself** on the same NIOS version with the same
member layout, NIOS grid backup + restore onto the new GM is an option. The
catch: it restores the *whole* database, including member hardware bindings, so
it fits "same topology, new box," not "reshape the grid onto a new platform."
For a real platform migration, prefer extend-then-shrink or the CSV data
reload, which don't drag platform-specific state along.

A restore for production keeps everything in the backup, the Infoblox Portal
join token included, so the grid reconnects to its Portal account. A restore
for a **lab** must not: see [`upgrade-rehearsal.md`](upgrade-rehearsal.md),
"A lab restore is not a production restore". Never restore a backup that
`scripts/lab-sanitize-backup.sh` wrote in production.

## HA placement during migration

The generic advice "use anti-affinity so HA members land on different hosts"
does **not** apply to a NIOS VRRP HA GM pair. Reconcile it carefully:

- **NIOS VRRP HA pair** needs **L2 adjacency**. Keep both peers on the **same**
  Proxmox node (or a stretched L2 across nodes). `modules/proxmox/pop` and the
  migration stack co-locate them by design, and put the **GMC on a different
  node** for fault isolation.
- **Single Proxmox host** (no way to give the pair a shared L2 across a
  cluster): don't run VRRP HA at all. Deploy independent members and rely on
  **protocol-level failover** instead. A single host under an HA pair is a
  single point of failure wearing an HA costume.
- **Proxmox cluster HA** (VM auto-restart on host failure) is *not* a substitute
  for NIOS VRRP and shouldn't sit under a GM pair.

## Licenses re-register on redeploy

New VMs mean **new hardware IDs**, and permanent *static* licenses are bound to
hardware ID + LPC_UID. After the replacement members form the grid:

1. `ADMIN_PASSWORD=<pw> scripts/collect-license-artifacts.sh --gm-vip <new-vip>`
   (the password comes from `ADMIN_PASSWORD` / `NIOS_PASSWORD`; avoid
   `--admin-password`, which puts it on the command line)
2. Register the harvested IDs at <https://support.infoblox.com/>.
3. Paste the returned strings into `stacks/grid-objects/licenses.auto.tfvars`
   and `terraform apply` phase-2.

**FLEX Grid Activation** is grid-wide and doesn't need per-member hardware IDs;
it reactivates from the portal key. That's one reason FLEX eases platform churn.
See [`license-registration.md`](license-registration.md) and
[`flex-licensing.md`](flex-licensing.md).

## Runbook: new-grid + CSV reload (VMware → Proxmox)

```bash
# 0. One-time Proxmox prep (per host): upload vNIOS qcow2, qm importdisk, mark
#    template, enable "snippets" storage. See modules/proxmox/pop/README.md.

# TLS is verified by default (self-signed GM certificates are rejected). Pick one:
#   export NIOS_CA_CERT=/path/to/gm-ca.pem            # or pass --cacert <file>
#   export NIOS_TLS_PINNED_PUBKEY='sha256//<base64>'  # pin the GM key
#   export NIOS_TLS_INSECURE=true                     # fresh grid on its self-signed cert only

# 1. Snapshot the source topology into an editable template.
#    The scripts read the admin password from ADMIN_PASSWORD (or NIOS_PASSWORD).
export ADMIN_PASSWORD='SourcePw!'
scripts/export-grid-template.sh --gm-vip 10.64.8.47 \
  --target-platform proxmox > stacks/migration/grid-template.yaml

# 2. EDIT stacks/migration/grid-template.yaml:
#    - verify roles / models
#    - set target.proxmox placement (node, storage, bridges, template id)
#    - set TEST IPs for the first-boot network check (optional but recommended)

# 3. Provision the clean replacement grid.
cd stacks/migration
cp providers.tf.example providers.tf && $EDITOR providers.tf
terraform init && terraform apply
NEW_GM=$(terraform output -raw gm_contact_ip)

# 4. Form the grid: pair the HA GM in the NIOS GUI, confirm members joined.
#    (If you used test IPs, verify the network path, then swap to real IPs and
#     re-apply before this step.)

# 5. Move the data. Export from the source grid (ADMIN_PASSWORD from step 1),
#    import into the new one with its own password. Both scripts stop on the
#    first WAPI error; the import polls each CSV job until it finishes and
#    reports failed lines.
cd ../..
scripts/export-grid-data.sh --gm-vip 10.64.8.47 --out ./csv
ADMIN_PASSWORD='<newpw>' scripts/import-grid-data.sh --gm-vip "$NEW_GM" --in ./csv --operation MERGE

# 6. Re-register licenses (new hardware IDs) via phase-2.
ADMIN_PASSWORD='<newpw>' scripts/collect-license-artifacts.sh --gm-vip "$NEW_GM" \
  > stacks/grid-objects/licenses-todo.csv
#    ... register at support.infoblox.com, fill licenses.auto.tfvars ...
cd stacks/grid-objects && terraform init && terraform apply -parallelism=1

# 7. Cut traffic over behind protocol redundancy (repoint resolvers / anycast /
#    DHCP failover to the Proxmox members), soak, then decommission VMware.
```

## Runbook: extend-then-shrink (no data export)

1. Join clean Proxmox members into the **existing** VMware-hosted grid
   (`stacks/migration` or `modules/proxmox/grid_node`, pointing
   `gridmaster_ip_addr` at the current GM). Data replicates automatically.
2. Move DNS/DHCP service to the Proxmox members (repoint clients / anycast /
   DHCP failover), then soak.
3. Migrate the GM/GMC last: promote a Proxmox-hosted GMC, or add a Proxmox HA GM
   pair and retire the VMware GM.
4. Remove the VMware members from the grid, then delete the VMs.

## Rollback

- **Extend-then-shrink:** the source members are still in the grid until step 4,
  so repoint traffic back and remove the new members.
- **New-grid reload:** the source grid is untouched (both export scripts are
  read-only). Repoint traffic back to it and discard the replacement grid.

## What is NOT supported / gotchas

- **In-place VM conversion of vNIOS.** Never. (See "the one rule.")
- **Mixing static and FLEX** in one grid: pick one (default is static).
- **CSV import ordering** matters: networks before ranges/fixed addresses, zones
  before records. `export-grid-data.sh` numbers the files so
  `import-grid-data.sh` replays them in dependency order.
- **WAPI serializes.** The import script polls one job at a time; don't
  parallelize it.
- **DNSSEC / signed zones** and other GM-signed material may need re-signing on
  the new grid. CSV carries records, not all signing state.

## Related

- [`grid-template-schema.md`](grid-template-schema.md) — the template format.
- [`stacks/migration/README.md`](../stacks/migration/README.md) — the provisioning stack.
- [`anycast-dns.md`](anycast-dns.md), [`upgrade-orchestration.md`](upgrade-orchestration.md),
  [`backup-automation.md`](backup-automation.md), [`license-registration.md`](license-registration.md).
