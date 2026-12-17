terraform {
  required_version = ">= 1.6.0"

  required_providers {
    # The UDDI Terraform provider source is operator-supplied — fill in the
    # `source` + `version` in providers.tf via your Infoblox account team's
    # current published guidance. We don't hardcode it here because the
    # registry path for the UDDI provider has moved between product
    # releases, and hardcoding would couple this repo to one specific
    # release family. See docs/uddi-integration.md § "Provider source".
    # The UDDI API key is read from Secrets Manager (main.tf).
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0.0, < 7.0.0"
    }
    null = {
      source  = "hashicorp/null"
      version = ">= 3.2.0, < 4.0.0"
    }
  }
}
