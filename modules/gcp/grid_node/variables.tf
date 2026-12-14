variable "name" {
  description = "Node name (e.g. \"gm-a\", \"mem-dns-a\"). Unique within the POP."
  type        = string
}

variable "pop_name" {
  description = "POP identifier used as name/tag prefix."
  type        = string
}

variable "role" {
  description = "Grid role: \"gm\" | \"gmc\" | \"member\" | \"captive_portal\". Reporting is NOT supported on GCP — the variable validation rejects it."
  type        = string
  validation {
    condition     = contains(["gm", "gmc", "member", "captive_portal"], var.role)
    error_message = "role must be one of: gm, gmc, member, captive_portal. (reporting is NOT supported on GCP.)"
  }
}

variable "services" {
  description = "Logical services tag list."
  type        = list(string)
  default     = []
}

variable "model" {
  description = "vNIOS model (IB-V926, IB-V1516, …). Reporting models (IB-V5005) are not supported on GCP."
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
  description = "NIOS HA on GCP is NOT supported (no VRRP, no NIOS cloud-HA API implementation for GCP). Leave false. For DDI resilience on GCP, deploy independent members across zones and use GCLB in front of DNS."
  type        = bool
  default     = false
  validation {
    condition     = var.ha_enabled == false
    error_message = "NIOS HA is not supported on GCP. Deploy independent members across zones instead."
  }
}

variable "enable_dhcp_for_gcp_clients" {
  description = "DHCP cannot serve GCE-resident clients (platform DHCP behavior blocks it). DHCP for on-prem clients via relays / IP helpers is still fine."
  type        = bool
  default     = false
  validation {
    condition     = var.enable_dhcp_for_gcp_clients == false
    error_message = "DHCP cannot serve clients inside GCP per Infoblox's Best Practice and Limitations doc. Use DHCP relays from on-prem, or run DHCP on the AWS POP."
  }
}

# ---- GCP placement ----

variable "project" {
  description = "GCP project ID that owns the instance. Empty = use provider default."
  type        = string
  default     = ""
}

variable "zone" {
  description = "GCP zone (e.g. \"us-central1-a\"). Single zone per node — multi-zone HA isn't supported on GCP."
  type        = string
}

variable "machine_type_override" {
  description = "Override the model→machine_type mapping."
  type        = string
  default     = ""
}

variable "disk_size_gb" {
  description = "Boot disk size (GiB). 0 = per-model default (250 for most; 500 for CNA)."
  type        = number
  default     = 0
}

variable "disk_type" {
  description = "Persistent disk type. pd-ssd (default) is required; vNIOS needs SSD storage."
  type        = string
  default     = "pd-ssd"
  validation {
    condition     = contains(["pd-ssd", "pd-balanced", "hyperdisk-balanced", "hyperdisk-extreme"], var.disk_type)
    error_message = "disk_type must be an SSD-backed tier: pd-ssd, pd-balanced, hyperdisk-balanced, hyperdisk-extreme."
  }
}

# ---- Image ----

variable "image" {
  description = "Boot disk image. Self-link or family reference (e.g. \"projects/infoblox-public/global/images/family/nios-9-0\"). Operator-provided — Marketplace image pins the actual path."
  type        = string
}

# ---- Networking ----

variable "mgmt_subnet" {
  description = "Subnet self-link for the MGMT NIC (nic0)."
  type        = string
}

variable "data_subnet" {
  description = "Subnet self-link for the LAN1 NIC (nic1)."
  type        = string
}

variable "mgmt_network_tags" {
  description = "Network tags on the MGMT NIC (used by VPC firewall rules)."
  type        = list(string)
  default     = []
}

variable "lan1_network_tags" {
  description = "Network tags on the LAN1 NIC."
  type        = list(string)
  default     = []
}

variable "enable_mgmt_public_ip" {
  description = "Allocate an ephemeral public IP on the MGMT NIC. Default false — keep MGMT private and access via IAP or a bastion."
  type        = bool
  default     = false
}

variable "enable_ip_forwarding" {
  description = "Allow the VM to send packets with non-matching source IP (needed for NIOS on LAN1)."
  type        = bool
  default     = true
}

# ---- Service account ----

variable "service_account_email" {
  description = "Service account email attached to the instance. Required even when empty-scopes — provider default covers compute only."
  type        = string
}

variable "service_account_scopes" {
  description = "OAuth scopes for the attached service account. Default is minimal (logging + monitoring)."
  type        = list(string)
  default = [
    "https://www.googleapis.com/auth/logging.write",
    "https://www.googleapis.com/auth/monitoring.write",
  ]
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
  description = "NTP servers rendered into #infoblox-config user-data. GCP metadata server acts as the system-level time source; grid-level NTP still required."
  type        = list(string)
  default     = ["metadata.google.internal", "0.pool.ntp.org", "1.pool.ntp.org"]
}

variable "confirm_ntp_out_of_band" {
  description = "Set true when ntp_servers is empty and NTP is handled elsewhere."
  type        = bool
  default     = false
}

variable "tags" {
  description = "GCE labels applied to the instance. (NIC-level labels are not supported on GCE.)"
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
