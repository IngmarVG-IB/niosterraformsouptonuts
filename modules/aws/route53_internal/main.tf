terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.0.0, < 7.0.0" }
  }
}

locals {
  common_tags = merge(var.tags, { "nios:pop" = var.pop_name, "nios:module" = "route53_internal" })
}

resource "aws_route53_zone" "this" {
  name = var.zone_name
  vpc {
    vpc_id = var.vpc_id
  }
  comment = "Private hosted zone for NIOS appliance names in POP ${var.pop_name}."
  tags    = local.common_tags
}

resource "aws_route53_record" "a" {
  for_each = var.records
  zone_id  = aws_route53_zone.this.zone_id
  name     = each.key
  type     = "A"
  ttl      = var.ttl
  records  = [each.value]
}
