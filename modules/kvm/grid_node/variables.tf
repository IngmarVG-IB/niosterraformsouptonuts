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
    error_message = "model must match /(IB|TE|CP)-V<digits>[a-z]?/, e.g. IB-V926, IB-V5005."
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
  description = "HA pair membership — creates a third vNIC for HA. KVM supports VRRP natively over L2-adjacent networks; both peers must share network_ha."
  type        = bool
  default     = false
}

# ---- libvirt placement ----

variable "storage_pool" {
  description = "libvirt storage pool name where the root + data volumes live. Must be SSD-backed (vNIOS requires SSD storage)."
  type        = string
}

variable "storage_pool_is_ssd" {
  description = "Operator confirmation that var.storage_pool is SSD-backed. Default true."
  type        = bool
  default     = true
  validation {
    condition     = var.storage_pool_is_ssd == true
    error_message = "vNIOS requires SSD-backed storage. Ensure var.storage_pool points at an SSD pool, then leave true."
  }
}

variable "base_volume_id" {
  description = "libvirt_volume.id of the pre-imported vNIOS qcow2 base. The module clones the root volume from this base (copy-on-write when supported by the pool). Operator uploads the qcow2 once per host."
  type        = string
}

# ---- Networking ----

variable "network_mgmt" {
  description = "libvirt network NAME for the MGMT (eth0) NIC. Either a libvirt-managed network or a bridge — resolved via bridge_mode below."
  type        = string
}

variable "network_lan1" {
  description = "libvirt network NAME (or bridge name) for the LAN1 (eth1) NIC."
  type        = string
}

variable "network_ha" {
  description = "libvirt network NAME (or bridge name) for the HA (eth2) NIC. Required when ha_enabled = true. Must be L2-adjacent across both HA peers."
  type        = string
  default     = ""
}

variable "bridge_mode" {
  description = "\"network\" = use libvirt-managed networks (network_interface { network_name = … }). \"bridge\" = pass bridge names directly to QEMU (network_interface { bridge = … }). Pick based on how your libvirt host is configured. Same mode applies to all three NICs."
  type        = string
  default     = "network"
  validation {
    condition     = contains(["network", "bridge"], var.bridge_mode)
    error_message = "bridge_mode must be \"network\" or \"bridge\"."
  }
}

variable "mac_mgmt" {
  description = "Optional static MAC for the MGMT NIC. Empty = auto-assign."
  type        = string
  default     = ""
}

variable "mac_lan1" {
  description = "Optional static MAC for the LAN1 NIC."
  type        = string
  default     = ""
}

variable "mac_ha" {
  description = "Optional static MAC for the HA NIC."
  type        = string
  default     = ""
}

# ---- Static IPs ----

variable "mgmt_ipv4_cidr" {
  description = "MGMT IPv4 in CIDR form. Empty = DHCP."
  type        = string
  default     = ""
}

variable "mgmt_ipv4_gateway" {
  description = "MGMT default gateway. Required when mgmt_ipv4_cidr is set."
  type        = string
  default     = ""
}

variable "lan1_ipv4_cidr" {
  description = "LAN1 IPv4 in CIDR form. Empty = DHCP."
  type        = string
  default     = ""
}

variable "lan1_ipv4_gateway" {
  description = "LAN1 default gateway."
  type        = string
  default     = ""
}

variable "ha_ipv4_cidr" {
  description = "HA interface IPv4 in CIDR form. Only rendered when ha_enabled = true."
  type        = string
  default     = ""
}

# ---- Disk sizing ----

variable "disk_size_gb" {
  description = "Root disk size (GiB). 0 = per-model default."
  type        = number
  default     = 0
}

variable "reporting_data_volume_gb" {
  description = "Reporting data volume (/dev/vdb in guest). 0 = auto-derive: 1000 on IB-V5005, 500 on other reporting-role models, 0 otherwise."
  type        = number
  default     = 0
  validation {
    condition     = var.reporting_data_volume_gb >= 0
    error_message = "reporting_data_volume_gb must be >= 0."
  }
}

variable "memory_backing" {
  description = "QEMU memory backing mode. \"locked\" (default) pins RAM. \"hugepages\" uses hugetlbfs when the host supports it. \"default\" is pageable — not recommended."
  type        = string
  default     = "locked"
  validation {
    condition     = contains(["default", "locked", "hugepages"], var.memory_backing)
    error_message = "memory_backing must be one of: default, locked, hugepages."
  }
}

variable "cpu_mode" {
  description = "QEMU CPU mode. \"host-passthrough\" | \"host-model\" (default) | \"custom\"."
  type        = string
  default     = "host-model"
  validation {
    condition     = contains(["host-passthrough", "host-model", "custom"], var.cpu_mode)
    error_message = "cpu_mode must be one of: host-passthrough, host-model, custom."
  }
}

variable "cpu_model" {
  description = "Explicit CPU model when cpu_mode = \"custom\" (e.g. \"Skylake-Server-noTSX-IBRS\")."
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
  description = "VM metadata tags (stored in the libvirt domain XML description)."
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

variable "lan1_vlan_id" {
  description = "Optional NIOS-level VLAN id for LAN1 traffic (renders lan1.v4_vlan_id in #infoblox-config; NIOS 8.4+). 0 = unset. Use this OR hypervisor NIC VLAN tagging (var.vlan_lan1), not both."
  type        = number
  default     = 0
  validation {
    condition     = var.lan1_vlan_id == 0 || (var.lan1_vlan_id >= 1 && var.lan1_vlan_id <= 4094)
    error_message = "lan1_vlan_id must be 0 (unset) or 1-4094."
  }
}
