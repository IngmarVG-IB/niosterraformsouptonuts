variable "pop_name" {
  description = "POP identifier."
  type        = string
}

variable "vpc_id" {
  description = "VPC ID to associate with the private hosted zone."
  type        = string
}

variable "zone_name" {
  description = "Private zone name (e.g. \"grid.internal\" or \"<pop>.nios.internal\")."
  type        = string
  default     = "grid.internal"
}

variable "records" {
  description = "Map of short hostname → LAN1 IPv4 address to create as A records."
  type        = map(string)
  default     = {}
}

variable "ttl" {
  description = "TTL for A records."
  type        = number
  default     = 300
}

variable "tags" {
  description = "Tags."
  type        = map(string)
  default     = {}
}
