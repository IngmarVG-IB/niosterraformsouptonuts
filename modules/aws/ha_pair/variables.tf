variable "pop_name" {
  description = "POP identifier."
  type        = string
}

variable "pair_name" {
  description = "Short name for the HA pair (e.g. \"gm\", \"gm-east\"). Node names derive as <pair_name>-a and <pair_name>-b."
  type        = string
  default     = "gm"
}

variable "role" {
  description = "Grid role. For the Grid Master HA pair, leave as \"gm\"."
  type        = string
  default     = "gm"
  validation {
    condition     = contains(["gm", "member"], var.role)
    error_message = "ha_pair role must be \"gm\" (Grid Master HA pair) or \"member\" (HA member pair)."
  }
}

variable "model" {
  description = "vNIOS model for both peers (IB-V926 / IB-V1516 / ...)."
  type        = string
  default     = "IB-V1516"
}

variable "services" {
  description = "Logical services tag list (for discovery/filtering)."
  type        = list(string)
  default     = []
}

variable "az" {
  description = "AZ for both peers (Infoblox HA is single-AZ on AWS)."
  type        = string
}

variable "mgmt_subnet_id" {
  description = "MGMT subnet for both peers' eth0."
  type        = string
}

variable "data_subnet_id" {
  description = "Data subnet (hosts LAN1 + HA ENIs of both peers)."
  type        = string
}

variable "mgmt_sg_ids" {
  description = "SG IDs attached to the MGMT ENI of both peers."
  type        = list(string)
}

variable "lan1_sg_ids" {
  description = "SG IDs attached to the LAN1 ENI of both peers."
  type        = list(string)
}

variable "ha_sg_ids" {
  description = "SG IDs attached to the HA ENI of both peers."
  type        = list(string)
}

variable "iam_instance_profile" {
  description = "NIOS instance profile name (must include the cloud-HA minimum policy; enable_eip_floating if using an EIP)."
  type        = string
}

variable "enable_vip_eip" {
  description = "Allocate an EIP and associate it to the floating VIP secondary private IP on node-A's HA ENI. Requires IAM policy with AssociateAddress/DescribeAddresses."
  type        = bool
  default     = false
}

variable "admin_password" {
  description = "Initial admin password for both peers."
  type        = string
  sensitive   = true
}

variable "grid_shared_secret" {
  description = "Grid shared secret. role=gm: ha_formation sets it on the new grid (write-only grid field \"secret\") and node-B joins with it. role=member: must equal the secret already set on the GM."
  type        = string
  sensitive   = true
}

# ---- Pass-throughs to grid_node ----

variable "ami_source" {
  description = "\"byol\" (default), \"payg\", or \"private_ami\"."
  type        = string
  default     = "byol"
}

variable "nios_version_prefix" {
  description = "NIOS AMI name-filter prefix (e.g. \"9.0\")."
  type        = string
  default     = "9.0"
}

variable "private_ami_id" {
  description = "AMI ID when ami_source = \"private_ami\"."
  type        = string
  default     = ""
}

variable "ebs_size_gb" {
  description = "Root EBS size per peer in GB. 0 = 500 GB (the NIOS AMI root snapshot size; smaller is rejected)."
  type        = number
  default     = 0
}

variable "ebs_type" {
  description = "Root EBS type."
  type        = string
  default     = "gp3"
}

variable "kms_key_id" {
  description = "Optional KMS CMK ARN for EBS encryption."
  type        = string
  default     = ""
}

variable "temp_licenses" {
  description = "Explicit feature tokens for the BYOL temp_license on both peers. Leave empty to let grid_node auto-derive from role + licensing_mode."
  type        = list(string)
  default     = []
}

variable "licensing_mode" {
  description = "Grid licensing model forwarded to both HA peers. \"static\" (default) | \"flex\" | \"flex_msp\". See modules/aws/grid_node/variables.tf and docs/flex-licensing.md."
  type        = string
  default     = "static"
  validation {
    condition     = contains(["static", "flex", "flex_msp"], var.licensing_mode)
    error_message = "licensing_mode must be one of: static, flex, flex_msp."
  }
}

variable "metadata_http_tokens" {
  description = "IMDS token mode. NIOS 9.0.x (9.0.9 included) = \"optional\". NIOS 9.1.0 added IMDSv2 support for AWS HA, so \"required\" is an option from 9.1.0."
  type        = string
  default     = "optional"
}

variable "ntp_servers" {
  description = "NTP servers rendered into the #infoblox-config user-data on both peers. Default uses AWS Time Sync + pool.ntp.org. Grid encryption drifts without consistent time."
  type        = list(string)
  default     = ["169.254.169.123", "0.pool.ntp.org", "1.pool.ntp.org"]
}

variable "remote_console_enabled" {
  description = "Enable the NIOS remote console (CLI over SSH, key auth only on AWS) on both peers. Default false."
  type        = bool
  default     = false
}

variable "instance_type_override" {
  description = "Override the model→EC2 mapping."
  type        = string
  default     = ""
}

variable "tags" {
  description = "Tags."
  type        = map(string)
  default     = {}
}

# ---- HA formation over WAPI ----

variable "ha_formation" {
  description = "\"wapi\" (default): terraform_data.ha_formation forms the pair over WAPI from the host running terraform apply (needs bash, curl >= 7.76, jq, and HTTPS reach to both LAN1 addresses and the VIP). \"manual\": both nodes boot standalone and you run the steps in docs/aws-ha-architecture.md yourself."
  type        = string
  default     = "wapi"
  validation {
    condition     = contains(["wapi", "manual"], var.ha_formation)
    error_message = "ha_formation must be \"wapi\" or \"manual\"."
  }
}

variable "gridmaster_ip_addr" {
  description = "role=member only: GM VIP (or GM address) the HA member pair is created on and joins. Ignored for role=gm."
  type        = string
  default     = ""
}

variable "member_host_name" {
  description = "NIOS host_name (FQDN) for the pair's member object. Empty: role=gm keeps the factory name, role=member uses <pop_name>-<pair_name>.localdomain."
  type        = string
  default     = ""
}

variable "admin_username" {
  description = "NIOS admin user for the WAPI calls during HA formation."
  type        = string
  default     = "admin"
}

variable "dns_resolvers" {
  description = "DNS resolvers NIOS uses to reach ec2.<region>.amazonaws.com and iam.amazonaws.com for cloud HA. Set at grid level and on the HA member. Empty (default) = the VPC's AmazonProvidedDNS (primary VPC CIDR base + 2). Without a resolver NIOS cannot validate or move the VIP and rejects grid PUTs with HTTP 400."
  type        = list(string)
  default     = []
}

variable "ha_router_id" {
  description = "VRRP router_id (1-255) of the pair; unique among HA pairs in the same subnet. 0 (default) = derived from the VIP's last octet."
  type        = number
  default     = 0
  validation {
    condition     = var.ha_router_id >= 0 && var.ha_router_id <= 255 && floor(var.ha_router_id) == var.ha_router_id
    error_message = "ha_router_id must be an integer 0-255 (0 = derive from the VIP)."
  }
}

variable "wapi_version" {
  description = "WAPI version used by the HA formation calls."
  type        = string
  default     = "2.12"
}

variable "wapi_tls_insecure" {
  description = "Skip TLS verification for the HA formation WAPI calls (curl --insecure). Default false: verify. A fresh vNIOS only has a self-signed certificate (CN www.infoblox.com), so first-boot formation needs either this or wapi_ca_cert_file. Credentials still go to curl on stdin, never argv."
  type        = bool
  default     = false
}

variable "wapi_ca_cert_file" {
  description = "Path to a PEM CA bundle used to verify the NIOS certificate during HA formation (curl --cacert). The certificate must also match the IP address being called."
  type        = string
  default     = ""
}

variable "ha_boot_timeout_seconds" {
  description = "How long HA formation waits for WAPI on a freshly launched node, and on the VIP after the GM restarts into HA. A 9.0.8 node took ~13.5-16 min to answer after launch."
  type        = number
  default     = 2400
}

variable "ha_join_timeout_seconds" {
  description = "How long HA formation waits for both nodes to report ACTIVE/PASSIVE and WORKING after the join. Took ~4.5 min on 9.0.8."
  type        = number
  default     = 1200
}

variable "ha_formation_log_file" {
  description = "Progress log of the HA formation (no secrets). Terraform hides local-exec output when it involves sensitive values, so tail this file during apply. Empty = <root module>/nios-ha-<pop_name>-<pair_name>.log."
  type        = string
  default     = ""
}

variable "formation_dependencies" {
  description = "Opaque strings (e.g. VPC endpoint IDs) HA formation must wait for. Only used for ordering."
  type        = list(string)
  default     = []
}
