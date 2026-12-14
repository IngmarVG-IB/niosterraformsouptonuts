variable "target_platform" {
  description = "Platform the replacement grid will be redeployed onto: aws | azure | gcp | oci | vmware | proxmox | kvm | openstack | nutanix | hyperv | openshift."
  type        = string
}

variable "source_platform" {
  description = "Platform the grid is migrating FROM (informational; migration is always a clean redeploy so the source rarely constrains the target). Empty = unspecified."
  type        = string
  default     = ""
}

variable "members" {
  description = "The grid's members (from the grid template). Only role/services/model/ha_enabled matter for compatibility."
  type = list(object({
    name       = string
    role       = string
    services   = optional(list(string), [])
    model      = optional(string, "")
    ha_enabled = optional(bool, false)
  }))
}

variable "nios_version" {
  description = "Target NIOS version. Gates version-dependent capabilities (e.g. cloud HA on AWS/Azure requires >= 9.0.4)."
  type        = string
  default     = "9.0.8"
}

variable "allow_hyperv_gm" {
  description = "Acknowledge running GM/GMC on Hyper-V (Infoblox best practice does NOT recommend it). Mirrors modules/hyperv/grid_node var.gm_role_allowed. Leave false to hard-fail GM/GMC on a Hyper-V target."
  type        = bool
  default     = false
}
