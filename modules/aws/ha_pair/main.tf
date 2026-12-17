terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.0.0, < 7.0.0" }
  }
}

# ============================================================================
# HA pair semantics on AWS (NIOS >= 9.0.4; measured on vNIOS 9.0.8):
#
#   - Both nodes share the AZ and the data subnet (Infoblox requirement):
#     LAN1 and HA ENIs of both nodes and the VIP are in one subnet.
#   - The VIP is a secondary private IP on node-A's HA ENI at launch. NIOS
#     moves it between the HA ENIs on failover (ec2:Unassign/Assign
#     PrivateIpAddresses); the HA ENIs ignore address changes after creation.
#   - BOTH nodes boot standalone (no cloud-init gridmaster block). The old
#     path, node-B joining node-A at first boot and HA being configured by
#     hand afterwards, races the GM's own configuration: the join needs the
#     final shared secret and member object on the GM at node-B's first boot.
#   - terraform_data.ha_formation then forms the pair over WAPI
#     (scripts/form-ha.sh), from the host running terraform apply:
#       role = "gm":     on node-A set the grid shared secret + grid DNS
#                        resolver, PUT the GM member with the HA fields and a
#                        member-level DNS resolver, wait for WAPI on the VIP,
#                        then join node-B against the VIP.
#       role = "member": POST the HA member object on the GM
#                        (gridmaster_ip_addr), then join both nodes to it.
#     ha_formation = "manual" skips this; docs/aws-ha-architecture.md has the
#     same steps for running by hand.
#   - NIOS resolves ec2.<region>.amazonaws.com / iam.amazonaws.com through
#     the DNS resolver set here (default: the VPC's AmazonProvidedDNS at VPC
#     CIDR base + 2). Without a resolver every grid PUT on a cloud-HA grid
#     fails with HTTP 400.
# ============================================================================

data "aws_subnet" "data" {
  id = var.data_subnet_id
}

data "aws_vpc" "this" {
  id = data.aws_subnet.data.vpc_id
}

locals {
  common_tags = merge(var.tags, {
    "nios:pop"       = var.pop_name
    "nios:module"    = "ha_pair"
    "nios:pair_name" = var.pair_name
  })
}

module "node_a" {
  source = "../grid_node"

  name                   = "${var.pair_name}-a"
  pop_name               = var.pop_name
  role                   = var.role
  services               = var.services
  model                  = var.model
  instance_type_override = var.instance_type_override

  ha_enabled         = true
  ha_vip_floats_here = true # active side owns the VIP at bootstrap

  az                   = var.az
  mgmt_subnet_id       = var.mgmt_subnet_id
  data_subnet_id       = var.data_subnet_id
  mgmt_sg_ids          = var.mgmt_sg_ids
  lan1_sg_ids          = var.lan1_sg_ids
  ha_sg_ids            = var.ha_sg_ids
  iam_instance_profile = var.iam_instance_profile

  ami_source           = var.ami_source
  nios_version_prefix  = var.nios_version_prefix
  private_ami_id       = var.private_ami_id
  ebs_size_gb          = var.ebs_size_gb
  ebs_type             = var.ebs_type
  kms_key_id           = var.kms_key_id
  temp_licenses        = var.temp_licenses
  licensing_mode       = var.licensing_mode
  metadata_http_tokens = var.metadata_http_tokens
  ntp_servers          = var.ntp_servers

  remote_console_enabled = var.remote_console_enabled

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
  # Boots standalone; terraform_data.ha_formation makes it the HA node 1.
  gridmaster_ip_addr = ""

  tags = local.common_tags
}

module "node_b" {
  source = "../grid_node"

  name                   = "${var.pair_name}-b"
  pop_name               = var.pop_name
  role                   = var.role
  services               = var.services
  model                  = var.model
  instance_type_override = var.instance_type_override

  ha_enabled         = true
  ha_vip_floats_here = false # VIP lives on node-A until first failover

  az                   = var.az
  mgmt_subnet_id       = var.mgmt_subnet_id
  data_subnet_id       = var.data_subnet_id
  mgmt_sg_ids          = var.mgmt_sg_ids
  lan1_sg_ids          = var.lan1_sg_ids
  ha_sg_ids            = var.ha_sg_ids
  iam_instance_profile = var.iam_instance_profile

  ami_source           = var.ami_source
  nios_version_prefix  = var.nios_version_prefix
  private_ami_id       = var.private_ami_id
  ebs_size_gb          = var.ebs_size_gb
  ebs_type             = var.ebs_type
  kms_key_id           = var.kms_key_id
  temp_licenses        = var.temp_licenses
  licensing_mode       = var.licensing_mode
  metadata_http_tokens = var.metadata_http_tokens
  ntp_servers          = var.ntp_servers

  remote_console_enabled = var.remote_console_enabled

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
  # Boots standalone too; terraform_data.ha_formation joins it to the pair
  # over WAPI once the HA fields are saved on the GM.
  gridmaster_ip_addr = ""

  tags = local.common_tags
}

# ---------- Stable VIP ----------
#
# The VIP is created as the secondary private IP of node-A's HA ENI. After a
# failover NIOS moves it to node-B's HA ENI, so reading it from node-A on every
# refresh would make it disappear. Capture it once at creation; ignore later
# changes of the input so the value stays the VIP for the life of the pair.
resource "terraform_data" "vip" {
  input = try(tolist(module.node_a.ha_secondary_ips)[0], "")

  lifecycle {
    ignore_changes = [input]
  }
}

locals {
  vip           = terraform_data.vip.output
  dns_resolvers = length(var.dns_resolvers) > 0 ? var.dns_resolvers : [cidrhost(data.aws_vpc.this.cidr_block, 2)]
  # VRRP router_id must be unique among HA pairs in the same subnet. Default:
  # derived from the VIP's last octet (1..255). Set ha_router_id if two pairs
  # in one subnet could collide.
  router_id = var.ha_router_id > 0 ? var.ha_router_id : (tonumber(element(split(".", local.vip), 3)) % 255) + 1
  member_host_name = (var.member_host_name != "" ? var.member_host_name
  : var.role == "member" ? "${var.pop_name}-${var.pair_name}.localdomain" : "")
  ha_formation_log = var.ha_formation_log_file != "" ? var.ha_formation_log_file : "${path.root}/nios-ha-${var.pop_name}-${var.pair_name}.log"
}

# ---------- HA formation over WAPI ----------
#
# Runs once, when the pair is created (or either instance is replaced).
# Terraform suppresses local-exec output because the environment carries the
# admin password and grid secret; progress (no secrets) goes to
# local.ha_formation_log: tail -f it during apply. A run takes ~15-20 min
# after launch on 9.0.8: ~13.5 min until WAPI answers on a fresh node, ~3.5
# min for the GM restart into HA, ~4.5 min until both nodes are WORKING.
resource "terraform_data" "ha_formation" {
  count = var.ha_formation == "wapi" ? 1 : 0

  triggers_replace = [module.node_a.instance_id, module.node_b.instance_id]
  # Only for ordering (e.g. EC2/IAM interface endpoints must exist before
  # NIOS validates the HA configuration).
  input = var.formation_dependencies

  provisioner "local-exec" {
    interpreter = ["bash"]
    command     = "${path.module}/scripts/form-ha.sh"
    environment = {
      NIOS_ADMIN_USER     = var.admin_username
      NIOS_ADMIN_PASSWORD = var.admin_password
      NIOS_GRID_SECRET    = var.grid_shared_secret
      ROLE                = var.role
      GM_ADDR             = var.gridmaster_ip_addr
      NODE_A_LAN1         = module.node_a.lan1_private_ip
      NODE_A_HA_IP        = module.node_a.ha_private_ip
      NODE_A_HA_ENI       = module.node_a.ha_eni_id
      NODE_B_LAN1         = module.node_b.lan1_private_ip
      NODE_B_HA_IP        = module.node_b.ha_private_ip
      NODE_B_HA_ENI       = module.node_b.ha_eni_id
      VIP                 = local.vip
      SUBNET_MASK         = cidrnetmask(data.aws_subnet.data.cidr_block)
      GATEWAY             = cidrhost(data.aws_subnet.data.cidr_block, 1)
      ROUTER_ID           = tostring(local.router_id)
      DNS_RESOLVERS       = jsonencode(local.dns_resolvers)
      HOST_NAME           = local.member_host_name
      WAPI_VERSION        = var.wapi_version
      TLS_INSECURE        = tostring(var.wapi_tls_insecure)
      CA_CERT_FILE        = var.wapi_ca_cert_file
      BOOT_TIMEOUT        = tostring(var.ha_boot_timeout_seconds)
      JOIN_TIMEOUT        = tostring(var.ha_join_timeout_seconds)
      LOG_FILE            = local.ha_formation_log
    }
  }

  lifecycle {
    precondition {
      condition     = var.wapi_tls_insecure || var.wapi_ca_cert_file != ""
      error_message = "ha_formation = \"wapi\" talks to NIOS over HTTPS and verifies TLS. A fresh vNIOS presents a self-signed certificate (CN www.infoblox.com, no IP SAN), so set wapi_ca_cert_file to a CA bundle that validates it, or set wapi_tls_insecure = true to skip verification for this private, one-time bootstrap. Or set ha_formation = \"manual\" and follow docs/aws-ha-architecture.md."
    }
    precondition {
      condition     = var.role != "member" || var.gridmaster_ip_addr != ""
      error_message = "role = \"member\" needs gridmaster_ip_addr (the GM VIP) so the HA member object can be created on the GM and both nodes can join it."
    }
  }
}

# ---------- Optional EIP on the floating VIP ----------

resource "aws_eip" "vip" {
  count  = var.enable_vip_eip ? 1 : 0
  domain = "vpc"
  tags   = merge(local.common_tags, { Name = "${var.pop_name}-${var.pair_name}-vip-eip" })
}

resource "aws_eip_association" "vip" {
  count                = var.enable_vip_eip ? 1 : 0
  allocation_id        = aws_eip.vip[0].id
  network_interface_id = module.node_a.ha_eni_id
  private_ip_address   = local.vip

  lifecycle {
    # NIOS re-associates the EIP to the surviving peer on failover.
    ignore_changes = [network_interface_id, private_ip_address]
  }
}
