# envs/azure-pop-eastus (STUB)

Placeholder per-POP Terraform root for **Azure East US**.

See `../../modules/azure/grid_node/README.md` for the TODO checklist. When ready, mirror
`../aws-pop-us-east-1/`:

- `backend.tf` — azurerm backend with a storage account + container
- `providers.tf` — `azurerm` with `features {}` block
- `main.tf` — resource group, vnet, NSGs, LB for HA, managed identity, module.grid_node
- `variables.tf`, `terraform.tfvars.example`
