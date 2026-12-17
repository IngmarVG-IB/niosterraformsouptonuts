#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# Form a NIOS cloud-HA pair on AWS over WAPI. Called by terraform_data
# .ha_formation in modules/aws/ha_pair (local-exec); can also be run by hand
# with the same environment variables.
#
# Sequence (measured on vNIOS 9.0.8 on AWS):
#   1. Both nodes boot standalone (no cloud-init gridmaster block).
#   2. ROLE=gm:     on node A's LAN1 WAPI set the grid shared secret and the
#                   grid DNS resolver, then PUT the GM member with the HA
#                   fields AND a member-level DNS resolver. NIOS restarts and
#                   answers on the VIP ~3.5 min later.
#      ROLE=member: POST the HA member object (same fields) on the GM.
#   3. Each node that is not yet in the grid calls
#      POST grid?_function=join {grid_name, master, shared_secret} on its
#      own LAN1 WAPI, with master = the GM VIP (or GM address).
#   4. Wait until the GM reports the pair ACTIVE/PASSIVE, both WORKING.
#
# Credentials come from the environment and are passed to curl on stdin
# (curl --config -); request bodies that carry the shared secret go through
# a mode-600 temp file. Nothing secret is put on a command line or printed.
#
# Environment:
#   NIOS_ADMIN_USER, NIOS_ADMIN_PASSWORD, NIOS_GRID_SECRET   (required)
#   ROLE                gm | member
#   GM_ADDR             ROLE=member: GM VIP / address. Ignored for ROLE=gm.
#   NODE_A_LAN1 NODE_A_HA_IP NODE_A_HA_ENI   node A (holds the VIP at launch)
#   NODE_B_LAN1 NODE_B_HA_IP NODE_B_HA_ENI   node B
#   VIP SUBNET_MASK GATEWAY ROUTER_ID        HA addressing (LAN1/HA subnet)
#   DNS_RESOLVERS       JSON array, e.g. ["10.64.0.2"]
#   HOST_NAME           member host_name (FQDN); empty = keep (ROLE=gm only)
#   WAPI_VERSION        e.g. 2.12
#   TLS_INSECURE        true = skip TLS verification (curl -k)
#   CA_CERT_FILE        PEM bundle to verify the NIOS certificate
#   BOOT_TIMEOUT        seconds to wait for WAPI after boot / restart
#   JOIN_TIMEOUT        seconds to wait for the pair to be formed
#   LOG_FILE            progress log (no secrets); default stderr only
# Requires: bash, curl >= 7.76 (--fail-with-body), jq.
# ---------------------------------------------------------------------------
set -euo pipefail
umask 077

: "${NIOS_ADMIN_USER:?}" "${NIOS_ADMIN_PASSWORD:?}" "${NIOS_GRID_SECRET:?}"
: "${ROLE:?}" "${NODE_A_LAN1:?}" "${NODE_B_LAN1:?}" "${NODE_A_HA_IP:?}" "${NODE_B_HA_IP:?}"
: "${NODE_A_HA_ENI:?}" "${NODE_B_HA_ENI:?}" "${VIP:?}" "${SUBNET_MASK:?}" "${GATEWAY:?}"
: "${ROUTER_ID:?}" "${DNS_RESOLVERS:?}" "${WAPI_VERSION:?}"
GM_ADDR="${GM_ADDR:-}"
HOST_NAME="${HOST_NAME:-}"
TLS_INSECURE="${TLS_INSECURE:-false}"
CA_CERT_FILE="${CA_CERT_FILE:-}"
BOOT_TIMEOUT="${BOOT_TIMEOUT:-2400}"
JOIN_TIMEOUT="${JOIN_TIMEOUT:-1200}"
LOG_FILE="${LOG_FILE:-}"

for bin in curl jq; do
    command -v "$bin" >/dev/null || { echo "form-ha: $bin is required" >&2; exit 2; }
done
grep -q -- '--fail-with-body' <<<"$(curl --help all 2>/dev/null)" \
    || { echo "form-ha: curl >= 7.76 (--fail-with-body) is required" >&2; exit 2; }

case "$ROLE" in
    gm) ;;
    member) [ -n "$GM_ADDR" ] || { echo "form-ha: ROLE=member needs GM_ADDR" >&2; exit 2; }
            [ -n "$HOST_NAME" ] || { echo "form-ha: ROLE=member needs HOST_NAME" >&2; exit 2; } ;;
    *) echo "form-ha: ROLE must be gm or member" >&2; exit 2 ;;
esac

tls_opts=()
if [ "$TLS_INSECURE" = "true" ]; then
    tls_opts=(--insecure)
elif [ -n "$CA_CERT_FILE" ]; then
    tls_opts=(--cacert "$CA_CERT_FILE")
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

log() {
    local line
    line="[$(date -u +%Y-%m-%dT%H:%M:%SZ)] $*"
    echo "$line" >&2
    if [ -n "$LOG_FILE" ]; then echo "$line" >>"$LOG_FILE"; fi
}

# curl config-file quoting: backslash and double quote are escaped.
cfg_quote() {
    local s=${1//\\/\\\\}
    s=${s//\"/\\\"}
    printf '"%s"' "$s"
}

# wapi METHOD HOST PATH [BODY_FILE] -> sets HTTP_CODE, CURL_RC; body in $tmp/resp
wapi() {
    local method=$1 host=$2 path=$3 body=${4:-} timeout=${WAPI_TIMEOUT:-60}
    local args=(--config - --fail-with-body --silent --show-error
        --connect-timeout 10 --max-time "$timeout"
        -H 'Accept: application/json' -X "$method"
        -o "$tmp/resp" -w '%{http_code}')
    [ ${#tls_opts[@]} -gt 0 ] && args+=("${tls_opts[@]}")
    if [ -n "$body" ]; then
        args+=(-H 'Content-Type: application/json' --data-binary "@$body")
    fi
    : >"$tmp/resp"
    set +e
    HTTP_CODE=$(printf 'user = %s\n' "$(cfg_quote "$NIOS_ADMIN_USER:$NIOS_ADMIN_PASSWORD")" \
        | curl "${args[@]}" "https://$host/wapi/v$WAPI_VERSION/$path" 2>"$tmp/err")
    CURL_RC=$?
    set -e
}

resp_excerpt() { head -c 400 "$tmp/resp" | tr '\n' ' '; }

# NIOS 9.0.9+ locks a local admin after 5 failed logins and, by default,
# never unlocks it. A wrong password must stop the polling loops after a
# couple of 401s instead of retrying until the timeout and locking the
# account. Two are allowed in case WAPI answers before cloud-init has set
# the admin password on first boot.
AUTH_FAILS=0
auth_guard() { # LABEL
    if [ "$HTTP_CODE" = "401" ]; then
        AUTH_FAILS=$((AUTH_FAILS + 1))
        if [ "$AUTH_FAILS" -ge 2 ]; then
            log "$1: WAPI rejected the admin credentials (HTTP 401) $AUTH_FAILS times; stopping before NIOS locks the account (5 failures, Never Unlock on 9.0.9+)"
            return 1
        fi
    else
        AUTH_FAILS=0
    fi
}

# Poll WAPI over HTTPS (never TCP 22: repeated SSH connects make NIOS drop
# SSH from that source for minutes).
wait_wapi() {
    local host=$1 label=$2 deadline=$(( $(date +%s) + BOOT_TIMEOUT )) last="" now
    while :; do
        WAPI_TIMEOUT=20 wapi GET "$host" "grid?_return_fields=name"
        if [ "$CURL_RC" -eq 0 ] && [ "$HTTP_CODE" = "200" ]; then
            log "$label ($host): WAPI ready"
            return 0
        fi
        now="curl rc=$CURL_RC http=$HTTP_CODE $(head -c 160 "$tmp/err" | tr '\n' ' ')"
        auth_guard "$label ($host)" || return 1
        if [ "$CURL_RC" -eq 60 ] || [ "$CURL_RC" -eq 35 ] && [ "$TLS_INSECURE" != "true" ] && grep -qi certificate "$tmp/err"; then
            log "$label ($host): TLS verification failed: $now"
            log "set wapi_ca_cert_file, or wapi_tls_insecure = true for the first-boot self-signed certificate"
            return 1
        fi
        [ "$now" != "$last" ] && log "$label ($host): not ready ($now)"
        last=$now
        [ "$(date +%s)" -ge "$deadline" ] && { log "$label ($host): WAPI not ready after ${BOOT_TIMEOUT}s"; return 1; }
        sleep 20
    done
}

grid_ref_and_name() { # HOST -> GRID_REF GRID_NAME
    wapi GET "$1" "grid?_return_fields=name"
    [ "$CURL_RC" -eq 0 ] || { log "GET grid on $1 failed: http=$HTTP_CODE $(resp_excerpt)"; return 1; }
    GRID_REF=$(jq -r '.[0]._ref' "$tmp/resp")
    GRID_NAME=$(jq -r '.[0].name' "$tmp/resp")
}

ha_body() { # -> JSON on stdout (no secrets)
    jq -n \
        --argjson router_id "$ROUTER_ID" \
        --arg vip "$VIP" --arg mask "$SUBNET_MASK" --arg gw "$GATEWAY" \
        --arg a_lan1 "$NODE_A_LAN1" --arg a_ha "$NODE_A_HA_IP" --arg a_eni "$NODE_A_HA_ENI" \
        --arg b_lan1 "$NODE_B_LAN1" --arg b_ha "$NODE_B_HA_IP" --arg b_eni "$NODE_B_HA_ENI" \
        --argjson resolvers "$DNS_RESOLVERS" \
        --arg host_name "$HOST_NAME" \
        '{
          enable_ha: true,
          router_id: $router_id,
          ha_on_cloud: true,
          ha_cloud_platform: "AWS",
          vip_setting: {address: $vip, subnet_mask: $mask, gateway: $gw},
          node_info: [
            {lan_ha_port_setting: {mgmt_lan: $a_lan1, ha_ip_address: $a_ha, ha_cloud_attribute: $a_eni}},
            {lan_ha_port_setting: {mgmt_lan: $b_lan1, ha_ip_address: $b_ha, ha_cloud_attribute: $b_eni}}
          ],
          use_dns_resolver_setting: true,
          dns_resolver_setting: {resolvers: $resolvers, search_domains: []}
        } + (if $host_name == "" then {} else {host_name: $host_name} end)'
}

# NIOS validates the instance role against the IAM API when the HA fields
# are saved. Right after the resolver is set this fails with HTTP 400
# "Unable to resolve the cloud endpoint for validation"; the same request
# succeeded 64-106 s later on 9.0.8. Retry every 15 s for up to 5 min.
save_ha() { # METHOD HOST PATH BODY_FILE
    local i
    for i in $(seq 1 20); do
        WAPI_TIMEOUT=180 wapi "$1" "$2" "$3" "$4"
        if [ "$CURL_RC" -eq 0 ]; then log "HA fields saved ($1 $3)"; return 0; fi
        # The GM restarts into HA mode and may drop the connection: 52 empty
        # reply, 56 recv failure, 28 timeout. Treat as accepted; the VIP wait
        # below decides.
        case "$CURL_RC" in 52|56|28) log "HA save: connection dropped (curl rc=$CURL_RC), assuming restart"; return 0 ;; esac
        if grep -qi 'cloud endpoint' "$tmp/resp"; then
            log "HA save: cloud endpoint validation not ready yet (attempt $i), retrying in 15s"
            sleep 15
            continue
        fi
        log "HA save failed: curl rc=$CURL_RC http=$HTTP_CODE $(resp_excerpt)"
        return 1
    done
    log "HA save: cloud endpoint validation still failing after 20 attempts; check that NIOS can resolve and reach ec2.<region>.amazonaws.com and iam.amazonaws.com through $DNS_RESOLVERS"
    return 1
}

join_node() { # LAN1 LABEL MASTER GRID_NAME
    local lan1=$1 label=$2 master=$3 gname=$4 ref
    wait_wapi "$lan1" "$label"
    wapi GET "$lan1" "grid?_return_fields=name"
    ref=$(jq -r '.[0]._ref' "$tmp/resp")
    jq -n --arg g "$gname" --arg m "$master" --arg s "$NIOS_GRID_SECRET" \
        '{grid_name: $g, master: $m, shared_secret: $s}' >"$tmp/join.json"
    local path
    for path in "$ref?_function=join" "grid?_function=join"; do
        WAPI_TIMEOUT=120 wapi POST "$lan1" "$path" "$tmp/join.json"
        case "$CURL_RC" in
            0) log "$label: join accepted ($(resp_excerpt))"; rm -f "$tmp/join.json"; return 0 ;;
            52|56|28) log "$label: join dropped the connection (curl rc=$CURL_RC), assuming restart into the grid"; rm -f "$tmp/join.json"; return 0 ;;
        esac
        log "$label: join via ${path%%\?*} failed: http=$HTTP_CODE $(resp_excerpt)"
    done
    rm -f "$tmp/join.json"
    return 1
}

node_joined() { # GM HOST_NAME LAN1 -> 0 if that node is WORKING on the GM
    wapi GET "$1" "member?host_name=$2&_return_fields=host_name,node_info"
    [ "$CURL_RC" -eq 0 ] || return 1
    jq -e --arg l "$3" '[.[0].node_info[]? | select(.lan_ha_port_setting.mgmt_lan == $l)
        | .service_status[]? | select(.service == "NODE_STATUS" and .status == "WORKING")] | length > 0' \
        "$tmp/resp" >/dev/null
}

wait_pair() { # GM HOST_NAME
    local gm=$1 host=$2 deadline=$(( $(date +%s) + JOIN_TIMEOUT )) last="" now
    while :; do
        wapi GET "$gm" "member?host_name=$host&_return_fields=host_name,enable_ha,node_info"
        auth_guard "pair $host" || return 1
        if [ "$CURL_RC" -eq 0 ]; then
            now=$(jq -r '[.[0].node_info[]? | "\(.ha_status // "-")/\([.service_status[]? | select(.service == "NODE_STATUS") | .status][0] // "-")"] | join(" ")' "$tmp/resp")
            if jq -e '[.[0].node_info[]?] as $n | ($n | length) == 2
                and ([$n[].ha_status] | sort) == ["ACTIVE", "PASSIVE"]
                and ([$n[] | [.service_status[]? | select(.service == "NODE_STATUS") | .status][0]] | all(. == "WORKING"))' \
                "$tmp/resp" >/dev/null; then
                log "pair $host formed: $now"
                return 0
            fi
        else
            now="GM $gm not answering (curl rc=$CURL_RC http=$HTTP_CODE)"
        fi
        [ "$now" != "$last" ] && log "pair $host: $now"
        last=$now
        [ "$(date +%s)" -ge "$deadline" ] && { log "pair $host not formed after ${JOIN_TIMEOUT}s: $now"; return 1; }
        sleep 15
    done
}

ha_body >"$tmp/ha.json"

if [ "$ROLE" = "gm" ]; then
    master=$VIP
    # Re-run on a pair that is already HA: the GM answers on the VIP.
    WAPI_TIMEOUT=15 wapi GET "$VIP" "grid?_return_fields=name"
    if [ "$CURL_RC" -eq 0 ]; then
        log "GM already answers on the VIP $VIP; skipping the HA save"
        gm=$VIP
    else
        gm=$NODE_A_LAN1
        wait_wapi "$gm" "GM node A"
        grid_ref_and_name "$gm"
        # Grid shared secret (write-only grid field "secret") and grid DNS
        # resolver in one PUT.
        jq -n --arg s "$NIOS_GRID_SECRET" --argjson r "$DNS_RESOLVERS" \
            '{secret: $s, dns_resolver_setting: {resolvers: $r, search_domains: []}}' >"$tmp/grid.json"
        wapi PUT "$gm" "$GRID_REF" "$tmp/grid.json"
        rm -f "$tmp/grid.json"
        [ "$CURL_RC" -eq 0 ] || { log "grid PUT (secret + DNS resolver) failed: http=$HTTP_CODE $(resp_excerpt)"; exit 1; }
        log "grid: shared secret and DNS resolver $DNS_RESOLVERS set"

        wapi GET "$gm" "member?_return_fields=host_name,enable_ha"
        [ "$CURL_RC" -eq 0 ] || { log "GET member failed: http=$HTTP_CODE $(resp_excerpt)"; exit 1; }
        member_ref=$(jq -r '.[0]._ref' "$tmp/resp")
        if [ "$(jq -r '.[0].enable_ha' "$tmp/resp")" != "true" ]; then
            save_ha PUT "$gm" "$member_ref" "$tmp/ha.json"
        fi
        wait_wapi "$VIP" "GM VIP"
        gm=$VIP
    fi
    grid_ref_and_name "$gm"
    wapi GET "$gm" "member?_return_fields=host_name,vip_setting"
    [ "$CURL_RC" -eq 0 ] || { log "GET member on the GM failed: http=$HTTP_CODE $(resp_excerpt)"; exit 1; }
    pair_host=$(jq -r --arg v "$VIP" '[.[] | select(.vip_setting.address == $v)][0].host_name // empty' "$tmp/resp")
    [ -n "$pair_host" ] || { log "cannot find the GM member with VIP $VIP"; exit 1; }
    if node_joined "$gm" "$pair_host" "$NODE_B_LAN1"; then
        log "GM node B already WORKING"
    else
        join_node "$NODE_B_LAN1" "GM node B" "$master" "$GRID_NAME"
    fi
    wait_pair "$gm" "$pair_host"
else
    gm=$GM_ADDR
    master=$GM_ADDR
    wait_wapi "$gm" "Grid Master"
    grid_ref_and_name "$gm"
    wapi GET "$gm" "member?host_name=$HOST_NAME&_return_fields=host_name,enable_ha"
    [ "$CURL_RC" -eq 0 ] || { log "GET member on the GM failed: http=$HTTP_CODE $(resp_excerpt)"; exit 1; }
    if [ "$(jq 'length' "$tmp/resp")" = "0" ]; then
        jq '. + {config_addr_type: "IPV4", platform: "VNIOS"}' "$tmp/ha.json" >"$tmp/ha-post.json"
        save_ha POST "$gm" "member" "$tmp/ha-post.json"
        log "member $HOST_NAME pre-provisioned on the GM as an HA pair (VIP $VIP)"
    fi
    for n in A B; do
        lan1_var="NODE_${n}_LAN1"
        if node_joined "$gm" "$HOST_NAME" "${!lan1_var}"; then
            log "member node $n already WORKING"
        else
            join_node "${!lan1_var}" "member node $n" "$master" "$GRID_NAME"
        fi
    done
    wait_pair "$gm" "$HOST_NAME"
fi
log "done"
