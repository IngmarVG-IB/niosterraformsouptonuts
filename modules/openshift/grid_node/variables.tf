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
  description = "HA pair membership. KubeVirt supports VRRP when both peers attach to the same L2 NetworkAttachmentDefinition. Multi-cluster HA is NOT supported."
  type        = bool
  default     = false
}

# ---- OpenShift / KubeVirt placement ----

variable "namespace" {
  description = "OpenShift namespace / Kubernetes namespace that will own the VirtualMachine, DataVolume, and supporting resources."
  type        = string
}

variable "image_pvc" {
  description = "Name of a PVC in var.namespace containing the vNIOS qcow2 disk image (operator pre-uploads via `virtctl image-upload pvc` or similar). This PVC becomes the source for the cloned DataVolume."
  type        = string
}

variable "storage_class" {
  description = "StorageClass for DataVolumes (root + reporting). Empty = cluster default. Should be SSD-backed (vNIOS requires SSD storage)."
  type        = string
  default     = ""
}

variable "storage_access_mode" {
  description = "Access mode for DataVolumes. Default ReadWriteOnce; use ReadWriteMany for live-migration support on CSI storage that allows it."
  type        = string
  default     = "ReadWriteOnce"
  validation {
    condition     = contains(["ReadWriteOnce", "ReadWriteMany", "ReadWriteOncePod"], var.storage_access_mode)
    error_message = "storage_access_mode must be ReadWriteOnce, ReadWriteMany, or ReadWriteOncePod."
  }
}

# ---- Networking (NetworkAttachmentDefinitions) ----

variable "network_mgmt_nad" {
  description = "Name of a NetworkAttachmentDefinition (namespace/name or just name when in the same namespace) for MGMT (eth0). Typically a Multus/OVN-K bridge NAD."
  type        = string
}

variable "network_lan1_nad" {
  description = "NAD for LAN1 (eth1)."
  type        = string
}

variable "network_ha_nad" {
  description = "NAD for HA (eth2). Required when ha_enabled=true."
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
  description = "Reporting data volume. 0 = auto-derive (1000 on IB-V5005, 500 on other reporting-role models)."
  type        = number
  default     = 0
  validation {
    condition     = var.reporting_data_volume_gb >= 0
    error_message = "reporting_data_volume_gb must be >= 0."
  }
}

variable "node_selector" {
  description = "Optional nodeSelector to pin vNIOS VMs to dedicated nodes (Infoblox recommends isolating from general workload nodes)."
  type        = map(string)
  default     = {}
}

variable "tolerations" {
  description = "Optional tolerations so vNIOS VMs can run on tainted infra/nios nodes."
  type = list(object({
    key      = optional(string)
    operator = optional(string)
    value    = optional(string)
    effect   = optional(string)
  }))
  default = []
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
  description = "Kubernetes labels applied to the VirtualMachine (cascaded to VMI via controller)."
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
