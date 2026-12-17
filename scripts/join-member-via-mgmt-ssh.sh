#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# Workaround: join a NIOS member to the Grid over the MGMT interface.
#
# WHY: WAPI's grid `join` function (POST ?_function=join) does NOT accept a
# `use_mgmt_port` flag — it joins via LAN1 only. (WAPI's `join_mgm` does have
# the flag but that's for Multi-Grid Master joins, not regular members.)
# The NIOS CLI `set membership` DOES support MGMT-port joining; this script
# drives it over ONE SSH session, then watches the join over WAPI (HTTPS).
#
# WHEN TO USE:
# - Your grid traffic policy isolates Grid comms (UDP 1194 + 2114) to the
#   MGMT subnet, not LAN1, and you're adding a new member.
# - The default `gridmaster:` block in user-data (which uses LAN1) is not
#   applicable because LAN1 isn't reachable to the GM.
# - You're post-bootstrap and need to re-join a member that fell out.
#
# REQUIREMENTS / CAVEATS:
# - The member's remote console (CLI over SSH) must be on
#   (grid_node remote_console_enabled = true) and the admin user must have
#   your public key (grid_node ssh_authorized_keys, or the admin user's
#   ssh_keys via WAPI).
# - vNIOS on AWS refuses password-only SSH for admin (observed on 8.5.2+,
#   9.0.x) and accepts SSH on the LAN1 address only. Key auth is therefore
#   the default and the only mode on AWS. --allow-password-auth exists for
#   other platforms; ssh then prompts for the password on the terminal (it is
#   never taken from argv or the environment).
# - Do not poll TCP 22: a few connects per second make NIOS silently drop SSH
#   from that source for ~5 minutes. This script opens one SSH session and
#   then polls the GM's WAPI over HTTPS.
# - Host keys: StrictHostKeyChecking=accept-new with a dedicated known_hosts
#   file (default ~/.ssh/known_hosts_nios). A changed key for a known address
#   fails the connection. An HA VIP shows the ACTIVE node's key, so after a
#   failover remove that entry deliberately (ssh-keygen -R <ip> -f <file>).
# - `set membership` triggers a restart. Runs per-member; loop externally.
#
# SECRETS come from the environment, never from argv:
#   NIOS_GRID_SECRET     grid shared secret (required)
#   NIOS_ADMIN_PASSWORD  GM admin password for the WAPI status poll
#                        (required unless --no-wait)
# ---------------------------------------------------------------------------
set -euo pipefail
umask 077

MEMBER_HOST=""
MEMBER_LAN1=""
GM_IP=""
GRID_NAME="Infoblox"
ADMIN_USER="admin"
SSH_KEY=""
KNOWN_HOSTS="${HOME}/.ssh/known_hosts_nios"
ALLOW_PASSWORD_AUTH=false
USE_MGMT_PORT=true
WAIT_SECS=600
WAPI_VERSION="2.12"
CA_CERT=""
INSECURE=false
NO_WAIT=false

usage() {
    cat <<EOF
Usage: NIOS_GRID_SECRET=... NIOS_ADMIN_PASSWORD=... \\
       $0 --member-host <ip> --gm-ip <ip> --ssh-key <path> \\
          [--member-lan1 <ip>] [--grid-name <name>] [--admin-user <user>] \\
          [--known-hosts <file>] [--lan1-join] [--wait-secs N] \\
          [--wapi-version V] [--ca-cert <pem> | --insecure] [--no-wait] \\
          [--allow-password-auth]

  --member-host          Address to SSH to. On AWS: the member's LAN1 IP.
  --member-lan1          Member LAN1 IP as the GM lists it (default: --member-host).
  --gm-ip                Grid Master VIP (also polled over WAPI).
  --ssh-key              SSH private key for the admin user (required unless
                         --allow-password-auth).
  --known-hosts          known_hosts file for NIOS hosts (default ${KNOWN_HOSTS}).
  --grid-name            Grid name (default: Infoblox).
  --admin-user           NIOS admin (default: admin).
  --lan1-join            Use LAN1 instead of MGMT (default: MGMT).
  --wait-secs            Max wait for the member to show WORKING on the GM (default 600).
  --wapi-version         WAPI version for the poll (default 2.12).
  --ca-cert              PEM CA bundle to verify the GM certificate.
  --insecure             Skip TLS verification for the WAPI poll (explicit opt-in).
  --no-wait              Do not poll the GM after "set membership".
  --allow-password-auth  NOT for AWS. Let ssh prompt for the admin password.
EOF
    exit "${1:-0}"
}

while [ $# -gt 0 ]; do
    case "$1" in
        --member-host)         MEMBER_HOST="$2"; shift 2;;
        --member-lan1)         MEMBER_LAN1="$2"; shift 2;;
        --gm-ip)               GM_IP="$2"; shift 2;;
        --grid-name)           GRID_NAME="$2"; shift 2;;
        --admin-user)          ADMIN_USER="$2"; shift 2;;
        --ssh-key)             SSH_KEY="$2"; shift 2;;
        --known-hosts)         KNOWN_HOSTS="$2"; shift 2;;
        --allow-password-auth) ALLOW_PASSWORD_AUTH=true; shift;;
        --lan1-join)           USE_MGMT_PORT=false; shift;;
        --wait-secs)           WAIT_SECS="$2"; shift 2;;
        --wapi-version)        WAPI_VERSION="$2"; shift 2;;
        --ca-cert)             CA_CERT="$2"; shift 2;;
        --insecure)            INSECURE=true; shift;;
        --no-wait)             NO_WAIT=true; shift;;
        --grid-shared-secret|--admin-password)
            echo "error: $1 was removed: secrets on the command line leak via ps and shell history." >&2
            echo "       Set NIOS_GRID_SECRET / NIOS_ADMIN_PASSWORD in the environment instead." >&2
            exit 2;;
        -h|--help)             usage 0;;
        *) echo "unknown arg: $1" >&2; usage 2;;
    esac
done

[ -z "${MEMBER_HOST}" ] && { echo "error: --member-host required" >&2; exit 2; }
[ -z "${GM_IP}" ]       && { echo "error: --gm-ip required" >&2; exit 2; }
[ -z "${NIOS_GRID_SECRET:-}" ] && { echo "error: NIOS_GRID_SECRET must be set in the environment" >&2; exit 2; }
if [ -z "${SSH_KEY}" ] && [ "${ALLOW_PASSWORD_AUTH}" != "true" ]; then
    echo "error: --ssh-key required (vNIOS on AWS refuses password-only SSH; --allow-password-auth is for other platforms)" >&2
    exit 2
fi
[ -n "${SSH_KEY}" ] && [ ! -r "${SSH_KEY}" ] && { echo "error: cannot read --ssh-key ${SSH_KEY}" >&2; exit 2; }
MEMBER_LAN1="${MEMBER_LAN1:-${MEMBER_HOST}}"
if [ "${NO_WAIT}" != "true" ]; then
    [ -z "${NIOS_ADMIN_PASSWORD:-}" ] && { echo "error: NIOS_ADMIN_PASSWORD must be set for the WAPI poll (or pass --no-wait)" >&2; exit 2; }
    if [ "${INSECURE}" != "true" ] && [ -z "${CA_CERT}" ]; then
        echo "note: verifying the GM certificate against the system trust store; a self-signed NIOS certificate needs --ca-cert or an explicit --insecure" >&2
    fi
    for bin in curl jq; do
        command -v "$bin" >/dev/null || { echo "error: $bin is required for the WAPI poll" >&2; exit 2; }
    done
fi

mkdir -p "$(dirname "${KNOWN_HOSTS}")"
touch "${KNOWN_HOSTS}"
ssh_opts=(-o StrictHostKeyChecking=accept-new -o "UserKnownHostsFile=${KNOWN_HOSTS}"
          -o ConnectTimeout=30 -o ConnectionAttempts=1)
if [ "${ALLOW_PASSWORD_AUTH}" = "true" ] && [ -z "${SSH_KEY}" ]; then
    ssh_opts+=(-o "PreferredAuthentications=keyboard-interactive,password" -o PubkeyAuthentication=no)
else
    ssh_opts+=(-i "${SSH_KEY}" -o IdentitiesOnly=yes -o BatchMode=yes
               -o PreferredAuthentications=publickey -o PasswordAuthentication=no)
fi

mgmt_flag=""
[ "${USE_MGMT_PORT}" = "true" ] && mgmt_flag="mgmt"

# Build the `set membership` CLI sequence. NIOS prompts interactively; feed it
# line-by-line on stdin (the secret never appears in argv). Exact prompts vary
# by NIOS version — tested against 9.0.8.
set_membership=$(cat <<EOF
set membership ${mgmt_flag}
${GM_IP}
${GRID_NAME}
${NIOS_GRID_SECRET}
y
EOF
)

join_label=LAN1
[ "${USE_MGMT_PORT}" = "true" ] && join_label=MGMT
echo ">>> Driving \`set membership\` on ${MEMBER_HOST} (${join_label} join)"
rc=0
# shellcheck disable=SC2029  # no remote command; the CLI input goes on stdin
printf '%s\n' "${set_membership}" | ssh "${ssh_opts[@]}" "${ADMIN_USER}@${MEMBER_HOST}" || rc=$?
unset set_membership
if [ "${rc}" -eq 255 ]; then
    # 255 = ssh itself failed (auth, host key, connect). A dropped session
    # after the member starts restarting shows up as a different code.
    echo "!!! ssh to ${MEMBER_HOST} failed (rc 255): check the key, ${KNOWN_HOSTS}, remote console, and that you used the LAN1 address" >&2
    exit 1
elif [ "${rc}" -ne 0 ]; then
    echo "ssh exited ${rc}, likely the member restarting, continuing" >&2
fi

[ "${NO_WAIT}" = "true" ] && { echo ">>> --no-wait: not polling the GM"; exit 0; }

tls_opts=()
if [ "${INSECURE}" = "true" ]; then
    tls_opts=(--insecure)
elif [ -n "${CA_CERT}" ]; then
    tls_opts=(--cacert "${CA_CERT}")
fi

cfg_quote() {
    local s=${1//\\/\\\\}
    s=${s//\"/\\\"}
    printf '"%s"' "$s"
}

echo ">>> Polling the GM ${GM_IP} over WAPI (HTTPS) for up to ${WAIT_SECS}s until ${MEMBER_LAN1} is WORKING"
deadline=$(( $(date +%s) + WAIT_SECS ))
last=""
while [ "$(date +%s)" -lt "${deadline}" ]; do
    set +e
    resp=$(printf 'user = %s\n' "$(cfg_quote "${ADMIN_USER}:${NIOS_ADMIN_PASSWORD}")" \
        | curl --config - --fail-with-body --silent --show-error \
            --connect-timeout 10 --max-time 30 ${tls_opts[@]+"${tls_opts[@]}"} \
            -H 'Accept: application/json' \
            "https://${GM_IP}/wapi/v${WAPI_VERSION}/member?_return_fields=host_name,vip_setting,node_info" 2>&1)
    crc=$?
    set -e
    if [ "${crc}" -eq 0 ]; then
        status=$(jq -r --arg ip "${MEMBER_LAN1}" '
            [ .[] | select(.vip_setting.address == $ip or any(.node_info[]?; .lan_ha_port_setting.mgmt_lan == $ip))
              | .host_name as $h
              | .node_info[]? | select((.lan_ha_port_setting.mgmt_lan // $ip) == $ip)
              | "\($h) \([.service_status[]? | select(.service == "NODE_STATUS") | .status][0] // "UNKNOWN")" ]
            | first // "not-on-gm"' <<<"${resp}")
    elif grep -q 'error: 401' <<<"${resp}"; then
        # NIOS 9.0.9+ locks a local admin after 5 failed logins (Never
        # Unlock by default), so stop on a rejected password.
        echo "!!! GM WAPI rejected the admin credentials (HTTP 401); stopping before NIOS locks the account" >&2
        exit 1
    else
        status="GM WAPI not answering (curl rc ${crc})"
    fi
    if [ "${status}" != "${last}" ]; then echo "    ${status}"; last=${status}; fi
    case "${status}" in
        *" WORKING") echo ">>> ${MEMBER_LAN1} is WORKING on the GM"; exit 0;;
    esac
    sleep 20
done

echo "!!! ${MEMBER_LAN1} not WORKING on the GM within ${WAIT_SECS}s (last: ${last})" >&2
exit 1
