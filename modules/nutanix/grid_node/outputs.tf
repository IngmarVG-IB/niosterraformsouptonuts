output "instance_id" {
  description = "Contract-required output. Prism VM UUID."
  value       = nutanix_virtual_machine.this.id
}

output "vm_name" {
  description = "VM name (\"<pop>-<node>\")."
  value       = nutanix_virtual_machine.this.name
}

output "lan1_private_ip" {
  description = "LAN1 IP assigned by AHV IPAM. Nutanix surfaces NIC IPs in `nic_list_status`; we project the second NIC's first IP (index 1 = LAN1)."
  value       = try(nutanix_virtual_machine.this.nic_list_status[1].ip_endpoint_list[0].ip, "")
}

output "mgmt_private_ip" {
  description = "MGMT (eth0) IP assigned by AHV IPAM."
  value       = try(nutanix_virtual_machine.this.nic_list_status[0].ip_endpoint_list[0].ip, "")
}

output "ha_private_ip" {
  description = "HA (eth2) IP. Empty when ha_enabled=false."
  value       = var.ha_enabled ? try(nutanix_virtual_machine.this.nic_list_status[2].ip_endpoint_list[0].ip, "") : ""
}

output "vip_private_ip" {
  description = "VRRP VIP elected at runtime between HA peers. Not known at apply time."
  value       = ""
}

output "reporting_data_volume_gb" {
  description = "Size (GiB) of the reporting data volume. 0 when not attached."
  value       = local.reporting_data_volume_gb
}

output "role" {
  description = "Grid role."
  value       = var.role
}

output "name" {
  description = "Logical node name."
  value       = var.name
}
