# modules/proxmox/pop

Composite module that assembles a full Infoblox NIOS POP on **Proxmox VE**.
Analog of `modules/aws/pop` — same patterns (declarative node list,
grid_topology validator, random-password secrets) without the AWS-specific
pieces (VPC, IAM, KMS, backup_s3, monitoring, Route53).

## What it provisions

- Random admin password + grid shared secret (generated locally; rotate
  via external secret store in production).
- An HA GM pair in `availability_zone[0]` (semantically: both peers on the
  same Proxmox node / same L2) — uses two `modules/proxmox/grid_node`
  instances with `ha_enabled = true`, sharing `bridge_ha`.
- Standalone nodes from a declarative list: GMC in a different node,
  DNS/DHCP members, optional reporting (IB-V5005).
- `modules/aws/grid_topology` validator (cloud-agnostic — reused as-is)
  emitting best-practice checks on the node list.

## What it does NOT provision

- **The vNIOS template VM** — operator one-shot prerequisite
  (`qm create` + `qm importdisk` + `qm template`). Pass its VM ID as
  `var.template_vm_id`.
- **Snippets storage** — operator enables on the chosen pool once
  (`Datacenter → Storage → Edit → Content → Snippets`).
- **Proxmox host bridges / networks** — operator-managed. Pass their
  names as `var.bridge_mgmt`, `var.bridge_lan1`, `var.bridge_ha`.
- **SSH access to Proxmox hosts** — use your existing bastion / PVE
  console / `pvesh` tooling.
- **Monitoring / alerting** — no equivalent of AWS CloudWatch alarms.
  Wire Proxmox's built-in notifications or external monitoring per your
  site's standards.
- **Cross-node HA (Proxmox cluster HA).** This module places both HA GM
  peers on the same Proxmox node by design — NIOS VRRP HA requires L2
  adjacency and Proxmox cluster HA is a VM-failover feature, not a
  compatible pattern.

## Inputs

See `variables.tf`. Required: `pop_name`, `node_name_gm`, `storage_pool`,
`template_vm_id`, `bridge_mgmt`, `bridge_lan1`, `bridge_ha`, plus the IP
blocks per node.

## Outputs

`node_ips` map, `gm_lan1_private_ip` (the effective GM contact IP from
outside the grid), `_admin_password` / `_grid_shared_secret` (sensitive).

## Apply flow

```bash
cd examples/onprem-proxmox-pop   # or your env root
terraform init
terraform apply
```

After apply, complete HA pairing in the NIOS GUI on `gm-a`:

1. Grid → Grid Properties → Ports and Addresses → enable HA.
2. Select `gm-b`'s HA NIC from the peer dropdown.
3. Enter the shared Grid token (from `terraform output -raw _grid_shared_secret`).
4. Save. NIOS elects VRRP master and the floating VIP becomes authoritative.

## References

- `modules/aws/pop` — AWS analog; identical pattern where semantics overlap.
- `modules/proxmox/grid_node` — per-node implementation.
- `docs/grid_node_contract.md` — the shared variable contract.
