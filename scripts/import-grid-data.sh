#!/usr/bin/env bash
# ============================================================================
# Import grid DATA CSV files (produced by export-grid-data.sh) into the
# REPLACEMENT grid via the WAPI CSV Job Manager. For each file:
#   1) fileop uploadinit        -> { token, url }
#   2) POST the file to url      (multipart upload)
#   3) fileop csv_import START   (operation + on_error, referencing token)
#   4) poll the csvimporttask    until COMPLETED / FAILED / STOPPED
# See docs/platform-migration.md.
#
#   ./scripts/import-grid-data.sh --gm-vip <new-gm-vip> \
#       --admin-password 'Pw!' --in ./csv --operation MERGE
#
# Files are replayed in filename-sort order (export-grid-data.sh numbers them
# in dependency order). Run against the NEW grid AFTER it has formed.
# ============================================================================
set -euo pipefail

GM_VIP=""
ADMIN_USER="${ADMIN_USER:-admin}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-${NIOS_PASSWORD:-}}"
WAPI_VERSION="${WAPI_VERSION:-v2.12}"
IN_DIR="./csv"
OPERATION="MERGE"       # INSERT | OVERRIDE | MERGE | DELETE | CUSTOM
ON_ERROR="CONTINUE"     # CONTINUE | STOP
CACERT=""
POLL_INTERVAL=3
POLL_MAX=200

while [ $# -gt 0 ]; do
    case "$1" in
        --gm-vip)          GM_VIP="$2"; shift 2;;
        --admin-user)      ADMIN_USER="$2"; shift 2;;
        --admin-password)  ADMIN_PASSWORD="$2"; shift 2;;
        --wapi-version)    WAPI_VERSION="$2"; shift 2;;
        --in)              IN_DIR="$2"; shift 2;;
        --operation)       OPERATION="$2"; shift 2;;
        --on-error)        ON_ERROR="$2"; shift 2;;
        --cacert)          CACERT="$2"; shift 2;;
        -h|--help)
            cat <<EOF
Usage: $0 --gm-vip <ip> [--admin-password <pw>] [--in ./csv] [options]

Options:
  --admin-user admin      NIOS admin user (default: admin)
  --admin-password <pw>   Prefer the ADMIN_PASSWORD / NIOS_PASSWORD env var.
  --wapi-version v2.12    WAPI version (default: v2.12)
  --in ./csv              Directory of CSV files to import (default: ./csv)
  --operation MERGE       INSERT | OVERRIDE | MERGE | DELETE | CUSTOM
                          (default: MERGE — insert new, update existing)
  --on-error CONTINUE     CONTINUE | STOP (default: CONTINUE)
  --cacert <file>         CA bundle that signed the GM certificate. TLS is always
                          verified; for a GM still on its self-signed cert set
                          NIOS_TLS_PINNED_PUBKEY or NIOS_TLS_INSECURE=true.

Example:
  ADMIN_PASSWORD='Pw!' $0 --gm-vip 10.20.0.10 --in ./csv --operation MERGE
EOF
            exit 0
            ;;
        *) echo "unknown arg: $1" >&2; exit 2;;
    esac
done

[ -z "${GM_VIP}" ]         && { echo "error: --gm-vip required" >&2; exit 2; }
[ -z "${ADMIN_PASSWORD}" ] && { echo "error: admin password required (--admin-password or \$ADMIN_PASSWORD)" >&2; exit 2; }
[ -d "${IN_DIR}" ]         || { echo "error: input dir not found: ${IN_DIR}" >&2; exit 2; }

case "${OPERATION}" in
    INSERT|OVERRIDE|MERGE|DELETE|CUSTOM) ;;
    *) echo "error: --operation must be INSERT|OVERRIDE|MERGE|DELETE|CUSTOM" >&2; exit 2;;
esac

# shellcheck source=lib/secure-curl.sh
source "$(dirname "$0")/lib/secure-curl.sh"
secure_curl_setup "${ADMIN_USER}" "${ADMIN_PASSWORD}" "${CACERT}"
base="https://${GM_VIP}/wapi/${WAPI_VERSION}"

shopt -s nullglob
files=("${IN_DIR}"/*.csv)
shopt -u nullglob
[ "${#files[@]}" -eq 0 ] && { echo "error: no .csv files in ${IN_DIR}" >&2; exit 2; }
# Pathname expansion already returns the files in sorted order, so the
# numeric prefixes (20-, 30-, ...) set the import order.

echo "==> Importing ${#files[@]} file(s) into ${GM_VIP} (operation=${OPERATION}, on_error=${ON_ERROR})"

overall_rc=0
for f in "${files[@]}"; do
    echo "--> ${f}"

    # 1) uploadinit -> token + upload url
    init="$(curl "${SECURE_CURL[@]}" -X POST \
        "${base}/fileop?_function=uploadinit" \
        -H 'Content-Type: application/json' --data-binary '{}')"
    # NIOS can put a raw newline inside the token string (invalid JSON for jq);
    # newlines are insignificant elsewhere in the response, so strip them.
    init="$(printf '%s' "${init}" | tr -d '\r\n')"
    token="$(printf '%s' "${init}" | jq -r '.token // empty')"
    upload_url="$(printf '%s' "${init}" | jq -r '.url // empty')"
    if [ -z "${token}" ] || [ -z "${upload_url}" ]; then
        echo "    ERROR: uploadinit failed: ${init}" >&2; overall_rc=1; continue
    fi

    # 2) upload the file to the returned URL (multipart form field: file)
    curl "${SECURE_CURL[@]}" -X POST "${upload_url}" -F "file=@${f}" >/dev/null

    # 3) start the CSV import job referencing the uploaded file token.
    #    update_method only applies to the CUSTOM operation (per-row actions);
    #    for INSERT/OVERRIDE/MERGE/DELETE it's meaningless and some NIOS
    #    versions reject the extra key, so include it only for CUSTOM.
    if [ "${OPERATION}" = "CUSTOM" ]; then
        start_body="$(jq -cn \
            --arg op "${OPERATION}" --arg oe "${ON_ERROR}" --arg t "${token}" \
            '{action: "START", operation: $op, on_error: $oe, update_method: "OVERRIDE", token: $t}')"
    else
        start_body="$(jq -cn \
            --arg op "${OPERATION}" --arg oe "${ON_ERROR}" --arg t "${token}" \
            '{action: "START", operation: $op, on_error: $oe, token: $t}')"
    fi
    start="$(curl "${SECURE_CURL[@]}" -X POST \
        "${base}/fileop?_function=csv_import" \
        -H 'Content-Type: application/json' --data-binary "${start_body}")"

    task_ref="$(echo "${start}" | jq -r '(.csv_import_task._ref) // empty')"
    if [ -z "${task_ref}" ]; then
        echo "    ERROR: csv_import did not return a task: ${start}" >&2; overall_rc=1; continue
    fi

    # 4) poll the import task until it finishes
    # The task ref (csvimporttask/<id>:<n>) goes into the path as is: URI-encoding
    # it turns the "/" into %2F and NIOS answers 400.
    status="PENDING"; processed=0; failed=0; n=0
    while [ "${n}" -lt "${POLL_MAX}" ]; do
        task="$(curl "${SECURE_CURL[@]}" "${base}/${task_ref}")"
        status="$(echo "${task}" | jq -r '.status // "PENDING"')"
        processed="$(echo "${task}" | jq -r '.lines_processed // 0')"
        failed="$(echo "${task}" | jq -r '.lines_failed // 0')"
        case "${status}" in
            COMPLETED|FAILED|STOPPED) break;;
        esac
        n=$((n + 1)); sleep "${POLL_INTERVAL}"
    done

    echo "    status=${status} processed=${processed} failed=${failed}"
    if [ "${status}" != "COMPLETED" ] || [ "${failed}" != "0" ]; then
        overall_rc=1
    fi
done

if [ "${overall_rc}" -eq 0 ]; then
    echo "==> All imports COMPLETED with 0 failed lines."
else
    echo "==> One or more imports failed or had failed lines. Inspect the CSV" >&2
    echo "    Job Manager in the NIOS GUI (Data Management -> ... -> CSV Job" >&2
    echo "    Manager) for the per-line error report." >&2
fi
exit "${overall_rc}"
