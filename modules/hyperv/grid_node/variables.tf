variable "name" {
  description = "Node name (e.g. \"gm-a\", \"mem-dns-a\"). Unique within the POP."
  type        = string
}

variable "pop_name" {
  description = "POP identifier used as name/tag prefix."
  type        = string
}

variable "role" {
  description = "Grid role: \"gm\" | \"gmc\" | \"member\" | \"reporting\" | \"captive_portal\". Hyper-V is NOT recommended for GM/GMC per Infoblox best practice — gm_role_allowed guard enforces this."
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
  description = "HA pair membership. Hyper-V supports NIOS VRRP-HA natively over a shared virtual switch."
  type        = bool
  default     = false
}

# ---- Hyper-V placement ----

variable "hyperv_host" {
  description = "Hyper-V host name (FQDN or IP). Informational; the provider uses the connection block at provider level."
  type        = string
}

variable "base_vhdx_path" {
  description = "Path (on the Hyper-V host) to the vNIOS VHDX template. The module copies this to a per-VM root VHDX at deploy time. Operator imports the Infoblox-provided VHDX once per host."
  type        = string
}

variable "vm_path" {
  description = "Hyper-V host path where the per-VM VHDX + state live. Example: \"C:\\\\Hyper-V\\\\Infoblox\"."
  type        = string
}

variable "switch_mgmt" {
  description = "Name of the Hyper-V virtual switch for MGMT (eth0)."
  type        = string
}

variable "switch_lan1" {
  description = "Name of the Hyper-V virtual switch for LAN1 (eth1)."
  type        = string
}

variable "switch_ha" {
  description = "Name of the Hyper-V virtual switch for HA (eth2). Required when ha_enabled = true. L2-shared with the peer."
  type        = string
  default     = ""
}

variable "switch_lan2" {
  description = "Optional 4th vNIC (eth3 / LAN2). The Infoblox Hyper-V install guide calls for 4 vNICs even when LAN2 is unused at the NIOS layer."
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
  description = "Reporting data volume (second VHDX). 0 = auto-derive (1000 on IB-V5005, 500 on other reporting-role models)."
  type        = number
  default     = 0
  validation {
    condition     = var.reporting_data_volume_gb >= 0
    error_message = "reporting_data_volume_gb must be >= 0."
  }
}

# ---- Best-practice guards ----

variable "disable_dynamic_memory" {
  description = "Hyper-V dynamic memory must be disabled for vNIOS. Leave true unless acknowledge_dynamic_memory_enabled is flipped."
  type        = bool
  default     = true
}

variable "acknowledge_dynamic_memory_enabled" {
  description = "Required ack to enable dynamic memory. Precondition fails otherwise."
  type        = bool
  default     = false
}

variable "gm_role_allowed" {
  description = "Hyper-V is NOT recommended as Grid Master or GMC per Infoblox best practice. Leave false; flip to true (with Infoblox support case opened) only if you must."
  type        = bool
  default     = false
}

# ---- Bootstrap (cidata ISO operator-built) ----

variable "cidata_iso_path" {
  description = "Path (on the Hyper-V host) to a cidata.iso file containing the rendered #infoblox-config as user-data. The module writes the #infoblox-config body to var.user_data_output_path and expects the operator to build the ISO (e.g., cloud-localds, mkisofs, genisoimage) and place it at this path. Empty = no CD-ROM attached (operator performs post-boot manual bootstrap via console)."
  type        = string
  default     = ""
}

variable "user_data_output_path" {
  description = "Local filesystem path where the module writes the #infoblox-config body for the operator to consume when building cidata_iso_path. Relative paths are relative to the caller's CWD. Empty = do not write the file (operator is using a separate pipeline)."
  type        = string
  default     = ""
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
  description = "Tags rendered into the VM notes field (Hyper-V has no native tag metadata)."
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
