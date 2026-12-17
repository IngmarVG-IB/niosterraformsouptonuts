# AMI resolution for Infoblox NIOS on AWS.
#
# Marketplace product codes for the NIOS 9.x listings:
#   BYOL: 3mxm4sgum7uvec7luih8suh79  listing prodview-jsmupkq6ul6gm
#         "Infoblox NIOS for AWS v9.x (BYOL)"; image names "Infoblox NIOS
#         9.0.7-...", "9.0.8-LTS-...", "Infoblox NIOS 9.1.0-...",
#         "Infoblox NIOS-9.0.9 rev1 LTS-..."
#   PAYG: 2i7vmq8kv70docrnvkyks5rwj  listing prodview-x5eshyamnuyc2
#         "Infoblox NIOS PayGo - DDI for AWS and Hybrid Cloud"; image names
#         contain "PayGo", e.g. "9.0.8-LTSPayGo-prod-...",
#         "Infoblox NIOS-9.0.9 rev1 PayGo-prod-..."
# Checked with `aws ec2 describe-images --owners aws-marketplace
# --filters Name=product-code,Values=<code>` in us-east-1, us-west-2 and
# eu-west-1 (Dec 2026; 9.0.9 rechecked in us-east-1 on 2026-12-17, and
# neither listing has a 9.2.0 image yet). The older code bpyc27r38d8u2y2muxrjgyrcm belongs to
# the deprecated 8.x BYOL listing (8.5.2 .. 8.6.5) and must not be used here.
#
# The product code is authoritative. The name filter only pins the version:
# image names are not consistent (some start with "Infoblox NIOS", 9.0.8
# starts with the bare version, 9.0.9 with "Infoblox NIOS-"), so it matches "*<major.minor>.*" and nothing
# else. The aws_instance precondition in main.tf re-checks the product code
# and the PayGo name marker of whatever image was picked.

locals {
  product_codes = {
    byol = "3mxm4sgum7uvec7luih8suh79"
    payg = "2i7vmq8kv70docrnvkyks5rwj"
  }
}

data "aws_ami" "nios" {
  count       = var.ami_source == "private_ami" ? 0 : 1
  most_recent = true
  owners      = ["aws-marketplace"]

  filter {
    name   = "product-code"
    values = [local.product_codes[var.ami_source]]
  }

  filter {
    name   = "name"
    values = ["*${var.nios_version_prefix}.*"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}
