# shellcheck shell=bash
# ============================================================================
# Hardened curl options for the standalone scripts in scripts/.
#
#   source "$(dirname "$0")/lib/secure-curl.sh"
#   secure_curl_setup "$ADMIN_USER" "$ADMIN_PASSWORD" "${CACERT:-}"
#   curl "${SECURE_CURL[@]}" "$base/grid?_return_fields=name"
#
# What it gives every call:
#   - credentials from a 0600 temp curl config file (removed on exit), so the
#     password never appears on a command line visible in `ps`;
#   - --fail-with-body, so an HTTP error stops the script (set -e) with WAPI's
#     error text instead of continuing on a bad response;
#   - TLS verification unless explicitly disabled:
#       3rd argument / NIOS_CA_CERT       CA bundle that signed the GM certificate
#       NIOS_TLS_PINNED_PUBKEY            pin the GM key ("sha256//<base64>")
#       NIOS_TLS_INSECURE=true            skip checks (fresh grid on its self-signed
#                                         certificate only)
# Requires curl 7.76 or later (--fail-with-body).
# ============================================================================

secure_curl_setup() {
  local user=$1 pass=$2 cacert=${3:-}
  SECURE_CURL_CONFIG=$(mktemp)
  chmod 600 "$SECURE_CURL_CONFIG"
  trap 'rm -f "$SECURE_CURL_CONFIG"' EXIT
  local esc=$user:$pass
  esc=${esc//\\/\\\\}
  esc=${esc//\"/\\\"}
  printf 'user = "%s"\n' "$esc" > "$SECURE_CURL_CONFIG"

  SECURE_CURL=(-sS --fail-with-body --config "$SECURE_CURL_CONFIG")
  local ca=${cacert:-${NIOS_CA_CERT:-}}
  if [ -n "$ca" ]; then
    SECURE_CURL+=(--cacert "$ca")
  fi
  if [ -n "${NIOS_TLS_PINNED_PUBKEY:-}" ]; then
    SECURE_CURL+=(--pinnedpubkey "$NIOS_TLS_PINNED_PUBKEY" --insecure)
  elif [ "${NIOS_TLS_INSECURE:-false}" = "true" ]; then
    SECURE_CURL+=(--insecure)
  fi
}
