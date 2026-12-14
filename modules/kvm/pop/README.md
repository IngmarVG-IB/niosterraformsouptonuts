# modules/kvm/pop

Composite module that assembles a full Infoblox NIOS POP on **libvirt/KVM**.
Analog of `modules/proxmox/pop` — same patterns (declarative node list,
grid_topology validator, random-password secrets) without the Proxmox
cluster-node placement and snippets-storage particulars.

## What it provisions

- Random admin password + grid shared secret (generated locally; rotate
  via external secret store in production).
- An HA GM pair sharing `network_ha` for L2-adjacent VRRP (two
  `modules/kvm/grid_node` instances with `ha_enabled = true`).
- Standalone nodes from a declarative list: GMC, DNS/DHCP members,
  optional reporting (IB-V5005).
- `modules/aws/grid_topology` validator (cloud-agnostic — reused as-is)
  emitting best-practice checks on the node list.

## What it does NOT provision

- **The vNIOS qcow2 base volume** — operator one-shot prerequisite
  (`virsh vol-create-as …` / `libvirt_volume` resource that uploads the
  qcow2). Pass its ID as `var.base_volume_id`.
- **libvirt networks / host bridges** — operator-managed. Pass their
  names as `var.network_mgmt`, `var.network_lan1`, `var.network_ha`. Use
  `var.bridge_mode = "network"` (default) for libvirt-managed networks,
  `"bridge"` for pre-existing host bridges.
- **Multi-host placement** — libvirt Terraform is single-host per
  provider instance. Operators with a multi-host setup wire the module
  twice via separate provider aliases (one per host) and set
  `var.placement_gm` / `var.placement_gmc` to distinct labels so the
  grid_topology validator reflects the actual fault domains.
- **Monitoring / alerting** — no equivalent of cloud-native alarms. Wire
  host-level Prometheus / node_exporter or your site's standard.

## Inputs

See `variables.tf`. Required: `pop_name`, `storage_pool`, `base_volume_id`,
`network_mgmt`, `network_lan1`, `network_ha`, plus the IP blocks per node.

## Outputs

`node_ips` map, `gm_lan1_private_ip` (the effective GM contact IP from
outside the grid), `_admin_password` / `_grid_shared_secret` (sensitive).

## Apply flow

```bash
# One-shot per libvirt host:
#   - Upload vNIOS qcow2 as a libvirt_volume, capture its ID
#   - Confirm storage pool is SSD-backed
#   - Create the libvirt networks (or confirm host bridges exist)

cd examples/onprem-kvm-pop   # or your env root
terraform init
terraform apply
```

After apply, complete HA pairing in the NIOS GUI on `gm-a`:

1. Grid → Grid Properties → Ports and Addresses → enable HA.
2. Select `gm-b`'s HA NIC from the peer dropdown.
3. Enter the shared Grid token (`terraform output -raw _grid_shared_secret`).
4. Save. NIOS elects VRRP master and the floating VIP becomes authoritative.

## Why the HA pair shares one `network_ha`

NIOS HA is VRRP-based and requires L2 adjacency between peers. On a single
libvirt host both peers naturally share the same logical network, which is
what VRRP wants. On a multi-host setup, operator-level responsibilities:

1. Stretch the HA network across hosts (VXLAN / OVS / existing VLAN trunk).
2. Confirm multicast passes (VRRP uses 224.0.0.18).
3. Set `var.placement_gm` / `var.placement_gmc` to reflect the actual
   hosts so `grid_topology` can confirm the GMC is in a different fault
   domain.

## References

- `modules/proxmox/pop` — Proxmox analog; identical pattern.
- `modules/aws/pop` — AWS analog with VPC / IAM / KMS layered on top.
- `modules/kvm/grid_node` — per-node implementation.
- `docs/grid_node_contract.md` — the shared variable contract.
