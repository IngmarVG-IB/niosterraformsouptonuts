# envs/oci-pop-us-ashburn-1 (STUB)

Placeholder per-POP Terraform root for **OCI us-ashburn-1**.

See `../../modules/oci/grid_node/README.md` for the TODO checklist. When ready, mirror
`../aws-pop-us-east-1/`:

- `backend.tf` — OCI Object Storage backend (via S3-compatibility)
- `providers.tf` — `oracle/oci` provider with tenancy_ocid, user_ocid, region
- `main.tf` — VCN, security lists, dynamic groups + IAM, module.grid_node
- `variables.tf`, `terraform.tfvars.example`
