# CIDR planning across POPs

This repo deploys one VPC per POP, each with its own super-CIDR (default `10.64.0.0/16`).
When you connect POPs via Transit Gateway, VPC peering, or a corporate backbone, overlapping
CIDRs silently break routing — traffic meant for POP-B goes to POP-A's local subnet instead.

NIOS itself amplifies this: the Grid Master maintains a peer table keyed on LAN1 IPs. If
POP-A and POP-B both use `10.64.0.0/16` for LAN1, members collide.

## In-module checks (limited)

`modules/aws/vpc` accepts a `peer_cidrs` list and emits:

- **Hard precondition** if `vpc_cidr` **exactly matches** any entry.
- **Soft warning** (`check` block) if both CIDRs normalize to the same range.

HCL has no native CIDR-overlap function, so these checks cannot catch:

- A `/16` that contains a declared peer `/24`.
- Two CIDRs whose ranges partially overlap.
- CIDRs expressed in non-canonical form (`10.64.0.1/16` vs `10.64.0.0/16`) — both are the same
  network, but only exact-match tests trip.

## Cross-state overlap detection (authoritative)

Use `scripts/check-cidr-overlap.sh`. It reads every supplied tfstate, extracts the `vpc_cidr`
output, and uses Python's `ipaddress.overlaps()` for proper overlap testing.

### Local paths

```bash
scripts/check-cidr-overlap.sh \
  envs/aws-pop-us-east-1/terraform.tfstate \
  envs/aws-pop-us-west-2/terraform.tfstate \
  envs/aws-pop-eu-west-1/terraform.tfstate
```

### Remote (S3) states

```bash
scripts/check-cidr-overlap.sh \
  s3://niosterraformsouptonuts-123456789012/niosterraformsouptonuts/use1/stack-1-infra.tfstate \
  s3://niosterraformsouptonuts-123456789012/niosterraformsouptonuts/usw2/stack-1-infra.tfstate
```

Exit codes: `0` no overlaps, `1` overlaps found (prints pairs), `2` usage/parse error.

## Recommended allocation

A practical allocation plan for up to 16 POPs in RFC 1918 space:

| POP        | Super-CIDR       | Purpose                       |
|------------|------------------|-------------------------------|
| use1       | `10.64.0.0/16`   | us-east-1 home region         |
| usw2       | `10.65.0.0/16`   | us-west-2                     |
| euw1       | `10.66.0.0/16`   | eu-west-1                     |
| apse1      | `10.67.0.0/16`   | ap-southeast-1                |
| ...        | `10.<64+N>.0.0/16` | Nth POP                    |
| on-prem DC | `10.80.0.0/12`   | datacenter allocation         |

Reserve a `/12` or `/8` up front; assigning `/16`s ad-hoc ends in fragmentation.

## CI integration

Wire the script into whatever runs before `terraform apply`:

```bash
# In the CI job that applies any POP:
scripts/check-cidr-overlap.sh \
  s3://bucket/niosterraformsouptonuts/*/stack-1-infra.tfstate || {
    echo "CIDR overlap detected — aborting apply"
    exit 1
  }
```

## Related

- `modules/aws/vpc/variables.tf` — `peer_cidrs` input.
- `examples/multi-region/README.md` — multi-POP connectivity patterns (TGW, peering).
