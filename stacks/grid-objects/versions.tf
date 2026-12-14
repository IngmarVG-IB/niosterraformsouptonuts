terraform {
  # v3 of the infoblox provider needs Terraform >= 1.12.1. Cross-type `moved`
  # blocks (used by migrate-v2.tf) need >= 1.8.
  required_version = ">= 1.12.1"
  required_providers {
    infoblox = {
      source = "infobloxopen/infoblox"
      # v3 is the unified NIOS + Universal DDI provider. Pin to the 3.x line.
      # 3.0.0-beta is deliberately excluded (pre-releases never match ">="): it
      # cannot migrate v2 state and fails network creates on NIOS 9.2.0+.
      # See stacks/grid-objects/README.md for the full provider-version rationale.
      version = ">= 3.0.0, < 4.0.0"
    }
    null = {
      source  = "hashicorp/null"
      version = ">= 3.2.0, < 4.0.0"
    }
  }
}

# v3 requires an explicit provider block that selects the backend. Credentials
# are not set here: they come from NIOS_HOST_URL / NIOS_USERNAME /
# NIOS_PASSWORD (and NIOS_SSL_VERIFY) so nothing sensitive lands in code or
# state. Do not add a second `provider "infoblox"` block in providers.tf.
provider "infoblox" {
  nios = {}
}
