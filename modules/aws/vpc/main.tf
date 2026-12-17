terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0.0, < 7.0.0"
    }
  }
}

locals {
  az_count = length(var.availability_zones)

  # Carve the VPC super-CIDR into per-AZ /20s, then split each into 2 x /21 (mgmt + data).
  # Infoblox HA requires LAN1 and HA ENIs in the SAME subnet, so "data" carries both.
  # Example: 10.64.0.0/16 → AZ-1 mgmt 10.64.0.0/21, data 10.64.8.0/21
  #                      → AZ-2 mgmt 10.64.16.0/21, data 10.64.24.0/21 ...
  az_block_newbits   = 4 # /16 → /20 per AZ
  tier_block_newbits = 1 # /20 → /21 per tier
  az_index           = { for i, az in var.availability_zones : az => i }

  mgmt_subnet_cidrs = {
    for az, i in local.az_index :
    az => cidrsubnet(cidrsubnet(var.vpc_cidr, local.az_block_newbits, i), local.tier_block_newbits, 0)
  }
  data_subnet_cidrs = {
    for az, i in local.az_index :
    az => cidrsubnet(cidrsubnet(var.vpc_cidr, local.az_block_newbits, i), local.tier_block_newbits, 1)
  }

  common_tags = merge(var.tags, {
    "nios:pop"    = var.pop_name
    "nios:module" = "vpc"
  })
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = merge(local.common_tags, { Name = "${var.pop_name}-vpc" })

  lifecycle {
    # Exact-match CIDR collision with a declared peer — this will break any
    # peering / TGW association and is almost certainly a copy-paste bug.
    precondition {
      condition     = !contains(var.peer_cidrs, var.vpc_cidr)
      error_message = "vpc_cidr ${var.vpc_cidr} exactly matches an entry in peer_cidrs. Pick a non-overlapping super-CIDR; see docs/cidr-planning.md."
    }
  }
}

# Soft overlap detection — best-effort. HCL cannot natively express arbitrary
# CIDR overlap, so this check only catches exact matches (handled by the
# precondition above) and the common case of one CIDR being a proper
# containment of another at the same prefix family. For thorough cross-POP
# overlap detection, run scripts/check-cidr-overlap.sh against every POP's
# terraform.tfstate — it uses Python's ipaddress module for proper testing.
check "peer_cidr_normalized_collision" {
  assert {
    condition     = alltrue([for p in var.peer_cidrs : cidrsubnet(var.vpc_cidr, 0, 0) != cidrsubnet(p, 0, 0)])
    error_message = "vpc_cidr and one of the peer_cidrs normalize to the same range. Verify with scripts/check-cidr-overlap.sh."
  }
}

resource "aws_subnet" "mgmt" {
  for_each          = local.mgmt_subnet_cidrs
  vpc_id            = aws_vpc.this.id
  cidr_block        = each.value
  availability_zone = each.key
  tags = merge(local.common_tags, {
    Name        = "${var.pop_name}-${each.key}-mgmt"
    "nios:tier" = "mgmt"
  })
}

resource "aws_subnet" "data" {
  for_each          = local.data_subnet_cidrs
  vpc_id            = aws_vpc.this.id
  cidr_block        = each.value
  availability_zone = each.key
  tags = merge(local.common_tags, {
    Name        = "${var.pop_name}-${each.key}-data"
    "nios:tier" = "data"
  })
}

# ---------- Internet Gateway ----------

resource "aws_internet_gateway" "this" {
  count  = var.enable_internet_gateway ? 1 : 0
  vpc_id = aws_vpc.this.id
  tags   = merge(local.common_tags, { Name = "${var.pop_name}-igw" })
}

resource "aws_route_table" "mgmt_public" {
  count  = var.enable_internet_gateway ? 1 : 0
  vpc_id = aws_vpc.this.id
  tags   = merge(local.common_tags, { Name = "${var.pop_name}-mgmt-rt" })
}

resource "aws_route" "mgmt_default" {
  count                  = var.enable_internet_gateway ? 1 : 0
  route_table_id         = aws_route_table.mgmt_public[0].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this[0].id
}

resource "aws_route_table_association" "mgmt" {
  for_each       = var.enable_internet_gateway ? aws_subnet.mgmt : {}
  subnet_id      = each.value.id
  route_table_id = aws_route_table.mgmt_public[0].id
}

# ---------- NAT Gateway (optional; for private egress from the data tier) ----------

resource "aws_eip" "nat" {
  for_each = (var.enable_nat_gateway
    ? (var.single_nat_gateway ? { (var.availability_zones[0]) = var.availability_zones[0] } : local.az_index)
  : {})
  domain = "vpc"
  tags   = merge(local.common_tags, { Name = "${var.pop_name}-${each.key}-natgw-eip" })
}

resource "aws_nat_gateway" "this" {
  for_each = (var.enable_nat_gateway
    ? (var.single_nat_gateway ? { (var.availability_zones[0]) = var.availability_zones[0] } : local.az_index)
  : {})
  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = aws_subnet.mgmt[each.key].id
  tags          = merge(local.common_tags, { Name = "${var.pop_name}-${each.key}-natgw" })
  depends_on    = [aws_internet_gateway.this]
}

resource "aws_route_table" "data" {
  for_each = aws_subnet.data
  vpc_id   = aws_vpc.this.id
  tags     = merge(local.common_tags, { Name = "${var.pop_name}-${each.key}-data-rt" })
}

resource "aws_route" "data_default" {
  for_each               = var.enable_nat_gateway ? aws_subnet.data : {}
  route_table_id         = aws_route_table.data[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id = (var.single_nat_gateway
    ? aws_nat_gateway.this[var.availability_zones[0]].id
    : aws_nat_gateway.this[each.key].id
  )
}

resource "aws_route_table_association" "data" {
  for_each       = aws_subnet.data
  subnet_id      = each.value.id
  route_table_id = aws_route_table.data[each.key].id
}

# ---------- Transit Gateway attachment (optional) ----------

resource "aws_ec2_transit_gateway_vpc_attachment" "this" {
  count              = var.transit_gateway_id == "" ? 0 : 1
  transit_gateway_id = var.transit_gateway_id
  vpc_id             = aws_vpc.this.id
  subnet_ids = [
    for az in var.availability_zones :
    var.transit_gateway_subnet_strategy == "mgmt" ? aws_subnet.mgmt[az].id : aws_subnet.data[az].id
  ]
  tags = merge(local.common_tags, { Name = "${var.pop_name}-tgw-attach" })
}

# ---------- Interface endpoints for NIOS cloud HA (optional) ----------
#
# NIOS cloud HA calls the EC2 API (ec2:Assign/UnassignPrivateIpAddresses,
# DescribeNetworkInterfaces) on failover and the IAM API (iam:GetRole,
# ListAttachedRolePolicies, ...) when the HA configuration is saved. It
# resolves https://ec2.<region>.amazonaws.com/ and https://iam.amazonaws.com/
# through its own DNS resolver (the VPC resolver, output vpc_dns_resolver).
# The data subnets have no internet route unless enable_nat_gateway = true;
# these endpoints with private DNS let NIOS reach both APIs without one.
#
# com.amazonaws.iam is only offered in us-east-1 (checked with
# describe-vpc-endpoint-services, Dec 2026). In other regions NIOS needs an
# egress path to iam.amazonaws.com (NAT gateway or proxy) for the HA save.

data "aws_region" "current" {}

locals {
  endpoint_azs = length(var.interface_endpoint_azs) > 0 ? var.interface_endpoint_azs : var.availability_zones
  interface_endpoints = merge(
    var.enable_ec2_interface_endpoint ? { ec2 = "com.amazonaws.${data.aws_region.current.region}.ec2" } : {},
    var.enable_iam_interface_endpoint ? { iam = "com.amazonaws.iam" } : {},
  )
}

resource "aws_security_group" "endpoints" {
  count       = length(local.interface_endpoints) > 0 ? 1 : 0
  name        = "${var.pop_name}-aws-api-endpoints"
  description = "AWS API interface endpoints: HTTPS from the VPC only"
  vpc_id      = aws_vpc.this.id
  tags        = merge(local.common_tags, { Name = "${var.pop_name}-aws-api-endpoints" })
}

resource "aws_vpc_security_group_ingress_rule" "endpoints_https" {
  count             = length(local.interface_endpoints) > 0 ? 1 : 0
  security_group_id = aws_security_group.endpoints[0].id
  description       = "HTTPS from the VPC (NIOS cloud HA to the EC2 / IAM API)"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = var.vpc_cidr
}

resource "aws_vpc_endpoint" "interface" {
  for_each            = local.interface_endpoints
  vpc_id              = aws_vpc.this.id
  service_name        = each.value
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = [for az in local.endpoint_azs : aws_subnet.data[az].id]
  security_group_ids  = [aws_security_group.endpoints[0].id]
  tags                = merge(local.common_tags, { Name = "${var.pop_name}-${each.key}-endpoint" })

  lifecycle {
    precondition {
      condition     = each.key != "iam" || data.aws_region.current.region == "us-east-1"
      error_message = "enable_iam_interface_endpoint: com.amazonaws.iam is only offered in us-east-1. In ${data.aws_region.current.region}, give the data subnets an egress path to iam.amazonaws.com (enable_nat_gateway) instead."
    }
    precondition {
      condition     = alltrue([for az in local.endpoint_azs : contains(var.availability_zones, az)])
      error_message = "interface_endpoint_azs must be a subset of availability_zones."
    }
  }
}
