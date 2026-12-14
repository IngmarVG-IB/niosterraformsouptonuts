#!/usr/bin/env bash
# ============================================================================
# Export grid DATA (DNS/DHCP/IPAM objects) from a SOURCE grid to CSV files, in
# NIOS CSV-import format, using the WAPI CSV Job Manager (fileop csv_export).
# The companion import-grid-data.sh loads them into the replacement grid.
# See docs/platform-migration.md.
#
#   ./scripts/export-grid-data.sh --gm-vip 10.64.8.47 \
#       --admin-password 'Pw!' --out ./csv
#
# Files are written as <NN>-<object>.csv so import-grid-data.sh replays them in
# dependency order (network views → networks → ranges → fixed addresses →
# zones → records → ACLs). Read-only against the source grid.
# ============================================================================
set -euo pipefail

GM_VIP=""
ADMIN_USER="${ADMIN_USER:-admin}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-${NIOS_PASSWORD:-}}"
WAPI_VERSION="${WAPI_VERSION:-v2.12}"
OUT_DIR="./csv"
CACERT=""
OBJECTS=""

# Default export set, in dependency order. Override with --objects.
DEFAULT_OBJECTS=(
    "networkview"
    "network"
    "range"
    "fixedaddress"
    "zone_auth"
    "record:host"
    "record:a"
    "record:aaaa"
    "record:cname"
    "record:mx"
    "record:ptr"
    "record:txt"
    "record:srv"
    "namedacl"
)

while [ $# -gt 0 ]; do
    case "$1" in
        --gm-vip)          GM_VIP="$2"; shift 2;;
        --admin-user)      ADMIN_USER="$2"; shift 2;;
        --admin-password)  ADMIN_PASSWORD="$2"; shift 2;;
        --wapi-version)    WAPI_VERSION="$2"; shift 2;;
        --out)             OUT_DIR="$2"; shift 2;;
        --objects)         OBJECTS="$2"; shift 2;;
        --cacert)          CACERT="$2"; shift 2;;
        -h|--help)
            cat <<EOF
Usage: $0 --gm-vip <ip> [--admin-password <pw>] [--out ./csv] [options]

Options:
  --admin-user admin     NIOS admin user (default: admin)
  --admin-password <pw>  Prefer the ADMIN_PASSWORD / NIOS_PASSWORD env var.
  --wapi-version v2.12   WAPI version (default: v2.12)
  --out ./csv            Output directory (default: ./csv)
  --objects "a,b,c"      Comma-separated WAPI object types to export. Default:
                         ${DEFAULT_OBJECTS[*]}
  --cacert <file>        CA bundle that signed the GM certificate. TLS is
                         always verified; for a GM still on its self-signed
                         cert set NIOS_TLS_PINNED_PUBKEY or NIOS_TLS_INSECURE=true.

Example:
  ADMIN_PASSWORD='Pw!' $0 --gm-vip 10.64.8.47 --out ./csv
EOF
            exit 0
            ;;
        *) echo "unknown arg: $1" >&2; exit 2;;
    esac
done

[ -z "${GM_VIP}" ]         && { echo "error: --gm-vip required" >&2; exit 2; }
[ -z "${ADMIN_PASSWORD}" ] && { echo "error: admin password required (--admin-password or \$ADMIN_PASSWORD)" >&2; exit 2; }

if [ -n "${OBJECTS}" ]; then
    IFS=',' read -r -a OBJ_LIST <<<"${OBJECTS}"
else
    OBJ_LIST=("${DEFAULT_OBJECTS[@]}")
fi

# shellcheck source=lib/secure-curl.sh
source "$(dirname "$0")/lib/secure-curl.sh"
secure_curl_setup "${ADMIN_USER}" "${ADMIN_PASSWORD}" "${CACERT}"
base="https://${GM_VIP}/wapi/${WAPI_VERSION}"

mkdir -p "${OUT_DIR}"
echo "==> Exporting from ${GM_VIP} (WAPI ${WAPI_VERSION}) to ${OUT_DIR}/"

idx=0
for obj in "${OBJ_LIST[@]}"; do
    idx=$((idx + 10))
    safe="$(echo "${obj}" | tr ':' '_')"
    outfile="$(printf '%s/%02d-%s.csv' "${OUT_DIR}" "${idx}" "${safe}")"

    # 1) Kick off a CSV export job for this object type.
    body="$(jq -cn --arg o "${obj}" '{_object: $o}')"
    resp="$(curl "${SECURE_CURL[@]}" -X POST \
        "${base}/fileop?_function=csv_export" \
        -H 'Content-Type: application/json' --data-binary "${body}" || true)"
    # NIOS puts a raw newline inside the token string, which is invalid JSON for
    # jq. Newlines are insignificant elsewhere in the response, so strip them.
    resp="$(printf '%s' "${resp}" | tr -d '\r\n')"
    token="$(printf '%s' "${resp}" | jq -r '.token // empty' 2>/dev/null || true)"
    url="$(printf '%s' "${resp}" | jq -r '.url // empty' 2>/dev/null || true)"

    if [ -z "${token}" ] || [ -z "${url}" ]; then
        echo "    skip ${obj}: no export token (object may be unsupported on this NIOS version)"
        continue
    fi

    # 2) Download the generated CSV. NIOS answers 415 without this header and,
    # before --fail-with-body, that error page was saved as the CSV.
    curl "${SECURE_CURL[@]}" -H 'Content-Type: application/force-download' -o "${outfile}" "${url}"

    # 3) Tell NIOS the download is complete so it can clean up the temp file.
    curl "${SECURE_CURL[@]}" -X POST \
        "${base}/fileop?_function=downloadcomplete" \
        -H 'Content-Type: application/json' \
        --data-binary "$(jq -cn --arg t "${token}" '{token: $t}')" >/dev/null || true

    rows="$(($(wc -l <"${outfile}" 2>/dev/null || echo 1) - 1))"
    [ "${rows}" -lt 0 ] && rows=0
    echo "    ${obj}: ${rows} row(s) -> ${outfile}"
done

echo "==> Done. Review ${OUT_DIR}/ then load with scripts/import-grid-data.sh."
