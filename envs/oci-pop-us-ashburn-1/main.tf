# Per-POP root for OCI us-ashburn-1 (IAD).
# Manages: VCN + subnets + NSGs, all vNIOS grid instances, OCI OSS backup bucket.
# Each POP has its own Terraform state (OCI Object Storage backend).

provider "oci" {
  region       = "us-ashburn-1"
  tenancy_ocid = var.tenancy_ocid
  user_ocid    = var.user_ocid
  fingerprint  = var.fingerprint
  private_key  = var.private_key
}

module "pop" {
  source = "../../modules/oci/pop"

  pop_name            = "ash1"
  compartment_ocid    = var.compartment_ocid
  availability_domain = var.availability_domain
  image_ocid          = var.image_ocid

  vcn_cidr            = var.vcn_cidr
  mgmt_subnet_cidr    = var.mgmt_subnet_cidr
  data_subnets        = var.data_subnets
  admin_ingress_cidrs = var.admin_ingress_cidrs
  enable_nat_gateway  = var.enable_nat_gateway

  nodes          = var.nodes
  default_model  = var.default_model
  external_gm_ip = var.external_gm_ip

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
  licensing_mode     = var.licensing_mode
  ntp_servers        = var.ntp_servers

  tags = {
    "nios:env"        = "oci-pop-us-ashburn-1"
    "nios:managed_by" = "terraform"
  }
}

module "backup" {
  count  = var.enable_backup_oss ? 1 : 0
  source = "../../modules/oci/backup_oss"

  compartment_ocid = var.compartment_ocid
  tenancy_ocid     = var.tenancy_ocid
  pop_name         = "ash1"
  bucket_name      = var.backup_bucket_name
  region           = "us-ashburn-1"
  expiry_days      = var.backup_expiry_days

  tags = {
    "nios:env"        = "oci-pop-us-ashburn-1"
    "nios:managed_by" = "terraform"
  }
}

# ---- Outputs ----

output "vcn_id" { value = module.pop.vcn_id }
output "gm_lan1_ip" { value = module.pop.gm_lan1_ip }
output "node_mgmt_ips" { value = module.pop.node_mgmt_ips }
output "node_lan1_ips" { value = module.pop.node_lan1_ips }
output "node_instance_ids" { value = module.pop.node_instance_ids }

output "backup_bucket" { value = length(module.backup) > 0 ? module.backup[0].bucket_name : null }
output "backup_s3_compat_endpoint" { value = length(module.backup) > 0 ? module.backup[0].s3_compat_endpoint : null }

output "_admin_password" {
  value     = module.pop._admin_password
  sensitive = true
}

output "_grid_shared_secret" {
  value     = module.pop._grid_shared_secret
  sensitive = true
}
