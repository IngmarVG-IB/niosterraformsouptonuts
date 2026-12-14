# shellcheck shell=bash
# ============================================================================
# WAPI helpers for the local-exec provisioners in stacks/*. Source it:
#
#   source "${path.module}/../../scripts/lib/wapi.sh"
#
# Environment (set before terraform apply, never in code):
#   NIOS_GM_URL            https://<grid-master>
#   NIOS_USER              admin account
#   NIOS_PASSWORD          its password
#   NIOS_CA_CERT           optional: CA bundle (PEM) that signed the GM certificate
#   NIOS_TLS_PINNED_PUBKEY optional: pin the GM key instead, e.g. "sha256//<base64>"
#   NIOS_TLS_INSECURE      optional: "true" skips certificate checks (fresh grid on
#                          its self-signed certificate only; turn it off afterwards)
#
# Guarantees:
#   - Every call checks the HTTP status. A WAPI error stops the apply with the
#     method, path and WAPI's error text instead of passing silently.
#   - Credentials and request bodies never appear on the command line (visible
#     in `ps`): they reach curl through a config / data file descriptor.
#   - TLS is verified unless NIOS_TLS_INSECURE=true. Note the NIOS default
#     certificate is regenerated after an HA failover, so pinned keys must be
#     refreshed then.
# ============================================================================

: "${NIOS_GM_URL:?NIOS_GM_URL must be set (https://<grid-master>)}"
: "${NIOS_USER:?NIOS_USER must be set}"
: "${NIOS_PASSWORD:?NIOS_PASSWORD must be set}"

WAPI_BASE="${NIOS_GM_URL%/}/wapi/v2.12"

# Escape a value for a double-quoted curl config string.
_wapi_cfg_escape() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  printf '%s' "$s"
}

_wapi_tls_args() {
  WAPI_TLS_ARGS=()
  if [ -n "${NIOS_CA_CERT:-}" ]; then
    WAPI_TLS_ARGS+=(--cacert "$NIOS_CA_CERT")
  fi
  if [ -n "${NIOS_TLS_PINNED_PUBKEY:-}" ]; then
    # A pinned key replaces chain validation (the default NIOS certificate is
    # self-signed), so the pin is the trust anchor.
    WAPI_TLS_ARGS+=(--pinnedpubkey "$NIOS_TLS_PINNED_PUBKEY" --insecure)
  elif [ "${NIOS_TLS_INSECURE:-false}" = "true" ]; then
    WAPI_TLS_ARGS+=(--insecure)
  fi
}

# wapi_call METHOD URL_OR_PATH [JSON_BODY]
# Sets WAPI_STATUS (HTTP code) and WAPI_BODY (response). Never fails by itself,
# so callers can accept specific errors (see bootstrap.tf). PATH is relative to
# WAPI_BASE unless it starts with https://.
wapi_call() {
  local method=$1 target=$2 body=${3-} url out
  case "$target" in
    https://*) url=$target ;;
    *) url="$WAPI_BASE/$target" ;;
  esac
  _wapi_tls_args
  local cred
  cred="user = \"$(_wapi_cfg_escape "$NIOS_USER:$NIOS_PASSWORD")\""
  local rc=0
  if [ -n "$body" ]; then
    out=$(curl -sS ${WAPI_TLS_ARGS[@]+"${WAPI_TLS_ARGS[@]}"} --config <(printf '%s\n' "$cred") \
      -X "$method" -H 'Content-Type: application/json' \
      --data-binary @<(printf '%s' "$body") \
      -w '\n%{http_code}' "$url" 2>&1) || rc=$?
  else
    out=$(curl -sS ${WAPI_TLS_ARGS[@]+"${WAPI_TLS_ARGS[@]}"} --config <(printf '%s\n' "$cred") \
      -X "$method" -w '\n%{http_code}' "$url" 2>&1) || rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    WAPI_STATUS=000
    WAPI_BODY="curl exit $rc: ${out%$'\n'*}"
    return 0
  fi
  WAPI_STATUS=${out##*$'\n'}
  WAPI_BODY=${out%$'\n'*}
}

# wapi METHOD PATH [JSON_BODY]  -> prints the response body; exits non-zero on
# any transport error or HTTP status >= 400.
wapi() {
  wapi_call "$@"
  if [ "$WAPI_STATUS" = "000" ] || [ "$WAPI_STATUS" -ge 400 ]; then
    echo "WAPI $1 $2 failed (HTTP $WAPI_STATUS): $WAPI_BODY" >&2
    return 1
  fi
  printf '%s' "$WAPI_BODY"
}

# wapi_upload_file FILE  -> prints the upload token. Uses fileop uploadinit.
wapi_upload_file() {
  local file=$1 init url token cred
  init=$(wapi POST 'fileop?_function=uploadinit' '{}') || return 1
  url=$(printf '%s' "$init" | jq -r '.url')
  token=$(printf '%s' "$init" | jq -r '.token')
  _wapi_tls_args
  cred="user = \"$(_wapi_cfg_escape "$NIOS_USER:$NIOS_PASSWORD")\""
  local code
  code=$(curl -sS ${WAPI_TLS_ARGS[@]+"${WAPI_TLS_ARGS[@]}"} --config <(printf '%s\n' "$cred") \
    -o /dev/null -w '%{http_code}' -F "file=@$file" "$url") || code=000
  if [ "$code" != "200" ] && [ "$code" != "204" ]; then
    echo "WAPI file upload failed (HTTP $code)" >&2
    return 1
  fi
  printf '%s' "$token"
}

# wapi_install_license LICENSE_STRING  -> uploads it as a license file and calls
# fileop update_licenses. NIOS matches the license to the member it was issued for.
wapi_install_license() {
  local tmp token
  tmp=$(mktemp)
  # shellcheck disable=SC2064
  trap "rm -f '$tmp'" RETURN
  printf '%s\n' "$1" > "$tmp"
  token=$(wapi_upload_file "$tmp") || return 1
  wapi POST 'fileop?_function=update_licenses' "$(jq -cn --arg t "$token" '{token: $t}')" >/dev/null
}
