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
  description = "HA NIC internal IP. Always empty on GCP — NIOS HA is not supported."
  value       = ""
}

output "vip_private_ip" {
  description = "Floating VIP. Always empty on GCP — NIOS HA is not supported."
  value       = ""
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
