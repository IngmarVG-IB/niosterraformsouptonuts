output "instance_id" {
  description = "Contract-required output. Hyper-V VM name."
  value       = hyperv_machine_instance.this.name
}

output "vm_name" {
  description = "Hyper-V VM name (\"<pop>-<node>\")."
  value       = hyperv_machine_instance.this.name
}

output "root_vhdx_path" {
  description = "Path to the root VHDX on the Hyper-V host."
  value       = hyperv_vhd.root.path
}

output "lan1_private_ip" {
  description = "LAN1 IP. Hyper-V + NIOS resolve DHCP/static addressing via the #infoblox-config inside the VM; Terraform cannot directly read the guest's IP. Operator queries Hyper-V Integration Services or the NIOS CLI after boot."
  value       = ""
}

output "ha_private_ip" {
  description = "HA IP. See lan1_private_ip note."
  value       = ""
}

output "vip_private_ip" {
  description = "VRRP VIP. See lan1_private_ip note."
  value       = ""
}

output "reporting_data_volume_gb" {
  description = "Size (GiB) of the reporting data VHDX. 0 when not attached."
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
