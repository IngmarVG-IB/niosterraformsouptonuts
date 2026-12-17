terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.0.0, < 7.0.0" }
  }
}

locals {
  common_tags     = merge(var.tags, { "nios:pop" = var.pop_name, "nios:module" = "security" })
  dns_cidrs       = coalesce(var.dns_client_cidrs, [var.vpc_cidr])
  dhcp_cidrs      = coalesce(var.dhcp_client_cidrs, [var.vpc_cidr])
  reporting_ports = [7000, 7089, 7887, 8000, 8089, 9185, 9997]
}

# =============================================================================
# MGMT SG (eth0): attached to the MGMT ENI of every NIOS node and the bastion.
# =============================================================================
resource "aws_security_group" "mgmt" {
  name        = "${var.pop_name}-nios-mgmt"
  description = "NIOS MGMT (eth0): admin UI/API (443), SSH (22), SNMP/syslog egress."
  vpc_id      = var.vpc_id
  tags        = merge(local.common_tags, { Name = "${var.pop_name}-nios-mgmt" })
}

resource "aws_security_group_rule" "mgmt_https_in" {
  type              = "ingress"
  security_group_id = aws_security_group.mgmt.id
  description       = "Grid UI/API from operator CIDRs"
  from_port         = 443
  to_port           = 443
  protocol          = "tcp"
  cidr_blocks       = var.mgmt_ingress_cidrs
}

resource "aws_security_group_rule" "mgmt_ssh_in" {
  count             = length(var.admin_ssh_cidrs) > 0 ? 1 : 0
  type              = "ingress"
  security_group_id = aws_security_group.mgmt.id
  description       = "SSH from admin CIDRs"
  from_port         = 22
  to_port           = 22
  protocol          = "tcp"
  cidr_blocks       = var.admin_ssh_cidrs
}

resource "aws_security_group_rule" "mgmt_egress_all" {
  type              = "egress"
  security_group_id = aws_security_group.mgmt.id
  description       = "All egress (NTP, syslog, backup S3, cloud-API for HA)"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  cidr_blocks       = ["0.0.0.0/0"]
}

# =============================================================================
# LAN1 SG (eth1): DNS, DHCP, Grid VPN (UDP 1194), Grid comms (UDP 2114), etc.
# =============================================================================
resource "aws_security_group" "lan1" {
  name        = "${var.pop_name}-nios-lan1"
  description = "NIOS LAN1 (eth1): service data plane (DNS, DHCP, Grid join)."
  vpc_id      = var.vpc_id
  tags        = merge(local.common_tags, { Name = "${var.pop_name}-nios-lan1" })
}

# Peer-to-peer Grid comms: members must reach each other on 1194/2114.
resource "aws_security_group_rule" "lan1_grid_vpn_self" {
  type              = "ingress"
  security_group_id = aws_security_group.lan1.id
  description       = "Grid VPN (OpenVPN) between grid peers"
  from_port         = 1194
  to_port           = 1194
  protocol          = "udp"
  self              = true
}

resource "aws_security_group_rule" "lan1_grid_comms_self" {
  type              = "ingress"
  security_group_id = aws_security_group.lan1.id
  description       = "Grid comms between grid peers"
  from_port         = 2114
  to_port           = 2114
  protocol          = "udp"
  self              = true
}

# Grid comms from HA ENIs: an HA Grid Master (or HA member) talks to the
# other members from its VIP, which lives on the HA ENI (ha SG), not LAN1.
resource "aws_security_group_rule" "lan1_grid_vpn_from_ha" {
  type                     = "ingress"
  security_group_id        = aws_security_group.lan1.id
  description              = "Grid VPN from HA ENIs (VIP)"
  from_port                = 1194
  to_port                  = 1194
  protocol                 = "udp"
  source_security_group_id = aws_security_group.ha.id
}

resource "aws_security_group_rule" "lan1_grid_comms_from_ha" {
  type                     = "ingress"
  security_group_id        = aws_security_group.lan1.id
  description              = "Grid comms from HA ENIs (VIP)"
  from_port                = 2114
  to_port                  = 2114
  protocol                 = "udp"
  source_security_group_id = aws_security_group.ha.id
}

# Grid Manager / WAPI and SSH. vNIOS on AWS serves both on the LAN1 address
# unless the MGMT port is enabled inside NIOS.
resource "aws_security_group_rule" "lan1_https_in" {
  type              = "ingress"
  security_group_id = aws_security_group.lan1.id
  description       = "Grid UI/API from operator CIDRs"
  from_port         = 443
  to_port           = 443
  protocol          = "tcp"
  cidr_blocks       = var.mgmt_ingress_cidrs
}

resource "aws_security_group_rule" "lan1_ssh_in" {
  count             = length(var.admin_ssh_cidrs) > 0 ? 1 : 0
  type              = "ingress"
  security_group_id = aws_security_group.lan1.id
  description       = "SSH from admin CIDRs"
  from_port         = 22
  to_port           = 22
  protocol          = "tcp"
  cidr_blocks       = var.admin_ssh_cidrs
}

# Client traffic: DNS + DHCP.
resource "aws_security_group_rule" "lan1_dns_udp" {
  type              = "ingress"
  security_group_id = aws_security_group.lan1.id
  description       = "DNS (UDP)"
  from_port         = 53
  to_port           = 53
  protocol          = "udp"
  cidr_blocks       = local.dns_cidrs
}

resource "aws_security_group_rule" "lan1_dns_tcp" {
  type              = "ingress"
  security_group_id = aws_security_group.lan1.id
  description       = "DNS (TCP, for over-512B responses and AXFR/IXFR from trusted peers)"
  from_port         = 53
  to_port           = 53
  protocol          = "tcp"
  cidr_blocks       = local.dns_cidrs
}

resource "aws_security_group_rule" "lan1_dhcp_clients" {
  type              = "ingress"
  security_group_id = aws_security_group.lan1.id
  description       = "DHCP server port (UDP 67) from clients/relays"
  from_port         = 67
  to_port           = 67
  protocol          = "udp"
  cidr_blocks       = local.dhcp_cidrs
}

resource "aws_security_group_rule" "lan1_dhcp_replies" {
  type              = "ingress"
  security_group_id = aws_security_group.lan1.id
  description       = "DHCP client port (UDP 68) - responses from relays"
  from_port         = 68
  to_port           = 68
  protocol          = "udp"
  cidr_blocks       = local.dhcp_cidrs
}

resource "aws_security_group_rule" "lan1_api_proxy" {
  count             = var.enable_api_proxy ? 1 : 0
  type              = "ingress"
  security_group_id = aws_security_group.lan1.id
  description       = "Infoblox AWS API Proxy (TCP 8787)"
  from_port         = 8787
  to_port           = 8787
  protocol          = "tcp"
  cidr_blocks       = var.mgmt_ingress_cidrs
}

resource "aws_security_group_rule" "lan1_multi_gm" {
  count             = var.enable_multi_grid_master ? 1 : 0
  type              = "ingress"
  security_group_id = aws_security_group.lan1.id
  description       = "Multi-Grid-Master comms (TCP 21195-21320)"
  from_port         = 21195
  to_port           = 21320
  protocol          = "tcp"
  cidr_blocks       = var.mgmt_ingress_cidrs
}

resource "aws_security_group_rule" "lan1_reporting_intra_vpc" {
  for_each          = var.enable_reporting_ports ? toset([for p in local.reporting_ports : tostring(p)]) : toset([])
  type              = "ingress"
  security_group_id = aws_security_group.lan1.id
  description       = "Reporting member port ${each.key}"
  from_port         = tonumber(each.key)
  to_port           = tonumber(each.key)
  protocol          = "tcp"
  cidr_blocks       = [var.vpc_cidr]
}

resource "aws_security_group_rule" "lan1_extra" {
  for_each          = { for i, r in var.extra_ingress_lan1 : tostring(i) => r }
  type              = "ingress"
  security_group_id = aws_security_group.lan1.id
  description       = each.value.description
  from_port         = each.value.from_port
  to_port           = each.value.to_port
  protocol          = each.value.protocol
  cidr_blocks       = length(each.value.cidr_blocks) > 0 ? each.value.cidr_blocks : null
  self              = each.value.self ? true : null
}

resource "aws_security_group_rule" "lan1_egress_all" {
  type              = "egress"
  security_group_id = aws_security_group.lan1.id
  description       = "All egress (recursion, forwarders, NTP, etc.)"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  cidr_blocks       = ["0.0.0.0/0"]
}

# =============================================================================
# HA SG (eth2): peer-only VRRP + cloud-API-driven IP move.
# =============================================================================
resource "aws_security_group" "ha" {
  name        = "${var.pop_name}-nios-ha"
  description = "NIOS HA (eth2): peer-only VRRP UDP 802."
  vpc_id      = var.vpc_id
  tags        = merge(local.common_tags, { Name = "${var.pop_name}-nios-ha" })
}

resource "aws_security_group_rule" "ha_vrrp_self" {
  type              = "ingress"
  security_group_id = aws_security_group.ha.id
  description       = "VM VRRP between HA peers (UDP 802)"
  from_port         = 802
  to_port           = 802
  protocol          = "udp"
  self              = true
}

# The HA VIP is a secondary IP of the HA ENI, so everything that reaches the
# VIP (members joining the grid, Grid Manager, WAPI, SSH, DNS on an HA
# member) is filtered by this SG, not by the LAN1 SG.
resource "aws_security_group_rule" "ha_grid_vpn_from_lan1" {
  type                     = "ingress"
  security_group_id        = aws_security_group.ha.id
  description              = "Grid VPN to the VIP from grid members (LAN1)"
  from_port                = 1194
  to_port                  = 1194
  protocol                 = "udp"
  source_security_group_id = aws_security_group.lan1.id
}

resource "aws_security_group_rule" "ha_grid_comms_from_lan1" {
  type                     = "ingress"
  security_group_id        = aws_security_group.ha.id
  description              = "Grid comms to the VIP from grid members (LAN1)"
  from_port                = 2114
  to_port                  = 2114
  protocol                 = "udp"
  source_security_group_id = aws_security_group.lan1.id
}

resource "aws_security_group_rule" "ha_grid_vpn_self" {
  type              = "ingress"
  security_group_id = aws_security_group.ha.id
  description       = "Grid VPN between HA ENIs / VIPs"
  from_port         = 1194
  to_port           = 1194
  protocol          = "udp"
  self              = true
}

resource "aws_security_group_rule" "ha_grid_comms_self" {
  type              = "ingress"
  security_group_id = aws_security_group.ha.id
  description       = "Grid comms between HA ENIs / VIPs"
  from_port         = 2114
  to_port           = 2114
  protocol          = "udp"
  self              = true
}

resource "aws_security_group_rule" "ha_https_in" {
  type              = "ingress"
  security_group_id = aws_security_group.ha.id
  description       = "Grid UI/API on the VIP from operator CIDRs"
  from_port         = 443
  to_port           = 443
  protocol          = "tcp"
  cidr_blocks       = var.mgmt_ingress_cidrs
}

resource "aws_security_group_rule" "ha_ssh_in" {
  count             = length(var.admin_ssh_cidrs) > 0 ? 1 : 0
  type              = "ingress"
  security_group_id = aws_security_group.ha.id
  description       = "SSH on the VIP from admin CIDRs"
  from_port         = 22
  to_port           = 22
  protocol          = "tcp"
  cidr_blocks       = var.admin_ssh_cidrs
}

# An HA member pair serves DNS / DHCP on its VIP.
resource "aws_security_group_rule" "ha_dns_udp" {
  type              = "ingress"
  security_group_id = aws_security_group.ha.id
  description       = "DNS (UDP) on the VIP"
  from_port         = 53
  to_port           = 53
  protocol          = "udp"
  cidr_blocks       = local.dns_cidrs
}

resource "aws_security_group_rule" "ha_dns_tcp" {
  type              = "ingress"
  security_group_id = aws_security_group.ha.id
  description       = "DNS (TCP) on the VIP"
  from_port         = 53
  to_port           = 53
  protocol          = "tcp"
  cidr_blocks       = local.dns_cidrs
}

resource "aws_security_group_rule" "ha_dhcp_clients" {
  type              = "ingress"
  security_group_id = aws_security_group.ha.id
  description       = "DHCP server port (UDP 67) on the VIP"
  from_port         = 67
  to_port           = 67
  protocol          = "udp"
  cidr_blocks       = local.dhcp_cidrs
}

resource "aws_security_group_rule" "ha_egress_all" {
  type              = "egress"
  security_group_id = aws_security_group.ha.id
  description       = "All egress - needed for EC2 API calls on failover"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  cidr_blocks       = ["0.0.0.0/0"]
}
