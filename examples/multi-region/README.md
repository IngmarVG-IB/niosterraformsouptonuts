# Multi-region example

A production-grade Grid spans multiple AWS regions (POPs) with **one Terraform state per POP**
to isolate blast radius. This example is a pattern recipe, not an apply-able single root.

## Layout

```
envs/aws-pop-us-east-1/     # GM + members (home region)
envs/aws-pop-us-west-2/     # members only (joins the GM in us-east-1)
envs/aws-pop-eu-west-1/     # members only
```

## Cross-region connectivity

Pick one:

- **AWS Transit Gateway** — create a TGW per region, peer them, attach each VPC.
  Pass `transit_gateway_id` into `modules/aws/vpc` in every POP root.
- **VPC peering** — pairwise peering between each POP's VPC. Cheapest for small N.
- **SD-WAN / Direct Connect** — existing corporate network; VPCs become just another spoke.

Grid traffic (UDP 1194 + 2114) must flow bidirectionally between every POP and the GM region.

## Typical apply order

```bash
# 1. Stand up the home region (GM lives here).
cd envs/aws-pop-us-east-1 && terraform apply

# 2. Capture the Grid VIP as an input for remote POPs.
GM_VIP=$(terraform output -raw gm_vip_private_ip)

# 3. Apply each satellite POP with gridmaster_ip_addr = $GM_VIP
#    (configured via terraform.tfvars or a shared remote_state data source)
cd ../aws-pop-us-west-2
GRIDMASTER_IP_ADDR=$GM_VIP terraform apply
cd ../aws-pop-eu-west-1
GRIDMASTER_IP_ADDR=$GM_VIP terraform apply
```

## Wire GM VIP via remote state (recommended)

In a satellite POP's `main.tf`:

```hcl
data "terraform_remote_state" "home" {
  backend = "s3"
  config = {
    bucket = "my-tfstate-<account-id>"
    key    = "niosterraformsouptonuts/use1/prod-ha-gm-plus-gmc.tfstate"
    region = "us-east-1"
  }
}

module "standalone" {
  # ...
  gridmaster_ip_addr = data.terraform_remote_state.home.outputs.gm_vip_private_ip
}
```

## Role-to-POP mapping

Typical Infoblox best practice:

| POP         | Roles                         |
|-------------|-------------------------------|
| Home region | HA GM + GMC + members         |
| Each other  | members only                  |
| DR region   | (optional) second GMC         |

Edit each POP's `nodes.tf` / `nodes.auto.tfvars` to reflect the local mix.
