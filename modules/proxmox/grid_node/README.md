# modules/proxmox/grid_node

Deploys an Infoblox vNIOS appliance as a VM on **Proxmox VE**. First
implemented hypervisor module in the `modules/<platform>/grid_node`
family; conforms to the shared contract in `docs/grid_node_contract.md`.

## What this module does

- Sizes the VM per `model` (vCPU/RAM map from the vNIOS X6 spec — same
  matrix as `modules/aws/grid_node`).
- Enforces SSD-backed storage via a variable validation.
- Allocates 2 virtio NICs (MGMT + LAN1) or 3 (add HA) based on
  `ha_enabled`.
- Sets NIC multiqueue to `min(vCPU, 8)` per the Infoblox vNIOS for Proxmox
  best practices.
- Disables the Proxmox host firewall on LAN1 / HA by default (required by
  the same best practices); leaves MGMT firewall off by default but optional.
- Attaches a separate reporting data disk on `role = "reporting"`
  (1000 GiB on IB-V5005, 500 GiB on other reporting-role models).
- Builds the `#infoblox-config` cloud-init blob via `yamlencode` (same
  pattern as `modules/aws/grid_node`) and uploads it as a Proxmox snippet.
- Renders static IPs into user-data when declared (empty = DHCP).
- Enforces the contract-level preconditions (reporting ≠ GM, captive
  portal is dedicated, FLEX + DNS-IP incompatible, etc.).

## Prerequisites (one-time, per Proxmox host)

Two operator-driven setup steps this module does not automate:

### 1. Upload the vNIOS qcow2 as a VM template

Download the vNIOS for KVM qcow2 from the Infoblox support portal, upload
it to the target Proxmox host, import as a disk, and convert the VM to a
template:

```bash
# On the Proxmox host as root:
qm create 9000 --name vnios-template-9.0.8 --memory 4096 --cores 2 --net0 virtio,bridge=vmbr0
qm importdisk 9000 /path/to/nios-9.0.8.qcow2 <storage-pool>
qm set 9000 --scsihw virtio-scsi-pci --virtio0 <storage-pool>:vm-9000-disk-0
qm template 9000
```

Then pass `template_vm_id = 9000` into this module. Each instance
full-clones from the template via the module's built-in `clone` block —
no manual `qm importdisk` per VM. Linked clones (faster, same on-disk
image) are supported via `template_full_clone = false`.

If you leave `template_vm_id = 0`, the module provisions an empty VM with
an unformatted virtio0 disk; you're on the hook to `qm importdisk` the
qcow2 afterward per instance. Supported but discouraged.

### 2. Enable "snippets" content on `var.snippets_storage_pool`

`bpg/proxmox` uploads cloud-init user-data as a snippet file. Only storage
pools with the `snippets` content type enabled can host them:

`Datacenter → Storage → <your-pool> → Edit → Content → check "Snippets"`

Default pool `local` on any Proxmox host works once snippets content is
enabled.

## Inputs

See `variables.tf`. Required: `name`, `pop_name`, `role`, `model`,
`node_name`, `storage_pool`, `bridge_mgmt`, `bridge_lan1`,
`admin_password`. Everything else has defaults.

## Outputs

Contract-compliant outputs per `docs/grid_node_contract.md` plus
Proxmox-specific extras (`vm_id`, `vm_name`, `user_data_snippet_file_id`).

## What this module does NOT do

- **Create or maintain the vNIOS template VM itself.** The one-shot
  `qm create` / `qm importdisk` / `qm template` sequence above is still
  on you. Once the template exists, this module clones from it.
- **Provision the Proxmox host.** Storage pools, bridges, snippets
  content type: all host-level, operator-managed.
- **VRRP HA configuration.** Setting `ha_enabled = true` creates the HA
  ENI and wires it to `bridge_ha`, but the operator still completes the
  HA pairing in the NIOS GUI post-boot (same two-step pattern as AWS).
- **Surface the running guest IP.** vNIOS doesn't ship `qemu-guest-agent`,
  so Proxmox can't read the guest's live IP. Use the value you declared
  in `var.{mgmt,lan1,ha}_ipv4_cidr`, or query NIOS WAPI for the
  authoritative answer.

## Example caller

```hcl
module "gm" {
  source = "../../modules/proxmox/grid_node"

  name       = "gm-a"
  pop_name   = "onprem"
  role       = "gm"
  model      = "IB-V1516"

  node_name             = "pve-01"
  storage_pool          = "local-zfs"
  snippets_storage_pool = "local"
  template_vm_id        = 9000

  bridge_mgmt = "vmbr0"
  bridge_lan1 = "vmbr1"

  mgmt_ipv4_cidr    = "10.0.0.10/24"
  mgmt_ipv4_gateway = "10.0.0.1"
  lan1_ipv4_cidr    = "10.0.1.10/24"
  lan1_ipv4_gateway = "10.0.1.1"

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
}

module "mem_dns_a" {
  source = "../../modules/proxmox/grid_node"

  name       = "mem-dns-a"
  pop_name   = "onprem"
  role       = "member"
  services   = ["dns", "dhcp"]
  model      = "IB-V926"

  node_name      = "pve-02"
  storage_pool   = "local-zfs"
  template_vm_id = 9000

  bridge_mgmt = "vmbr0"
  bridge_lan1 = "vmbr1"

  lan1_ipv4_cidr    = "10.0.1.20/24"
  lan1_ipv4_gateway = "10.0.1.1"

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
  gridmaster_ip_addr = module.gm.lan1_private_ip
}
```

## Best-practice guards

Per the Infoblox vNIOS for Proxmox best practices (see References) and the
shared grid_node contract:

- `storage_pool_is_ssd = true` (required — vNIOS performance degrades on
  spinning disks).
- `disable_proxmox_firewall_on_data = true` (required — host firewall
  breaks grid traffic).
- Reporting role cannot run without `gridmaster_ip_addr`.
- Captive-portal role cannot co-host DNS/DHCP/RPZ.
- IB-FLEX + DNS-IP (`sw_tp` / `tp_sub`) is rejected.
- `ha_enabled` without `bridge_ha` is rejected.
- Static IP without gateway is rejected.

## References

- [vNIOS for Proxmox X6 Series specs](https://docs.infoblox.com/space/vniosspec/1857781969/vNIOS+for+Proxmox+X6+Series)
- [Best Practices and Recommendations — vNIOS for Proxmox](https://docs.infoblox.com/space/vniosproxmox/1861648498/Best+Practices+and+Recommendations)
- [bpg/proxmox Terraform provider](https://registry.terraform.io/providers/bpg/proxmox/latest)
- [`docs/grid_node_contract.md`](../../../docs/grid_node_contract.md) — the shared variable contract
