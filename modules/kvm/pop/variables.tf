variable "pop_name" {
  description = "Short POP identifier (2-16 chars, lowercase alnum + hyphens). Name/tag prefix across every resource."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9-]{2,16}$", var.pop_name))
    error_message = "pop_name must be 2-16 chars, lowercase alnum + hyphens."
  }
}

# ---- libvirt placement ----

variable "storage_pool" {
  description = "libvirt storage pool for VM disks. Must be SSD-backed (vNIOS requires SSD storage)."
  type        = string
}

variable "base_volume_id" {
  description = "libvirt_volume.id of the pre-imported vNIOS qcow2 base. Operator one-shot prerequisite — upload the qcow2 once per host and pass its ID here."
  type        = string
}

# ---- Networking (libvirt network names or bridge names) ----

variable "network_mgmt" {
  description = "libvirt network (or bridge) for MGMT interfaces. Shared across all grid nodes in this POP."
  type        = string
}

variable "network_lan1" {
  description = "libvirt network (or bridge) for LAN1 interfaces."
  type        = string
}

variable "network_ha" {
  description = "libvirt network (or bridge) for the HA interface on the GM pair. Must be L2-adjacent for both HA peers."
  type        = string
}

variable "bridge_mode" {
  description = "\"network\" = libvirt-managed networks (network_interface { network_name = … }). \"bridge\" = pass bridge names directly to QEMU (network_interface { bridge = … }). Applied consistently across every grid_node in this POP."
  type        = string
  default     = "network"
  validation {
    condition     = contains(["network", "bridge"], var.bridge_mode)
    error_message = "bridge_mode must be \"network\" or \"bridge\"."
  }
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

# ---- Placement labels (synthetic AZ labels for the grid_topology validator) ----

variable "placement_gm" {
  description = "Synthetic placement label for the HA GM pair. Used ONLY by the cloud-agnostic grid_topology validator as an AZ-equivalent. Default \"kvm-primary\". Change only when running across multiple libvirt hosts via provider aliases."
  type        = string
  default     = "kvm-primary"
}

variable "placement_gmc" {
  description = "Synthetic placement label for the GMC. Should differ from placement_gm so the validator can confirm fault isolation. Default \"kvm-secondary\"."
  type        = string
  default     = "kvm-secondary"
}

variable "placement_members" {
  description = "Optional map of member name → synthetic placement label. Defaults to placement_gm when unspecified."
  type        = map(string)
  default     = {}
}

# ---- Node list ----

variable "standalone_nodes" {
  description = "Non-GM nodes in the POP. The HA GM pair + GMC are declared separately — this list drives members + reporting. Each entry: {name, role, services, model}."
  type = list(object({
    name     = string
    role     = string # typically member | reporting
    services = optional(list(string), [])
    model    = string
  }))
  default = []
}

# ---- Host tuning (forwarded to grid_node) ----

variable "memory_backing" {
  description = "QEMU memory backing mode for every VM: \"locked\" (default) | \"hugepages\" | \"default\"."
  type        = string
  default     = "locked"
}

variable "cpu_mode" {
  description = "QEMU CPU mode applied to every VM. Default host-model."
  type        = string
  default     = "host-model"
}

# ---- NIOS bootstrap ----

variable "licensing_mode" {
  description = "Grid licensing model. static | flex | flex_msp. See docs/flex-licensing.md."
  type        = string
  default     = "static"
  validation {
    condition     = contains(["static", "flex", "flex_msp"], var.licensing_mode)
    error_message = "licensing_mode must be one of: static, flex, flex_msp."
  }
}

variable "ntp_servers" {
  description = "NTP servers applied to every node."
  type        = list(string)
  default     = ["0.pool.ntp.org", "1.pool.ntp.org", "2.pool.ntp.org"]
}
