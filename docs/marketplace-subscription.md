# AWS Marketplace subscription (one-time per account)

Before `terraform apply` can launch a NIOS AMI, your AWS account must have an **accepted
subscription** to the relevant AWS Marketplace product.

## BYOL (default)

1. Log into the AWS Console as a user with Marketplace subscribe permissions.
2. Open <https://aws.amazon.com/marketplace/pp/prodview-jsmupkq6ul6gm> — "Infoblox NIOS for AWS
   v9.x (BYOL)".
3. Click **Continue to Subscribe**.
4. Accept the EULA. Wait for "Subscription status: Subscribed".
5. Done. AMIs are now launchable from your account in every region.

## PAYG (alternate)

1. <https://aws.amazon.com/marketplace/pp/prodview-x5eshyamnuyc2> — "Infoblox NIOS PayGo - DDI
   for AWS and Hybrid Cloud". PayGo bills an Infoblox licence fee per instance hour on top of EC2.
2. Same flow.

## Programmatic accept (opt-in, may not apply)

Some — not all — Marketplace products permit programmatic agreement via the
`aws_marketplace_agreement` Terraform resource. The modules here deliberately **do not enable it
by default** because failed agreement-accept errors are hard to debug. If you know your account
can accept programmatically, add to a root's main.tf:

```hcl
resource "aws_marketplace_agreement_acceptance" "nios_byol" {
  term_type                = "CONFIGURABLE_UPFRONT_PRICING"
  product_id               = "<product-id-from-console-URL>"
  product_offer_id         = "<offer-id-from-console>"
  accept_agreement_terms   = true
}
```

(Terraform AWS provider v5.x; API shape may change. Treat as best-effort.)

## Verification

```bash
aws ec2 describe-images \
  --owners aws-marketplace \
  --filters "Name=product-code,Values=3mxm4sgum7uvec7luih8suh79" \
  --query 'Images[?ImageOwnerAlias==`aws-marketplace`] | sort_by(@, &CreationDate) | [-1].[ImageId,Name,CreationDate]' \
  --region us-east-1
```

This lists the newest 9.x BYOL image in the region. `describe-images` works without a
subscription, so it proves the listing and product code, not that you are subscribed; an
unsubscribed account fails at `RunInstances` with `OptInRequired`.

## Product codes (reference)

- **BYOL (9.x):** `3mxm4sgum7uvec7luih8suh79` (Marketplace page `prodview-jsmupkq6ul6gm`)
- **PAYG (9.x):** `2i7vmq8kv70docrnvkyks5rwj` (Marketplace page `prodview-x5eshyamnuyc2`; image
  names contain `PayGo`)
- `bpyc27r38d8u2y2muxrjgyrcm` is the old 8.x BYOL listing (8.5.2 to 8.6.5, images deprecated).
  Earlier versions of this repo used it as the BYOL code and the 9.x BYOL code as PAYG.

Checked with `aws ec2 describe-images --owners aws-marketplace --filters
Name=product-code,Values=<code>` in us-east-1, us-west-2 and eu-west-1 (Dec 2026). Every image
in both 9.x listings has a 500 GB root volume.
