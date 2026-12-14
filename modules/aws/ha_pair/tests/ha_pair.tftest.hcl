# Plan-only tests for modules/aws/ha_pair (mock provider, no AWS calls, no
# local-exec: provisioners only run on apply).
# Run: terraform -chdir=modules/aws/ha_pair init && terraform -chdir=modules/aws/ha_pair test

mock_provider "aws" {
  mock_data "aws_ami" {
    defaults = {
      id               = "ami-0123456789abcdef0"
      name             = "9.0.8-LTS-3d6f2259-6756-484c-ac5e-f2d9330afe95"
      root_device_name = "/dev/sda1"
      product_codes = [{
        product_code_id   = "3mxm4sgum7uvec7luih8suh79"
        product_code_type = "marketplace"
      }]
    }
  }
  mock_data "aws_subnet" {
    defaults = {
      vpc_id     = "vpc-00000000000000001"
      cidr_block = "10.64.8.0/21"
    }
  }
  mock_data "aws_vpc" {
    defaults = {
      cidr_block = "10.64.0.0/16"
    }
  }
}

variables {
  pop_name             = "use1"
  az                   = "us-east-1a"
  mgmt_subnet_id       = "subnet-00000000000000001"
  data_subnet_id       = "subnet-00000000000000002"
  mgmt_sg_ids          = ["sg-mgmt"]
  lan1_sg_ids          = ["sg-lan1"]
  ha_sg_ids            = ["sg-ha"]
  iam_instance_profile = "nios-node"
  admin_password       = "TerraformTest!234"
  grid_shared_secret   = "TerraformTestSharedSecret0123456"
  wapi_tls_insecure    = true
}

run "gm_pair_defaults_resolver_to_vpc_base_plus_two" {
  command = plan

  assert {
    condition     = jsonencode(output.dns_resolvers) == jsonencode(["10.64.0.2"])
    error_message = "Default resolver must be the VPC CIDR base + 2; got ${jsonencode(output.dns_resolvers)}."
  }

  assert {
    condition     = length(terraform_data.ha_formation) == 1
    error_message = "ha_formation = wapi must plan the formation resource."
  }
}

run "both_nodes_boot_standalone" {
  command = plan

  assert {
    condition     = !module.node_b.joins_via_cloud_init
    error_message = "node-B must boot standalone (no cloud-init gridmaster block)."
  }

  assert {
    condition     = !module.node_a.joins_via_cloud_init
    error_message = "node-A must boot standalone."
  }
}

run "wapi_formation_without_tls_choice_fails" {
  command = plan

  variables {
    wapi_tls_insecure = false
  }

  expect_failures = [terraform_data.ha_formation]
}

run "wapi_formation_with_ca_file_passes" {
  command = plan

  variables {
    wapi_tls_insecure = false
    wapi_ca_cert_file = "/etc/ssl/nios-ca.pem"
  }
}

run "manual_formation_needs_no_tls_choice" {
  command = plan

  variables {
    ha_formation      = "manual"
    wapi_tls_insecure = false
  }

  assert {
    condition     = length(terraform_data.ha_formation) == 0
    error_message = "ha_formation = manual must not plan the formation resource."
  }
}

run "member_pair_without_gm_address_fails" {
  command = plan

  variables {
    role     = "member"
    services = ["dns"]
  }

  expect_failures = [terraform_data.ha_formation]
}

run "member_pair_gets_default_host_name" {
  command = plan

  variables {
    role               = "member"
    services           = ["dns"]
    gridmaster_ip_addr = "10.64.8.10"
  }

  assert {
    condition     = output.member_host_name == "use1-gm.localdomain"
    error_message = "Unexpected default member host_name ${output.member_host_name}."
  }
}

run "explicit_resolver_wins" {
  command = plan

  variables {
    dns_resolvers = ["10.10.0.53"]
  }

  assert {
    condition     = jsonencode(output.dns_resolvers) == jsonencode(["10.10.0.53"])
    error_message = "Explicit dns_resolvers must be used as given."
  }
}
