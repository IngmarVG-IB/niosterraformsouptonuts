# envs/gcp-pop-us-central1 (STUB)

Placeholder per-POP Terraform root for **GCP us-central1**.

See `../../modules/gcp/grid_node/README.md` for the TODO checklist. When ready, mirror the
layout of `../aws-pop-us-east-1/`:

- `backend.tf` — GCS backend (state bucket + optional state locking via GCS object versioning)
- `providers.tf` — `google` provider pinned
- `main.tf` — module composition (VPC, firewalls, SA, module.grid_node instances)
- `variables.tf`, `terraform.tfvars.example`
