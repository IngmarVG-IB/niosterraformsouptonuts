# stacks/upgrade-lab

A downscaled lab copy of a production grid, built from its backup, to rehearse
an upgrade on: a Grid Master with the whole production database and a handful
of members, not one VM per production member. This is the Terraform part of the workflow in
[`docs/upgrade-rehearsal.md`](../../docs/upgrade-rehearsal.md); read that
runbook first. It says what the rehearsal covers, what has and has not been run
on real appliances, and why the lab network must be isolated.

## What it does

It wraps [`stacks/migration`](../migration/), which builds one clean vNIOS VM
per member of a grid template, and adds what a lab needs:

- **A staged build.** `stage = "gm"` (default) builds the Grid Master only.
  After [`scripts/lab-restore-backup.sh`](../../scripts/lab-restore-backup.sh)
  has restored the backup onto it, `stage = "members"` builds the members,
  which join. The restore replaces the grid name, the shared secret and the
  admin accounts, so a member that joined before it would be cut off.
- **Lab rules**, checked at plan time: the isolation is confirmed, one
  standalone Grid Master, no HA members, one flat lab subnet, every member
  names its host name in the backup, and the template names the backup's
  release.
- **The lab plan** (`lab_plan` output): what the restore script needs to give
  the restored member objects their lab addresses.

The platform is the one `stacks/migration` targets: Proxmox today, others by
swapping the module source there.

## Flow

```bash
# 0. Before the backup comes to the lab: remove the Infoblox Portal join token.
../../scripts/lab-sanitize-backup.sh --in prod.bak        # writes prod.lab.bak

# 1. The lab template, from the backup (never from the live grid). Default: a
#    sample of 5 nodes; --max-nodes and --include change it.
../../scripts/lab-template-from-backup.sh --backup ~/lab/prod.lab.bak \
  --lab-cidr 10.250.0.0/24 > grid-template.yaml
$EDITOR grid-template.yaml             # placement on the ISOLATED lab bridge

# 2. The Grid Master.
cp providers.tf.example providers.tf && $EDITOR providers.tf
terraform init
terraform apply -var lab_network_is_isolated=true

# 3. Restore and prepare (see the runbook for the environment variables).
../../scripts/lab-restore-backup.sh --backup ~/lab/prod.lab.bak --confirm-isolated --out-dir ~/lab

# 4. The members.
terraform apply -var lab_network_is_isolated=true -var stage=members

# 5. Tourniquet, with the inventory step 3 wrote. Then:
terraform destroy -var lab_network_is_isolated=true
```

## Inputs

| Variable | Default | Purpose |
|----------|---------|---------|
| `lab_network_is_isolated` | none | Must be `true`. Your confirmation that the lab network has no route to production and shares no L2 segment with it. |
| `stage` | `"gm"` | `"gm"`: the Grid Master only. `"members"`: every member in the template. |
| `grid_template_path` | `grid-template.yaml` | The lab template. |
| `admin_password` | `""` (generated) | Admin password of the lab nodes as they boot. On the Grid Master it is valid until the restore. |
| `grid_shared_secret` | `""` (generated) | The secret the lab members join with. The restore script sets it on the restored grid. |
| `tourniquet_grid_name` | `upgrade-lab` | The lab grid's name in the Tourniquet inventory. |

## Outputs

`gm_ip`, `node_ips`, `stage`, `lab_plan`, and the sensitive `_admin_password`
and `_grid_shared_secret`.

`lab_plan` is computed from the template. After you edit the template, update
it without building anything:

```bash
terraform apply -refresh-only -var lab_network_is_isolated=true
```

The restore script refuses a plan that is older than the template file.

## Notes

- **State.** Give the lab its own state, never one shared with production or a
  migration. It holds the lab admin password and shared secret.
- **Never go back to `stage = "gm"`** once the members exist, unless you mean to
  delete them: that stage builds the Grid Master only.
- **Licenses.** Lab nodes boot on 60-day temporary licenses. A lab is meant to
  be destroyed long before that.
- **The backup file** stays outside the repository. `.gitignore` covers `*.bak`
  and the files the restore script writes, but a backup belongs with production
  data, not in a working tree.
