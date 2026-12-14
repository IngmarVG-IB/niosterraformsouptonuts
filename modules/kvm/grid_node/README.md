# modules/kvm/grid_node

Deploys an Infoblox vNIOS appliance as a libvirt/KVM guest. Second
implemented hypervisor module (after `modules/proxmox/grid_node`); conforms
to the shared contract in `docs/grid_node_contract.md`.

## What this module does

- Sizes the domain per `model` via the vNIOS X6 spec (same matrix as
  AWS / Proxmox).
- Enforces SSD storage via variable validation.
- Allocates 2 virtio NICs (MGMT + LAN1) or 3 (add HA) based on
  `ha_enabled`.
- Pins RAM by default (`memory_backing = "locked"`) so the host can't
  reclaim it under pressure. `"hugepages"` available when the host is
  configured for it. Applied via XSLT overlay on the generated domain XML
  since libvirt_domain's typed schema doesn't expose `<memoryBacking>`.
- Adds a separate reporting data volume on `role = "reporting"` (1000 GiB
  on IB-V5005, 500 GiB on other reporting-role models), mounted as
  `/dev/vdb` inside the guest.
- Renders the `#infoblox-config` cloud-init blob via `yamlencode` (same
  pattern as AWS / Proxmox) and attaches it as a `libvirt_cloudinit_disk`
  ISO.
- Renders static IPs into user-data when declared; DHCP otherwise.
- Enforces the contract-level preconditions shared across all `grid_node`
  implementations.

## Prerequisites (one-time, per libvirt host)

### 1. Upload the vNIOS qcow2 as a base volume

The operator ships the qcow2 onto the host and exposes it via a
`libvirt_volume` — typical caller pattern:

```hcl
resource "libvirt_volume" "nios_base_9_0_8" {
  name   = "nios-9.0.8-base.qcow2"
  pool   = "default"
  source = "/var/lib/libvirt/images/nios-9.0.8.qcow2"  # operator pre-uploads
  format = "qcow2"
}

module "gm" {
  source         = "../../modules/kvm/grid_node"
  base_volume_id = libvirt_volume.nios_base_9_0_8.id
  # ...rest of inputs...
}
```

Each module invocation clones its root volume from the base
(copy-on-write when the pool supports it).

### 2. Networks reachable to the guest

The libvirt host must have the networks you pass in as `network_mgmt` /
`network_lan1` / `network_ha` defined and started. Two flavors:

- `bridge_mode = "network"` (default) — libvirt-managed networks defined
  via `libvirt_network` or `virsh net-define`.
- `bridge_mode = "bridge"` — the NIC attaches directly to a host bridge
  (`virbr0`, `br0`, …); libvirt doesn't manage the network.

Same mode applies to all three NICs.

## Inputs

See `variables.tf`. Required: `name`, `pop_name`, `role`, `model`,
`storage_pool`, `base_volume_id`, `network_mgmt`, `network_lan1`,
`admin_password`. HA needs `network_ha`. Reporting needs
`gridmaster_ip_addr`.

## Outputs

Contract-compliant (per `docs/grid_node_contract.md`) plus KVM-specific:
`domain_uuid`, `root_volume_id`, `reporting_data_volume_id`,
`cloudinit_disk_id`.

## What this module does NOT do

- **Upload the vNIOS qcow2.** Operator transfers the file to the libvirt
  host and exposes it via `libvirt_volume`. The module clones from
  whatever id you pass.
- **Define libvirt networks.** Use `libvirt_network` / `virsh` in your
  caller.
- **VRRP HA pairing.** Setting `ha_enabled = true` wires up the HA NIC;
  the operator completes the HA pairing in the NIOS GUI post-boot (same
  two-step pattern as AWS and Proxmox).
- **Surface the running guest IP.** vNIOS doesn't ship
  `qemu-guest-agent`; libvirt can't read the guest's live IP. Use your
  declared `*_ipv4_cidr` or query NIOS WAPI.
- **CPU pinning / NUMA affinity.** `cpu_mode` is exposed; detailed
  pinning (`<cputune>`, `<numatune>`) is left to operator XSLT overlays
  if needed — the pattern the module already uses for `<memoryBacking>`
  works for other XML additions.

## Example caller

```hcl
provider "libvirt" {
  uri = "qemu+ssh://root@kvm-host-01/system"
}

resource "libvirt_volume" "nios_base" {
  name   = "nios-9.0.8-base.qcow2"
  pool   = "default"
  source = "/var/lib/libvirt/images/nios-9.0.8.qcow2"
  format = "qcow2"
}

module "gm" {
  source = "../../modules/kvm/grid_node"

  name     = "gm-a"
  pop_name = "onprem"
  role     = "gm"
  model    = "IB-V1516"

  storage_pool   = "default"
  base_volume_id = libvirt_volume.nios_base.id

  network_mgmt = "mgmt-net"
  network_lan1 = "lan1-net"

  mgmt_ipv4_cidr    = "10.0.0.10/24"
  mgmt_ipv4_gateway = "10.0.0.1"
  lan1_ipv4_cidr    = "10.0.1.10/24"
  lan1_ipv4_gateway = "10.0.1.1"

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
}

module "mem" {
  source = "../../modules/kvm/grid_node"

  name     = "mem-a"
  pop_name = "onprem"
  role     = "member"
  services = ["dns", "dhcp"]
  model    = "IB-V926"

  storage_pool   = "default"
  base_volume_id = libvirt_volume.nios_base.id

  network_mgmt = "mgmt-net"
  network_lan1 = "lan1-net"

  lan1_ipv4_cidr    = "10.0.1.20/24"
  lan1_ipv4_gateway = "10.0.1.1"

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
  gridmaster_ip_addr = module.gm.lan1_private_ip
}
```

## References

- [vNIOS for KVM X6 Series specs](https://docs.infoblox.com/space/vniosspec/1488552080/vNIOS+for+KVM+X6+Series)
- [dmacvicar/libvirt Terraform provider](https://registry.terraform.io/providers/dmacvicar/libvirt/latest)
- [`docs/grid_node_contract.md`](../../../docs/grid_node_contract.md) — the shared variable contract
