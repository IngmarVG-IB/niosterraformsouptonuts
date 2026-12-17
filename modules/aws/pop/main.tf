# ============================================================================
# POP composition: HA Grid Master pair + GMC + two DNS/DHCP members + reporting.
# The real production composition. Both envs/ and examples/ source this module.
# ============================================================================

resource "random_password" "admin" {
  length  = 24
  special = true
  # NIOS 9.2.0 rejects cloud-init admin passwords without at least one
  # lower, upper, digit and symbol, with symbols from !@#$%^&*(); 9.0.9
  # asks for 16+ characters on the next change. ignore_changes keeps these
  # newer settings from replacing (rotating) passwords already generated.
  min_lower        = 1
  min_upper        = 1
  min_numeric      = 1
  min_special      = 1
  override_special = "!@#$%^&*()"
  lifecycle {
    ignore_changes = [min_lower, min_upper, min_numeric, min_special, override_special]
  }
}

resource "random_password" "grid_shared_secret" {
  length  = 32
  special = false # NIOS shared-secret should be alphanumeric
}

data "aws_region" "current" {}

locals {
  # NIOS cloud HA needs the EC2 API (VIP move) and the IAM API (role check on
  # HA save). The data subnets have no internet route without NAT, so the
  # POP adds interface endpoints in the HA pair's AZ. com.amazonaws.iam only
  # exists in us-east-1; other regions need NAT (enable_nat_gateway) for it.
  cloud_api_endpoint_iam = var.enable_cloud_api_endpoints && data.aws_region.current.region == "us-east-1"
}

module "vpc" {
  source = "../vpc"

  pop_name           = var.pop_name
  vpc_cidr           = var.vpc_cidr
  availability_zones = var.availability_zones
  enable_nat_gateway = var.enable_nat_gateway
  transit_gateway_id = var.transit_gateway_id

  enable_ec2_interface_endpoint = var.enable_cloud_api_endpoints
  enable_iam_interface_endpoint = local.cloud_api_endpoint_iam
  interface_endpoint_azs        = [var.availability_zones[0]]
}

check "cloud_ha_reaches_iam" {
  assert {
    condition     = local.cloud_api_endpoint_iam || var.enable_nat_gateway
    error_message = "The GM HA pair must reach https://iam.amazonaws.com/ when HA is saved, but there is no IAM interface endpoint (only offered in us-east-1, or enable_cloud_api_endpoints = false) and enable_nat_gateway = false. Enable NAT or provide another egress path, or HA formation will fail with \"Unable to resolve the cloud endpoint for validation\"."
  }
}

module "security" {
  source = "../security"

  pop_name               = var.pop_name
  vpc_id                 = module.vpc.vpc_id
  vpc_cidr               = module.vpc.vpc_cidr
  mgmt_ingress_cidrs     = var.mgmt_ingress_cidrs
  admin_ssh_cidrs        = var.admin_ssh_cidrs
  enable_reporting_ports = true # this POP has rpt-a
}

module "iam" {
  source = "../iam"

  pop_name            = var.pop_name
  enable_eip_floating = var.enable_vip_eip
}

module "kms" {
  count  = var.enable_kms_cmk ? 1 : 0
  source = "../kms"

  pop_name = var.pop_name
}

locals {
  kms_key_arn = var.enable_kms_cmk ? module.kms[0].key_arn : ""
}

module "gm_pair" {
  source = "../ha_pair"

  pop_name  = var.pop_name
  pair_name = "gm"
  role      = "gm"
  model     = "IB-V1516"
  services  = ["grid"]

  az             = var.availability_zones[0]
  mgmt_subnet_id = module.vpc.mgmt_subnet_ids[var.availability_zones[0]]
  data_subnet_id = module.vpc.data_subnet_ids[var.availability_zones[0]]
  mgmt_sg_ids    = [module.security.mgmt_sg_id]
  lan1_sg_ids    = [module.security.lan1_sg_id]
  ha_sg_ids      = [module.security.ha_sg_id]

  iam_instance_profile = module.iam.instance_profile_name
  enable_vip_eip       = var.enable_vip_eip

  admin_password     = random_password.admin.result
  grid_shared_secret = random_password.grid_shared_secret.result

  ami_source          = var.ami_source
  nios_version_prefix = var.nios_version_prefix
  private_ami_id      = var.private_ami_id
  kms_key_id          = local.kms_key_arn

  licensing_mode = var.licensing_mode

  # HA formation over WAPI (see modules/aws/ha_pair). The resolver is the
  # VPC's AmazonProvidedDNS, which answers the endpoint names privately.
  ha_formation           = var.ha_formation
  dns_resolvers          = [module.vpc.vpc_dns_resolver]
  wapi_tls_insecure      = var.wapi_tls_insecure
  wapi_ca_cert_file      = var.wapi_ca_cert_file
  formation_dependencies = values(module.vpc.interface_endpoint_ids)
}

module "standalone" {
  source   = "../grid_node"
  for_each = local.standalone_nodes

  name     = each.value.name
  pop_name = var.pop_name
  role     = each.value.role
  services = each.value.services
  model    = each.value.model

  ha_enabled     = false
  az             = each.value.az
  mgmt_subnet_id = module.vpc.mgmt_subnet_ids[each.value.az]
  data_subnet_id = module.vpc.data_subnet_ids[each.value.az]
  mgmt_sg_ids    = [module.security.mgmt_sg_id]
  lan1_sg_ids    = [module.security.lan1_sg_id]

  iam_instance_profile = module.iam.instance_profile_name

  ami_source          = var.ami_source
  nios_version_prefix = var.nios_version_prefix
  private_ami_id      = var.private_ami_id
  kms_key_id          = local.kms_key_arn

  temp_licenses  = each.value.temp_licenses
  licensing_mode = var.licensing_mode

  admin_password     = random_password.admin.result
  grid_shared_secret = random_password.grid_shared_secret.result
  gridmaster_ip_addr = module.gm_pair.vip_private_ip
}

# ---- Grid-wide topology validation (best-practice guardrails) ----
#
# Emits warnings / hard errors for well-known Infoblox design anti-patterns.
# Fed from declared local.nodes (not module.standalone outputs) so
# preconditions fail at plan time — before any EC2 is provisioned.

module "grid_topology" {
  source = "../grid_topology"

  pop_name         = var.pop_name
  standalone_nodes = [for n in local.nodes : { name = n.name, role = n.role, model = n.model, az = n.az, services = n.services }]
  ha_gm_enabled    = true
  gm_model         = "IB-V1516"
  gm_az            = var.availability_zones[0]
  gm_services      = ["grid"] # offload DNS/DHCP to members per best practice

  reporting_instance_types = {
    for k, m in module.standalone : k => m.instance_type
    if m.role == "reporting"
  }
}

module "bastion" {
  count  = var.mgmt_access_mode == "bastion_ssm" ? 1 : 0
  source = "../bastion_ssm"

  pop_name  = var.pop_name
  vpc_id    = module.vpc.vpc_id
  subnet_id = module.vpc.mgmt_subnet_ids[var.availability_zones[0]]
}

module "backup_s3" {
  count  = var.enable_backup_s3 ? 1 : 0
  source = "../backup_s3"

  pop_name    = var.pop_name
  kms_key_arn = local.kms_key_arn
}

module "monitoring" {
  count  = var.enable_cw_alarms ? 1 : 0
  source = "../monitoring"

  pop_name = var.pop_name
  instance_ids = merge(
    {
      "gm-a" = module.gm_pair.node_a_instance_id
      "gm-b" = module.gm_pair.node_b_instance_id
    },
    { for k, m in module.standalone : k => m.instance_id },
  )
  alarm_email = var.alarm_email
}

module "route53_internal" {
  count  = var.enable_route53_internal ? 1 : 0
  source = "../route53_internal"

  pop_name  = var.pop_name
  vpc_id    = module.vpc.vpc_id
  zone_name = "${var.pop_name}.grid.internal"
  records = merge(
    {
      "gm-a"   = module.gm_pair.node_a_lan1_private_ip
      "gm-b"   = module.gm_pair.node_b_lan1_private_ip
      "gm-vip" = module.gm_pair.vip_private_ip
    },
    { for k, m in module.standalone : k => m.lan1_private_ip },
  )
}
