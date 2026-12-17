# modules/gcp/ha_iam

IAM for a vNIOS HA pair on GCP (NIOS 9.0.4+). Creates one **custom** role
with the permissions NIOS needs, a service account for both HA nodes, and a
project-level binding.

The vNIOS for GCP docs say HA formation works only with a custom role:
predefined roles such as Compute Instance Admin fail NIOS's permission
check. Keep anything else the service account needs in the same role
(`extra_permissions`) rather than adding a second binding.

| Permission | Used for |
|------------|----------|
| `compute.instances.get`, `compute.instances.list`, `compute.subnetworks.use`, `compute.addresses.use` | NIOS validates the HA setup |
| `iam.roles.get`, `resourcemanager.projects.getIamPolicy` | NIOS checks its own permissions |
| `compute.instances.updateNetworkInterface` | Moving the VIP alias IP to the surviving node on failover |

```hcl
module "gcp_ha_iam" {
  source  = "../../modules/gcp/ha_iam"
  project = "my-infoblox-project"
}
# module.gcp_ha_iam.service_account_email -> service_account_email on both nodes,
# with service_account_scopes = ["https://www.googleapis.com/auth/cloud-platform"].
```

To use an existing service account, set `service_account_id = ""` and
`existing_service_account_email`.
