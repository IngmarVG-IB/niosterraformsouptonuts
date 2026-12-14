# modules/oci/grid_node

Contract-compliant grid_node for **Oracle Cloud Infrastructure**. Uses
`VM.Standard3.Flex` (Intel Ice Lake) by default — flexible OCPUs / memory
match the vNIOS X6 spec exactly. Wires 2–3 VNICs, attaches a paravirtualized
reporting data volume for IB-V5005, delivers `#infoblox-config` via
`metadata.user_data` (base64).

Pairs with `docs/grid_node_contract.md` — same required inputs and outputs
as AWS / Proxmox / KVM / VMware.

## One-shot prerequisites

1. **Import the vNIOS qcow2 as a custom image** per region (OCI console:
   Compute → Custom Images → Import Image → from Object Storage). Pass the
   image OCID as `var.image_ocid`.
2. **VCN + two subnets** (MGMT + data) in the target AD. HA requires
   LAN1 and HA VNICs on the *same* subnet (Infoblox VRRP requirement).
3. **IAM policies** for the caller: `manage instances`, `manage volumes`,
   `use virtual-network-family` on the compartment. Plus a **Dynamic Group
   + policy** granting `manage vnics` so NIOS can float the VIP secondary
   IP between HA peers.

## What this module provisions

- `oci_core_instance` on `VM.Standard3.Flex` (overridable).
- Primary VNIC = MGMT (eth0).
- `oci_core_vnic_attachment` for LAN1 (eth1) with
  `skip_source_dest_check = true` (NIOS may source on secondary IPs).
- Optional HA VNIC (eth2) + optional `oci_core_private_ip` (the floating VIP
  on the active peer).
- Optional `oci_core_volume` + paravirtualized attachment for the reporting
  data disk (1000 GiB on IB-V5005, 500 GiB on other reporting roles).
- `#infoblox-config` rendered via `yamlencode`, base64-encoded into
  `metadata.user_data`.

## What this module does NOT provision

- **The VCN, subnets, gateways, route tables, or NSGs** — operator-managed.
- **The custom image** — one-shot operator prerequisite.
- **IAM policies / Dynamic Groups** — compartment-level, out of scope.
- **Vault / customer-managed keys for volume encryption** — OCI volumes use
  Oracle-managed keys by default.

## Best-practice enforcement

| Practice | Enforcement |
|----------|-------------|
| SSD storage | `boot_volume_vpus_per_gb` default 20 (balanced SSD tier); overridable up to 120 (ultra). |
| HA single-AD | `availability_domain` is a single scalar — splitting ADs is impossible by construction. |
| Reporting never on GM | Precondition. |
| Captive Portal dedicated | Precondition. |
| FLEX + DNS-IP incompatible | Precondition. |
| IB-V5005 for reporting | Soft-fail precondition — bypassable with documented override. |
| NTP configured | `check` block — fires when `ntp_servers = []` without `confirm_ntp_out_of_band`. |

## Usage

```hcl
module "gm_a" {
  source = "../../modules/oci/grid_node"

  name           = "gm-a"
  pop_name       = "iad"
  role           = "gm"
  services       = ["grid"]
  model          = "IB-V1516"
  ha_enabled     = true
  licensing_mode = "static"

  compartment_ocid    = var.compartment_ocid
  availability_domain = "Uocm:US-ASHBURN-AD-1"
  image_ocid          = var.vnios_image_ocid
  mgmt_subnet_ocid    = oci_core_subnet.mgmt.id
  data_subnet_ocid    = oci_core_subnet.data.id
  mgmt_nsg_ocids      = [oci_core_network_security_group.mgmt.id]
  lan1_nsg_ocids      = [oci_core_network_security_group.lan1.id]
  ha_nsg_ocids        = [oci_core_network_security_group.ha.id]

  ha_vip_floats_here  = true

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
}
```

## References

- [vNIOS installation docs (NIOS 9.0 base)](https://docs.infoblox.com/space/nios90)
- [OCI Flex shapes](https://docs.oracle.com/en-us/iaas/Content/Compute/References/computeshapes.htm)
- [`docs/grid_node_contract.md`](../../../docs/grid_node_contract.md)
