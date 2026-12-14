terraform {
  required_version = ">= 1.6.0"

  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
      # v4+ for accelerated_networking_enabled / ip_forwarding_enabled attribute
      # renames. Operators on 3.x must downgrade these attrs + the provider pin.
      version = ">= 4.0.0, < 5.0.0"
    }
  }
}
