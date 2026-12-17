# ============================================================================
# Lab example — smallest viable Grid: one standalone GM + one member.
# Not HA. For POC, demos, developer sandboxes. Do not run in production.
# ============================================================================

terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws    = { source = "hashicorp/aws", version = ">= 6.0.0, < 7.0.0" }
    random = { source = "hashicorp/random", version = ">= 3.6.0, < 4.0.0" }
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      "nios:pop"        = var.pop_name
      "nios:managed_by" = "terraform"
      "nios:example"    = "lab-single-gm"
    }
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}
variable "pop_name" {
  type    = string
  default = "lab"
}
variable "availability_zones" {
  type    = list(string)
  default = ["us-east-1a"]
}
variable "vpc_cidr" {
  type    = string
  default = "10.99.0.0/16"
}
variable "mgmt_ingress_cidrs" { type = list(string) }
variable "ami_source" {
  type    = string
  default = "byol"
}
variable "licensing_mode" {
  type    = string
  default = "static"
}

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
  special = false
}

module "vpc" {
  source = "../../modules/aws/vpc"

  pop_name           = var.pop_name
  vpc_cidr           = var.vpc_cidr
  availability_zones = var.availability_zones
}

module "security" {
  source = "../../modules/aws/security"

  pop_name           = var.pop_name
  vpc_id             = module.vpc.vpc_id
  vpc_cidr           = module.vpc.vpc_cidr
  mgmt_ingress_cidrs = var.mgmt_ingress_cidrs
}

module "iam" {
  source   = "../../modules/aws/iam"
  pop_name = var.pop_name
}

module "gm" {
  source = "../../modules/aws/grid_node"

  name     = "gm"
  pop_name = var.pop_name
  role     = "gm"
  model    = "IB-V926"

  ha_enabled           = false
  az                   = var.availability_zones[0]
  mgmt_subnet_id       = module.vpc.mgmt_subnet_ids[var.availability_zones[0]]
  data_subnet_id       = module.vpc.data_subnet_ids[var.availability_zones[0]]
  mgmt_sg_ids          = [module.security.mgmt_sg_id]
  lan1_sg_ids          = [module.security.lan1_sg_id]
  iam_instance_profile = module.iam.instance_profile_name

  ami_source     = var.ami_source
  licensing_mode = var.licensing_mode

  admin_password     = random_password.admin.result
  grid_shared_secret = random_password.grid_shared_secret.result
}

module "member" {
  source = "../../modules/aws/grid_node"

  name     = "mem-a"
  pop_name = var.pop_name
  role     = "member"
  services = ["dns", "dhcp"]
  model    = "IB-V926"

  ha_enabled           = false
  az                   = var.availability_zones[0]
  mgmt_subnet_id       = module.vpc.mgmt_subnet_ids[var.availability_zones[0]]
  data_subnet_id       = module.vpc.data_subnet_ids[var.availability_zones[0]]
  mgmt_sg_ids          = [module.security.mgmt_sg_id]
  lan1_sg_ids          = [module.security.lan1_sg_id]
  iam_instance_profile = module.iam.instance_profile_name

  ami_source     = var.ami_source
  licensing_mode = var.licensing_mode

  admin_password     = random_password.admin.result
  grid_shared_secret = random_password.grid_shared_secret.result
  gridmaster_ip_addr = module.gm.lan1_private_ip
}

module "grid_topology" {
  source = "../../modules/aws/grid_topology"

  pop_name = var.pop_name
  standalone_nodes = [{
    name     = "mem-a"
    role     = "member"
    model    = "IB-V926"
    az       = var.availability_zones[0]
    services = ["dns", "dhcp"]
  }]
  ha_gm_enabled = false
  gm_model      = "IB-V926"
  gm_az         = var.availability_zones[0]
  gm_services   = ["grid"]
  allow_no_gmc  = true # POC lab; no DR requirement
}

output "gm_lan1_ip" { value = module.gm.lan1_private_ip }
output "member_lan1_ip" { value = module.member.lan1_private_ip }
output "_admin_password" {
  value     = random_password.admin.result
  sensitive = true
}
