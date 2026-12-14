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
  description = "HA pair membership. OpenStack supports NIOS VRRP HA when LAN1 and HA share L2."
  type        = bool
  default     = false
}

# ---- OpenStack placement ----

variable "availability_zone" {
  description = "Nova availability zone. Empty = scheduler default."
  type        = string
  default     = ""
}

variable "flavor_name" {
  description = "Nova flavor name. Operator creates a flavor matching the vNIOS spec for each model (or relies on var.flavor_map)."
  type        = string
  default     = ""
}

variable "flavor_map" {
  description = "Optional model→flavor map. Used when var.flavor_name is empty. Operator pre-creates the flavors."
  type        = map(string)
  default     = {}
}

variable "image_name" {
  description = "Glance image name for the vNIOS qcow2. Operator one-shot: upload via `openstack image create` or nova-equivalent."
  type        = string
}

variable "volume_type" {
  description = "Cinder volume type. Must be SSD-backed (vNIOS requires SSD storage) — `volume_type_must_be_ssd` validates operator acknowledgement."
  type        = string
  default     = ""
}

variable "volume_type_must_be_ssd" {
  description = "Operator acknowledgement that var.volume_type is SSD-backed (OpenStack has no cross-site SSD attribute). Leave true."
  type        = bool
  default     = true
  validation {
    condition     = var.volume_type_must_be_ssd == true
    error_message = "vNIOS requires SSD-backed storage. Confirm volume_type maps to an SSD backend, then leave true."
  }
}

variable "disk_size_gb" {
  description = "Root volume size (GiB). 0 = per-model default. Volume is created separately from the flavor's ephemeral disk via volume-backed boot."
  type        = number
  default     = 0
}

variable "reporting_data_volume_gb" {
  description = "Reporting data volume (Cinder, separate from root). 0 = auto-derive (1000 on IB-V5005, 500 on other reporting-role models)."
  type        = number
  default     = 0
  validation {
    condition     = var.reporting_data_volume_gb >= 0
    error_message = "reporting_data_volume_gb must be >= 0."
  }
}

# ---- Networking ----

variable "network_mgmt" {
  description = "Neutron network ID/name for MGMT (eth0)."
  type        = string
}

variable "network_lan1" {
  description = "Neutron network ID/name for LAN1 (eth1)."
  type        = string
}

variable "network_ha" {
  description = "Neutron network ID/name for HA (eth2). Required when ha_enabled=true."
  type        = string
  default     = ""
}

variable "mgmt_security_groups" {
  description = "Security group names applied to the MGMT port."
  type        = list(string)
  default     = []
}

variable "lan1_security_groups" {
  description = "Security group names applied to the LAN1 port."
  type        = list(string)
  default     = []
}

variable "ha_security_groups" {
  description = "Security group names applied to the HA port."
  type        = list(string)
  default     = []
}

variable "port_security_on_data_nics" {
  description = "If false (default), Neutron port-security is disabled on LAN1 and HA so NIOS can source traffic from secondary IPs / VIP. If your cloud enforces port-security for compliance, set true — HA floating IP won't work without an allowed-address-pair wired separately."
  type        = bool
  default     = false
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
  description = "Tags applied to the instance and ports (OpenStack simple-tag API, not property-based)."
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
