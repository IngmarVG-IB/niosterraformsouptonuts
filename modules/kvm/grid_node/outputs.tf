output "instance_id" {
  description = "Contract-required output (grid_node_contract.md). On libvirt this is the domain UUID."
  value       = libvirt_domain.this.id
}

output "domain_uuid" {
  description = "libvirt domain UUID (same as instance_id)."
  value       = libvirt_domain.this.id
}

output "vm_name" {
  description = "Domain name (\"<pop>-<node>\")."
  value       = libvirt_domain.this.name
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
  description = "KVM VRRP elects the VIP at runtime between HA peers; this module does not model it. Query NIOS Grid Properties → Ports and Addresses for the configured VIP."
  value       = ""
}

output "root_volume_id" {
  description = "libvirt_volume ID of the root disk."
  value       = libvirt_volume.root.id
}

output "reporting_data_volume_id" {
  description = "libvirt_volume ID of the reporting data disk. Empty when not attached."
  value       = try(libvirt_volume.reporting_data[0].id, "")
}

output "reporting_data_volume_gb" {
  description = "Size (GiB) of the reporting data disk. 0 when not attached."
  value       = local.reporting_data_volume_gb
}

output "cloudinit_disk_id" {
  description = "libvirt_cloudinit_disk ID carrying the #infoblox-config user-data."
  value       = libvirt_cloudinit_disk.this.id
}
