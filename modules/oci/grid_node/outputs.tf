output "instance_id" {
  description = "Contract-required output. OCI instance OCID."
  value       = oci_core_instance.this.id
}

output "display_name" {
  description = "Instance display name (\"<pop>-<node>\")."
  value       = oci_core_instance.this.display_name
}

output "mgmt_private_ip" {
  description = "Primary private IP on the MGMT VNIC (eth0)."
  value       = oci_core_instance.this.private_ip
}

output "lan1_vnic_id" {
  description = "VNIC OCID of the LAN1 attachment (eth1)."
  value       = oci_core_vnic_attachment.lan1.vnic_id
}

output "lan1_private_ip" {
  description = "Primary private IP of the LAN1 VNIC."
  value       = data.oci_core_vnic.lan1.private_ip_address
}

output "ha_vnic_id" {
  description = "VNIC OCID of the HA attachment (eth2). Empty when ha_enabled=false."
  value       = try(oci_core_vnic_attachment.ha[0].vnic_id, "")
}

output "ha_private_ip" {
  description = "Primary private IP of the HA VNIC. Empty when ha_enabled=false."
  value       = try(data.oci_core_vnic.ha[0].private_ip_address, "")
}

output "vip_private_ip" {
  description = "Floating VIP allocated on the HA VNIC of the active peer. Empty unless ha_vip_floats_here=true."
  value       = try(oci_core_private_ip.ha_vip[0].ip_address, "")
}

output "reporting_data_volume_id" {
  description = "OCID of the reporting data volume. Empty when not attached."
  value       = try(oci_core_volume.reporting_data[0].id, "")
}

output "reporting_data_volume_gb" {
  description = "Size (GiB) of the reporting data volume. 0 when not attached."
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
