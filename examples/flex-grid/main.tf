# ============================================================================
# FLEX side-door example — minimal IB-FLEX GM + one member.
# See ./README.md and ../../docs/flex-licensing.md before using.
# ============================================================================

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      "nios:pop"            = var.pop_name
      "nios:managed_by"     = "terraform"
      "nios:example"        = "flex-grid"
      "nios:licensing_mode" = var.licensing_mode
    }
  }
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
  admin_ssh_cidrs    = var.admin_ssh_cidrs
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
  model    = "IB-V1516"

  ha_enabled           = false
  az                   = var.availability_zones[0]
  mgmt_subnet_id       = module.vpc.mgmt_subnet_ids[var.availability_zones[0]]
  data_subnet_id       = module.vpc.data_subnet_ids[var.availability_zones[0]]
  mgmt_sg_ids          = [module.security.mgmt_sg_id]
  lan1_sg_ids          = [module.security.lan1_sg_id]
  iam_instance_profile = module.iam.instance_profile_name

  ami_source          = var.ami_source
  nios_version_prefix = var.nios_version_prefix
  licensing_mode      = var.licensing_mode

  admin_password     = random_password.admin.result
  grid_shared_secret = random_password.grid_shared_secret.result
}

module "member" {
  source = "../../modules/aws/grid_node"

  name     = "mem"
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

  ami_source          = var.ami_source
  nios_version_prefix = var.nios_version_prefix
  licensing_mode      = var.licensing_mode

  admin_password     = random_password.admin.result
  grid_shared_secret = random_password.grid_shared_secret.result
  gridmaster_ip_addr = module.gm.lan1_private_ip
}

# Grid topology validation — warns on the lab's intentional "non-HA + no GMC"
# simplification. Fine for a lab; a precondition hard-fails if you scale this
# beyond the TE-4015 cap or add a heterogeneous reporting cluster.
module "grid_topology" {
  source = "../../modules/aws/grid_topology"

  pop_name = var.pop_name
  standalone_nodes = [{
    name     = "mem"
    role     = "member"
    model    = "IB-V926"
    az       = var.availability_zones[0]
    services = ["dns", "dhcp"]
  }]
  ha_gm_enabled = false
  gm_model      = "IB-V1516"
  gm_az         = var.availability_zones[0]
  gm_services   = ["grid"]
  allow_no_gmc  = true # lab example; no DR requirement
}
