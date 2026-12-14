variable "pop_name" {
  description = "POP identifier."
  type        = string
}

variable "subnet_id" {
  description = "Subnet the bastion will sit in (MGMT subnet of one AZ is typical)."
  type        = string
}

variable "vpc_id" {
  description = "VPC ID (for the bastion's SG)."
  type        = string
}

variable "instance_type" {
  description = "Bastion instance type."
  type        = string
  default     = "t3.micro"
}

variable "tags" {
  description = "Tags."
  type        = map(string)
  default     = {}
}
