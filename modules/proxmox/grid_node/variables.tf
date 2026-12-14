variable "name" {
  description = "Node name (e.g. \"gm-a\", \"mem-dns-a\"). Used as the VM display name and tag prefix. Must be unique within the POP."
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
  description = "Logical services tag list (dns, dhcp, rpz, dtc, reporting, etc.)."
  type        = list(string)
  default     = []
}

variable "model" {
  description = "vNIOS model (IB-V926, IB-V1516, IB-V1526, IB-V2326, IB-V4126, IB-V5005)."
  type        = string
  validation {
    condition     = can(regex("^(IB|TE|CP)-V[0-9]+[a-z]?$", var.model))
    error_message = "model must match /(IB|TE|CP)-V<digits>[a-z]?/, e.g. IB-V926, IB-V5005."
  }
}

variable "licensing_mode" {
  description = "Grid licensing model. static | flex | flex_msp. See docs/flex-licensing.md."
  type        = string
  default     = "static"
  validation {
    condition     = contains(["static", "flex", "flex_msp"], var.licensing_mode)
    error_message = "licensing_mode must be one of: static, flex, flex_msp."
  }
}

variable "ha_enabled" {
  description = "HA pair membership — creates a third vNIC for the HA interface. Proxmox/KVM supports VRRP natively on L2-adjacent bridges; the operator is responsible for ensuring bridge_ha is L2-shared with the peer node."
  type        = bool
  default     = false
}

# ---- Proxmox placement ----

variable "node_name" {
  description = "Proxmox cluster node where this VM runs (e.g. \"pve-01\")."
  type        = string
}

variable "vm_id" {
  description = "Explicit Proxmox VM ID (100-999999999). Leave 0 to let Proxmox auto-allocate."
  type        = number
  default     = 0
  validation {
    condition     = var.vm_id == 0 || (var.vm_id >= 100 && var.vm_id <= 999999999)
    error_message = "vm_id must be 0 (auto) or in the Proxmox legal range 100-999999999."
  }
}

variable "storage_pool" {
  description = "Proxmox storage pool for the root volume. Must be SSD-backed per Infoblox best practice."
  type        = string
}

variable "snippets_storage_pool" {
  description = "Proxmox storage pool configured with \"snippets\" content type. Used to host the #infoblox-config cloud-init user-data file. Typical value: \"local\" (the default local storage on any Proxmox host, once snippets content is enabled via Datacenter → Storage → Edit)."
  type        = string
  default     = "local"
}

variable "template_vm_id" {
  description = "Proxmox VM ID of the vNIOS template to clone from. Operator converts the uploaded vNIOS qcow2 into a template VM once (see README's \"Template workflow\"); each grid_node instance clones from it. Leave 0 to skip cloning — for that path, provision the VM empty and `qm importdisk` the content afterward as a one-shot outside Terraform."
  type        = number
  default     = 0
  validation {
    condition     = var.template_vm_id == 0 || (var.template_vm_id >= 100 && var.template_vm_id <= 999999999)
    error_message = "template_vm_id must be 0 (no clone) or in the Proxmox legal range 100-999999999."
  }
}

variable "template_full_clone" {
  description = "Full clone (copy) vs linked clone (copy-on-write off the template). Full clone is safer (template changes don't propagate), linked clone is faster and uses less disk. Default true = full clone. Only meaningful when template_vm_id is set."
  type        = bool
  default     = true
}

variable "storage_pool_is_ssd" {
  description = "Operator confirmation that var.storage_pool is SSD-backed. Default true; set false only with a documented deviation — vNIOS performance degrades badly on spinning disks."
  type        = bool
  default     = true
  validation {
    condition     = var.storage_pool_is_ssd == true
    error_message = "vNIOS requires SSD-backed storage per Infoblox best practice. Ensure var.storage_pool points at an SSD pool, then leave this true."
  }
}

# ---- Networking ----

variable "bridge_mgmt" {
  description = "Proxmox bridge for the MGMT (eth0) interface."
  type        = string
}

variable "bridge_lan1" {
  description = "Proxmox bridge for the LAN1 (eth1) interface."
  type        = string
}

variable "bridge_ha" {
  description = "Proxmox bridge for the HA (eth2) interface. Required when ha_enabled = true. Must be L2-adjacent across both HA peers for VRRP to work."
  type        = string
  default     = ""
}

variable "vlan_mgmt" {
  description = "Optional VLAN tag for the MGMT NIC. 0 = untagged."
  type        = number
  default     = 0
}

variable "vlan_lan1" {
  description = "Optional VLAN tag for the LAN1 NIC. 0 = untagged."
  type        = number
  default     = 0
}

variable "vlan_ha" {
  description = "Optional VLAN tag for the HA NIC. 0 = untagged."
  type        = number
  default     = 0
}

variable "multiqueue" {
  description = "Number of multiqueue queues per NIC. 0 = auto (min(vCPU, 8) per the appliance). Per Proxmox vNIOS best practice, multiqueue is required for vCPUs to process traffic concurrently."
  type        = number
  default     = 0
  validation {
    condition     = var.multiqueue >= 0 && var.multiqueue <= 8
    error_message = "multiqueue must be 0 (auto) or 1-8."
  }
}

variable "disable_proxmox_firewall_on_data" {
  description = "Disable the Proxmox host firewall on LAN1 and HA interfaces. Required per Proxmox vNIOS best practice — the host firewall interferes with grid traffic."
  type        = bool
  default     = true
  validation {
    condition     = var.disable_proxmox_firewall_on_data == true
    error_message = "Leaving the Proxmox firewall enabled on data interfaces breaks NIOS grid traffic. Keep this true unless you've opened a support case with Infoblox."
  }
}

variable "enable_proxmox_firewall_on_mgmt" {
  description = "Enable the Proxmox host firewall on the MGMT interface. Optional — NIOS has its own ACLs on 443/22, but an additional layer at the hypervisor is fine."
  type        = bool
  default     = false
}

# ---- Static IPs (hypervisor has no metadata service; NIOS needs to be told) ----

variable "mgmt_ipv4_cidr" {
  description = "MGMT interface IPv4 address in CIDR form (e.g. \"10.0.0.10/24\"). Empty = DHCP."
  type        = string
  default     = ""
}

variable "mgmt_ipv4_gateway" {
  description = "MGMT interface default gateway. Required when mgmt_ipv4_cidr is set."
  type        = string
  default     = ""
}

variable "lan1_ipv4_cidr" {
  description = "LAN1 interface IPv4 address in CIDR form. Empty = DHCP."
  type        = string
  default     = ""
}

variable "lan1_ipv4_gateway" {
  description = "LAN1 interface default gateway."
  type        = string
  default     = ""
}

variable "ha_ipv4_cidr" {
  description = "HA interface IPv4 address in CIDR form. Only rendered when ha_enabled = true."
  type        = string
  default     = ""
}

# ---- Disk sizing ----

variable "disk_size_gb" {
  description = "Root disk size in GiB. Leave 0 to let the module pick per-model defaults (250 for most, 500 for CP / CNA models)."
  type        = number
  default     = 0
}

variable "reporting_data_volume_gb" {
  description = "Size (GB) of the separate reporting data disk attached as /dev/vdb. 0 = auto-derive (1000 on IB-V5005, 500 on other reporting-role nodes, not attached on non-reporting roles)."
  type        = number
  default     = 0
  validation {
    condition     = var.reporting_data_volume_gb >= 0
    error_message = "reporting_data_volume_gb must be >= 0 (0 = auto-derive)."
  }
}

# ---- CPU tuning ----

variable "cpu_type" {
  description = "QEMU CPU type. \"host\" = best performance, worst migration compat. \"x86-64-v2-AES\" = balanced default. Override when you have a homogeneous cluster."
  type        = string
  default     = "x86-64-v2-AES"
}

variable "numa_enabled" {
  description = "Enable NUMA on the VM. Recommended for IB-V2326+ on multi-socket hosts."
  type        = bool
  default     = false
}

variable "cpu_affinity_numa_node" {
  description = "Optional NUMA node to pin this VM's vCPUs to (e.g. \"0\"). Empty = no affinity."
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
  description = "Grid shared secret / join token. Required on non-GM nodes."
  type        = string
  default     = ""
  sensitive   = true
}

variable "gridmaster_ip_addr" {
  description = "GM VIP / LAN1 IP for non-GM nodes to join. Empty on the GM."
  type        = string
  default     = ""
}

variable "grid_master_certificate" {
  description = "Optional GM certificate (PEM). Leave empty to let NIOS auto-negotiate."
  type        = string
  default     = ""
  sensitive   = true
}

variable "temp_licenses" {
  description = "Explicit temp_license tokens. Leave empty to let the module auto-derive per role + licensing_mode."
  type        = list(string)
  default     = []
}

variable "ntp_servers" {
  description = "NTP servers rendered into the #infoblox-config user-data. Grid encryption drifts without consistent time."
  type        = list(string)
  default     = ["0.pool.ntp.org", "1.pool.ntp.org", "2.pool.ntp.org"]
}

variable "confirm_ntp_out_of_band" {
  description = "Set true to acknowledge that NTP is handled outside this module when ntp_servers is empty."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Proxmox VM tags."
  type        = list(string)
  default     = []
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
