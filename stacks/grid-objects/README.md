# stacks/grid-objects

Phase-2 Terraform stack: runs **after** a per-POP phase-1 stack brings up the infra and the
Grid forms on `temp_license`. Owns:

- `Terraform Internal ID` extensible-attribute bootstrap (`bootstrap.tf`)
- Permanent-license install (member + pool) via WAPI
- Network views, authoritative zones, IPv4 networks
- The grid's scheduled backup (`grid.scheduled_backup`, optionally including reporting data)
- Upgrade groups (`upgradegroup`)

State lives in its own S3 key — isolated from phase-1 so grid-config typos don't churn EC2.

## Provider: `infobloxopen/infoblox` — landmines we account for

Summary of the open issues and quirks that shaped this stack. Read before editing.

### 1. No first-class license resource exists

Neither v2 (v2.13.0, the last 2.x) nor v3 of `infobloxopen/terraform-provider-infoblox`
ships `infoblox_license`, `infoblox_member_license`, or `grid_license_pool` resources.
[Provider issue #191](https://github.com/infobloxopen/terraform-provider-infoblox/issues/191)
has tracked this since Jan 2022 with no movement. Other conspicuous absences:
`infoblox_member`, `infoblox_grid`, `ib_object` (generic).

**How we work around it:** `null_resource` + `local-exec` against WAPI, through the shared
helper `scripts/lib/wapi.sh`. Each license string is uploaded as a license file
(`fileop?_function=uploadinit`, then the upload) and installed with
`fileop?_function=update_licenses` and the upload token. NIOS matches the license to the
member it was issued for, so the map key in `member_licenses` is only a label. A rejected
license fails the apply with WAPI's error (for example "Invalid license"). There are no
`member` `install_license` or `grid:license_pool` `upload_license` functions in WAPI. The
`triggers` key on the license sha, so a replaced string re-runs the install.

### 2. Pin the provider to the v3 line

```hcl
infoblox = { source = "infobloxopen/infoblox", version = ">= 3.0.0, < 4.0.0" }
```

- **v3 is the unified NIOS + Universal DDI provider.** Resources take their NIOS
  attributes in a `nios = { ... }` block, and the provider block must select the backend
  (`provider "infoblox" { nios = {} }`, in `versions.tf`).
- **`3.0.0-beta` is excluded on purpose.** Pre-releases never satisfy `>=`. The beta cannot
  migrate v2 state (`Unable to Move Resource State`) and fails network creates on
  NIOS 9.2.0+. The first release that can run this stack is 3.0.0 GA (planned January 2027).
- **Ceiling at 4.0.0** — guard against the next breaking major.
- **Upgrading from v2:** see [Migrating from provider v2](#migrating-from-provider-v2).

### 3. WAPI version is fixed by the provider

v3 speaks WAPI 2.13.6, which NIOS 9.0.6 and later serve (including 9.1.x and 9.2.x), so
the v2 `WAPI_VERSION` setting is gone. The stack's own `local-exec` calls keep using
`/wapi/v2.12`, which NIOS 9.0.8 and later serve (checked on NIOS 9.2.0).

### 4. Run with `-parallelism=1`

```bash
terraform apply -parallelism=1
```

NIOS WAPI serializes at the grid-lock level. Concurrent writes produce spurious 500s and
half-written objects. Always constrain apply parallelism for this stack; wrap it in a
Makefile target if your humans are forgetful.

### 5. `Terraform Internal ID` extensible attribute

Since provider v2.6 (and in v3), every managed object gets stamped with a `Terraform Internal ID` EA
for drift tracking ([provider blog](https://www.infoblox.com/blog/company/whats-new-in-infoblox-terraform-provider-v2-6-guiding-to-infoblox-terraform-provider-v2-6-new-features/),
[docs](https://docs.infoblox.com/space/ipamdriverterraform/593692260/Management+of+Plug-In+Operations+with+Terraform+Internal+ID)).

Gotchas:

- If the grid does not have this EA defined, the provider's first apply fails with
  `unknown extensible attribute: Terraform Internal ID` ([#276](https://github.com/infobloxopen/terraform-provider-infoblox/issues/276)).
- If the EA is defined with a conflicting schema, imports break ([#425](https://github.com/infobloxopen/terraform-provider-infoblox/issues/425),
  [#473](https://github.com/infobloxopen/terraform-provider-infoblox/issues/473)).
- If anyone **modifies** the EA value on a resource manually, that resource stops being
  tracked by Terraform.

v3 also creates the EA itself at startup unless `manage_internal_id_ea = false`. We still
pre-create it in `bootstrap.tf` with the authoritative schema:
`type=STRING`, `flags=CR` (read-only), name `Terraform Internal ID`. The bootstrap is
idempotent — existing EA returns 400 "already exists" which we swallow.

### 6. Import behavior is rough — design phase-2 greenfield

Issues filed against v2 (not re-verified on v3):
- [#504](https://github.com/infobloxopen/terraform-provider-infoblox/issues/504) — DNS record import triggers update on next plan
- [#324](https://github.com/infobloxopen/terraform-provider-infoblox/issues/324) — importing one `ip_allocation` rewrites all of them
- [#313](https://github.com/infobloxopen/terraform-provider-infoblox/issues/313) — import with `enable_dns=false` broken

Implication: don't try to adopt an existing grid with this stack. Let phase-2 own
everything it creates from day zero. If you must adopt, plan per-resource import
recipes and accept a churning first apply.

### 7. Lesser caveats worth knowing

- v3 adds HTTP proxy support (`nios.proxy_url`); v2 had none ([#121](https://github.com/infobloxopen/terraform-provider-infoblox/issues/121)).
- CIDR-vs-IP ambiguity in A records ([#494](https://github.com/infobloxopen/terraform-provider-infoblox/issues/494)) — pass explicit IPs, not CIDR refs.
- `ipv4addr` not marked computed for dynamically allocated networks ([#496](https://github.com/infobloxopen/terraform-provider-infoblox/issues/496))
  — add `lifecycle { ignore_changes = [ipv4addr] }` if you see phantom plan drift.
- Default DNS view name on fresh grids is `default`, not `authoritative-view` ([#468](https://github.com/infobloxopen/terraform-provider-infoblox/issues/468))
  — we already use `default`.
- HA deploy resources for AWS/Azure requested but not shipped ([#364](https://github.com/infobloxopen/terraform-provider-infoblox/issues/364),
  [#371](https://github.com/infobloxopen/terraform-provider-infoblox/issues/371)).

### 8. Watch item: `infobloxopen/terraform-provider-nios`

v3 of `infobloxopen/infoblox` replaces both the legacy v2 provider and the NIOS provider
below, so new work should target v3. The notes are kept for history.

Infoblox ships a **second** provider —
[`terraform-provider-nios`](https://github.com/infobloxopen/terraform-provider-nios) —
built on a newer Go client (`infoblox-nios-go-client`). It advertises resource categories
(`GRID`, `ACL`, `DISCOVERY`, `NOTIFICATION`, `SMARTFOLDER`) the older provider lacks.

**As of 2026-06 (last review):**
- Now at **v2.0.0 (Apr 20, 2026)**, up from v1.1.0 (Dec 2025).
- v2.0.0 raised its NIOS floor to **≥ 9.1.0** (v1.x required 9.0.6). This stack targets
  9.0.8, so a migration would also require bumping the grid baseline.
- `grid_member`, `grid_extensibleattributedef`, and `grid_upgradegroup` now exist — these
  could eventually replace the `bootstrap.tf` EA glue and the upgrade-group automation.
- **Still no first-class license resource** in either provider (no `grid_license*` in nios
  `docs/resources`; infoblox issue #191 unmoved). The curl glue in `main.tf` stays until
  that lands.
- Infoblox earned [Terraform Partner Premier status](https://www.infoblox.com/blog/company/infoblox-earns-terraform-partner-premier-status-for-nios-provider/)
  (May 2026) for the NIOS provider, adding SBOM + Terraform Search support.

**Status:** not a drop-in replacement — different resource names, different schemas, higher
NIOS floor. Treat as experimental; **next revisit ~2026-12.** The migration trigger ("license
+ member resources stabilize") is half met: `grid_member` landed, license resource has not.

## FLEX Grid Activation (expert path)

When phase-1 was applied with `licensing_mode = "flex"` or `"flex_msp"`, set
`flex_grid_activation = "<portal-key>"` in `licenses.auto.tfvars` and optionally
`flex_grid_activation_ms = true` for the Managed Services variant. The stack adds a
`null_resource.flex_grid_activation_install` that installs the string the same way as the
member and pool licenses (`fileop` upload, then `update_licenses`). The FLEX type
(`FLEX_GRID_ACTIVATION` / `FLEX_GRID_ACTIVATION_MS`) and the pool `type` are not sent to
WAPI: the license string encodes them, and `flex_grid_activation_ms` only labels the
resource. Static deployments leave the variable empty and the resource count-0-s out. See [`../../docs/flex-licensing.md`](../../docs/flex-licensing.md).

## Best-practice guardrails in this stack

`validation.tf` enforces the phase-2 design rules:

**Hard fails (preconditions on `terraform_data.validation`):**

- **MMDNS ≤5 primaries per zone.** Infoblox hard cap.
- **DNSSEC signed zones require GM as primary NS.** Set
  `gm_is_primary_for_dnssec = true` to assert this after confirming in your
  `auth_zones` config; otherwise the apply fails.

**Soft warnings (`check` blocks):**

- **MMDNS primaries sharing a region.** Best practice recommends one primary
  per region for regional fault isolation.
- **DNSSEC object inflation.** Signing multiplies the zone object count 4-5×;
  warns so you budget grid capacity.

Declare the relevant variables in `licenses.auto.tfvars`:

```hcl
mmdns_primaries         = ["mem-dns-a", "mem-dns-b"]
mmdns_primary_regions   = { "mem-dns-a" = "us-east-1", "mem-dns-b" = "us-west-2" }
dnssec_signed_zones     = ["corp.example.com"]
gm_is_primary_for_dnssec = true
```

Phase-1 grid-wide rules (TE-4015 cap, GMC placement, >20-member ARB warning,
GM services vs. model, reporting cluster homogeneity) are enforced by
`modules/aws/grid_topology` from the env root — not here.

## NIOS Scheduled Backup configuration

There is no standalone scheduled-backup object in WAPI: the schedule is the
`scheduled_backup` struct on the singleton `grid` object. `backup.tf` sets it with one
PUT on `grid/<ref>`, which replaces the whole struct with the stack's values (`enable`,
`backup_type`, `backup_frequency`, `weekday`, `hour_of_day`, `minutes_past_hour`, and for
remote targets `backup_server`, `username`, `password`, `path`, `keep_local_copy`).
Supports `local` (on-box), `scp`, `ftp`, or `none` (skip; the grid's schedule is left
alone). WAPI 2.12 has no separate reporting backup: `enable_reporting_backup = true` sets
`splunk_app_data`, which includes the reporting data in the same grid backup. See [`../../docs/backup-automation.md`](../../docs/backup-automation.md)
for the SCP-to-S3-gateway pattern that couples this with the `backup_s3` module
in phase-1.

## Upgrade groups (`upgradegroup`)

`upgrade-groups.tf` creates-or-updates WAPI `upgradegroup` objects from the declarative
`var.upgrade_groups` list. Groups are processed in list order inside a single
serialized bash loop (not parallel `for_each`) because `upgrade_dependent_group`
references group names that must exist first. Each group's dependent-group
defaults to the previous entry.

- Members must be member FQDNs (`host_name`), not short names; validation rejects them.
- The built-in `Grid Master` and `Default` groups cannot be redeclared.
- `time_zone` is read-only on `upgradegroup` and the variable rejects it.
- Leave at least one member in `Default`: a scheduled upgrade does not finish on its own
  when `Default` is empty, and the apply prints a warning if it is.
- Groups removed from the variable are not deleted from the grid.

The stack only manages the groups. Uploading the image, distribution, test and the upgrade
itself (and hotfixes) are run outside this repo. See [`../../docs/upgrade-orchestration.md`](../../docs/upgrade-orchestration.md)
for auto-derivation from phase-1 `terraform_remote_state` and policy-field semantics.

## Apply flow

```bash
# 1. Phase-1 already applied and Grid formed. Harvest license artifacts:
ADMIN_PASSWORD=<pw> ./scripts/collect-license-artifacts.sh --gm-vip <vip> > licenses-todo.csv

# 2. Register on support.infoblox.com, paste returned strings into tfvars:
cp licenses.auto.tfvars.example licenses.auto.tfvars
$EDITOR licenses.auto.tfvars

# 3. Set env vars for the provider + null_resource curl:
export NIOS_GM_URL=https://<gm-vip>      # curl glue
export NIOS_USER=admin                   # curl glue
export NIOS_PASSWORD=<password>          # shared by the curl glue and the provider
export NIOS_HOST_URL=https://<gm-vip>    # provider
export NIOS_USERNAME=admin               # provider
export NIOS_SSL_VERIFY=false             # provider; flip to true once a valid cert is installed

# TLS for the WAPI calls (verified by default; pick one):
export NIOS_CA_CERT=/path/to/gm-ca.pem                 # CA bundle that signed the GM cert
# export NIOS_TLS_PINNED_PUBKEY='sha256//<base64>'     # pin the GM key instead of a CA
# export NIOS_TLS_INSECURE=true                        # fresh grid on its self-signed cert only

# 4. Configure the backend (the provider block already lives in versions.tf):
cp backend.tf.example backend.tf    # edit bucket/key

# 5. Apply with serialized writes:
terraform init
terraform apply -parallelism=1
```

### WAPI calls from the provisioners

Every `local-exec` sources `scripts/lib/wapi.sh` (needs `bash`, `curl` and `jq`). It:

- stops the apply on any WAPI error, with the method, path and WAPI's error text;
- passes credentials and request bodies to curl through file descriptors, never on the
  command line where `ps` would show them;
- verifies TLS by default. `NIOS_CA_CERT` supplies a CA bundle. `NIOS_TLS_PINNED_PUBKEY`
  pins the GM public key (`sha256//<base64>`) and replaces chain validation, which suits
  the self-signed default certificate. `NIOS_TLS_INSECURE=true` turns checks off; use it
  only for a fresh grid on its self-signed certificate, and unset it afterwards. Do not
  add `-k` to any call.

NIOS regenerates its default certificate about 3 minutes after an HA failover, so a
pinned key must be refreshed then. Installing a CA-signed certificate on the GM avoids
this.

The standalone scripts in `scripts/` (`scripts/lib/secure-curl.sh`) use the same
variables, also read `CACERT` (and `--cacert <file>` on the scripts that have the flag), and need curl 7.76 or later
(`--fail-with-body`).

## Migrating from provider v2

Stacks applied with `infobloxopen/infoblox` 2.x move to v3 without recreating any Grid
object:

- `infoblox_ipv4_network` became `infoblox_network` (`cidr` became `network`).
  `migrate-v2.tf` holds the `moved` block that carries the state across.
- `infoblox_network_view` and `infoblox_zone_auth` kept their names; the provider upgrades
  their state on the first plan.

Steps:

1. Requires Terraform >= 1.12.1 and provider >= 3.0.0 (not `3.0.0-beta`).
2. Replace the v2 env vars: `INFOBLOX_SERVER` → `NIOS_HOST_URL` (add `https://`),
   `INFOBLOX_USERNAME` → `NIOS_USERNAME`, `INFOBLOX_PASSWORD` → `NIOS_PASSWORD`,
   `SSLMODE` → `NIOS_SSL_VERIFY`. Drop `WAPI_VERSION`, `CONNECT_TIMEOUT` and
   `POOL_CONNECTIONS`; v3 has no equivalents (timeouts use `operation_timeout`).
3. If your `providers.tf` has a `provider "infoblox"` block, delete it; `versions.tf`
   defines the one v3 needs.
4. `terraform init -upgrade`, then `terraform plan -parallelism=1`. Expect
   `has moved to infoblox_network.this[...]` lines and `0 to add, 0 to change, 0 to destroy`.
   Anything else means stop and investigate.
5. `terraform apply -parallelism=1` to write the migrated state. Keep `migrate-v2.tf`
   until every state that used this stack on v2 has done this.

## Teardown

```bash

## Teardown

```bash
terraform destroy -parallelism=1
```

The `Terraform Internal ID` EA definition is deliberately **not** destroyed when this stack
is torn down — other stacks or manual Grid config may depend on it. Remove it manually via
WAPI if truly cleaning up.
