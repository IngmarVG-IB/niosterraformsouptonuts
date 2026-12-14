#!/usr/bin/env bash
# Create the S3 bucket + DynamoDB lock table used by every POP's Terraform backend.
# Idempotent: safe to re-run.
set -euo pipefail

REGION="${REGION:-us-east-1}"
BUCKET_SUFFIX="${BUCKET_SUFFIX:-niosterraformsouptonuts}"
LOCK_TABLE="${LOCK_TABLE:-niosterraformsouptonuts-tflocks}"

AWS_ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
BUCKET="${BUCKET_SUFFIX}-${AWS_ACCOUNT_ID}"

echo "==> Region:        ${REGION}"
echo "==> Account:       ${AWS_ACCOUNT_ID}"
echo "==> State bucket:  ${BUCKET}"
echo "==> Lock table:    ${LOCK_TABLE}"

# ---------- S3 bucket ----------
if aws s3api head-bucket --bucket "${BUCKET}" --region "${REGION}" 2>/dev/null; then
    echo "    bucket already exists: ${BUCKET}"
else
    echo "    creating bucket: ${BUCKET}"
    if [ "${REGION}" = "us-east-1" ]; then
        aws s3api create-bucket --bucket "${BUCKET}" --region "${REGION}" >/dev/null
    else
        aws s3api create-bucket --bucket "${BUCKET}" --region "${REGION}" \
            --create-bucket-configuration LocationConstraint="${REGION}" >/dev/null
    fi
fi

aws s3api put-bucket-versioning --bucket "${BUCKET}" \
    --versioning-configuration Status=Enabled >/dev/null
aws s3api put-bucket-encryption --bucket "${BUCKET}" \
    --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}' >/dev/null
aws s3api put-public-access-block --bucket "${BUCKET}" \
    --public-access-block-configuration \
    'BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true' >/dev/null

# ---------- DynamoDB lock table ----------
if aws dynamodb describe-table --table-name "${LOCK_TABLE}" --region "${REGION}" >/dev/null 2>&1; then
    echo "    lock table already exists: ${LOCK_TABLE}"
else
    echo "    creating lock table: ${LOCK_TABLE}"
    aws dynamodb create-table --table-name "${LOCK_TABLE}" \
        --region "${REGION}" \
        --attribute-definitions AttributeName=LockID,AttributeType=S \
        --key-schema AttributeName=LockID,KeyType=HASH \
        --billing-mode PAY_PER_REQUEST >/dev/null
    aws dynamodb wait table-exists --table-name "${LOCK_TABLE}" --region "${REGION}"
fi

cat <<EOF

✅ Done. Paste into each env/<pop>/backend.tf:

terraform {
  backend "s3" {
    bucket         = "${BUCKET}"
    key            = "niosterraformsouptonuts/<pop_name>/stack-1-infra.tfstate"
    region         = "${REGION}"
    encrypt        = true
    dynamodb_table = "${LOCK_TABLE}"
  }
}
EOF
