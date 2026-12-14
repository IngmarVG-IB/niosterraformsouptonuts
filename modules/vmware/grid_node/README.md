# modules/vmware/grid_node

Contract-compliant grid_node for **VMware vSphere (ESXi + vCenter)**. Clones
a vNIOS template VM, wires 2–3 vmxnet3 vNICs, enforces CPU/memory
reservations by default, and delivers `#infoblox-config` via VMware
guestinfo (no VMware Tools / guest customization required).

Pairs with `docs/grid_node_contract.md` — same required inputs and outputs
as `modules/aws/grid_node`, `modules/proxmox/grid_node`, `modules/kvm/grid_node`.

## One-shot prerequisites

**The operator does these once per vCenter before the first Terraform apply.**

1. **Import the vNIOS OVA** from Infoblox Support into the target datacenter
   (Deploy OVF Template → choose the cluster/datastore → *skip power-on*).
2. **Mark it as a template** (right-click → Template → Convert to Template).
3. **Confirm the datastore is SSD-backed** (vNIOS requires SSD storage) — the module
   requires `datastore_is_ssd = true` and does not attempt to auto-detect
   (vSphere's SSD flag is not consistently exposed to the Terraform provider
   across versions).
4. **Confirm there is no overcommit** on the cluster. CPU and memory
   reservations default to full allocation; leave that enabled.
5. **A service account with VM lifecycle permissions** on the datacenter/
   cluster/datastore/networks, plus "Host → Configuration → Advanced
   Settings" if you plan to set guestinfo.

## What this module provisions

- One `vsphere_virtual_machine` cloned from the template VM.
- 2 vmxnet3 vNICs (MGMT, LAN1), or 3 with `ha_enabled = true` (adds HA).
- Root disk resized to the per-model default (250 GiB for most models,
  500 GiB for IB-V4126 / CNA appliances).
- Optional reporting data disk (1000 GiB on IB-V5005 by default) — always
  eager-zero thick regardless of `var.thin_provisioned`.
- CPU reservation = `num_cpus * cpu_mhz_per_vcpu` (default 2400 MHz) when
  `cpu_reservation_enforced = true`.
- Memory reservation = full VM memory when `memory_reservation_enforced = true`.
- `#infoblox-config` rendered via `yamlencode` and delivered through
  `extra_config.guestinfo.userdata` (base64-encoded).

## What this module does NOT provision

- **The vNIOS template VM** — operator one-shot (above).
- **vSphere tags** (`vsphere_tag_category` / `vsphere_tag`) — out-of-band.
  Operator-provided `var.tags` are rendered into the VM annotation as
  `key=value` lines instead.
- **Distributed port groups** — pass existing port group names as
  `network_mgmt` / `network_lan1` / `network_ha`.
- **ESXi host-level huge pages / NUMA** — host setting, not a VM property.
- **VMware HA cluster policy** — Infoblox best practice is NIOS VRRP over a
  shared L2 port group; VMware HA failover introduces service outages and
  is not recommended for GM pairs.

## Best-practice enforcement

| Practice | How it's enforced |
|----------|-------------------|
| SSD storage | `var.datastore_is_ssd` required `true`; validation fails otherwise. |
| No oversubscription | `cpu_reservation_enforced` / `memory_reservation_enforced` default `true`; `check` block warns if either is disabled. |
| NIOS HA over VMware HA | Documented (above). Module has no VMware HA knobs. |
| vmxnet3 vNICs | Default adapter type. |
| Hardware version ≥ 13 | Validation on `var.hardware_version`. |
| FLEX incompatible with DNS-IP (`sw_tp`/`tp_sub`) | Precondition — matches AWS / KVM / Proxmox. |
| Reporting never on GM | Precondition. |
| Captive Portal dedicated | Precondition. |

## Usage

```hcl
module "gm_a" {
  source = "../../modules/vmware/grid_node"

  name           = "gm-a"
  pop_name       = "dc1"
  role           = "gm"
  services       = ["grid"]
  model          = "IB-V1516"
  ha_enabled     = true
  licensing_mode = "static"

  datacenter       = "DC1"
  cluster          = "Prod-Cluster"
  datastore        = "ssd-prod-01"
  template_vm_name = "vnios-9.0.8-template"

  network_mgmt = "pg-nios-mgmt"
  network_lan1 = "pg-nios-lan1"
  network_ha   = "pg-nios-ha"

  mgmt_ipv4_cidr    = "10.10.0.10/24"
  mgmt_ipv4_gateway = "10.10.0.1"
  lan1_ipv4_cidr    = "10.20.0.10/24"
  lan1_ipv4_gateway = "10.20.0.1"
  ha_ipv4_cidr      = "10.30.0.10/24"

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
}
```

## Post-apply

NIOS boot on vSphere is not particularly fast (≈4–8 minutes on SSD). Don't
treat Terraform `apply` completion as "ready to join." The operator:

1. Opens the VM console (vCenter → VM → Launch Web Console) and waits for the
   login prompt.
2. For HA pairs: pairs them in NIOS GUI (Grid → Grid Properties → Ports and
   Addresses → HA). Use `terraform output -raw _grid_shared_secret` from the
   calling module to fetch the shared token.
3. For joining members: verifies they appeared in the GM's Members table.

## References

- [vNIOS for VMware X6 Series specs](https://docs.infoblox.com/space/vniosspec/1488781421/vNIOS+for+VMware+X6+Series)
- [Installation Guide vNIOS for VMware](https://docs.infoblox.com/space/NVIG)
- [`docs/grid_node_contract.md`](../../../docs/grid_node_contract.md)
