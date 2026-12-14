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
  description = "HA pair membership. Azure supports NIOS HA from NIOS 9.0.4+ via secondary IP configurations on the HA NIC (same pattern as AWS cloud-HA). Floating between peers is done by NIOS calling the Azure API."
  type        = bool
  default     = false
}

variable "ha_vip_floats_here" {
  description = "When true (set on the active HA member), the HA NIC allocates an extra secondary IP configuration that NIOS floats between peers on failover via the Azure API."
  type        = bool
  default     = false
}

# ---- Azure placement ----

variable "location" {
  description = "Azure region (e.g. \"eastus\")."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group that owns this VM and its NICs/disks."
  type        = string
}

variable "availability_zone" {
  description = "Azure AZ (\"1\"|\"2\"|\"3\"). Empty = zone-unspecified (falls back to Availability Set via var.availability_set_id). HA peers stay within a single AZ."
  type        = string
  default     = ""
}

variable "availability_set_id" {
  description = "Optional Availability Set ID for non-zonal deployments. Mutually exclusive with availability_zone."
  type        = string
  default     = ""
}

# ---- VM sizing ----

variable "vm_size_override" {
  description = "Override the model→VM size mapping (use for regions lacking the default SKU or for BYOL capacity tuning)."
  type        = string
  default     = ""
}

variable "disk_size_gb" {
  description = "OS disk size (GiB). 0 = per-model default (250 for most; 500 for IB-V4126 / CNA)."
  type        = number
  default     = 0
}

variable "disk_storage_account_type" {
  description = "OS disk tier. Premium_LRS (default) = SSD, which vNIOS requires."
  type        = string
  default     = "Premium_LRS"
  validation {
    condition     = contains(["Premium_LRS", "StandardSSD_LRS", "Premium_ZRS", "StandardSSD_ZRS", "UltraSSD_LRS"], var.disk_storage_account_type)
    error_message = "disk_storage_account_type must be an SSD-backed tier (Premium_LRS, StandardSSD_LRS, Premium_ZRS, StandardSSD_ZRS, UltraSSD_LRS)."
  }
}

variable "reporting_data_volume_gb" {
  description = "Reporting data disk size (GiB). 0 = auto-derive (1000 on IB-V5005, 500 on other reporting-role models, 0 otherwise)."
  type        = number
  default     = 0
  validation {
    condition     = var.reporting_data_volume_gb >= 0
    error_message = "reporting_data_volume_gb must be >= 0."
  }
}

# ---- Image ----

variable "image_source" {
  description = "\"marketplace\" (default) or \"custom_image\"."
  type        = string
  default     = "marketplace"
  validation {
    condition     = contains(["marketplace", "custom_image"], var.image_source)
    error_message = "image_source must be one of: marketplace, custom_image."
  }
}

variable "marketplace_publisher" {
  description = "Azure Marketplace publisher for the vNIOS offer. Default matches the Infoblox Marketplace listing."
  type        = string
  default     = "infoblox"
}

variable "marketplace_offer" {
  description = "Azure Marketplace offer name. Confirm against the current Infoblox listing in Azure Marketplace; operators have occasionally needed offer overrides during NIOS major transitions."
  type        = string
  default     = "infoblox-vnios-te-v1425"
}

variable "marketplace_sku" {
  description = "Azure Marketplace SKU."
  type        = string
  default     = "infoblox-vnios-te-v1425"
}

variable "marketplace_version" {
  description = "Azure Marketplace image version (\"latest\" or a pinned \"9.0.x.y\")."
  type        = string
  default     = "latest"
}

variable "custom_image_id" {
  description = "Azure compute gallery / image ID, used when image_source = \"custom_image\"."
  type        = string
  default     = ""
}

# ---- Networking ----

variable "mgmt_subnet_id" {
  description = "Subnet resource ID for MGMT (eth0)."
  type        = string
}

variable "data_subnet_id" {
  description = "Subnet resource ID for LAN1 (eth1) and HA (eth2) — Infoblox requires same subnet."
  type        = string
}

variable "mgmt_nsg_id" {
  description = "Optional NSG resource ID attached to the MGMT NIC."
  type        = string
  default     = ""
}

variable "lan1_nsg_id" {
  description = "Optional NSG resource ID attached to the LAN1 NIC."
  type        = string
  default     = ""
}

variable "ha_nsg_id" {
  description = "Optional NSG resource ID attached to the HA NIC (ignored when ha_enabled=false)."
  type        = string
  default     = ""
}

variable "enable_accelerated_networking" {
  description = "Accelerated networking (SR-IOV). Infoblox recommends it for any NIC handling DNS/DHCP traffic. Supported on Dsv3+/Esv3+ VM sizes."
  type        = bool
  default     = true
}

# ---- Managed identity ----

variable "user_assigned_identity_ids" {
  description = "User-assigned Managed Identity IDs to attach. Required for HA so NIOS can invoke the Azure API to reassign the floating secondary IP. Grant at least `Virtual Machine Contributor` on the resource group (or narrower: `Microsoft.Network/networkInterfaces/*/write` on the HA NIC)."
  type        = list(string)
  default     = []
}

# ---- DHCP guard ----

variable "enable_dhcp" {
  description = "DHCP on vNIOS for Azure is NOT supported per Infoblox best practices (Azure's DHCP renew/rebind behavior breaks it). Leave false."
  type        = bool
  default     = false
  validation {
    condition     = var.enable_dhcp == false
    error_message = "DHCP is not supported on vNIOS for Azure. Run DHCP from the AWS / on-prem POP instead."
  }
}

# ---- NIOS bootstrap ----

variable "admin_username" {
  description = "Administrative OS-level username. Not the NIOS UI admin — this is the SSH user for break-glass console access on the underlying VM."
  type        = string
  default     = "admin"
}

variable "admin_password" {
  description = "Initial NIOS admin password (also set as OS-level admin on first boot)."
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
  description = "NTP servers rendered into #infoblox-config user-data. Azure provides time-sync via VMICTimeSync on Hyper-V; grid-level NTP still required for Infoblox to keep members in time-sync."
  type        = list(string)
  default     = ["0.pool.ntp.org", "1.pool.ntp.org", "2.pool.ntp.org"]
}

variable "confirm_ntp_out_of_band" {
  description = "Set true when ntp_servers is empty and NTP is handled elsewhere."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Azure tags applied to the VM, NICs, and disks."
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
