variable "name" {
  description = "Node name (e.g. \"gm-a\", \"mem-dns-a\"). Used for Name tag and ENI descriptions. Must be unique within the POP."
  type        = string
}

variable "pop_name" {
  description = "POP identifier used as name/tag prefix."
  type        = string
}

variable "role" {
  description = "Grid role: \"gm\" | \"gmc\" | \"member\" | \"reporting\" | \"captive_portal\". Captive Portal is a dedicated-member role per Infoblox best practice — it cannot co-host DNS/DHCP; the module precondition enforces that."
  type        = string
  validation {
    condition     = contains(["gm", "gmc", "member", "reporting", "captive_portal"], var.role)
    error_message = "role must be one of: gm, gmc, member, reporting, captive_portal."
  }
}

variable "services" {
  description = "Logical services running on this node (tagged for discovery, not enforced here): e.g. [\"dns\", \"dhcp\"]."
  type        = list(string)
  default     = []
}

variable "model" {
  description = "Infoblox vNIOS model (e.g. IB-V926, IB-V1516, IB-V1526, IB-V2326, IB-V4126). Drives instance-type + temp_license model token."
  type        = string
  validation {
    condition     = can(regex("^(IB|TE|CP)-V[0-9]+[a-z]?$", var.model))
    error_message = "model must match /(IB|TE|CP)-V<digits>[a-z]?/, e.g. IB-V926, TE-V1425, CP-V2205."
  }
}

variable "instance_type_override" {
  description = "Override the model→EC2 mapping (for unusual regions or BYOL shapes not in the default table)."
  type        = string
  default     = ""
}

variable "ha_enabled" {
  description = "If true, create 3 ENIs (MGMT, LAN1, HA). If false, create 2 (MGMT, LAN1)."
  type        = bool
  default     = false
}

variable "ha_vip_floats_here" {
  description = "When true (set on the active member of an HA pair), the HA ENI allocates an extra secondary private IP to serve as the floating VIP. NIOS cloud-HA moves this secondary IP between peers on failover."
  type        = bool
  default     = false
}

variable "az" {
  description = "AZ in which to place this node. Must be a key of mgmt_subnet_ids / data_subnet_ids."
  type        = string
}

variable "mgmt_subnet_id" {
  description = "MGMT subnet ID for eth0."
  type        = string
}

variable "data_subnet_id" {
  description = "Data subnet ID for eth1 (LAN1) and, when ha_enabled, eth2 (HA)."
  type        = string
}

variable "mgmt_sg_ids" {
  description = "SG ids attached to the MGMT ENI."
  type        = list(string)
}

variable "lan1_sg_ids" {
  description = "SG ids attached to the LAN1 ENI."
  type        = list(string)
}

variable "ha_sg_ids" {
  description = "SG ids attached to the HA ENI (ignored when ha_enabled=false)."
  type        = list(string)
  default     = []
}

variable "iam_instance_profile" {
  description = "IAM instance profile name (from modules/aws/iam)."
  type        = string
}

# ---- AMI selection ------------------------------------------------------------

variable "ami_source" {
  description = "\"byol\" (default), \"payg\", or \"private_ami\"."
  type        = string
  default     = "byol"
  validation {
    condition     = contains(["byol", "payg", "private_ami"], var.ami_source)
    error_message = "ami_source must be one of: byol, payg, private_ami."
  }
}

variable "nios_version_prefix" {
  description = "AMI name-filter prefix for NIOS version (e.g. \"9.0\" pins any 9.0.x). NIOS < 9.0.4 does NOT support HA in the cloud; NIOS < 9.0.8 is missing the DNS Infrastructure Protection rename and the Trinzic X6 reporting sizing. \"9.0\" is the LTS train (9.0.9 as of Dec 2026); \"9.1\" also has Marketplace images. No 9.2 image is in either Marketplace listing yet (checked 2026-12-17)."
  type        = string
  default     = "9.0"
  validation {
    condition     = can(regex("^(9\\.[0-9]+|1[0-9]+\\.[0-9]+)$", var.nios_version_prefix))
    error_message = "nios_version_prefix must be a NIOS major.minor like \"9.0\" or \"9.1\". This repo targets 9.0.8+ and has not been tested against 8.x."
  }
}

variable "private_ami_id" {
  description = "Explicit AMI ID to use when ami_source = \"private_ami\"."
  type        = string
  default     = ""
}

# ---- EBS ---------------------------------------------------------------------

variable "ebs_size_gb" {
  description = "Root EBS volume size in GB. 0 (default) = 500 GB. The NIOS 9.x Marketplace images ship a 500 GB root snapshot and EC2 cannot make a root volume smaller than its snapshot, so values from 1 to 499 are rejected. Larger values are fine."
  type        = number
  default     = 0
  validation {
    condition     = var.ebs_size_gb == 0 || var.ebs_size_gb >= 500
    error_message = "ebs_size_gb must be 0 (use the 500 GB default) or >= 500. The NIOS AMI root snapshot is 500 GB and EC2 cannot launch a smaller root volume from it."
  }
}

variable "enable_route53_sync" {
  description = "This node will run Route 53 / cloud DNS sync. Route 53 sync on certain resizable AMIs needs ≥500 GB disk or the sync will fail to function correctly. The module root volume is already >= 500 GB. NTP is already required grid-wide; Route 53 API auth depends on it."
  type        = bool
  default     = false
}

variable "ebs_type" {
  description = "EBS volume type."
  type        = string
  default     = "gp3"
}

variable "kms_key_id" {
  description = "Optional KMS CMK ARN for EBS encryption. Empty = AWS-managed EBS encryption."
  type        = string
  default     = ""
}

variable "reporting_data_volume_gb" {
  description = "Size (GB) of the separate reporting DATA EBS volume attached as /dev/sdf. 0 = auto-derive (1000 on IB-V5005, 500 on other reporting-role nodes, not attached on non-reporting roles). Positive value = explicit override. The reporting DB grows without retention limits — size for your expected indexing rate × retention window. See docs/reporting-deployment.md."
  type        = number
  default     = 0
  validation {
    condition     = var.reporting_data_volume_gb >= 0
    error_message = "reporting_data_volume_gb must be >= 0 (0 = auto-derive)."
  }
}

# ---- user-data ---------------------------------------------------------------

variable "admin_password" {
  description = "Initial admin password, rendered in clear text into EC2 user data (readable via ec2:DescribeInstanceAttribute and in saved plan files). Rotate it after first boot; see README.md (Secrets in user data and state)."
  type        = string
  sensitive   = true
}

variable "temp_licenses" {
  description = "Explicit list of NIOS temp_license feature tokens to include alongside the model token. Leave empty ([]) to let the module auto-derive per role + licensing_mode (recommended). Any non-empty list bypasses auto-derivation and is passed verbatim."
  type        = list(string)
  default     = []
}

variable "licensing_mode" {
  description = "Grid licensing model. \"static\" (default) = traditional per-member licenses. \"flex\" = Flex Grid Activation (grid-wide). \"flex_msp\" = Flex Grid Activation for Managed Services. static and flex CANNOT be mixed within a grid — set once at the env root and leave consistent across all nodes in the POP. Most deployments should leave this at \"static\". See docs/flex-licensing.md."
  type        = string
  default     = "static"
  validation {
    condition     = contains(["static", "flex", "flex_msp"], var.licensing_mode)
    error_message = "licensing_mode must be one of: static, flex, flex_msp."
  }
}

variable "gridmaster_ip_addr" {
  description = "GM VIP / address for the cloud-init join at first boot (renders the gridmaster block). Empty = boot standalone: the node is the GM, or it joins later over WAPI (both HA peers in modules/aws/ha_pair do)."
  type        = string
  default     = ""
}

variable "grid_shared_secret" {
  description = "Shared Grid secret (token) used by joining members."
  type        = string
  default     = ""
  sensitive   = true
}

variable "grid_master_certificate" {
  description = "Optional GM certificate (PEM, single-line or multi-line). Leave empty to let NIOS auto-discover."
  type        = string
  default     = ""
  sensitive   = true
}

# ---- Misc --------------------------------------------------------------------

variable "ntp_servers" {
  description = "List of NTP servers to render in the #infoblox-config user-data. Grid-wide time sync is a hard requirement in NIOS; without consistent time across members, the grid encryption layer drifts and members fall out. Defaults to AWS Time Sync (169.254.169.123) plus pool.ntp.org for redundancy. Set to [] only if you configure NTP out of band and set confirm_ntp_out_of_band = true to silence the plan-time warning."
  type        = list(string)
  default     = ["169.254.169.123", "0.pool.ntp.org", "1.pool.ntp.org"]
}

variable "confirm_ntp_out_of_band" {
  description = "Set true to acknowledge that NTP is handled outside this module (DHCP option 42, a NIOS-level ntpserver WAPI object, an external configuration system). The check block fires a plan-time warning only when ntp_servers is empty AND this flag is false."
  type        = bool
  default     = false
}

variable "allow_user_data_replacement" {
  description = "By default the module's lifecycle.ignore_changes suppresses drift on user_data and ami — a GM node shouldn't get replaced just because someone rotated the admin password variable or a new NIOS point release landed in Marketplace. Set this to true to opt in to replacement-on-change: the grid_node will track user_data and AMI via an auxiliary null_resource whose triggers are keyed on sha256(user_data) + ami_id, and the EC2 instance will be replaced when either changes. USE WITH CARE on GMs — replacement means a fresh grid bootstrap. Prefer targeted -replace on individual members."
  type        = bool
  default     = false
}

variable "metadata_http_tokens" {
  description = "IMDS token mode. Keep \"optional\" (IMDSv1) on NIOS 9.0.x, 9.0.9 included. The NIOS 9.1.0 notes add IMDSv2 support for AWS HA pairs; IMDSv2-only on a standalone node is not documented, so test before setting \"required\"."
  type        = string
  default     = "optional"
  validation {
    condition     = contains(["optional", "required"], var.metadata_http_tokens)
    error_message = "metadata_http_tokens must be \"optional\" or \"required\"."
  }
}

variable "tags" {
  description = "Tags applied to every resource in this module."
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

variable "remote_console_enabled" {
  description = "Enable the NIOS remote console (CLI over SSH) at first boot (#infoblox-config remote_console_enabled). Default false. vNIOS on AWS only accepts key-based SSH, on the LAN1 address; supply keys via ssh_authorized_keys or the admin user's ssh_keys in WAPI. Needed for scripts/join-member-via-mgmt-ssh.sh. Can also be switched later in Grid Properties > Security or WAPI grid.security_setting.remote_console_access_enable."
  type        = bool
  default     = false
}

variable "ssh_authorized_keys" {
  description = "SSH public keys authorized for the NIOS admin login (passwordless). AWS-only, NIOS 8.6.1+. Empty = none. Renders ssh_authorized_keys in #infoblox-config."
  type        = list(string)
  default     = []
}
