output "mgmt_sg_id" {
  description = "Security group for the MGMT (eth0) ENI."
  value       = aws_security_group.mgmt.id
}

output "lan1_sg_id" {
  description = "Security group for the LAN1 (eth1) ENI."
  value       = aws_security_group.lan1.id
}

output "ha_sg_id" {
  description = "Security group for the HA (eth2) ENI."
  value       = aws_security_group.ha.id
}
