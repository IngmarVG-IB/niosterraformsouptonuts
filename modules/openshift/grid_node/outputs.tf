output "instance_id" {
  description = "Contract-required output. \"namespace/name\" of the VirtualMachine."
  value       = "${var.namespace}/${local.vm_display_name}"
}

output "vm_name" {
  description = "VirtualMachine name (\"<pop>-<node>\")."
  value       = local.vm_display_name
}

output "namespace" {
  description = "Namespace hosting the VirtualMachine."
  value       = var.namespace
}

output "root_datavolume_name" {
  description = "Name of the root DataVolume."
  value       = "${local.vm_display_name}-root"
}

output "reporting_datavolume_name" {
  description = "Name of the reporting DataVolume. Empty when not attached."
  value       = local.reporting_data_volume_gb > 0 ? "${local.vm_display_name}-reporting" : ""
}

output "lan1_private_ip" {
  description = "LAN1 IP. KubeVirt surfaces VMI network interfaces asynchronously via VirtualMachineInstance status; Terraform cannot read it at apply time. Operator queries `oc get vmi <name> -o jsonpath='{.status.interfaces[?(@.name==\"lan1\")].ipAddress}'` post-apply."
  value       = ""
}

output "ha_private_ip" {
  description = "HA IP. See lan1_private_ip note."
  value       = ""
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
