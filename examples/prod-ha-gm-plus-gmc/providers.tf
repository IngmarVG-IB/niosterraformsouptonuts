provider "aws" {
  region = var.region
  default_tags {
    tags = merge(
      {
        "nios:pop"        = var.pop_name
        "nios:managed_by" = "terraform"
        "nios:repo"       = "niosterraformsouptonuts"
        "nios:example"    = "prod-ha-gm-plus-gmc"
      },
      var.extra_default_tags,
    )
  }
}
