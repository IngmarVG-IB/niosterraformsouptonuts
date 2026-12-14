output "instance_id" {
  description = "EC2 instance ID of this NIOS node."
  value       = aws_instance.this.id
}

output "instance_type" {
  description = "Resolved EC2 instance type (model → shape)."
  value       = aws_instance.this.instance_type
}

output "ami_id" {
  description = "AMI ID used to launch this node."
  value       = aws_instance.this.ami
}

output "mgmt_eni_id" {
  description = "MGMT (eth0) ENI ID."
  value       = aws_network_interface.mgmt.id
}

output "mgmt_private_ip" {
  description = "MGMT interface primary private IP."
  value       = aws_network_interface.mgmt.private_ip
}

output "lan1_eni_id" {
  description = "LAN1 (eth1) ENI ID."
  value       = aws_network_interface.lan1.id
}

output "lan1_private_ip" {
  description = "LAN1 interface primary private IP."
  value       = aws_network_interface.lan1.private_ip
}

output "ha_eni_id" {
  description = "HA (eth2) ENI ID. Empty string if ha_enabled=false."
  value       = try(aws_network_interface.ha[0].id, "")
}

output "ha_private_ip" {
  description = "HA interface primary private IP. Empty when ha_enabled=false."
  value       = try(aws_network_interface.ha[0].private_ip, "")
}

output "ha_secondary_ips" {
  description = "List of secondary private IPs currently on the HA ENI, as last refreshed. At creation the VIP is here when ha_vip_floats_here=true; after a failover NIOS moves it to the peer, so use the ha_pair vip_private_ip output (captured once) for a stable VIP."
  value = try(
    tolist(setsubtract(aws_network_interface.ha[0].private_ips, [aws_network_interface.ha[0].private_ip])),
    []
  )
}

output "role" {
  description = "Grid role of this node."
  value       = var.role
}

output "name" {
  description = "Logical node name."
  value       = var.name
}

output "reporting_data_volume_id" {
  description = "EBS volume ID of the separate reporting DATA volume (/dev/sdf). Empty string when not attached."
  value       = try(aws_ebs_volume.reporting_data[0].id, "")
}

output "reporting_data_volume_gb" {
  description = "Actual size (GB) of the reporting data volume. 0 when not attached."
  value       = try(aws_ebs_volume.reporting_data[0].size, 0)
}

output "joins_via_cloud_init" {
  description = "True when the user data carries a cloud-init gridmaster block (the node tries to join gridmaster_ip_addr at first boot). False = boots standalone."
  value       = local.join_via_cloud_init
}
