variable "pop_name" {
  description = "POP identifier, used only in tags on the validation marker resource."
  type        = string
}

variable "standalone_nodes" {
  description = "Non-HA-pair nodes in the grid: GMC, members, reporting, etc. Each must supply at minimum {name, role, model, az, services}. Extra fields are ignored."
  type = list(object({
    name     = string
    role     = string
    model    = string
    az       = string
    services = optional(list(string), [])
  }))
  default = []
}

variable "ha_gm_enabled" {
  description = "Whether the grid has an HA Grid Master pair. The pair counts as 2 members in Infoblox's member-count rules."
  type        = bool
  default     = false
}

variable "gm_model" {
  description = "Grid Master appliance model (either of the HA pair, or the standalone GM). Used for capacity-cap checks."
  type        = string
}

variable "gm_az" {
  description = "AZ of the Grid Master (or of the HA pair — they share an AZ). Used to check GMC placement."
  type        = string
}

variable "gm_services" {
  description = "Services that will run on the Grid Master. GMs running DNS or DHCP on large appliance models is against Infoblox best practice."
  type        = list(string)
  default     = []
}

variable "reporting_instance_types" {
  description = "Map of reporting-node name → resolved EC2 instance type. Used to check reporting-cluster homogeneity (all reporting members in a cluster should share a shape). Leave empty when there's only one reporting node."
  type        = map(string)
  default     = {}
}

variable "max_members_warn_threshold" {
  description = "Emit an ARB-review warning when total grid members exceed this number. Infoblox best practice is to design-review any grid >20 members."
  type        = number
  default     = 20
}

variable "te4015_hard_member_cap" {
  description = "TE-4015 GMs have a hard cap of 250 total grid members. Above this, the GM must be a TE-4025 or larger. Override only if Infoblox support confirms a different limit for your release."
  type        = number
  default     = 250
}

variable "allow_no_gmc" {
  description = "Skip the \"non-HA GM requires a GMC\" precondition. Set true only for lab / POC / ephemeral grids where DR is not a design requirement. Production grids should always have either an HA GM pair or at least one GMC; leave this false."
  type        = bool
  default     = false
}

variable "gm_service_offload_models" {
  description = "GM models at which Infoblox best practice recommends NOT running DNS/DHCP services on the GM itself (offload to dedicated members). The guard only warns; set dns/dhcp on the GM anyway if you have a reason."
  type        = list(string)
  default = [
    "IB-V1425", "IB-V1516", "IB-V1526",
    "IB-V2225", "IB-V2326",
    "IB-V4025", "IB-V4126",
    "TE-V1425", "TE-V2225", "TE-V4025",
  ]
}

variable "network_insight_probe_count" {
  description = "Number of Network Insight probes in this grid. Infoblox best practice: designs with >20 probes need an Architecture Review Board (ARB) design review. Leave 0 if you're not running Network Insight."
  type        = number
  default     = 0
}

variable "network_insight_probe_warn_threshold" {
  description = "Warn when Network Insight probe count exceeds this number. Defaults to 20 per Infoblox's ARB review guideline."
  type        = number
  default     = 20
}

variable "expected_object_count" {
  description = "Estimated total IPAM/DNS/DHCP object count at deployment (IPv4 + IPv6, hosts + ranges + records). Drives the capacity-headroom check: Infoblox best practice is to size the GM so ≥1/3 of its object capacity is free at deployment. Set 0 to skip the check."
  type        = number
  default     = 0
}

variable "gm_object_capacity_map" {
  description = "Approximate max object capacity per GM model (Infoblox public sizing numbers — verify against your spec sheet). Override only when your Infoblox account team provides different numbers for your release."
  type        = map(number)
  default = {
    "IB-V926"  = 500000
    "IB-V1425" = 1000000
    "IB-V1516" = 1500000
    "IB-V1526" = 2500000
    "IB-V2225" = 3000000
    "IB-V2326" = 5000000
    "IB-V4025" = 6000000
    "IB-V4126" = 10000000
    "TE-V1425" = 1000000
    "TE-V2225" = 3000000
    "TE-V4025" = 6000000
    "CP-V1405" = 1000000
    "CP-V2205" = 3000000
    "CP-V4005" = 6000000
  }
}

variable "capacity_headroom_floor_fraction" {
  description = "Minimum fraction of GM object capacity that should be FREE at deployment. Default 0.33 (= 1/3 headroom) per Infoblox sizing guidance. Lower this if you've planned a larger growth model."
  type        = number
  default     = 0.33
}
