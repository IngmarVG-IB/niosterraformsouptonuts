# stacks/migration

Template-driven provisioning of a **replacement grid** for a platform
migration (e.g. VMware → Proxmox). This is the Terraform half of the workflow
in [`docs/platform-migration.md`](../../docs/platform-migration.md); the data
half is the CSV export/import scripts. Read the runbook first — it explains
*why* a migration is always a clean redeploy, never a VM conversion.

## What it does

1. Reads a **grid template** ([`docs/grid-template-schema.md`](../../docs/grid-template-schema.md)) —
   a platform-agnostic YAML describing every member of the replacement grid.
2. Stands up **one clean, net-new vNIOS VM per member** on the target platform
   (Proxmox today), each contract-compliant with
   [`docs/grid_node_contract.md`](../../docs/grid_node_contract.md).
3. Emits the GM contact IP + generated secrets so you can form the grid and
   then restore data into it.

It never touches, reads, or converts the source grid. Topology lives here
(Terraform); data is carried across separately by the CSV scripts — the same
infra-vs-config split as phase-1/phase-2 elsewhere in the repo.

Before provisioning, the stack runs the **any-to-any compatibility gate**
([`modules/migration_compat`](../../modules/migration_compat/)) against the
template's `target.platform`, so an apply can't build a topology the target
can't host. To check other targets without provisioning, use the provider-free
[`examples/migration-preflight`](../../examples/migration-preflight/). Matrix +
fixes: [`docs/migration-compatibility.md`](../../docs/migration-compatibility.md).

## Flow

```bash
# 0. One-time Proxmox prep (per host): upload the vNIOS qcow2, qm importdisk,
#    mark it a template, enable "snippets" content on the storage pool.
#    (Same prerequisites as modules/proxmox/pop — see that module's README.)

# The scripts read the admin password from ADMIN_PASSWORD (or NIOS_PASSWORD),
# not the command line, and verify TLS by default: set NIOS_CA_CERT (or pass
# --cacert), NIOS_TLS_PINNED_PUBKEY, or NIOS_TLS_INSECURE=true for a fresh grid
# on its self-signed certificate.

# 1. Generate a template from the SOURCE grid, then edit it.
export ADMIN_PASSWORD='SourcePw!'
../../scripts/export-grid-template.sh \
  --gm-vip 10.64.8.47 \
  --target-platform proxmox > grid-template.yaml
$EDITOR grid-template.yaml     # set Proxmox placement; optionally use test IPs first

# 2. Wire up the provider + backend.
cp providers.tf.example providers.tf   && $EDITOR providers.tf
cp backend.tf.example   backend.tf     && $EDITOR backend.tf   # optional; local state is fine

# 3. Provision the replacement grid.
terraform init
terraform apply

# 4. Read the secrets + GM contact IP for the next steps.
terraform output -raw _admin_password
terraform output -raw _grid_shared_secret
terraform output gm_contact_ip

# 5. Form the grid (pair the HA GM in the NIOS GUI; confirm members joined),
#    then restore data:
../../scripts/export-grid-data.sh --gm-vip 10.64.8.47 --out ./csv
ADMIN_PASSWORD='<newpw>' ../../scripts/import-grid-data.sh --gm-vip <new-gm-vip> --in ./csv
```

## Inputs

| Variable             | Default             | Purpose |
|----------------------|---------------------|---------|
| `grid_template_path` | `grid-template.yaml`| Path to the edited template. |
| `admin_password`     | `""` (auto-gen)     | Initial admin password for every node. Don't reuse the source grid's. |
| `grid_shared_secret` | `""` (auto-gen)     | Join token / HA pairing secret for the replacement grid. |
| `only_roles`         | `[]` (all)          | Build only the members with these roles. `stacks/upgrade-lab` uses `["gm"]` to bring up the Grid Master alone before a backup restore. |

## Outputs

`node_ips`, `vm_ids`, `gm_contact_ip`, `primary_gm`, and the sensitive
`_admin_password` / `_grid_shared_secret`.

## Retargeting another platform

The stack targets Proxmox because that's the common VMware-exit case, but the
template is platform-agnostic and every `grid_node` module shares one contract.
To target KVM / VMware / AWS instead:

1. Change `source` on the `module "node"` block in `main.tf` to
   `../../modules/<platform>/grid_node`.
2. Swap the **placement** inputs (`node_name`/`storage_pool`/`bridge_*` are
   Proxmox-shaped) for that platform's equivalents from the contract doc —
   e.g. VMware wants `datacenter`/`cluster`/`datastore`/`network_*`, KVM wants
   `storage_pool`/`base_volume_id`/`network_*`. Read them from a
   `target.<platform>:` block you add to the template.
3. The **contract** inputs (`name`/`role`/`model`/`ha_enabled`/`*_ipv4_cidr`/
   `admin_password`/`grid_shared_secret`/`gridmaster_ip_addr`) stay identical.

The `terraform_data.validation` precondition hard-stops any `target.platform`
other than `proxmox` so you can't accidentally apply a mismatched template.

## Notes

- **Licenses re-register on redeploy.** New VMs = new hardware IDs. Static
  per-member licenses must be re-registered at support.infoblox.com against the
  new IDs (`../../scripts/collect-license-artifacts.sh` → phase-2
  `stacks/grid-objects`). FLEX is grid-wide and reactivates without per-member
  IDs. See [`docs/license-registration.md`](../../docs/license-registration.md).
- **HA GM pair placement.** Keep both HA peers on the same Proxmox node
  (`target.node_name`) for VRRP L2 adjacency; put the GMC on a different node.
  Same rule as `modules/proxmox/pop`.
- **State isolation.** Give this stack its own backend key; don't share state
  with the source grid or the target env root.
