variable "name" {
  description = "Node name (e.g. \"gm-a\", \"mem-dns-a\"). Unique within the POP; becomes the VM name together with pop_name."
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
  description = "vNIOS model (IB-V926, IB-V1516, IB-V1526, IB-V2326, IB-V4126, IB-V5005, …)."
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
  description = "HA pair membership — creates a third vNIC for HA. NIOS VRRP runs natively over VMware port groups as long as both peers share L2."
  type        = bool
  default     = false
}

# ---- vSphere placement ----

variable "datacenter" {
  description = "vSphere datacenter name."
  type        = string
}

variable "cluster" {
  description = "vSphere compute cluster name. The module uses the cluster's resource pool for placement."
  type        = string
}

variable "resource_pool" {
  description = "Optional resource pool name inside the cluster. Empty = cluster's root resource pool."
  type        = string
  default     = ""
}

variable "folder" {
  description = "Optional VM folder path (e.g. \"Infoblox/Prod\"). Empty = datacenter VM root."
  type        = string
  default     = ""
}

variable "datastore" {
  description = "vSphere datastore name. Must be SSD-backed (vNIOS requires SSD storage)."
  type        = string
}

variable "datastore_is_ssd" {
  description = "Operator acknowledgement that var.datastore is SSD-backed. The vSphere provider cannot reliably self-detect this cross-version; keep true in production. Setting false fails the precondition — document the deviation explicitly before flipping."
  type        = bool
  default     = true
  validation {
    condition     = var.datastore_is_ssd == true
    error_message = "vNIOS requires SSD-backed storage per Infoblox best practice. Confirm var.datastore points at SSD, then leave true."
  }
}

variable "template_vm_name" {
  description = "Name of the vNIOS template VM (operator one-shot prerequisite — import the OVA and mark as template). The module clones every grid node from this template."
  type        = string
}

# ---- Networking ----

variable "network_mgmt" {
  description = "Port group / distributed port group name for MGMT (eth0)."
  type        = string
}

variable "network_lan1" {
  description = "Port group name for LAN1 (eth1)."
  type        = string
}

variable "network_ha" {
  description = "Port group name for HA (eth2). Required when ha_enabled = true. Must be L2-shared between HA peers (distributed port group on a shared DVS, typically)."
  type        = string
  default     = ""
}

variable "adapter_type" {
  description = "vNIC adapter type. vmxnet3 is the Infoblox-recommended default."
  type        = string
  default     = "vmxnet3"
  validation {
    condition     = contains(["vmxnet3", "e1000e", "e1000"], var.adapter_type)
    error_message = "adapter_type must be one of: vmxnet3, e1000e, e1000."
  }
}

# ---- Static IPs (rendered into #infoblox-config user-data; vSphere guest customization is NOT used — NIOS does its own network init) ----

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

# ---- Sizing & reservations ----

variable "disk_size_gb" {
  description = "Root disk size (GiB). 0 = per-model default."
  type        = number
  default     = 0
}

variable "reporting_data_volume_gb" {
  description = "Reporting data volume (second VMDK). 0 = auto-derive: 1000 on IB-V5005, 500 on other reporting-role models, 0 otherwise."
  type        = number
  default     = 0
  validation {
    condition     = var.reporting_data_volume_gb >= 0
    error_message = "reporting_data_volume_gb must be >= 0."
  }
}

variable "thin_provisioned" {
  description = "Provision disks thin. Infoblox best practice is thick (false) for predictable IO, but thin is operationally common for lab/small grids. Reporting disks always eager-zero regardless."
  type        = bool
  default     = false
}

variable "cpu_reservation_enforced" {
  description = "Reserve CPU in MHz on the ESXi host so NIOS can't be starved by oversubscription. Strongly recommended for GM/GMC/reporting. Default true."
  type        = bool
  default     = true
}

variable "cpu_mhz_per_vcpu" {
  description = "MHz-per-vCPU used to compute cpu_reservation when cpu_reservation_enforced = true. Default 2400 (typical Xeon). Tune to your cluster's actual clock."
  type        = number
  default     = 2400
}

variable "memory_reservation_enforced" {
  description = "Reserve the full VM memory (no ballooning). Required for predictable NIOS performance; default true."
  type        = bool
  default     = true
}

variable "hardware_version" {
  description = "Virtual hardware version. NIOS 9.x runs on vmx-13+; default vmx-15 (vSphere 6.7+). Bump to 17/19/21 on newer clusters."
  type        = number
  default     = 15
  validation {
    condition     = var.hardware_version >= 13
    error_message = "hardware_version must be >= 13 (vSphere 6.5)."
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
  description = "Vendor-agnostic tag map — rendered into the VM annotation as key=value lines (vSphere tags require a vsphere_tag_category/tag pair which operators manage out of band)."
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
