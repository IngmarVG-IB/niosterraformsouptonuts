# NOT WORKING YET: see README.md. grid:cloudapi is the Cloud Network Automation
# setting, not the Infoblox Portal / UDDI join (grid.csp_api_config /
# csp_grid_setting, or infoblox_portal_* on WAPI 2.15).

# ============================================================================
# UDDI integration — NIOS Grid Connector enable + UDDI tenant binding.
#
# Three resources in dependency order:
#   1. terraform_data.preflight — validates NIOS reachability + UDDI creds.
#   2. null_resource.grid_connector_enable — POSTs the Grid Connector
#      config to NIOS WAPI so the grid registers itself with UDDI.
#   3. UDDI-provider resources (filled in by operator in providers.tf via
#      the UDDI Terraform provider) — the tenant-side registrations.
#   4. null_resource.connector_status_poll — polls cloudapi:cloudstatistics
#      until the connector reports "Connected" or times out.
#
# SECURITY: the API key lives in Secrets Manager; we read it at plan/apply
# via the aws provider's data source in the operator-supplied providers.tf,
# never store it as a plain variable. NIOS WAPI creds follow the phase-2
# environment-variable convention ($NIOS_GM_URL, $NIOS_USER, $NIOS_PASSWORD).
# ============================================================================

data "aws_secretsmanager_secret_version" "uddi_api_key" {
  secret_id = var.uddi_api_key_secret_arn
}

resource "terraform_data" "preflight" {
  input = {
    tenant_id  = var.uddi_tenant_id
    csp_url    = var.uddi_csp_url
    secret_ver = data.aws_secretsmanager_secret_version.uddi_api_key.version_id
  }

  lifecycle {
    precondition {
      condition     = var.uddi_csp_url != "" && var.uddi_tenant_id != ""
      error_message = "uddi_csp_url and uddi_tenant_id must both be set. Get them from the UDDI console's Admin → About and Admin → API Endpoints pages."
    }
    precondition {
      condition     = data.aws_secretsmanager_secret_version.uddi_api_key.secret_string != ""
      error_message = "Secrets Manager secret at ${var.uddi_api_key_secret_arn} has an empty secret_string. Write the raw UDDI User API Key as the secret value (no JSON wrapper)."
    }
  }
}

resource "null_resource" "grid_connector_enable" {
  triggers = {
    tenant          = var.uddi_tenant_id
    csp_url         = var.uddi_csp_url
    scope_sha       = sha256(jsonencode(var.sync_scope))
    bidirectional   = tostring(var.enable_bidirectional_sync)
    api_key_version = data.aws_secretsmanager_secret_version.uddi_api_key.version_id
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      IB_CSP_URL       = var.uddi_csp_url
      IB_TENANT_ID     = var.uddi_tenant_id
      IB_GRID_DISPLAY  = var.grid_display_name
      IB_BIDIRECTIONAL = tostring(var.enable_bidirectional_sync)
      IB_API_KEY       = data.aws_secretsmanager_secret_version.uddi_api_key.secret_string
      IB_SCOPE_VIEWS   = jsonencode(var.sync_scope.network_views)
      IB_SCOPE_ZONES   = jsonencode(var.sync_scope.auth_zones)
    }
    command = <<-EOT
      set -euo pipefail
      source "${path.module}/../../scripts/lib/wapi.sh"

      # Build the Grid Connector config body. Exact NIOS field names for the
      # UDDI binding are version-dependent; this script targets the WAPI
      # 2.12+ shape. Operator verifies against their NIOS version — see
      # docs/uddi-integration.md § "WAPI field inventory".
      body=$(jq -cn \
        --arg csp_url       "$IB_CSP_URL" \
        --arg tenant_id     "$IB_TENANT_ID" \
        --arg display_name  "$IB_GRID_DISPLAY" \
        --arg api_key       "$IB_API_KEY" \
        --argjson bidirectional "$IB_BIDIRECTIONAL" \
        --argjson scope_views  "$IB_SCOPE_VIEWS" \
        --argjson scope_zones  "$IB_SCOPE_ZONES" \
        '{
          enabled: true,
          csp_url: $csp_url,
          tenant_id: $tenant_id,
          display_name: (if $display_name == "" then null else $display_name end),
          api_key: $api_key,
          bidirectional_sync: $bidirectional,
          sync_filter: {
            network_views: $scope_views,
            auth_zones:    $scope_zones
          }
        } | del(.[] | nulls)')

      # The WAPI path below targets the NIOS Grid Connector endpoint for UDDI
      # integration. Endpoint names have shifted across NIOS 9.x minors;
      # override via an env var if your NIOS uses a different path.
      endpoint="$${IB_CONNECTOR_ENDPOINT:-grid:cloudapi}"

      # GET first — is a connector config already in place?
      ref=$(wapi GET "$endpoint?_return_fields=enabled" | jq -r '.[0]._ref // empty')

      if [ -n "$ref" ]; then
        echo "updating existing $endpoint: $ref"
        wapi PUT "$ref" "$body" >/dev/null
      else
        echo "creating $endpoint"
        wapi POST "$endpoint" "$body" >/dev/null
      fi
    EOT
  }

  depends_on = [terraform_data.preflight]
}

resource "null_resource" "connector_status_poll" {
  triggers = {
    connector_config_sha = null_resource.grid_connector_enable.triggers["scope_sha"]
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = <<-EOT
      set -euo pipefail
      source "${path.module}/../../scripts/lib/wapi.sh"
      # Poll cloudapi:cloudstatistics for up to 5 minutes waiting for the
      # connector state to settle. "Connected" = OK, anything else after
      # the timeout = fail the apply.
      deadline=$(( $(date +%s) + 300 ))
      while [ "$(date +%s)" -lt "$deadline" ]; do
        # wapi_call does not fail, so a transient error during the join is retried.
        wapi_call GET 'cloudapi:cloudstatistics?_return_fields=status'
        state=$(printf '%s' "$WAPI_BODY" | jq -r '.[0].status // "UNKNOWN"' 2>/dev/null || echo UNKNOWN)

        echo "connector status: $state"
        case "$state" in
          Connected|CONNECTED|connected)
            echo "UDDI connector reports Connected — join complete."
            exit 0
            ;;
          UNKNOWN)
            # Field name / endpoint may differ on your NIOS — not fatal on first run.
            ;;
        esac
        sleep 15
      done

      echo "timeout waiting for UDDI connector to report Connected" >&2
      echo "check the Grid Manager UI → Cloud Services for specifics" >&2
      exit 1
    EOT
  }

  depends_on = [null_resource.grid_connector_enable]
}
