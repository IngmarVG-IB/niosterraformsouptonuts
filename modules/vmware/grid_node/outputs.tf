output "instance_id" {
  description = "Contract-required output (grid_node_contract.md). On vSphere this is the VM's managed object ID."
  value       = vsphere_virtual_machine.this.id
}

output "vm_uuid" {
  description = "vSphere BIOS UUID of the VM."
  value       = vsphere_virtual_machine.this.uuid
}

output "vm_name" {
  description = "VM display name (\"<pop>-<node>\")."
  value       = vsphere_virtual_machine.this.name
}

output "mgmt_ipv4_cidr" {
  description = "MGMT IP as declared via var.mgmt_ipv4_cidr. Empty if DHCP."
  value       = var.mgmt_ipv4_cidr
}

output "lan1_ipv4_cidr" {
  description = "LAN1 IP as declared via var.lan1_ipv4_cidr. Empty if DHCP."
  value       = var.lan1_ipv4_cidr
}

output "ha_ipv4_cidr" {
  description = "HA IP as declared via var.ha_ipv4_cidr."
  value       = var.ha_ipv4_cidr
}

output "lan1_private_ip" {
  description = "LAN1 IP without CIDR mask (contract parity). Empty if DHCP."
  value       = var.lan1_ipv4_cidr == "" ? "" : split("/", var.lan1_ipv4_cidr)[0]
}

output "ha_private_ip" {
  description = "HA IP without CIDR mask."
  value       = var.ha_ipv4_cidr == "" ? "" : split("/", var.ha_ipv4_cidr)[0]
}

output "vip_private_ip" {
  description = "VMware VRRP elects the VIP at runtime between HA peers; this module does not model it. Query NIOS Grid Properties → Ports and Addresses for the configured VIP."
  value       = ""
}

output "reporting_data_volume_gb" {
  description = "Size (GiB) of the reporting data disk. 0 when not attached."
  value       = local.reporting_data_volume_gb
}
