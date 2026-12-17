terraform {
  required_version = ">= 1.6.0"

  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
      # v5: the 5.0 upgrade guide has no breaking changes for the resources
      # used here. v4+ attribute names (accelerated_networking_enabled /
      # ip_forwarding_enabled) are still current.
      version = ">= 5.0.0, < 6.0.0"
    }
  }
}
