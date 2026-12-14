# Dependency security review

This repo ships no application code (no `package.json`, `go.mod`,
`requirements.txt`). Its dependency attack surface is two things:

1. **Terraform providers** (the registry supply chain), and
2. the **external commands** the shell scripts invoke (`curl`, `jq`, `aws`,
   `terraform`, `ssh`) and the **channels** they talk over (NIOS WAPI, cloud
   APIs).

This page records the review and what got hardened. Last reviewed: 2026-07.

## 1. Provider version constraints (now bounded)

**Finding.** Every third-party provider was pinned with a bare `>=` floor and
**no upper bound**. An unbounded `>=` lets `terraform init` pick *any* future
release, including a breaking major or a compromised/yanked version, with no
review gate. Only `infobloxopen/infoblox` had a ceiling.

**Fix.** Added a major-version ceiling to every provider constraint, matching
the pattern the repo already documents for infoblox
(`stacks/grid-objects/README.md` §2). Current pins:

| Provider | Source | Trust tier | Constraint |
|----------|--------|-----------|------------|
| aws | hashicorp/aws | Official | `>= 5.40.0, < 6.0.0` |
| random | hashicorp/random | Official | `>= 3.6.0, < 4.0.0` |
| null | hashicorp/null | Official | `>= 3.2.0, < 4.0.0` |
| local | hashicorp/local | Official | `>= 2.5.1, < 3.0.0` |
| google | hashicorp/google | Official | `>= 5.25.0, < 6.0.0` |
| azurerm | hashicorp/azurerm | Official | `>= 4.0.0, < 5.0.0` |
| kubernetes | hashicorp/kubernetes | Official | `>= 2.25.0, < 3.0.0` |
| vsphere | hashicorp/vsphere | Official | `>= 2.7.0, < 3.0.0` |
| oci | oracle/oci | Official (Oracle) | `>= 5.30.0, < 6.0.0` |
| infoblox | infobloxopen/infoblox | Partner (Infoblox) | `>= 3.0.0, < 4.0.0` |
| nutanix | nutanix/nutanix | Partner (Nutanix) | `>= 1.9.5, < 2.0.0` |
| openstack | terraform-provider-openstack/openstack | Partner/community | `>= 1.53.0, < 2.0.0` |
| hyperv | taliesins/hyperv | Community | `>= 1.2.1, < 2.0.0` |
| **proxmox** | **bpg/proxmox** | **Community (0.x)** | `>= 0.55.0, < 1.0.0` |
| **libvirt** | **dmacvicar/libvirt** | **Community (0.x)** | `>= 0.7.6, < 0.9.0` |

**Residual risk: the 0.x community providers.** `bpg/proxmox` and
`dmacvicar/libvirt` are pre-1.0, so SemVer doesn't promise that a *minor* bump
is safe, and community providers get less review than the official ones. That's
not a hypothetical worry. `dmacvicar/libvirt` v0.9.x renamed `libvirt_volume`'s
`base_volume_id` / `size` / `format` to `backing_store` / `capacity`, a breaking
change shipped in a 0.x minor that silently broke `modules/kvm/*`. So the
libvirt pin is `< 0.9.0` (the API generation the module targets), not `< 1.0.0`.
For both 0.x providers, pin the exact version via a committed lock file (below)
and read the changelog before bumping a minor. Both also need **SSH into the
hypervisor host** (Proxmox snippet upload, libvirt volume ops), so treat that
credential as production-sensitive.

### Registry currency (checked 2026-07)

Where the public registry sits today, and what it means for the pins above:

- **dmacvicar/libvirt**: latest is the v0.9.x line, a plugin-framework rewrite
  where HCL maps roughly 1:1 to libvirt XML and `libvirt_volume` changed
  incompatibly. This confirms the `< 0.9.0` pin is right in the real world, not
  just an artifact of the sandbox registry. Adopting 0.9.x means rewriting the
  KVM module, tracked separately.
- **bpg/proxmox**: moves *fast*. It's at 0.111.x as of Jul 2026, way past the
  `0.55.0` floor, and still pre-1.0. The `< 1.0.0` ceiling holds, but a 0.x minor
  can still break something, so the committed lock file is the real guard.
  Re-validate `modules/proxmox/*` when you bump across minors.
- **infobloxopen/infoblox**: pinned to the v3 line, `>= 3.0.0, < 4.0.0`. v3 is
  the unified NIOS + Universal DDI provider. The pin deliberately excludes
  `3.0.0-beta`, which cannot migrate v2 state and fails network creates on
  NIOS 9.2.0+, so `terraform init` needs 3.0.0 GA (planned January 2027).
  Migration from the old `>= 2.11.0, < 3.0.0` pin is described in
  `stacks/grid-objects/README.md` ("Migrating from provider v2").
- **infobloxopen/nios** (the newer provider): see the watch item in
  `stacks/grid-objects/README.md` §8. Still no first-class license resource, so
  the curl-based license glue stays.

## 2. Provider lock files (committed for root configurations)

`terraform init` writes `.terraform.lock.hcl`, which pins the **exact** provider
version *and its checksums* (`h1:`/`zh:` hashes). That checksum pin, not the
version range, is the real supply-chain control: it catches a re-published or
tampered artifact at the next `init`. `.gitignore` already lets the lock file
through (it only ignores `.terraform.lock.hcl.bak`).

**Policy:** `.terraform.lock.hcl` is committed in every *root* configuration
(`envs/*`, `stacks/*`, `examples/*`) with multi-platform hashes, so CI and
teammates on Linux/macOS/arm64 all verify the same artifacts. Reusable modules
under `modules/` do not get a lock file: the root that calls them owns the
provider selection. (The lock files are added in a separate change; until a
root has one, generate it as below.)

```bash
cd stacks/migration   # repeat per root
terraform providers lock \
  -platform=linux_amd64 -platform=darwin_arm64 -platform=darwin_amd64
git add .terraform.lock.hcl
```

When you bump a provider, regenerate the lock file with the same command and
review the hash changes in the diff.

## 3. TLS verification on the WAPI channel (fixed)

**Finding.** The scripts and the phase-2 `local-exec` calls used to reach the
NIOS Grid Master with `curl -k`, which disables certificate verification. The
WAPI channel carries **admin credentials and license strings**, so that left
them open to an on-path (MITM) attacker.

**Fix.** All WAPI calls now verify TLS by default:

- the `local-exec` provisioners in `stacks/grid-objects` and
  `stacks/uddi-integration` go through [`scripts/lib/wapi.sh`](../scripts/lib/wapi.sh);
- the standalone scripts (`export-grid-template.sh`, `export-grid-data.sh`,
  `import-grid-data.sh`, `collect-license-artifacts.sh`) go through
  [`scripts/lib/secure-curl.sh`](../scripts/lib/secure-curl.sh).

Both read the same environment variables:

| Variable | Effect |
|----------|--------|
| `NIOS_CA_CERT` | CA bundle (PEM) that signed the GM certificate. The scripts also accept `--cacert <file>` / `CACERT` where they have the flag. |
| `NIOS_TLS_PINNED_PUBKEY` | Pin the GM public key (`sha256//<base64>`). Replaces chain validation, so it works with the self-signed default certificate. |
| `NIOS_TLS_INSECURE=true` | Skip certificate checks. Only for a fresh grid still on its self-signed certificate; unset it afterwards. |

With none of them set, a self-signed GM certificate is rejected. Don't add `-k`
to calls or to doc examples; use one of the options above. In production,
install a CA-signed GM certificate and set `NIOS_CA_CERT`.

NIOS regenerates its default certificate about 3 minutes after an HA failover,
so a pinned key must be refreshed then (a CA-signed certificate avoids this).
The helpers need curl 7.76 or later (`--fail-with-body`) and `jq`.

## 4. Secrets handling (reviewed, mostly good)

- **Passwords via env, not argv.** The scripts, including
  `collect-license-artifacts.sh`, read the admin password from `ADMIN_PASSWORD` /
  `NIOS_PASSWORD`; an argv password is visible to any user via `ps`.
  `--admin-password` still works for parity but is discouraged. Inside the
  scripts and provisioners, credentials reach curl through a 0600 curl config
  file or a file descriptor, and request bodies (which can hold the backup
  password or a license string) through a file descriptor, never curl's argv.
- **Errors stop the run.** Every WAPI call checks the HTTP status, so a rejected
  write fails the apply or script with WAPI's error text instead of passing
  silently.
- **No command injection in `local-exec`.** `stacks/grid-objects/main.tf` passes
  every user-controlled value through the `environment` block and builds JSON
  with `jq -n --arg` instead of interpolating into the shell. The new scripts
  do the same. Keep this pattern.
- **Provider tokens** come from variables/env (`TF_VAR_proxmox_api_token`), never
  hardcoded in the committed `providers.tf.example` files.
- **Generated secrets.** `random_password` generates the initial admin password
  and grid shared secret, and the outputs are marked `sensitive`.
- **`.gitignore`** already excludes `*.tfstate*`, `*.auto.tfvars`,
  `licenses.auto.tfvars`, `licenses-todo.csv`, `*.pem`, `*.key`, and `.env*`. It
  now also excludes `stacks/migration/grid-template.yaml` (site topology + IPs)
  and the exported `csv/` directory, so a real migration's data never lands in
  git.

## 5. Existing controls (keep)

`.pre-commit-config.yaml` already runs, on every commit: `detect-private-key`,
`checkov` (IaC scanning), `terraform_validate`, a broad `terraform_tflint` rule
set, and `check-yaml`. That's a good baseline.

Worth adding:

- A `terraform_providers_lock` pre-commit hook (from
  `antonbabenko/pre-commit-terraform`) to keep committed lock files in sync.
- `trivy config` or `tfsec` next to checkov for a second IaC scanner.
- There's no CI in this repo (`.github/` is absent). Wire the same pre-commit
  hooks plus `terraform validate` into CI so the provider pins and lock files are
  enforced, not just advisory.

## Summary

| # | Item | Status |
|---|------|--------|
| 1 | Unbounded provider versions | **Fixed**: ceilings on all providers |
| 2 | Missing provider lock files | Policy: committed for root configurations (`envs/*`, `stacks/*`, `examples/*`), not for modules |
| 3 | `curl -k` on WAPI (credentials/licenses) | **Fixed**: TLS verified by default in all scripts and provisioners |
| 4 | Secrets via argv | **Fixed**: env-var passwords, credentials and bodies kept off argv |
| 5 | 0.x community providers (proxmox/libvirt) | Documented; pin via lock file |
| 6 | No CI enforcing the above | Recommended |
