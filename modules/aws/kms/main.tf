terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.0.0, < 7.0.0" }
  }
}

data "aws_caller_identity" "current" {}

locals {
  alias          = var.alias_name != "" ? var.alias_name : "${var.pop_name}-nios"
  account_root   = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
  administrators = length(var.key_administrators) > 0 ? var.key_administrators : [local.account_root]
  users          = length(var.key_users) > 0 ? var.key_users : [local.account_root]
  common_tags    = merge(var.tags, { "nios:pop" = var.pop_name, "nios:module" = "kms" })
}

data "aws_iam_policy_document" "key" {
  statement {
    sid       = "EnableRoot"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = [local.account_root]
    }
  }

  statement {
    sid = "AllowAdministrators"
    actions = [
      "kms:Create*", "kms:Describe*", "kms:Enable*", "kms:List*",
      "kms:Put*", "kms:Update*", "kms:Revoke*", "kms:Disable*",
      "kms:Get*", "kms:Delete*", "kms:TagResource", "kms:UntagResource",
      "kms:ScheduleKeyDeletion", "kms:CancelKeyDeletion"
    ]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = local.administrators
    }
  }

  statement {
    sid = "AllowUse"
    actions = [
      "kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*",
      "kms:GenerateDataKey*", "kms:DescribeKey"
    ]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = local.users
    }
  }

  statement {
    sid       = "AllowGrantsForAWSServices"
    actions   = ["kms:CreateGrant", "kms:ListGrants", "kms:RevokeGrant"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = local.users
    }
    condition {
      test     = "Bool"
      variable = "kms:GrantIsForAWSResource"
      values   = ["true"]
    }
  }
}

resource "aws_kms_key" "this" {
  description             = "CMK for NIOS EBS + S3 backup encryption (${var.pop_name})."
  deletion_window_in_days = var.deletion_window_in_days
  enable_key_rotation     = true
  policy                  = data.aws_iam_policy_document.key.json
  tags                    = local.common_tags
}

resource "aws_kms_alias" "this" {
  name          = "alias/${local.alias}"
  target_key_id = aws_kms_key.this.key_id
}
