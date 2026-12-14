# modules/azure/grid_node

Contract-compliant grid_node for **Microsoft Azure**. Deploys a vNIOS VM on
a Dsv5 / Esv5 instance (model-derived), wires 2–3 NICs with accelerated
networking, attaches a Premium_LRS managed data disk on reporting nodes,
and delivers `#infoblox-config` via `custom_data` (base64).

Pairs with `docs/grid_node_contract.md` — same required inputs and outputs
as AWS / Proxmox / KVM / VMware / OCI.

## One-shot prerequisites

1. **Accept the Azure Marketplace vNIOS agreement** once per subscription:

   ```hcl
   resource "azurerm_marketplace_agreement" "nios" {
     publisher = "infoblox"
     offer     = "infoblox-vnios-te-v1425"
     plan      = "infoblox-vnios-te-v1425"
   }
   ```

   Or via CLI: `az vm image terms accept --publisher infoblox --offer <offer> --plan <sku>`.
   This is intentionally NOT inside the module — subscription-scoped and
   should run once, not per grid node.

2. **Create a user-assigned Managed Identity** (required for HA). Grant it
   `Virtual Machine Contributor` on the resource group (or tighter:
   `Microsoft.Network/networkInterfaces/*/write` on the HA NIC). Pass the
   identity ID as `var.user_assigned_identity_ids`.

3. **VNet + two subnets** (MGMT, data). HA pairs need LAN1 + HA on the
   *same* data subnet per Infoblox VRRP requirement.

## What this module provisions

- `azurerm_linux_virtual_machine` (Dsv5/Esv5 family, sized per model).
- 2 or 3 `azurerm_network_interface` — MGMT + LAN1 always; HA when
  `ha_enabled`. All with accelerated networking on by default, IP
  forwarding enabled on data NICs so NIOS can source on secondary IPs.
- Optional floating-VIP secondary IP config on the HA NIC of the active
  peer (`ha_vip_floats_here = true`). NIOS reassigns it to the surviving
  peer via the Azure API on failover.
- Optional NSG associations per NIC (`mgmt_nsg_id`, `lan1_nsg_id`,
  `ha_nsg_id`).
- OS disk on Premium_LRS (SSD) — vNIOS requires SSD storage.
- Optional `azurerm_managed_disk` + attachment for reporting data (1000 GiB
  on IB-V5005, 500 GiB on other reporting roles, caching disabled).
- `#infoblox-config` rendered via `yamlencode`, base64-encoded into
  `custom_data`.

## What this module does NOT provision

- **The VNet, subnets, route tables, NSGs** — operator-managed.
- **The Managed Identity** — subscription/resource-group scoped; operator
  creates + role-assigns, passes the ID into this module.
- **The Marketplace agreement** — subscription-scoped, one-shot.
- **Disk Encryption Sets** — defaults to platform-managed keys; CMK via
  operator-level wiring.

## Best-practice enforcement

| Practice | Enforcement |
|----------|-------------|
| Premium SSD | `disk_storage_account_type` validation — rejects non-SSD tiers. |
| Availability Zone or Set | `check` block — warns when neither is set. |
| Accelerated networking | Default `true` (recommended for DNS/DHCP members). |
| HA supported from 9.0.4+ | Requires `user_assigned_identity_ids` for the floating-IP flip — enforced by precondition. |
| No DHCP on Azure | `enable_dhcp` validation — rejects `true`. |
| Reporting never on GM | Precondition. |
| Captive Portal dedicated | Precondition. |
| FLEX + DNS-IP incompatible | Precondition. |
| IB-V5005 for reporting | Soft-fail precondition — bypassable with `vm_size_override`. |
| NTP configured | `check` block. |

## Usage

```hcl
module "gm_a" {
  source = "../../modules/azure/grid_node"

  name           = "gm-a"
  pop_name       = "eastus"
  role           = "gm"
  services       = ["grid"]
  model          = "IB-V1516"
  ha_enabled     = true
  ha_vip_floats_here = true
  licensing_mode = "static"

  location            = "eastus"
  resource_group_name = azurerm_resource_group.nios.name
  availability_zone   = "1"

  mgmt_subnet_id = azurerm_subnet.mgmt.id
  data_subnet_id = azurerm_subnet.data.id
  mgmt_nsg_id    = azurerm_network_security_group.mgmt.id
  lan1_nsg_id    = azurerm_network_security_group.lan1.id
  ha_nsg_id      = azurerm_network_security_group.ha.id

  user_assigned_identity_ids = [azurerm_user_assigned_identity.nios.id]

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
}
```

## References

- [vNIOS for Azure installation guide](https://docs.infoblox.com/space/vniosazure)
- [`docs/grid_node_contract.md`](../../../docs/grid_node_contract.md)
