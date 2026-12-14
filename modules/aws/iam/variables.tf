variable "pop_name" {
  description = "POP identifier used as name/tag prefix."
  type        = string
}

variable "enable_eip_floating" {
  description = "Grant ec2:AssociateAddress + ec2:DescribeAddresses so NIOS cloud-HA can float an EIP on top of the secondary private IP. Required when ha_pair is deployed with an EIP."
  type        = bool
  default     = false
}

variable "extra_policy_arns" {
  description = "Additional managed-policy ARNs to attach to the NIOS instance role (e.g. AmazonSSMManagedInstanceCore for SSM-managed troubleshooting on the bastion)."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
