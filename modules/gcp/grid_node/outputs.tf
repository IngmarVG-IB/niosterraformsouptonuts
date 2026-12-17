output "instance_id" {
  description = "Contract-required output. GCE instance self-link."
  value       = google_compute_instance.this.self_link
}

output "instance_name" {
  description = "GCE instance name (\"<pop>-<node>\")."
  value       = google_compute_instance.this.name
}

output "mgmt_private_ip" {
  description = "Primary internal IP on the MGMT NIC (nic0)."
  value       = google_compute_instance.this.network_interface[0].network_ip
}

output "lan1_private_ip" {
  description = "Primary internal IP on the LAN1 NIC (nic1)."
  value       = google_compute_instance.this.network_interface[1].network_ip
}

output "ha_private_ip" {
  description = "Primary internal IP on the HA NIC (nic2), or \"\" when ha_enabled = false."
  value       = var.ha_enabled ? google_compute_instance.this.network_interface[2].network_ip : ""
}

output "vip_private_ip" {
  description = "VIP (the /32 alias IP on the HA NIC) as allocated at creation, on the node with ha_vip_floats_here = true; \"\" otherwise. NIOS moves it to the peer on failover, so read the live owner from GCP or NIOS."
  value       = var.ha_enabled && var.ha_vip_floats_here ? try(split("/", google_compute_instance.this.network_interface[2].alias_ip_range[0].ip_cidr_range)[0], "") : ""
}

output "reporting_disk_id" {
  description = "Self-link of the reporting data disk, or \"\" when none is attached."
  value       = try(google_compute_disk.reporting[0].self_link, "")
}

output "machine_type" {
  description = "Machine type the module picked (or machine_type_override)."
  value       = local.machine_type
}

output "mgmt_public_ip" {
  description = "Ephemeral public IP on the MGMT NIC. Empty unless enable_mgmt_public_ip=true."
  value       = try(google_compute_instance.this.network_interface[0].access_config[0].nat_ip, "")
}

output "role" {
  description = "Grid role of this node."
  value       = var.role
}

output "name" {
  description = "Logical node name."
  value       = var.name
}
