terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.0.0, < 7.0.0" }
  }
}

locals {
  # Model → EC2 instance type. Source: Infoblox vNIOS AWS Installation Guide (PAYG matrix).
  # Extend as BYOL shapes come to light or new regions require fallbacks.
  model_to_instance_type = {
    "IB-V926"  = "m6i.2xlarge"
    "IB-V1516" = "m6i.4xlarge"
    "IB-V1526" = "r6i.4xlarge"
    "IB-V2326" = "r6i.8xlarge"
    "IB-V4126" = "r6i.12xlarge"
    # Reporting appliance (default reporting model). 16 vCPU / 128 GiB RAM +
    # EBS-optimized. Bump to r5d.8xlarge / r5d.12xlarge for larger retention or
    # heavy report concurrency; add NVMe via r5d-class for scratch-heavy workloads.
    "IB-V5005" = "r5.4xlarge"
    # Legacy / BYOL shapes (best-effort; override via instance_type_override if uncertain)
    "IB-V1425" = "m5.2xlarge"
    "IB-V2225" = "m5.4xlarge"
    "IB-V4025" = "r5.4xlarge"
    "TE-V1425" = "m5.2xlarge"
    "TE-V2225" = "m5.4xlarge"
    "TE-V4025" = "r5.4xlarge"
    "CP-V1405" = "m5.2xlarge"
    "CP-V2205" = "m5.4xlarge"
    "CP-V4005" = "r5.4xlarge"
  }

  # Root EBS floor. Every image in both Marketplace NIOS 9.x listings (BYOL
  # and PAYG, 9.0.6 .. 9.1.0 and 9.0.9, checked with describe-images in us-east-1,
  # us-west-2 and eu-west-1) ships a 500 GB root snapshot, and EC2 refuses a
  # root volume smaller than its snapshot, so 500 GB is both the default and
  # the minimum. Larger is allowed (e.g. reporting, long log retention).
  ebs_min_gb = 500

  instance_type = (var.instance_type_override != ""
    ? var.instance_type_override
    : lookup(local.model_to_instance_type, var.model, "m6i.4xlarge")
  )

  # Root EBS sizing: the explicit ebs_size_gb if set, else 500 GB. Route 53
  # sync needs >= 500 GB on certain resizable AMIs, which the
  # 500 GB floor already covers; ebs_route53_sync_floor_gb stays for clarity.
  # ami_root_gb is the root snapshot size of the resolved Marketplace image
  # (0 when unknown, e.g. private_ami); the precondition on aws_instance
  # refuses anything smaller.
  ebs_base_size             = var.ebs_size_gb > 0 ? var.ebs_size_gb : local.ebs_min_gb
  ebs_route53_sync_floor_gb = var.enable_route53_sync ? 500 : 0
  ebs_size                  = max(local.ebs_base_size, local.ebs_route53_sync_floor_gb)
  ami_root_gb = var.ami_source == "private_ami" ? 0 : try(max(0, [
    for b in data.aws_ami.nios[0].block_device_mappings :
    tonumber(b.ebs["volume_size"]) if b.device_name == data.aws_ami.nios[0].root_device_name
  ]...), 0)

  # ARM instance families are not on Infoblox's official support list as of
  # NIOS 9.0.x. Treat as soft-warn (check block below) rather than hard-block
  # — Infoblox may publish ARM support in a future release, and the warning
  # lets operators opt in consciously via instance_type_override.
  instance_type_is_arm = can(regex("^(m|c|r|t|i|a)[6-9]g[d]?\\.", local.instance_type))

  # PayGo images embed the license, so do NOT emit temp_license in user-data
  # for PayGo AMIs. BYOL and private_ami render temp_license normally.
  emit_temp_license = var.ami_source != "payg"

  # Reporting data volume (separate EBS, holds the Splunk-backed reporting DB
  # so it can grow independently of the root). Default 1000 GB on IB-V5005,
  # 500 GB on any other reporting-role node, 0 (not attached) otherwise.
  # Override via var.reporting_data_volume_gb.
  reporting_data_volume_gb = (
    var.reporting_data_volume_gb > 0 ? var.reporting_data_volume_gb :
    var.role != "reporting" ? 0 :
    var.model == "IB-V5005" ? 1000 :
    500
  )

  ami_id = (var.ami_source == "private_ami"
    ? var.private_ami_id
    : data.aws_ami.nios[0].id
  )

  common_tags = merge(var.tags, {
    Name                  = "${var.pop_name}-${var.name}"
    "nios:pop"            = var.pop_name
    "nios:role"           = var.role
    "nios:model"          = var.model
    "nios:module"         = "grid_node"
    "nios:services"       = join(",", var.services)
    "nios:licensing_mode" = var.licensing_mode
  })

  # Used by templatefile() to render the #infoblox-config cloud-init blob.
  # A node renders the cloud-init gridmaster block (join at first boot) only
  # when gridmaster_ip_addr is set. Empty = boot standalone: either this node
  # is the GM, or it joins later over WAPI (modules/aws/ha_pair does that for
  # both HA peers; the cloud-init join races the GM's own configuration).
  join_via_cloud_init = var.gridmaster_ip_addr != ""

  # FLEX vs static: mode gates hardware_type rendering and the minimal
  # temp_license token set per role.
  licensing_mode_flex   = contains(["flex", "flex_msp"], var.licensing_mode)
  flex_activation_token = var.licensing_mode == "flex_msp" ? "flex_grid_ms" : "flex_grid"

  # Auto-derived default token set. Explicit var.temp_licenses overrides everything.
  #   - Reporting role: always ["nios", "reporting"] (grid-wide licensing, no enterprise).
  #   - Static + non-reporting: traditional DNS/DHCP/cloud token set.
  #   - FLEX + GM: add the activation token so the GM can bring up the grid-wide license.
  #   - FLEX + non-GM, non-reporting: minimal ["nios", "enterprise"] for grid-join; the
  #     grid-wide license covers feature enablement after join.
  effective_temp_licenses = (
    length(var.temp_licenses) > 0 ? var.temp_licenses :
    var.role == "reporting" ? ["nios", "reporting"] :
    !local.licensing_mode_flex ? ["nios", "enterprise", "dns", "dhcp", "cloud"] :
    var.role == "gm" ? ["nios", "enterprise", local.flex_activation_token] :
    ["nios", "enterprise"]
  )

  # #infoblox-config body. Built as an HCL map and rendered via yamlencode
  # so we never hand-build YAML strings (eliminates the escaping risks the
  # old userdata.tpl had: temp_license tokens with colons, certs with
  # embedded newlines, empty optional blocks with stray whitespace).
  user_data_config = merge(
    {
      # Remote console = the NIOS CLI over SSH. Off unless asked for.
      remote_console_enabled = var.remote_console_enabled ? "y" : "n"
      default_admin_password = var.admin_password
    },
    local.licensing_mode_flex ? { hardware_type = "IB-FLEX" } : {},
    local.emit_temp_license ? {
      temp_license = join(" ", concat(["nios", var.model], [for t in local.effective_temp_licenses : t if t != "nios"]))
    } : {},
    length(var.ntp_servers) > 0 ? { ntp_servers = var.ntp_servers } : {},
    length(var.ssh_authorized_keys) > 0 ? { ssh_authorized_keys = var.ssh_authorized_keys } : {},
    !local.join_via_cloud_init ? {} : {
      gridmaster = merge(
        { ip_addr = var.gridmaster_ip_addr },
        var.grid_shared_secret != "" ? { token = var.grid_shared_secret } : {},
        var.grid_master_certificate != "" ? { certificate = var.grid_master_certificate } : {},
        var.grid_join_interface != "lan1" ? { join_intf = var.grid_join_interface } : {},
      )
    },
  )

  # NIOS cloud-init requires the literal "#infoblox-config" header on line 1;
  # yamlencode emits the rest. YAML is YAML — NIOS's Python parser handles
  # both quoted and unquoted scalars.
  user_data = "#infoblox-config\n${yamlencode(local.user_data_config)}"
}

# ---------------- ENIs ----------------

resource "aws_network_interface" "mgmt" {
  subnet_id         = var.mgmt_subnet_id
  security_groups   = var.mgmt_sg_ids
  source_dest_check = true
  description       = "${var.pop_name}-${var.name}-mgmt (eth0)"
  tags = merge(local.common_tags, {
    Name         = "${var.pop_name}-${var.name}-mgmt"
    "nios:iface" = "mgmt"
  })
}

resource "aws_network_interface" "lan1" {
  subnet_id         = var.data_subnet_id
  security_groups   = var.lan1_sg_ids
  source_dest_check = false # NIOS may source traffic on secondary addresses
  description       = "${var.pop_name}-${var.name}-lan1 (eth1)"
  tags = merge(local.common_tags, {
    Name         = "${var.pop_name}-${var.name}-lan1"
    "nios:iface" = "lan1"
  })
}

resource "aws_network_interface" "ha" {
  count             = var.ha_enabled ? 1 : 0
  subnet_id         = var.data_subnet_id # same subnet as LAN1 by Infoblox requirement
  security_groups   = var.ha_sg_ids
  source_dest_check = false
  description       = "${var.pop_name}-${var.name}-ha (eth2)"
  # Allocate 1 extra secondary private IP on the active HA member — NIOS cloud-HA
  # floats this IP to the surviving peer on failover via ec2:AssignPrivateIpAddresses.
  private_ips_count = var.ha_vip_floats_here ? 1 : 0
  tags = merge(local.common_tags, {
    Name         = "${var.pop_name}-${var.name}-ha"
    "nios:iface" = "ha"
  })

  lifecycle {
    # After creation NIOS owns the address list: on failover it unassigns the
    # VIP from this ENI and assigns it to the peer's HA ENI. Without this, the
    # next plan would move the VIP back (or drop it), breaking the pair.
    ignore_changes = [private_ips, private_ips_count, private_ip_list, private_ip_list_enabled]
  }
}

# ---------------- user_data / AMI replacement opt-in ----------------
#
# `replace_triggered_by` must be a STATIC list of references (a conditional
# expression there is a "static list expression is required" error), so the
# opt-in is gated on the trigger's VALUE instead of on the reference:
#
#   allow_user_data_replacement = false (default)
#     → triggers = {} (constant) → the null_resource never changes →
#       nothing cascades; instance is never replaced for user_data / AMI drift
#       (ignore_changes already suppresses in-place update). Default behavior.
#
#   allow_user_data_replacement = true
#     → triggers track sha256(user_data) + ami_id → any change replaces the
#       instance via the (always-static) replace_triggered_by below.
#
# Caveat: flipping the flag false → true changes the trigger set once, which
# causes a single replacement on the next apply — turning on "replace on
# change" implies accepting that first replace. While off, no replacement.
resource "null_resource" "user_data_replace_trigger" {
  triggers = var.allow_user_data_replacement ? {
    user_data_sha = sha256(local.user_data)
    ami_id        = local.ami_id
  } : {}
}

# ---------------- EC2 instance ----------------

resource "aws_instance" "this" {
  ami                         = local.ami_id
  instance_type               = local.instance_type
  availability_zone           = var.az
  iam_instance_profile        = var.iam_instance_profile
  user_data                   = local.user_data
  user_data_replace_on_change = false

  metadata_options {
    http_tokens                 = var.metadata_http_tokens
    http_put_response_hop_limit = 1
    http_endpoint               = "enabled"
  }

  network_interface {
    device_index         = 0
    network_interface_id = aws_network_interface.mgmt.id
  }

  network_interface {
    device_index         = 1
    network_interface_id = aws_network_interface.lan1.id
  }

  dynamic "network_interface" {
    for_each = var.ha_enabled ? [1] : []
    content {
      device_index         = 2
      network_interface_id = aws_network_interface.ha[0].id
    }
  }

  root_block_device {
    volume_type           = var.ebs_type
    volume_size           = local.ebs_size
    encrypted             = true
    kms_key_id            = var.kms_key_id != "" ? var.kms_key_id : null
    delete_on_termination = true
    tags = merge(local.common_tags, {
      Name = "${var.pop_name}-${var.name}-root"
    })
  }

  tags = local.common_tags

  lifecycle {
    # Regenerating user-data would replace the whole Grid node — dangerous on
    # a live GM. Default is to ignore user_data + ami drift; operators who
    # want change-driven replacement opt in via var.allow_user_data_replacement.
    # replace_triggered_by must be a static list, so the opt-in is gated on the
    # trigger's value — see the block comment on null_resource.user_data_replace_trigger.
    ignore_changes       = [user_data, ami]
    replace_triggered_by = [null_resource.user_data_replace_trigger]

    precondition {
      condition     = local.ebs_size >= local.ami_root_gb
      error_message = "Root volume ${local.ebs_size} GB is smaller than the ${local.ami_root_gb} GB root snapshot of AMI ${local.ami_id}. EC2 cannot shrink a snapshot; set ebs_size_gb to 0 (default 500) or at least ${local.ami_root_gb}."
    }
    precondition {
      condition     = !(var.ami_source == "private_ami" && var.private_ami_id == "")
      error_message = "ami_source=private_ami requires a non-empty private_ami_id."
    }
    # The Marketplace image must carry the product code of the listing that
    # ami_source asks for, and a BYOL pick must not be a PayGo image (PayGo
    # bills Infoblox licence fees per hour).
    precondition {
      condition = var.ami_source == "private_ami" || (
        contains([for pc in data.aws_ami.nios[0].product_codes : pc.product_code_id], local.product_codes[var.ami_source]) &&
        (var.ami_source == "payg") == can(regex("(?i)payg", data.aws_ami.nios[0].name))
      )
      error_message = "The resolved AMI does not match ami_source=${var.ami_source}: expected product code ${lookup(local.product_codes, var.ami_source, "n/a")} and ${var.ami_source == "payg" ? "a PayGo" : "a non-PayGo"} image name. Check nios_version_prefix and the Marketplace listing."
    }
    precondition {
      condition     = !(var.role == "reporting" && var.model != "IB-V5005" && var.instance_type_override == "")
      error_message = "role=reporting without the IB-V5005 model is unusual. IB-V5005 is the dedicated Infoblox reporting appliance; pick it unless you know why you're deviating. To suppress this, set instance_type_override explicitly."
    }
    # Infoblox best practice: reporting services must NOT run on the Grid Master.
    # The role enum separates them, but a misconfigured gridmaster_ip_addr on a
    # reporting node could still boot it as a standalone GM. Guard that.
    precondition {
      condition     = !(var.role == "reporting" && var.gridmaster_ip_addr == "")
      error_message = "role=reporting requires gridmaster_ip_addr to be set (pointing at the GM VIP). Reporting members NEVER run as a Grid Master."
    }
    # FLEX on AWS does not support DNS Infrastructure Protection. If someone pins
    # sw_tp / tp_sub tokens on a node in FLEX mode, fail fast with a clear message.
    precondition {
      condition = !(
        contains(["flex", "flex_msp"], var.licensing_mode) &&
        (contains(var.temp_licenses, "sw_tp") || contains(var.temp_licenses, "tp_sub"))
      )
      error_message = "IB-FLEX appliances on AWS do not support DNS Infrastructure Protection (formerly vADP / Threat Protection). Remove sw_tp / tp_sub from temp_licenses, or switch licensing_mode to \"static\". See docs/dns-infrastructure-protection.md."
    }

    # Captive Portal is a dedicated-member role per Infoblox best practice —
    # cannot co-host DNS/DHCP/RPZ on the same member.
    precondition {
      condition = !(
        var.role == "captive_portal" &&
        length(setintersection(toset(var.services), toset(["dns", "dhcp", "rpz"]))) > 0
      )
      error_message = "role=captive_portal cannot co-host dns/dhcp/rpz services per Infoblox best practice. The captive portal member is dedicated. Move DNS/DHCP services to a separate member, or change the role."
    }
  }
}

# Soft warning: NTP servers not configured AND not confirmed as out-of-band.
# The default ntp_servers list is populated, so this only fires when an
# operator has explicitly cleared it — at which point we require them to
# flip confirm_ntp_out_of_band to acknowledge the deviation. Without the
# acknowledgement flag, an empty ntp_servers list is a likely accidental
# misconfiguration that would manifest later as grid-encryption drift.
check "ntp_servers_configured" {
  assert {
    condition     = length(var.ntp_servers) > 0 || var.confirm_ntp_out_of_band
    error_message = "Node ${var.name}: ntp_servers is empty and confirm_ntp_out_of_band is false. NIOS requires consistent NTP across all members; drift breaks grid encryption. Either populate ntp_servers or set confirm_ntp_out_of_band = true to acknowledge that NTP is handled elsewhere."
  }
}

# SSH keys without the remote console are useless: NIOS only accepts SSH
# when the remote console is enabled.
check "ssh_keys_need_remote_console" {
  assert {
    condition     = length(var.ssh_authorized_keys) == 0 || var.remote_console_enabled
    error_message = "Node ${var.name}: ssh_authorized_keys is set but remote_console_enabled is false, so NIOS will not accept SSH. Set remote_console_enabled = true if you need the CLI over SSH."
  }
}

# ARM instance families (Graviton, etc.) are not on Infoblox's official
# support list as of NIOS 9.0.x. Warn but don't block — leaves the door
# open for operators who have confirmation of ARM support.
check "arm_instance_type" {
  assert {
    condition     = !local.instance_type_is_arm
    error_message = "Node ${var.name} resolves to ARM instance type '${local.instance_type}'. ARM families (Graviton, Ampere, etc.) are NOT on Infoblox's official vNIOS AWS support matrix as of NIOS 9.0.x. The deployment may boot but is unsupported. Use an x86 family (m5, m6i, r5, r6i) unless you have confirmation from Infoblox support."
  }
}

# ---------------- Reporting data volume (IB-V5005 and other reporting-role nodes) ----------------
#
# The reporting DB lives on a separate EBS volume so it can grow independently
# of the root. NIOS auto-detects the second block device on reporting-role
# appliances and mounts it at /infoblox/reporting. See docs/reporting-deployment.md
# for sizing guidance and operational caveats.

resource "aws_ebs_volume" "reporting_data" {
  count             = local.reporting_data_volume_gb > 0 ? 1 : 0
  availability_zone = var.az
  size              = local.reporting_data_volume_gb
  type              = var.ebs_type
  encrypted         = true
  kms_key_id        = var.kms_key_id != "" ? var.kms_key_id : null
  tags = merge(local.common_tags, {
    Name         = "${var.pop_name}-${var.name}-reporting-data"
    "nios:iface" = "reporting-data"
  })
}

resource "aws_volume_attachment" "reporting_data" {
  count       = local.reporting_data_volume_gb > 0 ? 1 : 0
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.reporting_data[0].id
  instance_id = aws_instance.this.id

  # Detach on destroy requires the instance to be stopped first; this is safer
  # than force_detach which can corrupt the reporting DB.
  stop_instance_before_detaching = true
}
