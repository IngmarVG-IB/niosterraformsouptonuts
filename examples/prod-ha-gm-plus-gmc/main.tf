# ============================================================================
# Showcase example.
#
# The real composition lives in modules/aws/pop. This example just supplies
# the AWS provider config + forwards inputs — it exists to demonstrate the
# intended usage from a single, runnable root.
#
# Env roots under envs/ consume modules/aws/pop directly; do not copy this
# file into envs/ and double-source.
# ============================================================================

module "pop" {
  source = "../../modules/aws/pop"

  pop_name           = var.pop_name
  availability_zones = var.availability_zones
  vpc_cidr           = var.vpc_cidr

  mgmt_ingress_cidrs = var.mgmt_ingress_cidrs
  admin_ssh_cidrs    = var.admin_ssh_cidrs

  ami_source          = var.ami_source
  nios_version_prefix = var.nios_version_prefix
  private_ami_id      = var.private_ami_id
  mgmt_access_mode    = var.mgmt_access_mode

  enable_vip_eip          = var.enable_vip_eip
  enable_backup_s3        = var.enable_backup_s3
  enable_kms_cmk          = var.enable_kms_cmk
  enable_cw_alarms        = var.enable_cw_alarms
  enable_route53_internal = var.enable_route53_internal
  enable_nat_gateway      = var.enable_nat_gateway

  alarm_email        = var.alarm_email
  transit_gateway_id = var.transit_gateway_id
  licensing_mode     = var.licensing_mode

  ha_formation      = var.ha_formation
  wapi_tls_insecure = var.wapi_tls_insecure
  wapi_ca_cert_file = var.wapi_ca_cert_file
}
