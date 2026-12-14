terraform {
  required_version = ">= 1.6.0"
  required_providers {
    infoblox = {
      source = "infobloxopen/infoblox"
      # Floor at 2.11.0: v2.10.x had several EA-filter bugs that settled by 2.11.
      # Ceiling under 3.0.0 to guard against breaking-change majors.
      # See stacks/grid-objects/README.md for the full provider-version rationale.
      version = ">= 2.11.0, < 3.0.0"
    }
    null = {
      source  = "hashicorp/null"
      version = ">= 3.2.0, < 4.0.0"
    }
  }
}
