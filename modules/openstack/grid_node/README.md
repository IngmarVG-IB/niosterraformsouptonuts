# modules/openstack/grid_node

Contract-compliant grid_node for **OpenStack** (Nova + Neutron + Cinder +
Glance). Boot-from-volume pattern so root disk sizing follows the vNIOS
spec regardless of the flavor's ephemeral disk. Wires 2–3 Neutron ports
with port-security disabled on data NICs so NIOS can source from
secondary IPs.

Pairs with `docs/grid_node_contract.md` — same required inputs and outputs
as AWS / VMware / Proxmox / KVM / OCI / Azure / GCP.

## One-shot prerequisites

1. **Upload the vNIOS qcow2 to Glance**:

   ```bash
   openstack image create --disk-format qcow2 --container-format bare \
     --file nios-9.0.8.qcow2 nios-9.0.8
   ```

2. **Create Nova flavors** sized per vNIOS model, or pass them via
   `var.flavor_map`:

   | Model | Recommended flavor |
   |-------|---------------------|
   | IB-V926 | 8 vCPU / 32 GiB |
   | IB-V1516 | 16 vCPU / 64 GiB |
   | IB-V1526 | 16 vCPU / 128 GiB |
   | IB-V2326 | 32 vCPU / 256 GiB |
   | IB-V4126 | 48 vCPU / 384 GiB |
   | IB-V5005 | 16 vCPU / 128 GiB |

   Use `cpu_policy=dedicated` for GM/GMC to avoid oversubscription.

3. **Create an SSD-backed Cinder volume type** and pass its name via
   `var.volume_type`. The module requires `var.volume_type_must_be_ssd = true`
   as an operator-declared acknowledgement. Since provider 3.1.0, changing
   `volume_type` retypes the existing volumes in place (provider default
   `volume_retype_policy = "never"`, so no backend migration) instead of
   replacing them.

4. **Neutron networks** — MGMT + LAN1 + optional HA. Keep HA on an
   L2-adjacent network for VRRP.

## What this module provisions

- `openstack_blockstorage_volume_v3` for the root disk (cloned from the
  Glance image, sized per model).
- Optional `openstack_blockstorage_volume_v3` for reporting data (1000 GiB
  on IB-V5005, 500 GiB on other reporting roles).
- 2–3 `openstack_networking_port_v2` — MGMT always with port-security on;
  LAN1/HA with port-security off by default so NIOS can source on
  secondary IPs (override via `port_security_on_data_nics = true` if
  your cloud enforces port-security globally).
- `openstack_compute_instance_v2` boot-from-volume, config_drive enabled
  so `user_data` delivers `#infoblox-config`.
- `openstack_compute_volume_attach_v2` for the reporting data volume.

## What this module does NOT provision

- **Glance image upload** — operator one-shot.
- **Nova flavors** — cloud-policy decision; pass via `flavor_map`.
- **Cinder volume types** — operator pre-creates.
- **Neutron networks, subnets, routers** — operator-managed.
- **Security groups** — caller passes IDs in per-NIC.

## Best-practice enforcement

| Practice | Enforcement |
|----------|-------------|
| SSD storage | `volume_type_must_be_ssd` declarative acknowledgement. |
| No oversubscription | Operator-side flavor config (cpu_policy=dedicated for GM/GMC). |
| Port-security off on data NICs | Default — NIOS needs it for floating/secondary IPs. |
| Reporting never on GM | Precondition. |
| Captive Portal dedicated | Precondition. |
| FLEX + DNS-IP incompatible | Precondition. |
| IB-V5005 for reporting | Precondition. |
| NTP configured | `check` block. |

## Usage

```hcl
module "gm_a" {
  source = "../../modules/openstack/grid_node"

  name           = "gm-a"
  pop_name       = "dc1"
  role           = "gm"
  services       = ["grid"]
  model          = "IB-V1516"
  ha_enabled     = true
  licensing_mode = "static"

  image_name  = "nios-9.0.8"
  flavor_name = "nios-1516"
  volume_type = "ssd-cinder"

  network_mgmt = "nios-mgmt"
  network_lan1 = "nios-data"
  network_ha   = "nios-ha"

  mgmt_security_groups = [openstack_networking_secgroup_v2.mgmt.id]
  lan1_security_groups = [openstack_networking_secgroup_v2.lan1.id]
  ha_security_groups   = [openstack_networking_secgroup_v2.ha.id]

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
}
```

## References

- [terraform-provider-openstack](https://registry.terraform.io/providers/terraform-provider-openstack/openstack/latest)
- [`docs/grid_node_contract.md`](../../../docs/grid_node_contract.md)
