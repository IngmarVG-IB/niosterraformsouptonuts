terraform {
  required_version = ">= 1.6.0"

  required_providers {
    # Same providers and ceilings as stacks/migration, which this stack wraps
    # (docs/dependency-security.md).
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
