# examples/migration-preflight

Any-to-any migration **pre-flight check**. Point it at a grid template and a
target platform, run `terraform plan`, and get a go/no-go with actionable fixes
— **before** you provision anything. Provider-free (built-in `terraform_data`
only), so it runs offline in seconds.

Wraps [`modules/migration_compat`](../../modules/migration_compat/); the full
matrix and rationale live in
[`docs/migration-compatibility.md`](../../docs/migration-compatibility.md).

## Run

```bash
terraform init                                   # no providers to download

# Test the template's own target:
terraform plan

# Or test any other target platform without editing the template:
terraform plan -var target_platform=proxmox      # PASS
terraform plan -var target_platform=gcp          # BLOCKED (HA + reporting)
terraform plan -var target_platform=azure        # BLOCKED (DHCP) if a member serves DHCP
terraform plan -var target_platform=hyperv       # BLOCKED (GM/GMC) unless -var allow_hyperv_gm=true

# Point at your own template:
terraform plan -var grid_template_path=/path/to/grid-template.yaml -var target_platform=oci
```

A blocked target fails the plan with, e.g.:

```
Incompatible migration to 'gcp':
  - gm-a (ha_enabled): target 'gcp' has no NIOS HA support. FIX: set ha_enabled=false ...
  - rpt-a (reporting): target 'gcp' does not support the reporting role. FIX: host the reporting member ...
```

A compatible target still surfaces advisories (relay-only DHCP, ARM shapes,
"don't let AHV convert VMs", etc.) as plan warnings, and `terraform output
summary` prints the full report.

## Inputs

| Variable | Default | Purpose |
|----------|---------|---------|
| `grid_template_path` | `../../stacks/migration/grid-template.example.yaml` | template to check |
| `target_platform` | `""` (uses template's `target.platform`) | platform to test against |
| `source_platform` | `""` | informational |
| `nios_version` | `9.0.8` | gates cloud-HA min-version checks |
| `allow_hyperv_gm` | `false` | acknowledge GM/GMC on a Hyper-V target |
