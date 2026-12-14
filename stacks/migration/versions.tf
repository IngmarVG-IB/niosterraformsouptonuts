terraform {
  required_version = ">= 1.6.0"

  required_providers {
    # bpg/proxmox — same provider modules/proxmox/grid_node targets. Pin with a
    # ceiling per the repo-wide dependency policy (docs/dependency-security.md):
    # unbounded `>=` lets a breaking major or a compromised release in silently.
    proxmox = {
      source  = "bpg/proxmox"
      version = ">= 0.55.0, < 1.0.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.6.0, < 4.0.0"
    }
  }
}
