variable "grid_template_path" {
  description = "Path to the grid template (docs/grid-template-schema.md). Defaults to the migration stack's example so `terraform plan` works out of the box."
  type        = string
  default     = "../../stacks/migration/grid-template.example.yaml"
}

variable "target_platform" {
  description = "Platform to test the migration against. Empty = use the template's target.platform. Set this to try a different target without editing the template (aws|azure|gcp|oci|vmware|proxmox|kvm|openstack|nutanix|hyperv|openshift)."
  type        = string
  default     = ""
}

variable "source_platform" {
  description = "Platform migrating FROM (informational)."
  type        = string
  default     = ""
}

variable "nios_version" {
  description = "Target NIOS version (gates cloud-HA min-version checks)."
  type        = string
  default     = "9.0.8"
}

variable "allow_hyperv_gm" {
  description = "Acknowledge GM/GMC on a Hyper-V target (not recommended)."
  type        = bool
  default     = false
}
