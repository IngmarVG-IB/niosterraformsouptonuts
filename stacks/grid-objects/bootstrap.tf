# ============================================================================
# Phase-2 bootstrap: pre-create the "Terraform Internal ID" extensible attribute
# definition in NIOS before the infoblox provider tries to use it.
#
# The infobloxopen/infoblox provider (≥ v2.6, and v3) stamps this EA on every
# managed object to survive drift. v2 failed its first apply when the EA was
# missing ("unknown extensible attribute: Terraform Internal ID", provider issues
# #276, #425, #473). v3 creates the EA itself at startup, but this bootstrap is
# kept so the schema below is the one that wins and the stack still works with
# manage_internal_id_ea = false.
#
# Schema per Infoblox docs:
#   name    = "Terraform Internal ID"
#   type    = STRING
#   flags   = "CR"   (read-only)
#   comment = "Internal ID for Terraform Resource"
#
# This null_resource runs an idempotent WAPI call: POST creates if absent,
# 400 "already exists" is ignored. The EA must never be modified afterwards —
# doing so breaks drift tracking for every managed object.
# ============================================================================

resource "null_resource" "terraform_internal_id_ea" {
  triggers = {
    wapi_version = "2.12"
    ea_name      = "Terraform Internal ID"
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = <<-EOT
      set -euo pipefail
      source "${path.module}/../../scripts/lib/wapi.sh"

      wapi_call POST extensibleattributedef \
        '{"name": "Terraform Internal ID", "type": "STRING", "flags": "CR", "comment": "Internal ID for Terraform Resource"}'

      case "$WAPI_STATUS" in
        201)
          echo "created 'Terraform Internal ID' extensible attribute"
          ;;
        400)
          # 400 "already exists" = idempotent success; any other 400 is a failure.
          if printf '%s' "$WAPI_BODY" | grep -qi 'already exists\|AdmConDataError'; then
            echo "'Terraform Internal ID' EA already exists — ok"
          else
            echo "EA create failed (HTTP 400): $WAPI_BODY" >&2
            exit 1
          fi
          ;;
        *)
          echo "EA create failed (HTTP $WAPI_STATUS): $WAPI_BODY" >&2
          exit 1
          ;;
      esac
    EOT
  }
}
