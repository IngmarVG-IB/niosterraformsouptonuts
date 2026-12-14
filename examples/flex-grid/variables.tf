variable "region" {
  type    = string
  default = "us-east-1"
}
variable "pop_name" {
  type    = string
  default = "flex-lab"
}
variable "availability_zones" {
  type    = list(string)
  default = ["us-east-1a"]
}
variable "vpc_cidr" {
  type    = string
  default = "10.77.0.0/16"
}
variable "mgmt_ingress_cidrs" { type = list(string) }
variable "admin_ssh_cidrs" {
  type    = list(string)
  default = []
}
variable "ami_source" {
  type    = string
  default = "byol"
}
variable "nios_version_prefix" {
  type    = string
  default = "9.0"
}

variable "licensing_mode" {
  description = "\"flex\" (default — Flex Grid Activation) or \"flex_msp\" (Flex Grid Activation for Managed Services). static is NOT accepted in this example; use examples/prod-ha-gm-plus-gmc instead."
  type        = string
  default     = "flex"
  validation {
    condition     = contains(["flex", "flex_msp"], var.licensing_mode)
    error_message = "examples/flex-grid only supports flex or flex_msp. For static, use examples/prod-ha-gm-plus-gmc."
  }
}
