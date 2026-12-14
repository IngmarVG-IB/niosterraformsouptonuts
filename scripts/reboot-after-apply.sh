#!/usr/bin/env bash
# Post-apply reboot for OCI vNIOS instances.
#
# OCI PLATFORM CONSTRAINT: LAN1 VNIC attachments require a reboot inside NIOS
# to become visible as eth1. This script automates the RESET action after the
# first `terraform apply`.
#
# Usage:
#   ./scripts/reboot-after-apply.sh <env-dir>
#
# Example:
#   ./scripts/reboot-after-apply.sh envs/oci-pop-us-ashburn-1
#
# Prerequisites: OCI CLI configured (oci setup config), terraform in PATH.

set -euo pipefail

ENV_DIR="${1:?Usage: $0 <env-dir>}"

cd "$ENV_DIR"

mapfile -t INSTANCE_IDS < <(terraform output -json member_instance_ids 2>/dev/null | jq -r '.[]' 2>/dev/null || true)
GM_ID=$(terraform output -raw gm_instance_id 2>/dev/null || true)
[[ -n "$GM_ID" ]] && INSTANCE_IDS+=("$GM_ID")

if [[ ${#INSTANCE_IDS[@]} -eq 0 ]]; then
  echo "No instance IDs found in Terraform outputs. Run terraform apply first." >&2
  exit 1
fi

for INSTANCE_ID in "${INSTANCE_IDS[@]}"; do
  echo "Rebooting instance: $INSTANCE_ID"
  oci compute instance action \
    --action RESET \
    --instance-id "$INSTANCE_ID" \
    --wait-for-state RUNNING \
    --max-wait-seconds 300
  echo "  -> Running: $INSTANCE_ID"
done

echo ""
echo "All instances rebooted. LAN1 VNIC (eth1) is now active inside NIOS."
