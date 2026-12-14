# ---- Proxmox provider connection ----

variable "proxmox_endpoint" {
  description = "Proxmox API endpoint, e.g. \"https://pve1.example.com:8006/\"."
  type        = string
}

variable "proxmox_api_token" {
  description = "Proxmox API token (\"user@realm!tokenid=uuid\"). Supply via TF_VAR_proxmox_api_token; never commit it."
  type        = string
  sensitive   = true
}

variable "proxmox_insecure" {
  description = "Skip TLS verification of the PVE API cert. Set true only for self-signed lab certs."
  type        = bool
  default     = false
}

variable "proxmox_ssh_agent" {
  description = "Use the local SSH agent for the provider's SSH connection to PVE (for snippet upload)."
  type        = bool
  default     = true
}

variable "proxmox_ssh_username" {
  description = "SSH username on the PVE node (needs permission to write to the snippets storage)."
  type        = string
  default     = "root"
}

# ---- POP composition ----

variable "pop_name" {
  description = "Short POP identifier (2-16 chars [a-z0-9-])."
  type        = string
  default     = "dc1-proxmox"
}

variable "node_name_gm" {
  description = "PVE node hosting the HA GM pair (both peers on one node for VRRP L2 adjacency)."
  type        = string
}

variable "node_name_gmc" {
  description = "PVE node for the GMC (different node from the GM pair)."
  type        = string
}

variable "node_name_members" {
  description = "Map of standalone member name → PVE node. Members not listed default to node_name_gm."
  type        = map(string)
  default     = {}
}

variable "storage_pool" {
  description = "SSD-backed Proxmox storage pool for VM disks."
  type        = string
}

variable "snippets_storage_pool" {
  description = "Proxmox storage pool with the \"snippets\" content type enabled (cloud-init user-data)."
  type        = string
  default     = "local"
}

variable "template_vm_id" {
  description = "VM ID of the vNIOS template to clone (operator one-shot prerequisite)."
  type        = number
}

variable "bridge_mgmt" {
  type = string
}

variable "bridge_lan1" {
  type = string
}

variable "bridge_ha" {
  type = string
}

variable "vlan_mgmt" {
  type    = number
  default = 0
}

variable "vlan_lan1" {
  type    = number
  default = 0
}

variable "vlan_ha" {
  type    = number
  default = 0
}

# ---- Per-node IPs (see modules/proxmox/pop/variables.tf) ----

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

variable "standalone_nodes" {
  description = "Non-GM/GMC members (DNS/DHCP + reporting). Empty = the module's default set (mem-dns-a, mem-dns-b, rpt-a)."
  type = list(object({
    name     = string
    role     = string
    services = optional(list(string), [])
    model    = string
  }))
  default = []
}

variable "member_ip_config" {
  description = "Map of member name → { mgmt_cidr, mgmt_gw, lan1_cidr, lan1_gw }."
  type = map(object({
    mgmt_cidr = string
    mgmt_gw   = string
    lan1_cidr = string
    lan1_gw   = string
  }))
  default = {}
}

variable "licensing_mode" {
  description = "static | flex | flex_msp."
  type        = string
  default     = "static"
}

variable "ntp_servers" {
  description = "NTP servers applied to every node."
  type        = list(string)
  default     = ["0.pool.ntp.org", "1.pool.ntp.org", "2.pool.ntp.org"]
}
