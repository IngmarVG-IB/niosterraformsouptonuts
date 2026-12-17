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

`infobloxopen/terraform-provider-infoblox` v2.13.0 (the current stable v2; v3 is in beta, see §8) does **not** ship
`infoblox_license`, `infoblox_member_license`, or `grid_license_pool` resources.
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

### 2. Pin the provider version narrowly

```hcl
infoblox = { source = "infobloxopen/infoblox", version = ">= 2.11.0, < 3.0.0" }
```

- **Floor at 2.11.0** — v2.10.x had several EA-filter bugs affecting "next available IP"
  flows; fixed by 2.11.
- **Ceiling at 3.0.0** — guard against breaking-change majors.
- **Avoid `latest`** — provider behavior moves fast between minors.

### 3. Set `wapi_version` explicitly

```bash
export WAPI_VERSION=2.12
```

The `local-exec` WAPI calls in this stack use `/wapi/v2.12`, which NIOS 9.0.8 and later
serve (checked on NIOS 9.2.0). Set the provider to the same version. Letting the provider
auto-negotiate has caused intermittent breakage across point releases.

### 4. Run with `-parallelism=1`

```bash
terraform apply -parallelism=1
```

NIOS WAPI serializes at the grid-lock level. Concurrent writes produce spurious 500s and
half-written objects. Always constrain apply parallelism for this stack; wrap it in a
Makefile target if your humans are forgetful.

### 5. `Terraform Internal ID` extensible attribute

Since provider v2.6, every managed object gets stamped with a `Terraform Internal ID` EA
for drift tracking ([provider blog](https://www.infoblox.com/blog/company/whats-new-in-infoblox-terraform-provider-v2-6-guiding-to-infoblox-terraform-provider-v2-6-new-features/),
[docs](https://docs.infoblox.com/space/ipamdriverterraform/593692260/Management+of+Plug-In+Operations+with+Terraform+Internal+ID)).

Gotchas:

- If the grid does not have this EA defined, the provider's first apply fails with
  `unknown extensible attribute: Terraform Internal ID` ([#276](https://github.com/infobloxopen/terraform-provider-infoblox/issues/276)).
- If the EA is defined with a conflicting schema, imports break ([#425](https://github.com/infobloxopen/terraform-provider-infoblox/issues/425),
  [#473](https://github.com/infobloxopen/terraform-provider-infoblox/issues/473)).
- If anyone **modifies** the EA value on a resource manually, that resource stops being
  tracked by Terraform.

We pre-create the EA in `bootstrap.tf` with the authoritative schema:
`type=STRING`, `flags=CR` (read-only), name `Terraform Internal ID`. The bootstrap is
idempotent — existing EA returns 400 "already exists" which we swallow.

### 6. Import behavior is rough — design phase-2 greenfield

Open issues affecting import:
- [#504](https://github.com/infobloxopen/terraform-provider-infoblox/issues/504) — DNS record import triggers update on next plan
- [#324](https://github.com/infobloxopen/terraform-provider-infoblox/issues/324) — importing one `ip_allocation` rewrites all of them
- [#313](https://github.com/infobloxopen/terraform-provider-infoblox/issues/313) — import with `enable_dns=false` broken

Implication: don't try to adopt an existing grid with this stack. Let phase-2 own
everything it creates from day zero. If you must adopt, plan per-resource import
recipes and accept a churning first apply.

### 7. Lesser caveats worth knowing

- No HTTP proxy support ([#121](https://github.com/infobloxopen/terraform-provider-infoblox/issues/121)).
- CIDR-vs-IP ambiguity in A records ([#494](https://github.com/infobloxopen/terraform-provider-infoblox/issues/494)) — pass explicit IPs, not CIDR refs.
- `ipv4addr` not marked computed for dynamically allocated networks ([#496](https://github.com/infobloxopen/terraform-provider-infoblox/issues/496))
  — add `lifecycle { ignore_changes = [ipv4addr] }` if you see phantom plan drift.
- Default DNS view name on fresh grids is `default`, not `authoritative-view` ([#468](https://github.com/infobloxopen/terraform-provider-infoblox/issues/468))
  — we already use `default`.
- HA deploy resources for AWS/Azure requested but not shipped ([#364](https://github.com/infobloxopen/terraform-provider-infoblox/issues/364),
  [#371](https://github.com/infobloxopen/terraform-provider-infoblox/issues/371)).

### 8. Watch item: Infoblox Provider v3 (replaces both `infoblox` v2 and `nios`)

**As of 2026-12-17 (last review):**

- **`infobloxopen/infoblox` v3.0.0-beta (Oct 13, 2026)** is a single provider for NIOS and
  Universal DDI. It replaces the legacy `infoblox` v2.x this stack uses, the
  [`infobloxopen/nios`](https://github.com/infobloxopen/terraform-provider-nios) provider
  and the BloxOne provider. **GA is planned for January 2027.** It's built on
  `infoblox-nios-go-client` and needs NIOS 9.0.6+ (WAPI 2.13.6).
- **It's a breaking change.** Resources are renamed and their attributes move into a `nios`
  block; credentials move into a `nios { host_url, username, password }` provider block.
  State can't be upgraded in place, so every resource is removed from state and imported
  again. The import re-stamps the `Terraform Internal ID` EA. Our three resources map as
  `infoblox_network_view` → `infoblox_network_view`, `infoblox_ipv4_network` →
  `infoblox_network`, and `infoblox_zone_auth` → `infoblox_zone_auth`
  ([object mapping](https://github.com/infobloxopen/terraform-provider-infoblox/blob/v3.0.0-beta/docs/guides/object-mapping.md),
  [migration guide](https://github.com/infobloxopen/terraform-provider-infoblox/blob/v3.0.0-beta/MIGRATION.md)).
- **What it would replace here:** `infoblox_extensible_attribute_def` (the `bootstrap.tf` EA
  glue) and `infoblox_upgrade_group` (the upgrade-group curl calls). It also adds
  `ssl_verify` / `ca_cert_file` / `ca_cert_pem`, so TLS can be verified on the provider's own
  calls, plus retries with backoff and `nios.proxy_url`, which closes #121. For
  `stacks/uddi-integration`, it adds UDDI resources and NIOS-through-Portal passthrough
  (`uddi.enable_nios_passthru`).
- **Still no first-class license resource** (issue #191 unmoved), so the license curl glue
  in `main.tf` stays either way.
- The `nios` provider's last releases are v2.1.0 (Jul 2026, NIOS ≥ 9.1.0) and v1.2.1
  (Nov 2026, NIOS ≥ 9.0.6). With v3 replacing it, it's no longer a migration target.
- v2.13.0 is still the newest v2 release. The `< 3.0.0` ceiling in `versions.tf` keeps
  `terraform init` off the beta and the GA.

**Status:** don't migrate on the beta. Plan the move once v3.0.0 GA ships (expected
January 2027): rename the three resources, swap the EA and upgrade-group glue for
resources, then remove/import state. **Next revisit: at v3.0.0 GA.**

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
export NIOS_GM_URL=https://<gm-vip>
export NIOS_USER=admin
export NIOS_PASSWORD=<password>
export INFOBLOX_SERVER=<gm-vip>
export INFOBLOX_USERNAME=admin
export INFOBLOX_PASSWORD=<password>
export WAPI_VERSION=2.12

# TLS for the WAPI calls (verified by default; pick one):
export NIOS_CA_CERT=/path/to/gm-ca.pem                 # CA bundle that signed the GM cert
# export NIOS_TLS_PINNED_PUBKEY='sha256//<base64>'     # pin the GM key instead of a CA
# export NIOS_TLS_INSECURE=true                        # fresh grid on its self-signed cert only

# 4. Configure backend + provider:
cp backend.tf.example backend.tf    # edit bucket/key
cp providers.tf.example providers.tf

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

## Teardown

```bash
terraform destroy -parallelism=1
```

The `Terraform Internal ID` EA definition is deliberately **not** destroyed when this stack
is torn down — other stacks or manual Grid config may depend on it. Remove it manually via
WAPI if truly cleaning up.
