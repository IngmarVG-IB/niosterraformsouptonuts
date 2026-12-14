output "instance_id" {
  description = "Contract-required output. Nova instance UUID."
  value       = openstack_compute_instance_v2.this.id
}

output "vm_name" {
  description = "Instance name (\"<pop>-<node>\")."
  value       = openstack_compute_instance_v2.this.name
}

output "mgmt_private_ip" {
  description = "MGMT port's first fixed IP."
  value       = try(openstack_networking_port_v2.mgmt.all_fixed_ips[0], "")
}

output "lan1_private_ip" {
  description = "LAN1 port's first fixed IP."
  value       = try(openstack_networking_port_v2.lan1.all_fixed_ips[0], "")
}

output "ha_private_ip" {
  description = "HA port's first fixed IP. Empty when ha_enabled=false."
  value       = try(openstack_networking_port_v2.ha[0].all_fixed_ips[0], "")
}

output "vip_private_ip" {
  description = "VRRP VIP elected at runtime between HA peers. NIOS manages it via allowed-address-pairs on the HA port when operators pre-wire them."
  value       = ""
}

output "root_volume_id" {
  description = "Cinder volume ID of the root disk."
  value       = openstack_blockstorage_volume_v3.root.id
}

output "reporting_data_volume_id" {
  description = "Cinder volume ID of the reporting data disk. Empty when not attached."
  value       = try(openstack_blockstorage_volume_v3.reporting_data[0].id, "")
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
