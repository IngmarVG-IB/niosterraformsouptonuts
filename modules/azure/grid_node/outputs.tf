output "instance_id" {
  description = "Contract-required output. Azure VM resource ID."
  value       = azurerm_linux_virtual_machine.this.id
}

output "vm_name" {
  description = "VM name (\"<pop>-<node>\")."
  value       = azurerm_linux_virtual_machine.this.name
}

output "mgmt_nic_id" {
  description = "Resource ID of the MGMT NIC (eth0)."
  value       = azurerm_network_interface.mgmt.id
}

output "mgmt_private_ip" {
  description = "Primary private IP on the MGMT NIC."
  value       = azurerm_network_interface.mgmt.private_ip_address
}

output "lan1_nic_id" {
  description = "Resource ID of the LAN1 NIC (eth1)."
  value       = azurerm_network_interface.lan1.id
}

output "lan1_private_ip" {
  description = "Primary private IP on the LAN1 NIC."
  value       = azurerm_network_interface.lan1.private_ip_address
}

output "ha_nic_id" {
  description = "Resource ID of the HA NIC (eth2). Empty when ha_enabled=false."
  value       = try(azurerm_network_interface.ha[0].id, "")
}

output "ha_private_ip" {
  description = "Primary private IP on the HA NIC. Empty when ha_enabled=false."
  value       = try(azurerm_network_interface.ha[0].private_ip_address, "")
}

output "vip_private_ip" {
  description = "Floating VIP allocated as a secondary IP config on the HA NIC of the active peer. Empty unless ha_vip_floats_here=true. Note Azure assigns the value dynamically — read from the resource after apply via `azurerm_network_interface.ha[0].ip_configuration` list filter by name == \"vip\"."
  value = try(
    [for ic in azurerm_network_interface.ha[0].ip_configuration : ic.private_ip_address if ic.name == "vip"][0],
    ""
  )
}

output "reporting_data_disk_id" {
  description = "Managed disk ID of the reporting data disk. Empty when not attached."
  value       = try(azurerm_managed_disk.reporting_data[0].id, "")
}

output "reporting_data_volume_gb" {
  description = "Size (GiB) of the reporting data disk. 0 when not attached."
  value       = local.reporting_data_volume_gb
}

output "role" {
  description = "Grid role of this node."
  value       = var.role
}

output "name" {
  description = "Logical node name."
  value       = var.name
}
