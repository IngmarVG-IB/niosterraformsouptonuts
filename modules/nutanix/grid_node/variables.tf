variable "name" {
  description = "Node name (e.g. \"gm-a\", \"mem-dns-a\"). Unique within the POP."
  type        = string
}

variable "pop_name" {
  description = "POP identifier used as name/tag prefix."
  type        = string
}

variable "role" {
  description = "Grid role: \"gm\" | \"gmc\" | \"member\" | \"reporting\" | \"captive_portal\"."
  type        = string
  validation {
    condition     = contains(["gm", "gmc", "member", "reporting", "captive_portal"], var.role)
    error_message = "role must be one of: gm, gmc, member, reporting, captive_portal."
  }
}

variable "services" {
  description = "Logical services tag list."
  type        = list(string)
  default     = []
}

variable "model" {
  description = "vNIOS model (IB-V926, IB-V1516, …, IB-V5005)."
  type        = string
  validation {
    condition     = can(regex("^(IB|TE|CP)-V[0-9]+[a-z]?$", var.model))
    error_message = "model must match /(IB|TE|CP)-V<digits>[a-z]?/, e.g. IB-V926."
  }
}

variable "licensing_mode" {
  description = "static | flex | flex_msp. See docs/flex-licensing.md."
  type        = string
  default     = "static"
  validation {
    condition     = contains(["static", "flex", "flex_msp"], var.licensing_mode)
    error_message = "licensing_mode must be one of: static, flex, flex_msp."
  }
}

variable "ha_enabled" {
  description = "HA pair membership. AHV supports NIOS VRRP-HA over a shared L2 subnet."
  type        = bool
  default     = false
}

# ---- Nutanix placement ----

variable "cluster_name" {
  description = "Prism Element / Prism Central cluster name. Resolved via data.nutanix_cluster."
  type        = string
}

variable "image_name" {
  description = "Name of the vNIOS image registered in Prism's image service. Operator one-shot: upload the qcow2 via Prism UI or `nutanix_image` resource before invoking this module."
  type        = string
}

# ---- Networking ----

variable "subnet_mgmt" {
  description = "UUID of the Prism subnet for MGMT (eth0)."
  type        = string
}

variable "subnet_lan1" {
  description = "UUID of the Prism subnet for LAN1 (eth1)."
  type        = string
}

variable "subnet_ha" {
  description = "UUID of the Prism subnet for HA (eth2). Required when ha_enabled = true."
  type        = string
  default     = ""
}

# ---- Sizing ----

variable "disk_size_gb" {
  description = "Root disk size (GiB). 0 = per-model default."
  type        = number
  default     = 0
}

variable "reporting_data_volume_gb" {
  description = "Reporting data volume (second vdisk). 0 = auto-derive (1000 on IB-V5005, 500 on other reporting-role models, 0 otherwise)."
  type        = number
  default     = 0
  validation {
    condition     = var.reporting_data_volume_gb >= 0
    error_message = "reporting_data_volume_gb must be >= 0."
  }
}

# ---- NIOS bootstrap ----

variable "admin_password" {
  description = "Initial NIOS admin password."
  type        = string
  sensitive   = true
}

variable "grid_shared_secret" {
  description = "Grid shared secret. Required on non-GM nodes."
  type        = string
  default     = ""
  sensitive   = true
}

variable "gridmaster_ip_addr" {
  description = "GM VIP / LAN1 IP. Empty on the GM."
  type        = string
  default     = ""
}

variable "grid_master_certificate" {
  description = "Optional GM PEM certificate."
  type        = string
  default     = ""
  sensitive   = true
}

variable "temp_licenses" {
  description = "Explicit temp_license tokens. Empty = auto-derive per role + licensing_mode."
  type        = list(string)
  default     = []
}

variable "ntp_servers" {
  description = "NTP servers rendered into #infoblox-config user-data."
  type        = list(string)
  default     = ["0.pool.ntp.org", "1.pool.ntp.org", "2.pool.ntp.org"]
}

variable "confirm_ntp_out_of_band" {
  description = "Set true when ntp_servers is empty and NTP is handled elsewhere."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Categories applied as VM metadata. Nutanix requires category keys/values to be pre-declared in Prism; we rely on freeform VM name + description for tagging. These tags are rendered into the VM description."
  type        = map(string)
  default     = {}
}

variable "grid_join_interface" {
  description = "Interface a joining member uses to reach the Grid Master: \"lan1\" (default) or \"mgmt\". Renders gridmaster.join_intf in #infoblox-config (NIOS 8.1+). \"mgmt\" requires the MGMT port enabled and routable to the GM — see docs/management-interface-join.md."
  type        = string
  default     = "lan1"
  validation {
    condition     = contains(["lan1", "mgmt"], var.grid_join_interface)
    error_message = "grid_join_interface must be \"lan1\" or \"mgmt\"."
  }
}
