# stacks/uddi-integration

> **Not working yet.** The WAPI calls below target `grid:cloudapi`, which is the
> Cloud Network Automation API setting, not the Infoblox Portal / UDDI join, and the
> status poll uses `cloudapi:cloudstatistics`, which does not exist. On NIOS the
> Portal join is set on the `grid` object: `csp_api_config` and `csp_grid_setting`
> (WAPI 2.12/2.13), renamed `infoblox_portal_api_config` and
> `infoblox_portal_grid_setting` on 9.2 (WAPI 2.15). Since phase-2 now stops on WAPI
> errors, applying this stack fails at the first call instead of appearing to work.
> Checked against NIOS 9.2.0; the rewrite needs an Infoblox Portal tenant to test.

Phase-3 stack: connects the NIOS grid (stood up in phase-1, configured in
phase-2) to **Infoblox Universal DDI (UDDI)** for unified cloud DDI
management. After this stack applies, NIOS objects show up in the UDDI
tenant and UDDI policies can be pushed back to NIOS.

State lives in its own S3 key, isolated from phase-1 and phase-2 so a
misconfigured UDDI link doesn't churn infra or grid objects.

## What this stack does

1. **Enables the NIOS Grid Connector service** on the grid via WAPI.
   This is what tells NIOS "register yourself with UDDI at this CSP endpoint,
   using this API key."
2. **Creates the matching UDDI tenant objects** (via the UDDI Terraform
   provider): service instance registering the grid, auth policies scoping
   what UDDI can read/write, optional filters limiting which views/zones
   sync.
3. **Validates post-join reachability** via a WAPI read against NIOS
   `grid:cloudapi` / `cloudapi:cloudstatistics` to confirm the connector
   is in the "Connected" state.

Steps 1 and 3 run via WAPI + `null_resource + curl`; step 2 uses the UDDI
Terraform provider (operator fills in the provider source — see
`providers.tf.example`).

## Prerequisites

- Phase-1 (an `envs/aws-pop-*/`) applied; the grid is up.
- Phase-2 (`stacks/grid-objects/`) applied; static licensing finalized
  (or FLEX activation installed).
- A **UDDI customer account** with a generated **User API Key** (Admin →
  API Keys in the UDDI console).
- **Network reachability** from the grid's MGMT (or LAN1, depending on
  your grid's outbound proxy settings) to the UDDI CSP API endpoint over
  TCP 443.
- **NIOS Grid Connector license** — a grid-wide entitlement bundled with
  most UDDI subscriptions but verify with your Infoblox account team.

## Apply flow

```bash
# 1. Copy templates
cp backend.tf.example backend.tf            # edit bucket/key
cp providers.tf.example providers.tf        # fill in the UDDI provider source
cp terraform.tfvars.example terraform.tfvars # fill in api_key_secret_arn and tenant_id

# 2. Export env vars for the NIOS WAPI calls (same pattern as phase-2)
export NIOS_GM_URL=https://<gm-vip>
export NIOS_USER=admin
export NIOS_PASSWORD=<password>

# 3. Apply serialized (NIOS WAPI serializes at the grid lock; UDDI is fine
#    with parallel but the phase-2 convention stays)
terraform init
terraform apply -parallelism=1
```

## What is NOT automated here

- **Acquiring the UDDI API key.** Portal-driven, one-click from the
  UDDI console. No API for key issuance.
- **Network path establishment.** If the grid can't reach the UDDI CSP
  endpoint, neither Terraform nor NIOS will paper over it. Verify
  connectivity from the MGMT interface before applying.
- **Per-view / per-zone sync filters.** The scaffolding supports passing
  a `sync_scope` variable listing which views/zones UDDI should see, but
  the authoritative mapping is ultimately a UDDI-side decision (and may
  change after initial join).

## Caveats

- **Additive-only teardown.** Like phase-2, this stack uses null_resource
  for the WAPI calls — `terraform destroy` does NOT un-register the grid
  from UDDI. To fully decouple, disable the Grid Connector service via the
  NIOS UI (Grid → Grid Manager → Cloud Services → disable) AFTER
  destroying this stack.
- **API key rotation.** The key lives in AWS Secrets Manager (ARN passed
  as a variable) so Terraform never sees the plaintext. Rotate via the
  UDDI console → write the new value into the secret → re-run
  `terraform apply` to re-bind (the null_resource triggers on the secret's
  version ID, not the plaintext).
- **Split-brain during migration.** If you're moving from a direct-managed
  NIOS grid to UDDI-managed, plan a maintenance window. The Grid Connector
  enablement briefly causes WAPI writes from both sides until the UDDI
  source-of-truth settles.

## Related

- `docs/uddi-integration.md` — architecture + provider contract.
- `docs/vdiscovery.md` — UDDI populates IPAM via vDiscovery on AWS/Azure/GCP;
  read before enabling UDDI on a grid that already has vDiscovery tasks.
