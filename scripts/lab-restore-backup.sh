#!/usr/bin/env bash
# ============================================================================
# Restore a production Grid backup onto the LAB Grid Master and prepare the
# restored grid for the lab (docs/upgrade-rehearsal.md, step 3).
#
#   export LAB_ADMIN_PASSWORD="$(terraform -chdir=stacks/upgrade-lab output -raw _admin_password)"
#   export GRID_SHARED_SECRET="$(terraform -chdir=stacks/upgrade-lab output -raw _grid_shared_secret)"
#   export RESTORED_ADMIN_USER=admin RESTORED_ADMIN_PASSWORD='<a production superuser>'
#   export NIOS_TLS_INSECURE=true        # the lab GM is on its self-signed certificate
#   ./scripts/lab-restore-backup.sh --backup prod.bak --confirm-isolated
#
# What it does, in order:
#   0. Refuses a backup that still holds an Infoblox Portal join token: run
#      scripts/lab-sanitize-backup.sh on it first.
#   1. Uploads the backup and calls fileop restoredatabase with mode FORCED and
#      keep_grid_ip true: Grid Manager's "Force Restore from Different Grid"
#      with "Retain Current Grid Master IP Settings".
#   2. Waits for the Grid Master to restart, then logs in ONCE with the
#      production superuser (the restore replaced the lab's admin accounts).
#   3. Lab fix-ups on the restored grid, each one a single WAPI write:
#        - the Infoblox Portal join token is removed and Cloud Grid Management
#          turned off, if the restored grid still has them;
#        - the grid shared secret becomes the lab's (the members join with it);
#        - remote console access is turned on (Tourniquet reads every node's CLI);
#        - every member that gets a lab VM is given its lab LAN1 address;
#        - a Grid Master Candidate without a lab VM loses its candidate flag.
#   4. Writes a Tourniquet inventory with every member that has no lab VM
#      declared offline, and the acknowledgement keys Tourniquet asks for by
#      name (the lab declaration's, and the members' keys for a hotfix).
#
# It talks to the lab Grid Master only. It never contacts production.
# A fix-up that fails is reported and the rest still run; the exit code is 1.
#
# Requires curl 7.76+, jq, and terraform unless --plan is given.
# ============================================================================
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

BACKUP=""
PLAN_FILE=""
STACK_DIR="$(cd "${here}/.." && pwd)/stacks/upgrade-lab"
GM=""
OUT_DIR="."
WAPI_VERSION="${WAPI_VERSION:-v2.12}"
CACERT=""
CONFIRM_ISOLATED=false
SKIP_RESTORE=false
DRY_RUN=false
KEEP_CANDIDATES=false
REMOTE_CONSOLE=true
ALLOW_VERSION_MISMATCH=false
ALLOW_JOIN_TOKEN=false
RESTART_TIMEOUT=3600

LAB_ADMIN_USER="${LAB_ADMIN_USER:-admin}"
LAB_ADMIN_PASSWORD="${LAB_ADMIN_PASSWORD:-}"
RESTORED_ADMIN_USER="${RESTORED_ADMIN_USER:-admin}"
RESTORED_ADMIN_PASSWORD="${RESTORED_ADMIN_PASSWORD:-}"
GRID_SHARED_SECRET="${GRID_SHARED_SECRET:-}"

usage() {
    cat <<EOF
Usage: $0 --backup FILE --confirm-isolated [options]

  --backup FILE             the production Grid backup (.bak, .tar.gz)
  --confirm-isolated        you have checked that the lab network cannot reach
                            production (required: after the restore the lab
                            grid holds production's configuration)
  --stack-dir DIR           the applied upgrade-lab stack; its lab_plan output
                            is read (default: stacks/upgrade-lab)
  --plan FILE               a saved 'terraform output -json lab_plan' instead
  --gm ADDRESS              lab Grid Master (default: from the lab plan)
  --out-dir DIR             where tourniquet-lab.yaml and the offline-member
                            files are written (default: .)
  --skip-restore            the restore already ran: only do the lab fix-ups
  --dry-run                 show what would be sent; send nothing
  --keep-candidates         leave the candidate flag on Grid Master Candidates
                            that have no lab VM
  --no-remote-console       leave remote console access as the backup has it
  --allow-version-mismatch  restore although the lab Grid Master's release
                            differs from the backup's
  --allow-join-token        restore a backup that still holds an Infoblox
                            Portal join token. Only for a lab with no way to
                            the internet: with one, the lab nodes register in
                            the production Portal account before this script
                            can remove the token
  --restart-timeout SECS    how long to wait for the Grid Master after the
                            restore (default: 3600)
  --wapi-version vX.Y       default: v2.12
  --cacert FILE             CA bundle of the Grid Master certificate

Environment (secrets never go on the command line):
  LAB_ADMIN_USER / LAB_ADMIN_PASSWORD
        the lab Grid Master's admin BEFORE the restore
        (terraform -chdir=stacks/upgrade-lab output -raw _admin_password)
  RESTORED_ADMIN_USER / RESTORED_ADMIN_PASSWORD
        a local superuser of the PRODUCTION grid, as the backup holds it;
        it is the only login the lab grid accepts after the restore
  GRID_SHARED_SECRET
        the lab's shared secret
        (terraform -chdir=stacks/upgrade-lab output -raw _grid_shared_secret)
  NIOS_CA_CERT | NIOS_TLS_PINNED_PUBKEY | NIOS_TLS_INSECURE=true
        TLS to the Grid Master (scripts/lib/secure-curl.sh). A restore
        can change the certificate, so a pinned key may stop matching.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --backup)                 BACKUP="$2"; shift 2;;
        --plan)                   PLAN_FILE="$2"; shift 2;;
        --stack-dir)              STACK_DIR="$2"; shift 2;;
        --gm)                     GM="$2"; shift 2;;
        --out-dir)                OUT_DIR="$2"; shift 2;;
        --wapi-version)           WAPI_VERSION="$2"; shift 2;;
        --cacert)                 CACERT="$2"; shift 2;;
        --restart-timeout)        RESTART_TIMEOUT="$2"; shift 2;;
        --confirm-isolated)       CONFIRM_ISOLATED=true; shift;;
        --skip-restore)           SKIP_RESTORE=true; shift;;
        --dry-run)                DRY_RUN=true; shift;;
        --keep-candidates)        KEEP_CANDIDATES=true; shift;;
        --no-remote-console)      REMOTE_CONSOLE=false; shift;;
        --allow-version-mismatch) ALLOW_VERSION_MISMATCH=true; shift;;
        --allow-join-token)       ALLOW_JOIN_TOKEN=true; shift;;
        -h|--help)                usage; exit 0;;
        *) echo "unknown arg: $1" >&2; exit 2;;
    esac
done

log()  { printf '%s %s\n' "$(date -u +%H:%M:%SZ)" "$*" >&2; }
die()  { echo "error: $*" >&2; exit 2; }
FAILED=0
fail() { echo "FAILED: $*" >&2; FAILED=1; }

command -v jq >/dev/null 2>&1   || die "jq is required"
command -v curl >/dev/null 2>&1 || die "curl is required"

if [ "${CONFIRM_ISOLATED}" != true ]; then
    die "--confirm-isolated is required. After the restore the lab grid holds
       production's configuration: zone transfers and notifies, scheduled
       backups, discovery and cloud jobs, Microsoft server sync, alerts and
       cloud services integrations. Run this only on a lab network that has no
       route to production and shares no L2 segment with it."
fi
if [ "${SKIP_RESTORE}" != true ]; then
    [ -n "${BACKUP}" ] || die "--backup FILE required (or --skip-restore)"
    [ -r "${BACKUP}" ] || die "cannot read ${BACKUP}"
    [ -n "${LAB_ADMIN_PASSWORD}" ] || [ "${DRY_RUN}" = true ] || die "LAB_ADMIN_PASSWORD is not set"
fi
if [ "${DRY_RUN}" != true ]; then
    [ -n "${RESTORED_ADMIN_PASSWORD}" ] || die "RESTORED_ADMIN_PASSWORD is not set (a production superuser)"
    [ -n "${GRID_SHARED_SECRET}" ]      || die "GRID_SHARED_SECRET is not set"
fi
case "${RESTART_TIMEOUT}" in ''|*[!0-9]*) die "--restart-timeout must be a number of seconds";; esac

tmpdir="$(mktemp -d)"
lab_cfg="" ; new_cfg=""
# shellcheck disable=SC2317  # reached through the trap
cleanup() { rm -rf "${tmpdir}" ${lab_cfg:+"${lab_cfg}"} ${new_cfg:+"${new_cfg}"}; }
trap cleanup EXIT

# ---- The lab plan: which members get a lab VM, and at which address ---------
if [ -n "${PLAN_FILE}" ]; then
    [ -r "${PLAN_FILE}" ] || die "cannot read ${PLAN_FILE}"
    plan="$(cat "${PLAN_FILE}")"
else
    command -v terraform >/dev/null 2>&1 || die "terraform is required (or pass --plan FILE)"
    plan="$(terraform -chdir="${STACK_DIR}" output -json lab_plan)" ||
        die "could not read the lab_plan output of ${STACK_DIR}; apply the stack first"
fi
echo "${plan}" | jq -e '.gm.address and (.members | type == "array")' >/dev/null ||
    die "the lab plan has no Grid Master address or member list"

# `terraform output` shows the plan of the last apply. A template edited since
# then (a member uncommented) is not in it yet.
template_path="$(echo "${plan}" | jq -r '.template_path // ""')"
template_sha="$(echo "${plan}" | jq -r '.template_sha256 // ""')"
if [ -n "${template_sha}" ] && [ -r "${template_path}" ]; then
    if command -v sha256sum >/dev/null 2>&1; then now_sha="$(sha256sum "${template_path}" | cut -d' ' -f1)"
    else now_sha="$(shasum -a 256 "${template_path}" | cut -d' ' -f1)"
    fi
    [ "${now_sha}" = "${template_sha}" ] || die "${template_path} changed after the lab plan was computed.
       Update the plan without building anything, then run this again:
         terraform -chdir=${STACK_DIR} apply -refresh-only -var lab_network_is_isolated=true"
fi

[ -n "${GM}" ] || GM="$(echo "${plan}" | jq -r '.gm.address')"
source_grid="$(echo "${plan}" | jq -r '.source_grid_name // ""')"
backup_release="$(echo "${plan}" | jq -r '.nios_version // ""')"
tq_grid="$(echo "${plan}" | jq -r '.tourniquet_grid_name // "upgrade-lab"')"
base="https://${GM}/wapi/${WAPI_VERSION}"

# ---- curl: one credential file per account, TLS as secure-curl.sh sets it ---
# shellcheck source=lib/secure-curl.sh
source "${here}/lib/secure-curl.sh"
secure_curl_setup "${LAB_ADMIN_USER}" "${LAB_ADMIN_PASSWORD}" "${CACERT}"
lab_cfg="${SECURE_CURL_CONFIG}"
LAB_CURL=()
for arg in "${SECURE_CURL[@]}"; do [ "${arg}" = --fail-with-body ] || LAB_CURL+=("${arg}"); done
secure_curl_setup "${RESTORED_ADMIN_USER}" "${RESTORED_ADMIN_PASSWORD}" "${CACERT}"
new_cfg="${SECURE_CURL_CONFIG}"
NEW_CURL=()
for arg in "${SECURE_CURL[@]}"; do [ "${arg}" = --fail-with-body ] || NEW_CURL+=("${arg}"); done
trap cleanup EXIT   # secure_curl_setup set its own trap; this one removes everything
# --fail-with-body is left out: every call below reads the HTTP status itself,
# because a 401 must end the script instead of being retried.

# call ACCOUNT METHOD URL [JSON_BODY] -> sets STATUS (HTTP code, 000 on a
# transport error) and BODY. Never exits by itself. The body travels through a
# file descriptor, so a secret in it is not on a command line.
call() {
    local account=$1 method=$2 url=$3 body=${4-} out rc=0
    local -a args
    if [ "${account}" = lab ]; then args=("${LAB_CURL[@]}"); else args=("${NEW_CURL[@]}"); fi
    if [ -n "${body}" ]; then
        out=$(curl "${args[@]}" --max-time 120 -X "${method}" -H 'Content-Type: application/json' \
            --data-binary @<(printf '%s' "${body}") -w '\n%{http_code}' "${url}" 2>"${tmpdir}/curl.err") || rc=$?
    else
        out=$(curl "${args[@]}" --max-time 120 -X "${method}" -w '\n%{http_code}' "${url}" 2>"${tmpdir}/curl.err") || rc=$?
    fi
    STATUS=${out##*$'\n'}
    BODY=${out%$'\n'*}
    if [ "${rc}" -ne 0 ] || ! [[ "${STATUS}" =~ ^[1-5][0-9][0-9]$ ]]; then
        STATUS=000
        BODY="curl exit ${rc}: $(cat "${tmpdir}/curl.err" 2>/dev/null)"
    fi
}
ok() { [ "${STATUS}" -ge 200 ] && [ "${STATUS}" -lt 300 ]; }

# Does anything answer on the Grid Master's HTTPS port? A liveness probe only:
# no credentials and no data are sent, so the certificate is not checked and
# waiting can never count as a failed login.
https_up() {
    curl -sS --insecure --max-time 10 -o /dev/null "https://${GM}/" 2>/dev/null
}

# ---- Dry run ----------------------------------------------------------------
if [ "${DRY_RUN}" = true ]; then
    echo "Dry run: nothing is sent."
    echo "Lab Grid Master: ${GM} (backup of grid \"${source_grid}\", NIOS ${backup_release})"
    if [ "${SKIP_RESTORE}" != true ]; then
        echo "0. check ${BACKUP} for an Infoblox Portal join token (scripts/lab-sanitize-backup.sh --check)"
        echo "1. upload ${BACKUP}, then POST fileop restoredatabase"
        echo "     {\"mode\":\"FORCED\",\"keep_grid_ip\":true,\"nios_data\":true,\"discovery_data\":false,\"splunk_app_data\":false}"
        echo "2. wait for the Grid Master to restart; log in once as ${RESTORED_ADMIN_USER}"
    fi
    echo "3. remove the Infoblox Portal join token and turn Cloud Grid Management off, if the restored grid has them"
    echo "   PUT grid {\"secret\": <the lab shared secret>}"
    [ "${REMOTE_CONSOLE}" = true ] && echo "   PUT grid security_setting.remote_console_access_enable = true (if it is off)"
    echo "${plan}" | jq -r '.members[] |
        "   PUT member \(.host_name) vip_setting {address: \(.address), subnet_mask: \(.subnet_mask), gateway: \(.gateway)}"'
    [ "${KEEP_CANDIDATES}" = true ] || echo "   PUT member {master_candidate: false} for every candidate without a lab VM"
    echo "4. write ${OUT_DIR}/tourniquet-lab.yaml, lab-offline-members.txt, lab-grid-ack.txt, lab-hotfix-acks.txt"
    exit 0
fi

# ---- 0. The backup must not carry Portal credentials into the lab -----------
if [ "${SKIP_RESTORE}" != true ]; then
    log "checking ${BACKUP} for an Infoblox Portal join token"
    rc=0
    "${here}/lab-sanitize-backup.sh" --check "${BACKUP}" >"${tmpdir}/check.out" 2>&1 || rc=$?
    case "${rc}" in
        0) log "no join token in the backup";;
        10)
            sed 's/^/  /' "${tmpdir}/check.out" >&2
            if [ "${ALLOW_JOIN_TOKEN}" = true ]; then
                log "WARNING: restoring a backup with a join token (--allow-join-token)"
            else
                die "this backup still holds an Infoblox Portal join token. Restored on a
       lab grid that can reach the internet, the lab nodes register in the
       production Portal account. Sanitize it and restore the copy:
         ${here}/lab-sanitize-backup.sh --in ${BACKUP}
       (--allow-join-token restores it as it is; only for a lab with no way out.)"
            fi;;
        *)
            sed 's/^/  /' "${tmpdir}/check.out" >&2
            [ "${ALLOW_JOIN_TOKEN}" = true ] ||
                die "could not check ${BACKUP} for a join token (see above).
       --allow-join-token restores it unchecked; only for a lab with no way out.";;
    esac
fi

# ---- 1. Restore -------------------------------------------------------------
if [ "${SKIP_RESTORE}" != true ]; then
    log "lab Grid Master ${GM}: checking the login and the release"
    call lab GET "${base}/upgradestatus?type=GRID&_return_fields=current_version_summary"
    if [ "${STATUS}" = 401 ]; then
        die "the lab Grid Master rejected ${LAB_ADMIN_USER} (HTTP 401); not retried.
       If the restore already ran, the lab password no longer exists there:
       run again with --skip-restore."
    fi
    ok || die "cannot read the lab Grid Master (HTTP ${STATUS}): ${BODY}"
    running="$(printf '%s' "${BODY}" | jq -r '.[0].current_version_summary // ""')"
    log "lab Grid Master runs NIOS ${running:-unknown}; the backup is NIOS ${backup_release:-unknown}"
    if [ -n "${backup_release}" ] && [ "${running%%-*}" != "${backup_release}" ]; then
        if [ "${ALLOW_VERSION_MISMATCH}" = true ]; then
            log "WARNING: release mismatch accepted with --allow-version-mismatch"
        else
            die "the lab Grid Master runs ${running:-an unknown release}, the backup is ${backup_release}.
       For an upgrade rehearsal the lab has to start on the backup's release.
       Rebuild the Grid Master from a ${backup_release} image, or pass
       --allow-version-mismatch (NIOS restores a backup onto a later release
       only where that upgrade is supported)."
        fi
    fi

    log "uploading ${BACKUP} ($(wc -c < "${BACKUP}" | tr -d ' ') bytes)"
    call lab POST "${base}/fileop?_function=uploadinit" '{}'
    ok || die "fileop uploadinit failed (HTTP ${STATUS}): ${BODY}"
    upload_url="$(printf '%s' "${BODY}" | jq -r '.url')"
    token="$(printf '%s' "${BODY}" | jq -r '.token')"
    case "${upload_url}" in
        https://*) ;;
        *) die "uploadinit returned no upload URL: ${BODY}";;
    esac
    # A fixed name in our own directory: curl -F parses ';' and ',' in a path.
    ln -s "$(cd "$(dirname "${BACKUP}")" && pwd)/$(basename "${BACKUP}")" "${tmpdir}/database.bak"
    code="$(curl "${LAB_CURL[@]}" -o "${tmpdir}/upload.out" -w '%{http_code}' \
        -F name=database.bak -F "filedata=@${tmpdir}/database.bak" "${upload_url}")" || code=000
    case "${code}" in
        2??) ;;
        *) die "the upload failed (HTTP ${code}): $(head -c 400 "${tmpdir}/upload.out" 2>/dev/null)";;
    esac

    log "restoring: fileop restoredatabase, mode FORCED, keep_grid_ip true"
    restore_body="$(jq -cn --arg t "${token}" \
        '{token: $t, mode: "FORCED", keep_grid_ip: true, nios_data: true, discovery_data: false, splunk_app_data: false}')"
    call lab POST "${base}/fileop?_function=restoredatabase" "${restore_body}"
    # The Grid Master may drop the connection while it starts the restore.
    if ! ok && [ "${STATUS}" != 000 ]; then
        die "fileop restoredatabase was refused (HTTP ${STATUS}): ${BODY}"
    fi

    log "waiting for the Grid Master to go down for the restore"
    waited=0
    while https_up; do
        sleep 15; waited=$((waited + 15))
        if [ "${waited}" -ge 900 ]; then
            log "WARNING: the Grid Master never stopped answering in 15 minutes; going on"
            break
        fi
    done
    log "waiting for the Grid Master to come back (up to ${RESTART_TIMEOUT} s)"
    waited=0
    until https_up; do
        sleep 20; waited=$((waited + 20))
        [ "${waited}" -lt "${RESTART_TIMEOUT}" ] ||
            die "the Grid Master did not come back in ${RESTART_TIMEOUT} s. Check its console,
       then run again with --skip-restore."
    done
    log "HTTPS answers again; giving the services 90 s"
    sleep 90
fi

# ---- 2. First login to the restored grid ------------------------------------
# One attempt per round, and a 401 ends the script: NIOS 9.0.9 and later lock a
# local admin for good after 5 failed logins.
log "logging in to the restored grid as ${RESTORED_ADMIN_USER}"
waited=0
while :; do
    call new GET "${base}/grid?_return_fields=name,security_setting"
    ok && break
    if [ "${STATUS}" = 401 ]; then
        die "the restored grid rejected ${RESTORED_ADMIN_USER} (HTTP 401); not retried.
       After the restore only production's accounts exist. Give a LOCAL
       superuser of production in RESTORED_ADMIN_USER / RESTORED_ADMIN_PASSWORD
       (remote authentication servers are out of reach in the lab), then run
       again with --skip-restore."
    fi
    [ "${waited}" -lt 900 ] || die "the restored grid does not answer WAPI (HTTP ${STATUS}): ${BODY}"
    log "WAPI not ready yet (HTTP ${STATUS}); waiting"
    sleep 30; waited=$((waited + 30))
done
grid_ref="$(printf '%s' "${BODY}" | jq -r '.[0]._ref')"
grid_name="$(printf '%s' "${BODY}" | jq -r '.[0].name')"
security="$(printf '%s' "${BODY}" | jq -c '.[0].security_setting // {}')"
log "restored grid: \"${grid_name}\""
if [ -n "${source_grid}" ] && [ "${grid_name}" != "${source_grid}" ]; then
    log "WARNING: the template was made from a backup of \"${source_grid}\". Is this the same backup?"
fi

# ---- 3. Lab fix-ups ---------------------------------------------------------
# First the Infoblox Portal: a sanitized backup leaves nothing to do here. This
# is the second line, for a backup restored with --allow-join-token or one
# whose token the sanitizer did not know. It comes before every other write:
# it is the change that matters most if the lab has a way out after all.
portal_cleanup() {
    local newest pbase fields has_fed grid portal body rows
    call new GET "https://${GM}/wapi/v1.0/?_schema"
    ok || { fail "Infoblox Portal: could not read the WAPI versions (HTTP ${STATUS}); join token not checked"; return; }
    newest="$(printf '%s' "${BODY}" | jq -r '.supported_versions | map(split(".") | map(tonumber)) | max | map(tostring) | join(".")')"
    pbase="https://${GM}/wapi/v${newest}"
    call new GET "${pbase}/grid?_schema"
    ok || { fail "Infoblox Portal: could not read the grid schema (HTTP ${STATUS}); join token not checked"; return; }
    fields="$(printf '%s' "${BODY}" | jq -r '.fields[].name')"
    if ! grep -qx csp_grid_setting <<<"${fields}"; then
        log "Infoblox Portal: this release has no Portal settings in WAPI ${newest}; nothing to remove"
        return
    fi
    has_fed=false; grep -qx enable_federation <<<"${fields}" && has_fed=true
    call new GET "${pbase}/grid?_return_fields=csp_grid_setting$([ "${has_fed}" = true ] && echo ,enable_federation)"
    ok || { fail "Infoblox Portal: could not read the Portal settings (HTTP ${STATUS}): ${BODY}"; return; }
    grid="$(printf '%s' "${BODY}" | jq -c '.[0]')"
    portal="$(echo "${grid}" | jq -c '.csp_grid_setting // {}')"
    if [ "$(echo "${grid}" | jq -r '((.csp_grid_setting.csp_join_token // "") != "") or (.enable_federation == true)')" = true ]; then
        # The struct is written whole, without the token; Cloud Grid Management
        # goes off in the same write, since NIOS refuses either one alone.
        body="$(echo "${portal}" | jq -c --argjson fed "${has_fed}" \
            '{csp_grid_setting: del(.csp_join_token)} + (if $fed then {enable_federation: false} else {} end)')"
        call new PUT "${pbase}/$(echo "${grid}" | jq -r '._ref')" "${body}"
        if ok; then log "Infoblox Portal: join token removed from the Grid, Cloud Grid Management off"
        else fail "Infoblox Portal: could not remove the Grid join token (HTTP ${STATUS}): ${BODY}
        Grid Manager: Grid Properties > Infoblox Portal Configuration. Turn off Infoblox IQ, then
        Cloud Grid Management, then remove the join token. Until then keep the lab off the internet."
        fi
    else
        log "Infoblox Portal: no join token on the Grid"
    fi
    call new GET "${pbase}/member?_return_fields=host_name,csp_member_setting&_max_results=5000"
    ok || { fail "Infoblox Portal: could not read the member Portal settings (HTTP ${STATUS}): ${BODY}"; return; }
    rows="$(printf '%s' "${BODY}" | jq -c '.[] | select((.csp_member_setting.use_csp_join_token == true) or ((.csp_member_setting.csp_join_token // "") != ""))')"
    [ -n "${rows}" ] || { log "Infoblox Portal: no member overrides the join token"; return; }
    while IFS= read -r row; do
        call new PUT "${pbase}/$(echo "${row}" | jq -r '._ref')" \
            "$(echo "${row}" | jq -c '{csp_member_setting: (.csp_member_setting | del(.csp_join_token) | .use_csp_join_token = false)}')"
        if ok; then log "Infoblox Portal: join token override removed from $(echo "${row}" | jq -r '.host_name')"
        else fail "Infoblox Portal: could not remove the join token override of $(echo "${row}" | jq -r '.host_name') (HTTP ${STATUS}): ${BODY}"
        fi
    done <<<"${rows}"
}
portal_cleanup

call new PUT "${base}/${grid_ref}" "$(jq -cn --arg s "${GRID_SHARED_SECRET}" '{secret: $s}')"
if ok; then log "grid shared secret: set to the lab's"
else fail "could not set the grid shared secret (HTTP ${STATUS}): ${BODY}
        Grid Manager: Grid Properties > General > Shared Secret. Members cannot join before this is done."
fi

if [ "${REMOTE_CONSOLE}" = true ]; then
    if [ "$(echo "${security}" | jq -r '.remote_console_access_enable // false')" = true ]; then
        log "remote console access: already on"
    else
        # security_setting is written whole: a partial struct clears the rest.
        call new PUT "${base}/${grid_ref}" \
            "$(echo "${security}" | jq -c '{security_setting: (. + {remote_console_access_enable: true})}')"
        if ok; then log "remote console access: turned on"
        else fail "could not turn on remote console access (HTTP ${STATUS}): ${BODY}"
        fi
    fi
fi

call new GET "${base}/member?_return_fields=host_name,vip_setting,enable_ha,master_candidate&_max_results=5000"
ok || die "cannot list the members of the restored grid (HTTP ${STATUS}): ${BODY}"
grid_members="${BODY}"
gm_host="$(echo "${plan}" | jq -r '.gm.host_name')"

built_hosts="${tmpdir}/built"
echo "${plan}" | jq -r '.gm.host_name, .members[].host_name' > "${built_hosts}"

while IFS=$'\t' read -r host address mask gateway; do
    row="$(echo "${grid_members}" | jq -c --arg h "${host}" '.[] | select(.host_name == $h)')"
    if [ -z "${row}" ]; then
        fail "${host}: no such member in the restored grid; its lab VM will have nothing to join"
        continue
    fi
    if [ "$(echo "${row}" | jq -r '.enable_ha // false')" = true ]; then
        fail "${host}: an HA member in the restored grid; not re-addressed. Remove it from the lab template."
        continue
    fi
    if [ "$(echo "${row}" | jq -r '.vip_setting.address // ""')" = "${address}" ]; then
        log "${host}: already at ${address}"
        continue
    fi
    call new PUT "${base}/$(echo "${row}" | jq -r '._ref')" \
        "$(jq -cn --arg a "${address}" --arg m "${mask}" --arg g "${gateway}" \
            '{vip_setting: {address: $a, subnet_mask: $m, gateway: $g}}')"
    if ok; then log "${host}: LAN1 $(echo "${row}" | jq -r '.vip_setting.address // "?"') -> ${address}"
    else fail "${host}: could not set the lab address ${address} (HTTP ${STATUS}): ${BODY}
        Grid Manager: edit the member, Network tab, and set ${address} / ${mask} / ${gateway}."
    fi
done < <(echo "${plan}" | jq -r '.members[] | [.host_name, .address, .subnet_mask, .gateway] | @tsv')

# Members with no lab VM: offline for the whole rehearsal.
offline="${tmpdir}/offline"
echo "${grid_members}" | jq -r '.[].host_name' | grep -vxF -f "${built_hosts}" > "${offline}" || true

if [ "${KEEP_CANDIDATES}" != true ]; then
    while IFS=$'\t' read -r host ref; do
        grep -qxF "${host}" "${offline}" || continue
        call new PUT "${base}/${ref}" '{"master_candidate": false}'
        if ok; then log "${host}: candidate flag cleared (it has no lab VM)"
        else fail "${host}: could not clear the candidate flag (HTTP ${STATUS}): ${BODY}
        Tourniquet never leaves an offline Grid Master Candidate out of an upgrade."
        fi
    done < <(echo "${grid_members}" | jq -r '.[] | select(.master_candidate == true) | [.host_name, ._ref] | @tsv')
fi

# The Grid Master itself: one node in the lab.
gm_row="$(echo "${grid_members}" | jq -c --arg h "${gm_host}" '.[] | select(.host_name == $h)')"
if [ -z "${gm_row}" ]; then
    fail "the restored grid has no member ${gm_host}: was the template made from this backup?"
elif [ "$(echo "${gm_row}" | jq -r '.enable_ha // false')" = true ]; then
    fail "the restored Grid Master ${gm_host} is still an HA pair with one node present.
        Tourniquet's pre-checks stop on an HA pair that is not healthy. See
        docs/upgrade-rehearsal.md, \"An HA Grid Master in production\"."
fi

# ---- 4. Files for Tourniquet ------------------------------------------------
mkdir -p "${OUT_DIR}"
cp "${offline}" "${OUT_DIR}/lab-offline-members.txt"
# The keys Tourniquet wants by name. An upgrade gives the members' own keys with --ack-all-shown, but never the
# key of the lab declaration (lab-grid-<grid>), which names the Grid it is given for. A hotfix asks for one key
# per member left out (excluded-offline-<member>).
lab_ack_key() {
    # As Tourniquet builds it: the Grid's name in lower case, anything but letters and digits a hyphen; a long
    # name is cut and told apart by a digest of the whole name.
    local name=$1 slug digest
    slug="$(printf '%s' "${name}" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//')"
    [ -n "${slug}" ] || slug=grid
    if [ "${#slug}" -gt 32 ]; then
        if command -v sha1sum >/dev/null 2>&1; then digest="$(printf '%s' "${name}" | sha1sum | cut -c1-6)"
        else digest="$(printf '%s' "${name}" | shasum | cut -c1-6)"
        fi
        slug="$(printf '%s' "${slug:0:25}" | sed -E 's/-+$//')-${digest}"
    fi
    printf 'lab-grid-%s\n' "${slug}"
}
lab_ack_key "${grid_name}" > "${OUT_DIR}/lab-grid-ack.txt"
sed 's/^/excluded-offline-/' "${offline}" | paste -sd, - > "${OUT_DIR}/lab-hotfix-acks.txt"
rm -f "${OUT_DIR}/lab-offline-acks.txt"   # written by an earlier version, with the hotfix keys under an upgrade's name

# write_inventory LAB_LINE: the inventory, with LAB_LINE as the lab declaration.
write_inventory() {
    {
        echo "# Tourniquet inventory for the upgrade lab, written by scripts/lab-restore-backup.sh."
        echo "# The lab grid has production's accounts: put a production superuser in the"
        echo "# two variables below. No secret belongs in this file."
        echo "grids:"
        echo "  - name: ${tq_grid}"
        echo "    grid_master: ${GM}"
        echo "    tls_trust_on_first_use: true   # the lab Grid Master is on a self-signed certificate"
        echo "    tags: [lab]"
        echo "    $1"
        echo "    credentials:"
        echo "      env: {username: LAB_IB_USER, password: LAB_IB_PASSWORD}"
        if [ -s "${offline}" ]; then
            echo "    offline_members:               # members with no lab VM"
            jq -R '"      - " + tojson' -r < "${offline}"
        fi
    } > "${OUT_DIR}/tourniquet-lab.yaml"
}

# The lab declaration lets an upgrade to a release with the new signing built in (9.0.9) leave out the members
# that have no lab VM. A Tourniquet that does not know the key refuses the whole inventory, so the key is
# written only when the Tourniquet at hand accepts it.
lab_key="lab: true                      # a lab Grid: members with no lab VM may be left out of any upgrade"
lab_key_off="# lab: true                    # for a Tourniquet that knows the lab declaration (see docs/upgrade-rehearsal.md)"
TOURNIQUET="${TOURNIQUET:-tourniquet}"
lab_declared=unknown
write_inventory "${lab_key}"
if command -v "${TOURNIQUET}" >/dev/null 2>&1; then
    if "${TOURNIQUET}" inventory validate --inventory "${OUT_DIR}/tourniquet-lab.yaml" >/dev/null 2>&1; then
        lab_declared=yes
    else
        write_inventory "${lab_key_off}"
        lab_declared=no
        "${TOURNIQUET}" inventory validate --inventory "${OUT_DIR}/tourniquet-lab.yaml" >/dev/null 2>&1 ||
            fail "${TOURNIQUET} does not accept ${OUT_DIR}/tourniquet-lab.yaml: run 'tourniquet inventory validate' on it"
    fi
else
    write_inventory "${lab_key_off}"
fi

case "${lab_declared}" in
    yes) lab_line="  lab declaration:            lab: true is in the inventory";;
    no)  lab_line="  lab declaration:            NOT written: this Tourniquet does not know it. An upgrade to a
                              release with the new signing built in (9.0.9) is refused with members left offline.";;
    *)   lab_line="  lab declaration:            written as a comment (no tourniquet on this host to ask). Uncomment
                              'lab: true' if your Tourniquet knows it; an upgrade to 9.0.9 needs it.";;
esac
offline_count="$(wc -l < "${offline}" | tr -d ' ')"
built_count="$(echo "${plan}" | jq -r '.members | length')"
cat >&2 <<EOF

Restored grid "${grid_name}" on ${GM}.
  members getting a lab VM:   ${built_count}
  members left offline:       ${offline_count} (${OUT_DIR}/lab-offline-members.txt)
  Tourniquet inventory:       ${OUT_DIR}/tourniquet-lab.yaml
  lab acknowledgement key:    $(cat "${OUT_DIR}/lab-grid-ack.txt") (${OUT_DIR}/lab-grid-ack.txt)
  hotfix keys, per member:    ${OUT_DIR}/lab-hotfix-acks.txt
${lab_line}

Next:
  terraform -chdir=${STACK_DIR} apply -var stage=members     # the members boot and join
  tourniquet access check --inventory ${OUT_DIR}/tourniquet-lab.yaml --grid ${tq_grid}
  tourniquet upgrade --to <release> --dry-run ...            # names every acknowledgement it will ask for
EOF

if [ "${FAILED}" -ne 0 ]; then
    echo "Some lab fix-ups failed (see FAILED above). Fix them, or run again with --skip-restore." >&2
    exit 1
fi
