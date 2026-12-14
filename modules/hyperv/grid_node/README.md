# modules/hyperv/grid_node

Contract-compliant grid_node for **Microsoft Hyper-V** (Windows Server
2019 / 2022). Clones a VHDX, wires 2–4 synthetic vNICs, disables dynamic
memory + checkpoints, and optionally attaches a cidata ISO for cloud-init
first-boot configuration.

Pairs with `docs/grid_node_contract.md` — same required inputs and outputs
as AWS / VMware / Proxmox / KVM / OCI / Azure / GCP.

## One-shot prerequisites

1. **Import the vNIOS VHDX** onto each Hyper-V host from Infoblox support.
   Pass its absolute path as `var.base_vhdx_path` (e.g., `C:\Hyper-V\vNIOS\nios-9.0.x.vhdx`).
2. **Install and enable the taliesins/hyperv provider** on the control
   host (Windows PowerShell + WinRM to the Hyper-V host).
3. **Virtual switches**: MGMT, LAN1, optional HA, optional LAN2. Per the
   Infoblox install guide, the appliance expects 4 synthetic NICs even if
   LAN2 is unused at the NIOS layer.
4. **Build the cidata.iso** from the rendered `#infoblox-config` body.
   The module writes the body to `var.user_data_output_path`; the operator
   packages it as an ISO and copies it to the Hyper-V host:

   ```bash
   # Linux side
   printf 'instance-id: %s\nlocal-hostname: %s\n' "$name" "$name" > meta-data
   cp <user_data_output_path> user-data
   genisoimage -output ${name}.iso -volid cidata -joliet -rock user-data meta-data
   scp ${name}.iso admin@hyperv-host:/path/to/isos/
   ```

   Pass the resulting path (on the Hyper-V host) as `var.cidata_iso_path`.
   If you're driving bootstrap manually via the NIOS console, leave both
   `user_data_output_path` and `cidata_iso_path` empty — the VM will boot
   without the CD-ROM attached.

## What this module provisions

- `hyperv_vhd` for the root disk (Dynamic VHDX, copied from `base_vhdx_path`).
- Optional `hyperv_vhd` for the reporting data disk (1000 GiB on IB-V5005,
  500 GiB on other reporting-role nodes).
- `hyperv_machine_instance` (Gen 2) sized per model — static memory,
  dynamic memory disabled, checkpoints disabled.
- 2–4 `network_adaptors` blocks for MGMT / LAN1 / HA / LAN2.
- Optional `dvd_drives` block attaching the cidata ISO.

## Best-practice enforcement

| Practice | Enforcement |
|----------|-------------|
| Dynamic memory disabled | `disable_dynamic_memory` default `true`; precondition fails when flipped without `acknowledge_dynamic_memory_enabled`. |
| Hyper-V NOT recommended as GM/GMC | `gm_role_allowed` default `false`; precondition fails when `role ∈ {gm, gmc}` without the override. |
| 4 vNICs at hypervisor | Supports `switch_lan2` for the 4th synthetic NIC per the install guide. |
| KASLR boot delay on 9.0.0 | Documented — no code mitigation; just a first-boot timing expectation. |
| Static memory sizing | `static_memory = true`, min/max pinned to `memory_startup_bytes`. |
| Reporting never on GM | Precondition. |
| Captive Portal dedicated | Precondition. |
| FLEX + DNS-IP incompatible | Precondition. |

## Usage

```hcl
module "mem_dns_a" {
  source = "../../modules/hyperv/grid_node"

  name           = "mem-dns-a"
  pop_name       = "dc1"
  role           = "member"
  services       = ["dns", "dhcp"]
  model          = "IB-V926"
  licensing_mode = "static"

  hyperv_host    = "hv01.corp.example.com"
  base_vhdx_path = "C:\\Hyper-V\\vNIOS\\nios-9.0.8.vhdx"
  vm_path        = "C:\\Hyper-V\\Infoblox"

  switch_mgmt = "NIOS-MGMT"
  switch_lan1 = "NIOS-LAN1"
  switch_lan2 = "NIOS-LAN2"

  user_data_output_path = "${path.module}/generated/mem-dns-a.user-data"
  cidata_iso_path       = "C:\\Hyper-V\\ISOs\\mem-dns-a-cidata.iso"

  gridmaster_ip_addr = "10.0.1.10"
  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
}
```

## References

- [taliesins/hyperv Terraform provider](https://registry.terraform.io/providers/taliesins/hyperv/latest)
- [`docs/grid_node_contract.md`](../../../docs/grid_node_contract.md)
