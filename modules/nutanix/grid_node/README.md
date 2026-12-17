# modules/nutanix/grid_node

Contract-compliant grid_node for **Nutanix AHV**. Clones a Prism-registered
vNIOS image, sizes per model, wires 2–3 vNICs, attaches a reporting data
disk for IB-V5005, and delivers `#infoblox-config` via AHV's
`guest_customization_cloud_init_user_data`.

Pairs with `docs/grid_node_contract.md` — same required inputs and outputs
as AWS / VMware / Proxmox / KVM / OCI / Azure / GCP.

## Provider and platform requirements

- Provider: `nutanix/nutanix` `>= 2.0.0, < 3.0.0`. The provider endpoint
  must be **Prism Central**.
- Supported platform versions, per the provider's compatibility matrix:
  - provider 2.5.x (what a fresh `terraform init` selects): **Prism
    Central pc7.5 or later and AOS 7.5.1 or later**.
  - provider 2.4.x: pc7.5 or later and AOS 7.5 or later. Provider 2.3.x:
    pc7.3 or later and AOS 7.3.
  - provider 2.0.0 to 2.2.x: Prism Central pc2024.3 or later and AOS 7.0
    or later.

  Older Prism Central releases (pc2023.x and earlier) are supported only
  by provider 1.9.x. If you are still on one of them, upgrade Prism Central
  and AOS before you take this module version.
- The module still uses the legacy v3-API resources (`nutanix_virtual_machine`,
  `data.nutanix_image`, `data.nutanix_cluster`). Provider 2.x keeps them
  unchanged. The `_v2` (v4-API) equivalents are separate resources, and
  switching to them would replace every VM. Nutanix has announced that the
  v3-based resources will be deprecated in a provider release planned for
  Q4 CY2026. Plan a migration to `nutanix_virtual_machine_v2` before the
  next provider major version.

## One-shot prerequisites

1. **Register the vNIOS qcow2 in Prism's image service** (Prism Central →
   Compute & Storage → Images → + Add Image, or via `nutanix_image`).
   Pass the display name as `var.image_name`.
2. **Subnets**: MGMT, LAN1, optional HA. HA peers must share L2 for VRRP.
3. **Service account credentials** with VM-create/modify permission on
   the target cluster. Configured at provider level.

## What this module provisions

- `nutanix_virtual_machine` sized per model (1 socket × vCPU count,
  memory in MiB).
- Primary disk cloned from the Prism image (resized to per-model default).
- Optional second disk for reporting (1000 GiB on IB-V5005, 500 GiB on
  other reporting roles).
- 2–3 NICs (MGMT, LAN1, optional HA).
- `#infoblox-config` delivered via
  `guest_customization_cloud_init_user_data` (base64).

## What this module does NOT provision

- **The vNIOS image** — operator one-shot.
- **Subnets / VPCs** — operator-managed in Prism.
- **Prism Category tags** — AHV categories require pre-declared
  keys/values. This module puts metadata into the VM description instead;
  operator-level automation can map to Categories post-apply.

## Best-practice enforcement

| Practice | Enforcement |
|----------|-------------|
| SSD storage | Storage is a container-level decision in Prism — operator sets the default tier on the container. Not validated by this module. |
| No oversubscription | Memory sized explicitly; AHV does not oversubscribe by default. |
| VRRP HA on shared L2 | Operator-managed network; module wires a 3rd vNIC when `ha_enabled`. |
| Reporting never on GM | Precondition. |
| Captive Portal dedicated | Precondition. |
| FLEX + DNS-IP incompatible | Precondition. |
| IB-V5005 for reporting | Precondition. |
| NTP configured | `check` block. |

## Usage

```hcl
module "mem_dns_a" {
  source = "../../modules/nutanix/grid_node"

  name           = "mem-dns-a"
  pop_name       = "lab1"
  role           = "member"
  services       = ["dns", "dhcp"]
  model          = "IB-V926"
  licensing_mode = "static"

  cluster_name = "Cluster-A"
  image_name   = "nios-9.0.8"
  subnet_mgmt  = data.nutanix_subnet.mgmt.id
  subnet_lan1  = data.nutanix_subnet.data.id

  gridmaster_ip_addr = "10.20.0.10"
  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
}
```

## References

- [nutanix/nutanix Terraform provider](https://registry.terraform.io/providers/nutanix/nutanix/latest)
- [`docs/grid_node_contract.md`](../../../docs/grid_node_contract.md)
