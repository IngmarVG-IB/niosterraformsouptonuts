# envs/aws-pop-us-east-1

Per-POP Terraform root for the **us-east-1** home region. One state, one POP.

This root is a thin wrapper that re-uses the module composition from
`examples/prod-ha-gm-plus-gmc` but pins its own remote backend and variable values.

## Apply

```bash
# One-time per account:
../../scripts/bootstrap-tfstate.sh

# Copy and edit:
cp backend.tf.example backend.tf
cp terraform.tfvars.example terraform.tfvars
# Edit both files — especially mgmt_ingress_cidrs.

terraform init
terraform apply
```

See the top-level [README.md](../../README.md) for the full flow (license registration, phase-2
grid-objects stack).
