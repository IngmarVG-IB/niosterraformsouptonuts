variable "pop_name" {
  description = "Short POP identifier (2-16 chars, lowercase alnum + hyphens). Name/tag prefix across every resource."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9-]{2,16}$", var.pop_name))
    error_message = "pop_name must be 2-16 chars, lowercase alnum + hyphens."
  }
}

# ---- Proxmox placement ----

variable "node_name_gm" {
  description = "Proxmox cluster node where the HA GM pair runs. Both peers go on the same Proxmox node to preserve L2 adjacency for VRRP."
  type        = string
}

variable "node_name_gmc" {
  description = "Proxmox node for the GMC. Best practice: different node from the GM pair."
  type        = string
}

variable "node_name_members" {
  description = "Map of standalone member name → Proxmox node. Members can spread across the cluster for fault isolation."
  type        = map(string)
  default     = {}
}

variable "storage_pool" {
  description = "Proxmox storage pool for VM disks. Must be SSD-backed (vNIOS requires SSD storage)."
  type        = string
}

variable "snippets_storage_pool" {
  description = "Proxmox storage pool with \"snippets\" content type enabled (for cloud-init user-data)."
  type        = string
  default     = "local"
}

variable "template_vm_id" {
  description = "Proxmox VM ID of the vNIOS template (operator one-shot prerequisite). 0 = fall back to empty-VM-plus-qm-importdisk workflow."
  type        = number
  default     = 0
}

# ---- Networking ----

variable "bridge_mgmt" {
  description = "Proxmox bridge for MGMT interfaces. Shared across all grid nodes in this POP."
  type        = string
}

variable "bridge_lan1" {
  description = "Proxmox bridge for LAN1 interfaces."
  type        = string
}

variable "bridge_ha" {
  description = "Proxmox bridge for the HA interface on the GM pair. Must be L2-shared between both HA peers (which is trivially true when they run on the same Proxmox node)."
  type        = string
}

variable "vlan_mgmt" {
  description = "Optional VLAN tag on MGMT NICs. 0 = untagged."
  type        = number
  default     = 0
}

variable "vlan_lan1" {
  description = "Optional VLAN tag on LAN1 NICs."
  type        = number
  default     = 0
}

variable "vlan_ha" {
  description = "Optional VLAN tag on the HA NIC."
  type        = number
  default     = 0
}

# ---- Per-node IP inputs ----

variable "gm_a_mgmt_ipv4_cidr" { type = string }
variable "gm_a_mgmt_ipv4_gw" { type = string }
variable "gm_a_lan1_ipv4_cidr" { type = string }
variable "gm_a_lan1_ipv4_gw" { type = string }
variable "gm_a_ha_ipv4_cidr" {
  type    = string
  default = ""
}

variable "gm_b_mgmt_ipv4_cidr" { type = string }
variable "gm_b_mgmt_ipv4_gw" { type = string }
variable "gm_b_lan1_ipv4_cidr" { type = string }
variable "gm_b_lan1_ipv4_gw" { type = string }
variable "gm_b_ha_ipv4_cidr" {
  type    = string
  default = ""
}

variable "gmc_mgmt_ipv4_cidr" { type = string }
variable "gmc_mgmt_ipv4_gw" { type = string }
variable "gmc_lan1_ipv4_cidr" { type = string }
variable "gmc_lan1_ipv4_gw" { type = string }

variable "member_ip_config" {
  description = "Map of member name → { mgmt_cidr, mgmt_gw, lan1_cidr, lan1_gw }. Keys must match var.standalone_nodes entries."
  type = map(object({
    mgmt_cidr = string
    mgmt_gw   = string
    lan1_cidr = string
    lan1_gw   = string
  }))
  default = {}
}

# ---- Node list ----

variable "standalone_nodes" {
  description = "Non-GM nodes in the POP. The GMC and HA GM pair are declared separately — this list drives members + reporting. Each entry: {name, role, services, model}."
  type = list(object({
    name     = string
    role     = string # typically member | reporting
    services = optional(list(string), [])
    model    = string
  }))
  default = []
}

# ---- NIOS bootstrap ----

variable "ami_source_equivalent" {
  description = "Placeholder — Proxmox doesn't have an AMI concept. Retained for future parity with cloud POP modules. Unused today."
  type        = string
  default     = "byol"
}

variable "licensing_mode" {
  description = "Grid licensing model. static | flex | flex_msp."
  type        = string
  default     = "static"
}

variable "ntp_servers" {
  description = "NTP servers applied to every node."
  type        = list(string)
  default     = ["0.pool.ntp.org", "1.pool.ntp.org", "2.pool.ntp.org"]
}
