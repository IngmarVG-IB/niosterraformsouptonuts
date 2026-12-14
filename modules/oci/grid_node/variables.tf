variable "name" {
  description = "Node name (e.g. \"gm-1\", \"dns-1\"). Unique within the POP."
  type        = string
}

variable "pop_name" {
  description = "POP identifier used as name/tag prefix."
  type        = string
}

variable "role" {
  description = "NIOS grid role: \"gm\" | \"gmc\" | \"member\" | \"reporting\" | \"captive_portal\"."
  type        = string
  validation {
    condition     = contains(["gm", "gmc", "member", "reporting", "captive_portal"], var.role)
    error_message = "role must be one of: gm, gmc, member, reporting, captive_portal."
  }
}

variable "services" {
  description = "Logical services tag list (dns, dhcp, reporting, …)."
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
  description = <<-EOT
    HA pair membership. OCI HA support is UNVALIDATED in this module — no reference
    implementation exists in the OCIadmin repo. The Infoblox vNIOS for OCI docs describe
    HA via floating secondary IPs on a third VNIC, but the attach/reboot/failover
    sequence has not been proven end-to-end on OCI. Use with caution in a scratch
    environment first.
  EOT
  type        = bool
  default     = false
}

variable "ha_vip_floats_here" {
  description = "When true (set on the active HA member), the HA VNIC allocates an extra secondary private IP. NIOS reassigns it to the surviving peer on failover via the OCI API. HA is unvalidated on OCI — see ha_enabled."
  type        = bool
  default     = false
}

# ---- OCI placement ----

variable "compartment_ocid" {
  description = "OCI compartment OCID that owns this instance and its attachments."
  type        = string
}

variable "availability_domain" {
  description = "OCI availability domain name (e.g. \"Uocm:US-ASHBURN-AD-1\"). HA peers stay within a single AD."
  type        = string
}

variable "fault_domain" {
  description = "Optional fault domain within the AD. Empty = let OCI pick."
  type        = string
  default     = ""
}

# ---- Shape / sizing ----

variable "shape_override" {
  description = "Override the model→shape mapping. Use for regions lacking the default shape family or for BYOL capacity tuning."
  type        = string
  default     = ""
}

variable "ocpus_override" {
  description = "Override the model→OCPUs count (flex shapes only). 0 = use model default. Note: 1 OCPU = 2 vCPUs on OCI flex shapes."
  type        = number
  default     = 0
}

variable "memory_gbs_override" {
  description = "Override the model→memory mapping (flex shapes only). 0 = use model default."
  type        = number
  default     = 0
}

variable "boot_volume_size_gbs" {
  description = "Boot volume size in GiB. 0 = per-model default. Note: the NIOS Marketplace image on OCI ships with a 500 GB boot volume; setting a value below the image's native size will be rejected by OCI at launch time."
  type        = number
  default     = 0
}

variable "boot_volume_vpus_per_gb" {
  description = "Boot volume performance tier (0=lower, 10=balanced, 20=higher, 30+ =ultra). Default 20 matches the SSD-class guidance for vNIOS."
  type        = number
  default     = 20
}

variable "reporting_data_volume_gb" {
  description = "Reporting data volume size (GiB). 0 = auto-derive (1000 on IB-V5005, 500 on other reporting-role models, 0 otherwise)."
  type        = number
  default     = 0
  validation {
    condition     = var.reporting_data_volume_gb >= 0
    error_message = "reporting_data_volume_gb must be >= 0."
  }
}

# ---- Image ----

variable "image_ocid" {
  description = "OCID of the vNIOS image. Operator imports via Marketplace subscription → custom image copy, or uploads a qcow2 from Infoblox support. One-shot per region."
  type        = string
}

# ---- Networking ----

variable "mgmt_subnet_ocid" {
  description = "Subnet OCID for the MGMT VNIC (eth0). The module looks up the subnet's CIDR to derive the netmask and gateway for the #infoblox-config cloud-init payload."
  type        = string
}

variable "data_subnet_ocid" {
  description = "Subnet OCID for LAN1 (eth1) and, when ha_enabled, HA (eth2). The module looks up the subnet's CIDR to derive the netmask and gateway."
  type        = string
}

variable "mgmt_private_ip" {
  description = "Static IPv4 for the MGMT VNIC. Empty = OCI DHCP. When set, pinned in VNIC details AND rendered into cloud-init."
  type        = string
  default     = ""
}

variable "lan1_private_ip" {
  description = "Static IPv4 for the LAN1 VNIC. Empty = OCI DHCP. When set, pinned in VNIC details AND rendered into cloud-init."
  type        = string
  default     = ""
}

# IPv6 — MGMT interface.
# mgmt_ipv6_active controls whether the v6 stanza is rendered in cloud-init.
# Set false for GM/GMC MGMT VNICs where IPv6 is marked Inactive in the IP plan.
variable "mgmt_ipv6" {
  description = "Static IPv6 address for the MGMT VNIC. Empty = no IPv6 on MGMT."
  type        = string
  default     = ""
}

variable "mgmt_ipv6_prefix" {
  description = "IPv6 prefix length for MGMT (e.g. 64)."
  type        = number
  default     = 64
}

variable "mgmt_ipv6_gw" {
  description = "IPv6 gateway for MGMT subnet. Typically <subnet_prefix>::1."
  type        = string
  default     = ""
}

variable "mgmt_ipv6_active" {
  description = "Render the MGMT IPv6 stanza in cloud-init. Set false when the IP plan marks this VNIC IPv6 as Inactive."
  type        = bool
  default     = true
}

# IPv6 — LAN1 interface.
variable "lan1_ipv6" {
  description = "Static IPv6 address for the LAN1 VNIC. Empty = no IPv6 on LAN1."
  type        = string
  default     = ""
}

variable "lan1_ipv6_prefix" {
  description = "IPv6 prefix length for LAN1 (e.g. 64)."
  type        = number
  default     = 64
}

variable "lan1_ipv6_gw" {
  description = "IPv6 gateway for LAN1 subnet. Typically <subnet_prefix>::1."
  type        = string
  default     = ""
}

variable "lan1_ipv6_active" {
  description = "Render the LAN1 IPv6 stanza in cloud-init. Set false when the IP plan marks this VNIC IPv6 as TBD/Inactive."
  type        = bool
  default     = true
}

variable "mgmt_nsg_ocids" {
  description = "Network Security Group OCIDs attached to the MGMT VNIC."
  type        = list(string)
  default     = []
}

variable "lan1_nsg_ocids" {
  description = "Network Security Group OCIDs attached to the LAN1 VNIC."
  type        = list(string)
  default     = []
}

variable "ha_nsg_ocids" {
  description = "Network Security Group OCIDs attached to the HA VNIC (ignored when ha_enabled=false)."
  type        = list(string)
  default     = []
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
  description = "GM LAN1 IP. Empty on the GM itself."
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
  default     = ["169.254.169.254", "0.pool.ntp.org", "1.pool.ntp.org"]
}

variable "confirm_ntp_out_of_band" {
  description = "Set true when ntp_servers is empty and NTP is handled elsewhere."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Freeform tags applied to the instance + attachments."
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
