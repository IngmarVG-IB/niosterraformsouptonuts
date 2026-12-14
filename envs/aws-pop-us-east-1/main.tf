# Per-POP root for us-east-1. Sources modules/aws/pop directly — not the
# examples/ wrapper. Each POP has its own Terraform state and backend.

provider "aws" {
  region = "us-east-1"
  default_tags {
    tags = {
      "nios:pop"        = "use1"
      "nios:managed_by" = "terraform"
      "nios:env"        = "aws-pop-us-east-1"
    }
  }
}

module "pop" {
  source = "../../modules/aws/pop"

  pop_name           = "use1"
  availability_zones = ["us-east-1a", "us-east-1b", "us-east-1c"]
  vpc_cidr           = var.vpc_cidr
  mgmt_ingress_cidrs = var.mgmt_ingress_cidrs
  admin_ssh_cidrs    = var.admin_ssh_cidrs

  ami_source       = var.ami_source
  mgmt_access_mode = var.mgmt_access_mode
  enable_vip_eip   = var.enable_vip_eip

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

output "gm_vip_private_ip" { value = module.pop.gm_vip_private_ip }
output "bastion_instance_id" { value = module.pop.bastion_instance_id }
output "node_ips" { value = module.pop.node_ips }
output "vpc_cidr" { value = module.pop.vpc_cidr }

output "_admin_password" {
  value     = module.pop._admin_password
  sensitive = true
}

output "_grid_shared_secret" {
  value     = module.pop._grid_shared_secret
  sensitive = true
}
