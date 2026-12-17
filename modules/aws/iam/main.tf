terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.0.0, < 7.0.0" }
  }
}

locals {
  common_tags = merge(var.tags, { "nios:pop" = var.pop_name, "nios:module" = "iam" })
}

data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "nios_node" {
  name               = "${var.pop_name}-nios-node"
  description        = "Instance role for NIOS Grid nodes on AWS (cloud-HA + discovery)."
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
  tags               = local.common_tags
}

# Infoblox-documented MINIMUM for cloud HA on AWS. Attached (not inline) — inline breaks HA.
# Source: Infoblox "Installation Guide for vNIOS for AWS" (03/2026).
data "aws_iam_policy_document" "nios_ha_min" {
  statement {
    sid    = "CloudHAEniIpFloat"
    effect = "Allow"
    actions = [
      "ec2:AssignPrivateIpAddresses",
      "ec2:UnassignPrivateIpAddresses",
      "ec2:DescribeNetworkInterfaces",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "CloudHAIamIntrospection"
    effect = "Allow"
    actions = [
      "iam:ListRoles",
      "iam:ListAttachedRolePolicies",
      "iam:GetPolicy",
      "iam:GetPolicyVersion",
      "iam:GetRole",
    ]
    resources = ["*"]
  }

  # Only added when enable_eip_floating = true.
  dynamic "statement" {
    for_each = var.enable_eip_floating ? [1] : []
    content {
      sid    = "CloudHAEipFloat"
      effect = "Allow"
      actions = [
        "ec2:AssociateAddress",
        "ec2:DisassociateAddress",
        "ec2:DescribeAddresses",
      ]
      resources = ["*"]
    }
  }
}

resource "aws_iam_policy" "nios_ha_min" {
  name        = "${var.pop_name}-nios-cloud-ha"
  description = "Minimum permissions for NIOS cloud-HA on AWS."
  policy      = data.aws_iam_policy_document.nios_ha_min.json
  tags        = local.common_tags
}

resource "aws_iam_role_policy_attachment" "nios_ha_min" {
  role       = aws_iam_role.nios_node.name
  policy_arn = aws_iam_policy.nios_ha_min.arn
}

resource "aws_iam_role_policy_attachment" "extras" {
  for_each   = toset(var.extra_policy_arns)
  role       = aws_iam_role.nios_node.name
  policy_arn = each.value
}

resource "aws_iam_instance_profile" "nios_node" {
  name = "${var.pop_name}-nios-node"
  role = aws_iam_role.nios_node.name
  tags = local.common_tags
}
