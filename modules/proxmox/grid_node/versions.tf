terraform {
  required_version = ">= 1.6.0"

  required_providers {
    # bpg/proxmox is the modern, actively-maintained Proxmox VE provider.
    # telmate/proxmox is an older alternative — if you're locked to it,
    # the resource names below need rework (proxmox_vm_qemu vs
    # proxmox_virtual_environment_vm, etc.).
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
