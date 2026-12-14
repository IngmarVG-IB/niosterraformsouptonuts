output "vpc_id" {
  description = "ID of the created VPC."
  value       = aws_vpc.this.id
}

output "vpc_cidr" {
  description = "Primary CIDR block of the VPC."
  value       = aws_vpc.this.cidr_block
}

output "mgmt_subnet_ids" {
  description = "Map of AZ name → MGMT subnet ID (for eth0 of each NIOS node)."
  value       = { for az, s in aws_subnet.mgmt : az => s.id }
}

output "data_subnet_ids" {
  description = "Map of AZ name → data subnet ID (for eth1/LAN1 and eth2/HA of each NIOS node — same subnet per Infoblox HA requirement)."
  value       = { for az, s in aws_subnet.data : az => s.id }
}

output "availability_zones" {
  description = "AZs used by this VPC."
  value       = var.availability_zones
}

output "internet_gateway_id" {
  description = "IGW ID if created, else empty."
  value       = try(aws_internet_gateway.this[0].id, "")
}

output "transit_gateway_attachment_id" {
  description = "TGW VPC attachment ID if created, else empty."
  value       = try(aws_ec2_transit_gateway_vpc_attachment.this[0].id, "")
}

output "vpc_dns_resolver" {
  description = "Amazon-provided DNS resolver of this VPC (primary CIDR base + 2). NIOS uses it to resolve the EC2 / IAM API names for cloud HA."
  value       = cidrhost(aws_vpc.this.cidr_block, 2)
}

output "interface_endpoint_ids" {
  description = "Map of AWS API interface endpoint IDs (keys ec2 / iam) created by this module."
  value       = { for k, e in aws_vpc_endpoint.interface : k => e.id }
}
