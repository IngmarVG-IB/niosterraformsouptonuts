# examples/flex-grid

**Expert path — do not use unless you know you want FLEX.**

Most readers should use [`examples/prod-ha-gm-plus-gmc`](../prod-ha-gm-plus-gmc/) and the
default static licensing model documented in
[`docs/license-registration.md`](../../docs/license-registration.md).

This example exists for the minority of customers who have a **Flex Grid Activation**
entitlement (typically tied to a Service Provider Licensing Agreement / SPLA). FLEX uses a
grid-wide license and the `IB-FLEX` hardware type; it is mutually incompatible with the
static per-member licensing model. See [`docs/flex-licensing.md`](../../docs/flex-licensing.md)
for the full guide.

## What this example deploys

Minimal FLEX topology in a single AZ (FLEX operators often scale horizontally via additional
POPs rather than HA pairs; this example keeps it simple):

| Node  | Role     | Model / hardware_type     |
|-------|----------|---------------------------|
| `gm`  | gm       | IB-V1516 as IB-FLEX       |
| `mem` | member   | IB-V926 as IB-FLEX        |

`licensing_mode = "flex"` by default. To use the Managed Services variant, override to
`"flex_msp"` in `terraform.tfvars`.

## Known gotchas

- **Cloning hazard.** Per the Infoblox FLEX deploy guide, a cloned VM accepts `set temp_license`
  but silently fails to actually store the license — the node then fails to join the grid with
  no log entry on the GM. AWS instances launched from the same AMI look like clones to NIOS.
  The `#infoblox-config` first-boot user-data path (what this module renders) is the mitigation;
  never manually run CLI bootstrap on an AWS instance that already got its config via user-data.
- **No DNS Infrastructure Protection / DNS Cache Acceleration on IB-FLEX AWS.** Even though
  `SW-TP` is in the Flex Grid Activation bundle, the IB-FLEX platform on AWS cannot run it.
  If you need DNS-IP, use static licensing (non-FLEX).
- **Multiple reboots during bootstrap.** `set hardware-type IB-FLEX` and the member grid-
  activation token each trigger a reboot. Terraform's `aws_instance` completion does not mean
  the node is ready to join the grid; allow extra settle time before phase-2.
- **User-data-driven FLEX bootstrap is not authoritatively documented by Infoblox.** Validate
  in a scratch grid before production use. The module does its best to collapse the manual
  CLI bootstrap into a single `#infoblox-config` render; if bootstrapping fails on a real
  grid, be prepared to SSH and complete the CLI steps per the Infoblox deploy PDF.

## Apply

```bash
# Phase-1 infra (this example)
cp backend.tf.example backend.tf            # edit bucket/key
cp terraform.tfvars.example terraform.tfvars # edit mgmt_ingress_cidrs
terraform init
terraform apply

# Phase-2: install the grid-wide FLEX activation license
cd ../../stacks/grid-objects
cp backend.tf.example backend.tf
cp providers.tf.example providers.tf
cp licenses.auto.tfvars.example licenses.auto.tfvars
# In licenses.auto.tfvars, uncomment the flex_grid_activation block and paste
# the license string from the Infoblox License Portal.
terraform init
terraform apply -parallelism=1
```

## Switching to static

Change nothing in the module catalog — use `examples/prod-ha-gm-plus-gmc/` instead. Do not
attempt to migrate a live FLEX grid to static (or vice versa) via Terraform; that requires
an Infoblox-supported runbook.
