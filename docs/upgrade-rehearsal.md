# Upgrade rehearsal: a downscaled lab copy of production, built from its backup

Before you upgrade a production grid, run the same upgrade on a copy of it. This
workflow builds that copy from one file, a Grid backup:

0. `scripts/lab-sanitize-backup.sh` makes a copy of the backup without the
   Infoblox Portal join token, so the lab can never register in the production
   Portal account.
1. `scripts/lab-template-from-backup.sh` reads the backup and writes a lab grid
   template: a handful of nodes that stand for the whole grid.
2. `stacks/upgrade-lab` builds a lab Grid Master.
3. `scripts/lab-restore-backup.sh` restores the sanitized backup onto it and
   prepares the restored grid for the lab.
4. `stacks/upgrade-lab` builds the lab members, which join.
5. [Tourniquet](https://tourniquet.route2uddi.com) assesses the lab grid and
   runs the upgrade.

The production grid is never contacted. Everything the lab needs is in the
backup.

**The lab is downscaled by default.** Nobody wants one lab VM per production
member. The lab Grid Master holds the whole production database, and by default
four more nodes join it: one Grid Master Candidate and one member of each kind
(DNS, DHCP, DNS and DHCP, and so on). Every other member exists in the lab grid
as an offline member. A grid of 60 members becomes a lab of 5 VMs; you choose
the number.

## Status: what has been run

Read this before you rely on it.

| Part | Run on |
|------|--------|
| Template from a backup | Tourniquet's own test backups, through the real `tourniquet backup dump` |
| `stacks/upgrade-lab`, both stages | `terraform validate` and `terraform plan` against generated templates; never applied |
| Backup sanitizer | a synthetic backup with a Grid token, a member override and a legacy access key: only those properties change, every other file in the archive is byte-identical, and Tourniquet reads the result. **Not yet restored on an appliance** |
| Restore script: the join-token guard, upload, `restoredatabase`, the wait, the single login, the Portal cleanup and the other fix-ups, the Tourniquet inventory | a mock Grid Master. The calls and fields match the WAPI schemas of NIOS 8.6.5, 9.0.8 and 9.1.0 and Infoblox's documented restore sequence |
| A restore onto a real lab Grid Master, members joining after it, the upgrade | **not yet run on an appliance** |

The open questions a first real run answers are listed under
[Not verified yet](#not-verified-yet). Until then, treat a failure in steps 3
and 4 as a finding about this workflow, not about your grid.

## A lab restore is not a production restore

Restoring a backup to replace a Grid Master, to recover from a failure or to
migrate a grid brings production back: everything in the backup should work
again. A lab restore wants the opposite for everything that points outside the
grid. The same file, restored the same way, is wrong in the lab:

| In the backup | Production restore or migration | Lab restore |
|---------------|--------------------------------|-------------|
| Infoblox Portal join token (Grid and member overrides), Cloud Grid Management, Infoblox IQ | Keep: the grid reconnects to its Portal account | **Remove before the restore.** With it, lab nodes running DNS Forwarding Proxy or carrying services deployed from the Portal (NIOS Grid Connector among them) register as hosts in the production account as soon as they reach the internet |
| Grid Master address | Usually overwrite from the backup | Retain the lab address |
| Grid shared secret | Keep | Replace with a lab secret |
| Member addresses | Keep | Lab addresses, for the members that get a lab VM |
| Admin accounts, remote authentication | Keep | Kept as they are: log in with a local superuser, remote authentication is out of reach |
| Scheduled backups, discovery and cloud jobs, Microsoft server sync, notifications, zone transfer targets | Keep | Kept as they are in the database, and cut off by isolating the lab |
| Licenses | Re-register for new hardware | Temporary licenses; never register lab hardware for production |

The scripts here do the lab column. **Never restore a sanitized backup in
production**, and never use `lab-restore-backup.sh` for a real recovery: use
Grid Manager's Restore, or the migration workflow in
[`platform-migration.md`](platform-migration.md).

### The join token

A backup holds the join token of the Grid and of every member that overrides
it. Anyone who restores that backup on a grid with a way to the internet joins
the customer's Portal account with it: the unexpected host that then shows up
in the Portal is a lab VM. The token is a credential, so treat a backup that
holds it like one.

Three layers, each independent of the others:

1. **Sanitize the file.** `scripts/lab-sanitize-backup.sh` writes a copy of
   the backup in which every join token and the legacy per-node access key are
   empty, the member switches for an own token are off, and Cloud Grid
   Management and Infoblox IQ are off. Those two go with the token: both depend
   on it, and NIOS refuses to remove the token while Cloud Grid Management is
   on. Nothing else in the archive changes. Do this where the
   backup is taken, so the token never travels to the lab.
2. **The restore refuses an unsanitized backup.** `lab-restore-backup.sh`
   checks the file first and stops before it sends anything.
3. **The restore checks the grid afterwards.** Right after its first login it
   reads the Portal settings over WAPI and, if a token or Cloud Grid Management
   is still there, removes both in one write, before any other change.

And the lab has no way to the internet, which makes all three a precaution.
If a lab host does appear in the Portal, revoke the join token there; revoking
stops new hosts and does not disconnect the ones already registered, so remove
the lab host as well.

```bash
scripts/lab-sanitize-backup.sh --check prod.bak     # exit 10: it holds a join token
scripts/lab-sanitize-backup.sh --in prod.bak        # writes prod.lab.bak; prod.bak is untouched
```

```
prod.bak -> prod.lab.bak
  cluster Corp Grid              csp_join_token: emptied
  cluster Corp Grid              enable_federation: turned off
  virtual_node ns1.example.com   use_csp_join_token: turned off
  virtual_node ns1.example.com   csp_join_token: emptied
```

The values are never printed. If a removed value also occurs in another file
of the archive, the script writes nothing and exits 12.

## What the rehearsal covers

- **The data migration on your real database.** The lab Grid Master holds
  production's database, so the upgrade test and the Grid Master's own upgrade
  convert your zones, networks, leases and settings, not an empty grid's.
- **The procedure.** Tourniquet's pre-checks, acknowledgements, the image, the
  order, and how long each part takes.
- **Member upgrades**, on one member of each kind: the members that have a
  lab VM join the restored grid and are upgraded for real.

What it does not cover:

- **HA pairs.** The lab Grid Master is one node, also when production runs an
  HA Grid Master, and HA members are not built: they stay offline in the lab.
  Failovers during the upgrade are not rehearsed.
- **Hotfixes.** A backup does not carry them. The lab starts on the plain
  release unless you apply the same hotfixes there first.
- **Hardware and traffic.** Lab nodes are vNIOS VMs with lab addresses and no
  clients.
- **Members without a lab VM**, which in a downscaled lab is most of them.
  They are offline in the lab grid and are declared offline to Tourniquet.
- **The Grid Master's change after the last member, for a target of 9.0.9.**
  A release with the new signing built in keeps its Grid Master on the
  previous encryption until every member runs the release. In a downscaled
  lab that never happens, so the lab stays in that mixed state and the switch
  production makes at the end is not rehearsed (see
  [Step 5](#step-5-the-upgrade)).

## The one rule: isolate the lab

After the restore the lab grid *is* production as far as its configuration
goes. If it can reach production's network it acts on that configuration:

- DNS members send notifies and zone transfers to production's external
  secondaries, and dynamic updates to its DNS servers;
- DHCP members answer relayed requests and talk to failover peers;
- the Grid Master runs the scheduled backup to production's backup server,
  vDiscovery and cloud jobs with production's credentials, Microsoft server
  synchronization, Network Insight discovery;
- it sends SNMP traps, syslog and e-mail to production's monitoring, with every
  member it cannot reach reported as down;
- it connects to the Infoblox Portal and other integrations as production.

So the lab network must have **no route to production, no shared L2 segment
and no way to the internet**: a bridge with no uplink, a VLAN that exists
nowhere else. This is a control you provide. The tooling only asks you to confirm it, twice:
`lab_network_is_isolated = true` on the stack and `--confirm-isolated` on the
restore.

Put one jump host on the lab network. It runs Tourniquet and the scripts, holds
the lab gateway address, and can serve NTP to the lab.

## Prerequisites

- **A Grid backup of production** (Grid Manager > Backup > Manual Backup, or a
  scheduled backup file). It holds the whole configuration and password
  hashes: treat it like production data and keep it out of version control.
- **That backup, sanitized** with `scripts/lab-sanitize-backup.sh`. Only the
  sanitized copy goes to the lab.
- **A local superuser of production**, name and password. After the restore the
  lab grid has production's admin accounts and nothing else. Remote
  authentication (AD, RADIUS, TACACS+, SAML) cannot work in an isolated lab.
- **A vNIOS image of the backup's release.** NIOS restores a backup onto the
  same release (or a later one with a supported upgrade path), and a rehearsal
  has to start where production is. On Proxmox this is the template VM; see
  `modules/proxmox/pop/README.md` for the one-time preparation.
- **The signing security hotfix, if production has it.** A backup taken after
  that hotfix was activated cannot be restored on a grid without it
  (KB 000013019). Apply the hotfix to the fresh lab Grid Master before the
  restore; Tourniquet does that.
- **Tourniquet** on the jump host (<https://tourniquet.route2uddi.com>), plus
  `terraform`, `jq`, `curl` 7.76 or later and `python3`. A rehearsal of an
  upgrade to 9.0.9 needs a Tourniquet release after 0.2.22 (see
  [Step 5](#step-5-the-upgrade)).
- **A lab Grid Master model that holds production's database.** The generated
  template shows the object count of the backup. On a model with a smaller
  database capacity the restore can finish and still leave services that do
  not start, which looks like an upgrade problem and is not one.
- **A lab Grid Master with 32 GB of memory or more** (IB-V926 and up).
  Tourniquet's upgrade guide records that no upload path took a 9.x image on a
  smaller Grid Master.

## Runbook

All commands run on the jump host, from the repository root.

```bash
TARGET=9.1.0

# 0. Where the backup was taken, NOT in the lab: remove the Infoblox Portal
#    join token. Only the sanitized copy travels to the lab.
scripts/lab-sanitize-backup.sh --in prod-2026-12-17.bak     # writes prod-2026-12-17.lab.bak
BACKUP=~/lab/prod-2026-12-17.lab.bak    # outside the repository

#    Optional, before building anything: what the backup itself says about
#    this upgrade (the path, blockers, what to confirm on the live grid).
tourniquet backup upgrade --to "$TARGET" "$BACKUP"

# 1. The lab template. Default: a downscaled lab of 5 nodes (the Grid Master,
#    one Grid Master Candidate, one member of each service profile).
#    --max-nodes N changes the size; --include REGEX adds members by host name.
scripts/lab-template-from-backup.sh --backup "$BACKUP" \
  --lab-cidr 10.250.0.0/24 > stacks/upgrade-lab/grid-template.yaml
$EDITOR stacks/upgrade-lab/grid-template.yaml   # placement: node, storage, the ISOLATED bridge, template VM

# 2. The lab Grid Master.
cd stacks/upgrade-lab
cp providers.tf.example providers.tf && $EDITOR providers.tf
terraform init
terraform apply -var lab_network_is_isolated=true
cd ../..
#    Wait until Grid Manager answers on the address `terraform output gm_ip` shows.

# 3. Restore the backup and prepare the restored grid for the lab.
export LAB_ADMIN_PASSWORD="$(terraform -chdir=stacks/upgrade-lab output -raw _admin_password)"
export GRID_SHARED_SECRET="$(terraform -chdir=stacks/upgrade-lab output -raw _grid_shared_secret)"
export RESTORED_ADMIN_USER=admin                 # a LOCAL superuser of production
read -rs RESTORED_ADMIN_PASSWORD && export RESTORED_ADMIN_PASSWORD
export NIOS_TLS_INSECURE=true                    # the lab Grid Master is on its self-signed certificate
scripts/lab-restore-backup.sh --backup "$BACKUP" --confirm-isolated --dry-run   # what it will send
scripts/lab-restore-backup.sh --backup "$BACKUP" --confirm-isolated --out-dir ~/lab

# 4. The members. They boot with their lab address and join the restored grid.
terraform -chdir=stacks/upgrade-lab apply -var lab_network_is_isolated=true -var stage=members

# 5. Tourniquet: check access, assess, rehearse.
export LAB_IB_USER="$RESTORED_ADMIN_USER" LAB_IB_PASSWORD="$RESTORED_ADMIN_PASSWORD"
INV=~/lab/tourniquet-lab.yaml
tourniquet access check --inventory "$INV" --grid upgrade-lab
tourniquet assess --upgrade-to "$TARGET" --inventory "$INV" --grid upgrade-lab
tourniquet upgrade --to "$TARGET" --dry-run --inventory "$INV" --grid upgrade-lab \
  --image-sha256 <the SHA-256 from the download portal>
#    The dry run names every acknowledgement. --ack-all-shown gives them all, the members left out included,
#    except the lab declaration's own key, which is named (only a 9.0.9 target asks for it).
tourniquet upgrade --to "$TARGET" --inventory "$INV" --grid upgrade-lab \
  --image-sha256 <the SHA-256 from the download portal> \
  --ack-all-shown --ack "$(cat ~/lab/lab-grid-ack.txt)"

# 6. Throw the lab away.
terraform -chdir=stacks/upgrade-lab destroy -var lab_network_is_isolated=true
```

### Step 1: which members get a lab VM

The generator picks a sample, and prints it:

```
lab template: 5 of 59 members get a lab VM in 10.250.0.0/24 (gateway 10.250.0.1); 54 stay offline.
  gm               gm.corp.example.com
  gmc-dr           gmc-dr.corp.example.com  (the lab's Grid Master Candidate (production has 1 more))
  dd00             dd00.corp.example.com  (stands for 30 members running dhcp + dns)
  ns00             ns00.corp.example.com  (stands for 12 members running dns)
  dh04             dh04.corp.example.com  (stands for 8 members running dhcp)
  not sampled: dhcp + dhcpv6: all 3 members are HA pairs, none buildable
  not sampled: no services: 2 members, no room in --max-nodes 5
```

| Option | Lab |
|--------|-----|
| `--members sample` (default) | The Grid Master, one standalone Grid Master Candidate, then one member per service profile, the profile most members share first, until `--max-nodes` (default 5) is reached |
| `--max-nodes N` | Size of the sample, the Grid Master included |
| `--include REGEX` | Also build these members. Inside a profile, a member that matches is picked instead of the first one, so this is also how you choose *which* DNS member stands for the others |
| `--members gm` | The Grid Master only: the data migration and nothing else. One VM |
| `--members all` | Every standalone member except reporting. Rarely what you want |

The sample goes by enabled services. If two members run the same services but
differ in a way that matters to you (a site with anycast, the member that
serves the big DHCP ranges, the one on the oldest hardware), add the second one
with `--include`.

The template is the last word. A member in `members:` gets a VM; every other
member of the backup is listed below it as a comment, with a lab address already
reserved, and stays offline in the lab. To build one later:

```bash
$EDITOR stacks/upgrade-lab/grid-template.yaml          # uncomment the member
terraform -chdir=stacks/upgrade-lab apply -refresh-only -var lab_network_is_isolated=true   # recompute the lab plan; builds nothing
scripts/lab-restore-backup.sh --skip-restore --confirm-isolated --out-dir ~/lab             # its member object gets the lab address
terraform -chdir=stacks/upgrade-lab apply -var lab_network_is_isolated=true -var stage=members
```

A lab VM is the size of its model: an IB-V926 is 8 vCPU and 32 GB, so the
default lab of 5 nodes with an IB-V1516 Grid Master needs 48 vCPU and 192 GB.

Defaults for sizing: the Grid Master keeps production's model when that is a
vNIOS model, otherwise IB-V1516 (`--gm-model`); every other node is an IB-V926
(`--member-model`). The header of the generated template shows the database
object count; pick a Grid Master model that holds it.

### Step 3: what the restore does

`scripts/lab-restore-backup.sh` first checks the file for a join token and stops
if it finds one (see [The join token](#the-join-token)). Then it uploads the
backup and calls WAPI `fileop restoredatabase` with `mode: FORCED` and `keep_grid_ip: true`. That is
Grid Manager's **Force Restore from Different Grid** with **Retain Current Grid
Master IP Settings**, the documented way to restore a backup on a different
appliance. The Grid Master restarts.

It then logs in once with the production superuser and changes the lab copy in
five ways, each a single WAPI write that it reports:

| Change | Why |
|--------|-----|
| A join token or Cloud Grid Management still on the restored grid is removed | the second line behind the sanitizer; with a sanitized backup there is nothing to do |
| The grid shared secret becomes the lab's | the lab members join with it; production's secret stays out of the lab VMs |
| Remote console access is turned on | Tourniquet reads every node's own CLI over SSH (`--no-remote-console` leaves it as the backup has it) |
| Every member with a lab VM gets its lab LAN1 address | a node joins as the member whose address it has |
| A Grid Master Candidate without a lab VM loses its candidate flag | Tourniquet never leaves an offline candidate out of an upgrade (`--keep-candidates` leaves it) |

These are the differences between the lab copy and production, together with the
Grid Master's own address and the temporary licenses. Everything else is as the
backup has it.

It writes four files to `--out-dir`:

- `tourniquet-lab.yaml`: a Tourniquet inventory for the lab grid, with every
  member that has no lab VM under `offline_members`;
- `lab-offline-members.txt`: those members, one per line;
- `lab-grid-ack.txt`: the acknowledgement key of the lab declaration,
  `lab-grid-<the grid's name>-<6 hex digits>` as Tourniquet's plan prints it,
  for `--ack` on an upgrade to 9.0.9;
- `lab-hotfix-acks.txt`: the `excluded-offline-<member>` keys, comma-separated,
  that a **hotfix** applied in the lab asks for, one per member left out. An
  upgrade does not use them: its own member keys come with `--ack-all-shown`.

If a fix-up fails the script says which, goes on with the rest and exits 1. Fix
the cause and run it again with `--skip-restore`: it only repeats what is not
done yet.

**Logins.** The script never retries a rejected login. NIOS 9.0.9 and later lock
a local admin for good after 5 failed logins. While it waits for the Grid Master
to restart it sends no credentials at all.

### Step 5: the upgrade

Tourniquet's own documentation is the reference for the run: the image and its
SHA-256, the acknowledgements, a planned upgrade with groups, pause and revert.
Two things are specific to the lab:

- **The image upload.** Upload the image in Grid Manager on the lab Grid Master
  and let the run adopt it, as Tourniquet's upgrade guide recommends for 9.x
  images.
- **Members without a lab VM** are declared offline in the inventory, and each
  has its own acknowledgement in the plan. For an upgrade `--ack-all-shown`
  gives them with the plan's other keys; the dry run lists every one. The run
  then ends "completed with exclusions" (exit 22), which is the expected
  result in a downscaled lab.
- **A target of 9.0.9 needs the lab declaration.** For a release that carries
  the new signing itself (9.0.9 in Tourniquet's catalog), Tourniquet refuses
  members declared offline: a member left out keeps the Grid Master in mixed
  encryption. In production that is the right rule. A downscaled lab leaves
  most members offline on purpose, so Tourniquet lets a grid be declared a
  lab: `lab: true` on the grid in the inventory, `--lab-grid`, or in
  Tourniquet's app the "This Grid is a lab" box that the Review step offers
  under the offline members. The upgrade then runs, and the plan and the run
  carry a notice that the lab stays in mixed encryption and that the Grid
  Master's own change after the last member is not rehearsed. The declaration has its own acknowledgement,
  `lab-grid-<the grid's name>-<6 hex digits>`, which `--ack-all-shown` and
  `--yes` never give:
  name it with `--ack` (`lab-grid-ack.txt` holds it; in the app, type the
  grid's name next to the box). `lab-restore-backup.sh` writes `lab: true` into
  `tourniquet-lab.yaml` when the Tourniquet on the jump host accepts the key,
  and says so in its summary. The lab declaration comes with the first
  Tourniquet release after 0.2.22; 0.2.22 and earlier refuse the upgrade to
  9.0.9 in a downscaled lab. Targets of 9.1.0 and 9.2.0 need no declaration
  and work with any release. Never copy `lab: true` to a production
  inventory.

### What to take back to production

- The pre-check results and every acknowledgement the plan asked for.
- How long the upload, the distribution, the test and each upgrade took.
- Anything that failed, and what fixed it.
- Tourniquet's change record of the lab run, as the worked example for the
  production change.

## An HA Grid Master in production

The lab Grid Master is one node. Infoblox documents one limit for that:
"You cannot restore a backup from a HA Grid Master to a single node Grid Master,
if the HA Grid Master has specific HA passive configuration."

After the restore the script reads the Grid Master's member object. If it still
shows an HA pair (one node present, one missing) the script says so and exits 1,
because Tourniquet's pre-checks stop on an HA pair that is not healthy. What the
restored Grid Master looks like in that case, and the cleanest way to make it a
single node in the lab, is one of the things a first real run has to show.

## Not verified yet

A first run on real appliances has to answer these. Each is reported by the
scripts when it goes wrong, so a failure names itself.

1. Does a forced restore with retained Grid Master IP settings leave a single
   node Grid Master when the backup is from an HA Grid Master?
2. Does NIOS accept the lab LAN1 address on a member object that is offline, and
   does a fresh vNIOS node with that address then join as that member when the
   member object was a physical appliance or another model?
3. Do the temporary licenses of the lab nodes cover what the restored
   configuration needs for the upgrade to run?
4. Does the member join from first-boot user data work after the restore, or
   does it need the explicit join (`POST grid?_function=join` on the member's
   own WAPI with the grid name, the Grid Master address and the lab secret)?
5. Does NIOS restore a backup whose `onedb.xml` was rewritten by the sanitizer?
   The archive is otherwise unchanged, but this has not been restored on an
   appliance.
6. Does the sanitizer know every place a release keeps the token? It works by
   property name: `csp_join_token` and anything ending in `join_token`, the
   `use_...join_token` switches, `csp_access_key`, and the Cloud Grid
   Management and Infoblox IQ switches by the names known to it. Run
   `--check` on the result, and read the restore's "Infoblox Portal" lines: if
   the restored grid still had a token, the sanitizer missed one.

## Troubleshooting

| Symptom | Cause and fix |
|---------|---------------|
| `the lab Grid Master rejected admin (HTTP 401)` | The restore already ran, so the lab password is gone. Run again with `--skip-restore`. |
| `the restored grid rejected <user> (HTTP 401)` | Not a local superuser of production, or the wrong password. Fix `RESTORED_ADMIN_USER` / `RESTORED_ADMIN_PASSWORD` and run with `--skip-restore`. It is not retried by itself, so count your own attempts. |
| `the lab Grid Master runs X, the backup is Y` | The vNIOS image is not the backup's release. Rebuild the Grid Master from the right image. |
| `this backup still holds an Infoblox Portal join token` | The file was not sanitized. Run `scripts/lab-sanitize-backup.sh --in <backup>` and restore the `.lab.bak` copy. |
| `a removed value is also stored outside onedb.xml` | The backup carries the token in another file of the archive, which the sanitizer does not rewrite. No copy was written. Restore only in a lab with no way to the internet (`--allow-join-token`); the restore then removes the token from the grid over WAPI. |
| `Infoblox Portal: could not remove the Grid join token` | NIOS's own message follows. One cause: Infoblox IQ is on, and Cloud Grid Management cannot be turned off while it is. In Grid Manager: Grid Properties > Infoblox Portal Configuration, turn off Infoblox IQ, then Cloud Grid Management, then remove the token; then run again with `--skip-restore`. |
| A lab host shows up in the Infoblox Portal | The lab had a way out and a token. Shut the lab VM down, revoke the join token in the Portal, remove the host there, and create a new token for production. |
| `fileop restoredatabase was refused` | NIOS's own message follows. A backup taken after the signing security hotfix needs the hotfix on the lab Grid Master first. |
| A member's VM is up but the member stays offline | Check, in this order: its member object has the lab address (step 3 output), the node runs the Grid Master's release, the shared secret fix-up succeeded, the node can reach the Grid Master on the lab bridge (UDP 1194 and 2114). |
| Tourniquet stops on a member that is offline | It has no lab VM and is not in `offline_members`. Run step 3 again with `--skip-restore` to rewrite the inventory. |
| Tourniquet cannot open a node's CLI | Remote console access is off (`--no-remote-console` was used), or the node only accepts key logins. See Tourniquet's access guide. |

## Related

- [`stacks/upgrade-lab/README.md`](../stacks/upgrade-lab/README.md): the stack's
  inputs and outputs.
- [`grid-template-schema.md`](grid-template-schema.md): the template format.
- [`upgrade-orchestration.md`](upgrade-orchestration.md): upgrade groups, paths
  and image choice.
- [`backup-automation.md`](backup-automation.md): scheduled backups, the file
  this workflow starts from.
- [`platform-migration.md`](platform-migration.md): the same template-driven
  build, used to replace a grid instead of copying it.
- Infoblox: [Revoking Join Tokens](https://docs.infoblox.com/space/BloxOneInfrastructure/87556685/Revoking+Join+Tokens).
- Infoblox: [Backing Up and Restoring Configuration Files](https://docs.infoblox.com/space/niosupgrade/1321074738/Backing+Up+and+Restoring+Configuration+Files).
