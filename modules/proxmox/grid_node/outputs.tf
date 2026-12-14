output "vm_id" {
  description = "Proxmox VM ID (numeric)."
  value       = proxmox_virtual_environment_vm.this.vm_id
}

output "instance_id" {
  description = "Contract-required output (grid_node_contract.md). On Proxmox, the \"instance_id\" is the VM ID as a string."
  value       = tostring(proxmox_virtual_environment_vm.this.vm_id)
}

output "vm_name" {
  description = "VM display name (\"<pop>-<node>\")."
  value       = proxmox_virtual_environment_vm.this.name
}

output "node_name" {
  description = "Proxmox cluster node hosting this VM."
  value       = proxmox_virtual_environment_vm.this.node_name
}

# NIOS-side IP addresses are what the operator declared (or empty when DHCP
# is used). Proxmox doesn't surface the guest's IP without qemu-guest-agent
# running inside the VM, and vNIOS doesn't ship it. If you need the active
# IP at runtime, query NIOS WAPI (`member?_return_fields=host_name,vip_setting`)
# from phase-2 once the grid is up.

output "mgmt_ipv4_cidr" {
  description = "MGMT IP as declared via var.mgmt_ipv4_cidr. Empty string if DHCP."
  value       = var.mgmt_ipv4_cidr
}

output "lan1_ipv4_cidr" {
  description = "LAN1 IP as declared via var.lan1_ipv4_cidr. Empty string if DHCP."
  value       = var.lan1_ipv4_cidr
}

output "ha_ipv4_cidr" {
  description = "HA interface IP as declared via var.ha_ipv4_cidr (when ha_enabled)."
  value       = var.ha_ipv4_cidr
}

# Contract-required outputs (grid_node_contract.md). Proxmox static IPs
# don't have a "primary without CIDR" form, so we strip the mask for the
# contract fields. Empty when DHCP.

output "lan1_private_ip" {
  description = "LAN1 IP without the CIDR mask (for grid_node_contract parity)."
  value       = var.lan1_ipv4_cidr == "" ? "" : split("/", var.lan1_ipv4_cidr)[0]
}

output "ha_private_ip" {
  description = "HA IP without the CIDR mask. Empty when ha_enabled = false or DHCP."
  value       = var.ha_ipv4_cidr == "" ? "" : split("/", var.ha_ipv4_cidr)[0]
}

output "vip_private_ip" {
  description = "Floating VIP IP. Proxmox / KVM VRRP elects the VIP dynamically between peers; NIOS itself knows the current owner. This module does not model the VIP — query the NIOS GM's Grid Properties → Ports and Addresses if you need the static-config VIP value."
  value       = ""
}

output "reporting_data_volume_gb" {
  description = "Size of the attached reporting data disk in GiB. 0 when no reporting disk."
  value       = local.reporting_data_volume_gb
}

output "user_data_snippet_file_id" {
  description = "Full Proxmox file ID of the generated user-data snippet (e.g. \"local:snippets/use1-gm-a.user-data.yaml\")."
  value       = proxmox_virtual_environment_file.user_data.id
}
