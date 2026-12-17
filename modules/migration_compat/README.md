# modules/migration_compat

Any-to-any migration **compatibility validator**. Given a grid's member list and
a chosen **target platform**, it decides whether every member can be redeployed
there and returns actionable errors for the combos that can't. It encodes the
same limitations the per-platform `grid_node` modules enforce, following two
principles: fail fast on unsupported combinations, and treat documented vNIOS
platform limitations as non-negotiable.

Migration is always a clean **redeploy** ([docs/platform-migration.md](../../docs/platform-migration.md)),
so the *source* platform rarely constrains the move — what matters is whether the
*target* can host each member's role / services / HA. This module is provider-free
(built-in `terraform_data` only), so it runs offline as a pre-flight check.

## Usage

```hcl
module "compat" {
  source = "../../modules/migration_compat"

  target_platform = "gcp"
  source_platform = "vmware"     # optional, informational
  nios_version    = "9.0.8"
  members = [
    { name = "gm-a",      role = "gm",        services = ["grid"], model = "IB-V1516", ha_enabled = true },
    { name = "mem-dns-a", role = "member",    services = ["dns", "dhcp"], model = "IB-V926" },
    { name = "rpt-a",     role = "reporting", services = ["reporting"], model = "IB-V5005" },
  ]
}
```

A `terraform plan` on the above (target `gcp`, NIOS 9.0.8) hard-fails with:

```
Incompatible migration to 'gcp':
  - rpt-a (reporting): 'gcp' reporting requires NIOS >= 9.2.0, but nios_version=9.0.8. FIX: target NIOS >= 9.2.0, or host the reporting member on another platform.
```

Set `nios_version = "9.2.0"` or switch `target_platform` to `proxmox` and it passes.

## Capability matrix (what it checks)

| Target | HA | Reporting | DHCP to local clients | GM/GMC | Notes |
|--------|----|-----------|-----------------------|--------|-------|
| vmware, proxmox, kvm, openstack, nutanix, openshift | VRRP (L2) | ✔ | ✔ | ✔ | full |
| hyperv | VRRP (L2) | ✔ | ✔ | **not recommended** (`allow_hyperv_gm`) | disable dyn-mem; boot delay |
| aws | cloud (≥9.0.4) | ✔ | relay only | ✔ | ARM shapes unsupported |
| azure | cloud (≥9.0.4) | ✔ | **no DHCP** | ✔ | premium SSD |
| oci | cloud (≥9.1.0) | ✔ | relay only | ✔ | 500 GB boot vol |
| gcp | cloud (≥9.0.4) | ≥9.2.0 | **no** (relay to on-prem only) | ✔ | no anycast; HA needs three VPCs |

Full rationale + the fix for every blocker: [docs/migration-compatibility.md](../../docs/migration-compatibility.md).

## Inputs / outputs

Inputs: `target_platform` (required), `members` (required), `source_platform`,
`nios_version` (default `9.0.8`; gates cloud HA and GCP reporting), `allow_hyperv_gm` (default `false`).

Outputs: `compatible` (bool), `violations` (list of blocker+fix strings),
`advisories` (list), `summary` (formatted report).

## How to run a pre-flight

Use [examples/migration-preflight](../../examples/migration-preflight/) — point it
at a `grid-template.yaml` and a `target_platform` and run `terraform plan` (no
providers, no apply) to get a go/no-go with fixes before you build anything.
`stacks/migration` also invokes this module so a real apply can't provision an
incompatible topology.
