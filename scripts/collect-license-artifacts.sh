#!/usr/bin/env bash
# Harvest hardware IDs (= serial numbers) and LPC_UID from a running Grid.
# Output: CSV on stdout (name,role,model,hardware_id,lpc_uid).
# Submit this CSV to https://support.infoblox.com/ for permanent-license registration.
set -euo pipefail

GM_VIP=""
ADMIN_USER="${ADMIN_USER:-admin}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-${NIOS_PASSWORD:-}}"
WAPI_VERSION="${WAPI_VERSION:-v2.12}"
MODE="static"

while [ $# -gt 0 ]; do
    case "$1" in
        --gm-vip)          GM_VIP="$2"; shift 2;;
        --admin-user)      ADMIN_USER="$2"; shift 2;;
        --admin-password)  ADMIN_PASSWORD="$2"; shift 2;;
        --wapi-version)    WAPI_VERSION="$2"; shift 2;;
        --mode)            MODE="$2"; shift 2;;
        -h|--help)
            cat <<EOF
Usage: $0 --gm-vip <ip> --admin-password <pw> [options]

Options:
  --admin-user admin        NIOS admin user (default: admin)
  --wapi-version v2.12      WAPI version (default: v2.12)
  --mode static|flex        Licensing mode (default: static)
                            - static: full CSV with per-member hardware_id for portal registration
                            - flex:   slim CSV (grid + LPC_UID + reporting rows only). FLEX
                                      activation is grid-wide and does not need per-member
                                      hardware IDs. Reporting stays per-member.

Examples:
  # Traditional static grid
  $0 --gm-vip 10.64.8.47 --admin-password 'Pw!'

  # FLEX grid — only emits grid/LPC + any reporting members
  $0 --gm-vip 10.64.8.47 --admin-password 'Pw!' --mode flex
EOF
            exit 0
            ;;
        *) echo "unknown arg: $1" >&2; exit 2;;
    esac
done

case "${MODE}" in
    static|flex) ;;
    *) echo "error: --mode must be static or flex (got: ${MODE})" >&2; exit 2;;
esac

[ -z "${GM_VIP}" ]         && { echo "error: --gm-vip required" >&2; exit 2; }
[ -z "${ADMIN_PASSWORD}" ] && { echo "error: --admin-password required" >&2; exit 2; }

# shellcheck source=lib/secure-curl.sh
source "$(dirname "$0")/lib/secure-curl.sh"
secure_curl_setup "${ADMIN_USER}" "${ADMIN_PASSWORD}"
base="https://${GM_VIP}/wapi/${WAPI_VERSION}"

# Grid object (for LPC_UID). Fall back to lpc_uid field name variants across NIOS versions.
grid_json="$(curl "${SECURE_CURL[@]}" "${base}/grid?_return_fields=name")"
# The license pool container UID is its own object, not a field on grid.
lpc_json="$(curl "${SECURE_CURL[@]}" "${base}/grid:license_pool_container?_return_fields=lpc_uid")"
lpc_uid="$(echo "${lpc_json}" | jq -r '.[0].lpc_uid // "UNAVAILABLE"' 2>/dev/null || echo "UNAVAILABLE")"

# Members: extract hardware_id (= serial) from each.
members_json="$(curl "${SECURE_CURL[@]}" "${base}/member?_return_fields=host_name,node_info,platform")"

echo "name,role,model,hardware_id,lpc_uid"

if [ "${MODE}" = "flex" ]; then
    # FLEX: grid-level row + reporting members only (reporting is always per-member static).
    grid_name="$(echo "${grid_json}" | jq -r '.[0].name // "UNKNOWN"')"
    echo "${grid_name},grid,FLEX,,${lpc_uid}"
    echo "${members_json}" | jq -r --arg lpc "${lpc_uid}" '
      .[] |
      select(.host_name | test("^rpt")) |
      . as $m |
      ($m.node_info[0].hwid // "UNKNOWN") as $hwid |
      ($m.platform // "UNKNOWN") as $platform |
      [$m.host_name, "reporting", $platform, $hwid, $lpc] | @csv
    '
else
    # Static: full per-member inventory.
    echo "${members_json}" | jq -r --arg lpc "${lpc_uid}" '
      .[] |
      . as $m |
      ($m.node_info[0].hwid // "UNKNOWN") as $hwid |
      ($m.platform // "UNKNOWN") as $platform |
      [
        $m.host_name,
        (if $m.host_name | test("^gm") then "gm"
         elif $m.host_name | test("^gmc") then "gmc"
         elif $m.host_name | test("^rpt") then "reporting"
         else "member" end),
        $platform,
        $hwid,
        $lpc
      ] | @csv
    '
fi
