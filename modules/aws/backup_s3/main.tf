terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.0.0, < 7.0.0" }
  }
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  bucket_name = var.bucket_name != "" ? var.bucket_name : "${var.pop_name}-nios-backup-${data.aws_caller_identity.current.account_id}"
  common_tags = merge(var.tags, { "nios:pop" = var.pop_name, "nios:module" = "backup_s3" })
}

resource "aws_s3_bucket" "this" {
  bucket = local.bucket_name
  tags   = merge(local.common_tags, { Name = local.bucket_name })
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket                  = aws_s3_bucket.this.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = var.kms_key_arn != "" ? "aws:kms" : "AES256"
      kms_master_key_id = var.kms_key_arn != "" ? var.kms_key_arn : null
    }
    bucket_key_enabled = var.kms_key_arn != ""
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    id     = "expire-noncurrent"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_retention_days
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

# IAM user scoped to uploading backups to this bucket only. NIOS configures Scheduled Backup
# with this user's access key + the bucket URL.  Stored in SecretsManager for retrieval.
resource "aws_iam_user" "backup" {
  name = "${var.pop_name}-nios-backup"
  tags = local.common_tags
}

data "aws_iam_policy_document" "backup" {
  statement {
    actions = [
      "s3:PutObject",
      "s3:PutObjectAcl",
      "s3:GetObject",
      "s3:ListBucket",
      "s3:ListBucketVersions",
      "s3:AbortMultipartUpload",
    ]
    resources = [
      aws_s3_bucket.this.arn,
      "${aws_s3_bucket.this.arn}/*",
    ]
  }
}

resource "aws_iam_user_policy" "backup" {
  name   = "${var.pop_name}-nios-backup"
  user   = aws_iam_user.backup.name
  policy = data.aws_iam_policy_document.backup.json
}

resource "aws_iam_access_key" "backup" {
  user = aws_iam_user.backup.name
}

resource "aws_secretsmanager_secret" "backup_creds" {
  name        = "${var.pop_name}-nios-backup-credentials"
  description = "Access key for the NIOS Scheduled Backup IAM user (pop=${var.pop_name})."
  tags        = local.common_tags
}

resource "aws_secretsmanager_secret_version" "backup_creds" {
  secret_id = aws_secretsmanager_secret.backup_creds.id
  secret_string = jsonencode({
    access_key_id     = aws_iam_access_key.backup.id
    secret_access_key = aws_iam_access_key.backup.secret
    bucket            = aws_s3_bucket.this.bucket
    region            = data.aws_region.current.region
  })
}
