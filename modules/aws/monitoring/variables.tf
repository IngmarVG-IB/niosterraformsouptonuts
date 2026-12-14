variable "pop_name" {
  description = "POP identifier."
  type        = string
}

variable "instance_ids" {
  description = "Map of node-name → EC2 instance ID to monitor."
  type        = map(string)
}

variable "alarm_email" {
  description = "Optional email endpoint for the SNS topic. Leave empty to only create the topic for external wiring."
  type        = string
  default     = ""
}

variable "cpu_threshold_pct" {
  description = "CPU% threshold (5-minute avg) for the high-CPU alarm."
  type        = number
  default     = 80
}

variable "tags" {
  description = "Tags."
  type        = map(string)
  default     = {}
}
