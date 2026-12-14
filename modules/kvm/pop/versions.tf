terraform {
  required_version = ">= 1.6.0"

  required_providers {
    libvirt = {
      source = "dmacvicar/libvirt"
      # See modules/kvm/grid_node/versions.tf — < 0.9.0 avoids the breaking
      # libvirt_volume schema change in v0.9.x. docs/dependency-security.md.
      version = ">= 0.7.6, < 0.9.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.6.0, < 4.0.0"
    }
  }
}
