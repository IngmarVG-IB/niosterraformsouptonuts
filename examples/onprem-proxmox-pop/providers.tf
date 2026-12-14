# Proxmox provider config for this example root.
#
# Secrets come from variables you should supply outside version control
# (TF_VAR_proxmox_api_token env var, or a gitignored *.auto.tfvars). Never
# hardcode the token here. See docs/dependency-security.md.
#
# The bpg/proxmox provider needs SSH to the PVE node to upload the cloud-init
# snippet (proxmox_virtual_environment_file). Configure the ssh block below.
provider "proxmox" {
  endpoint  = var.proxmox_endpoint
  api_token = var.proxmox_api_token
  insecure  = var.proxmox_insecure

  ssh {
    agent    = var.proxmox_ssh_agent
    username = var.proxmox_ssh_username
  }
}
