variable "name" {
  description = "Node name (e.g. \"gm-a\", \"mem-dns-a\"). Unique within the POP."
  type        = string
}

variable "pop_name" {
  description = "POP identifier used as name/tag prefix."
  type        = string
}

variable "role" {
  description = "Grid role: \"gm\" | \"gmc\" | \"member\" | \"reporting\" | \"captive_portal\". Reporting (IB-V5005) needs NIOS 9.2.0+ on GCP and gets a separate data disk."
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
  description = "vNIOS model (IB-V926, IB-V1516, …, IB-V5005 for reporting). Sets the machine type from the vNIOS for GCP spec tables."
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
  description = "HA pair membership (NIOS 9.0.4+). Adds nic2 = HA on ha_subnet. GCP needs the MGMT, LAN1 and HA subnets in three different VPCs, the cloud-platform access scope, and a service account with the custom HA role from modules/gcp/ha_iam. Both nodes go in the same zone."
  type        = bool
  default     = false
}

variable "ha_vip_floats_here" {
  description = "Set true on node 1 of the HA pair only. Its HA NIC gets the VIP as a /32 alias IP; NIOS moves the alias to the peer on failover (compute.instances.updateNetworkInterface), and the module ignores later changes to it."
  type        = bool
  default     = false
}

variable "ha_vip_address" {
  description = "Fixed VIP inside the HA subnet (bare IPv4, no prefix). Empty = GCP picks a free address. Only used with ha_vip_floats_here = true."
  type        = string
  default     = ""
  validation {
    condition     = var.ha_vip_address == "" || can(cidrhost("${var.ha_vip_address}/32", 0))
    error_message = "ha_vip_address must be a bare IPv4 address, e.g. 10.30.0.10."
  }
}

variable "ha_subnet" {
  description = "Subnet self-link for the HA NIC (nic2). Required when ha_enabled; must be in a VPC different from both the MGMT and LAN1 subnets."
  type        = string
  default     = ""
  validation {
    condition     = !var.ha_enabled || var.ha_subnet != ""
    error_message = "ha_subnet is required when ha_enabled = true."
  }
}

variable "ha_network_tags" {
  description = "Network tags for the HA NIC's firewall rules (VRRP UDP 802 between the peers, plus the GCP API egress NIOS needs for failover). GCE tags are per-instance, so these join the instance tag list when ha_enabled."
  type        = list(string)
  default     = []
}

variable "nios_version" {
  description = "NIOS version the image runs. Gates HA (9.0.4+), reporting (9.2.0+) and N4 machine types (9.0.7+; older versions get the N1 shape)."
  type        = string
  default     = "9.0.8"
  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.nios_version))
    error_message = "nios_version must look like 9.0.8."
  }
}

variable "reporting_data_volume_gb" {
  description = "Reporting data disk size (GiB). 0 = auto-derive (1000 on IB-V5005, 500 on other reporting-role models, 0 = not attached otherwise). The vNIOS docs require at least 250."
  type        = number
  default     = 0
  validation {
    condition     = var.reporting_data_volume_gb == 0 || var.reporting_data_volume_gb >= 250
    error_message = "reporting_data_volume_gb must be 0 (auto) or at least 250."
  }
}

variable "nic_type" {
  description = "NIC type for every interface: \"\" (auto: GVNIC on N4, VIRTIO_NET on N1), \"GVNIC\" or \"VIRTIO_NET\". gVNIC needs a gVNIC-enabled image; Infoblox recommends it for DNS Infrastructure Protection and DNS Cache Acceleration."
  type        = string
  default     = ""
  validation {
    condition     = contains(["", "GVNIC", "VIRTIO_NET"], var.nic_type)
    error_message = "nic_type must be \"\", \"GVNIC\" or \"VIRTIO_NET\"."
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
  description = "GCP zone (e.g. \"us-central1-a\"). Put both HA peers in the same zone."
  type        = string
}

variable "machine_type_override" {
  description = "Override the model→machine_type mapping."
  type        = string
  default     = ""
}

variable "disk_size_gb" {
  description = "Boot disk size (GiB). 0 = 500, the fixed-image size for every GCP model on NIOS 9.0.1+. Resizable images accept 150-2500."
  type        = number
  default     = 0
}

variable "disk_type" {
  description = "Boot (and reporting) disk type. \"\" = auto: hyperdisk-balanced on N4 (N4 supports only Hyperdisk), pd-ssd on N1. vNIOS needs SSD-backed storage."
  type        = string
  default     = ""
  validation {
    condition     = contains(["", "pd-ssd", "pd-balanced", "hyperdisk-balanced", "hyperdisk-extreme"], var.disk_type)
    error_message = "disk_type must be empty (auto) or an SSD-backed tier: pd-ssd, pd-balanced, hyperdisk-balanced, hyperdisk-extreme."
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
  description = "OAuth scopes for the attached service account. Default is minimal (logging + monitoring). HA needs https://www.googleapis.com/auth/cloud-platform (\"Allow full access to all Cloud APIs\"); IAM then limits what NIOS can do."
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
