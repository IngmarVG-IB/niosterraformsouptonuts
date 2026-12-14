# Universal DDI (UDDI) integration

Connecting an on-prem or cloud NIOS grid to **Infoblox Universal DDI** for
unified DDI management. This page covers the moving parts; the actual
deployment lives in `stacks/uddi-integration/`.

## What UDDI does

UDDI is Infoblox's cloud-native DDI platform. It consumes the NIOS grid as
a managed service, presenting DNS/DHCP/IPAM objects in a centralized UDDI
console. Depending on the bidirectional-sync flag, it can also push policy
back down to NIOS (zones, networks, DHCP ranges, etc.).

Key capability the integration unlocks for this repo's users:

- **Cross-cloud visibility** — every POP's NIOS grid shows up in one UDDI
  view, so operators don't have to keep N separate Grid Manager tabs open.
- **vDiscovery on cloud platforms** — UDDI runs its own AWS / Azure / GCP
  discovery, populating IPAM from cloud-side truth. NIOS still owns its
  traditional vDiscovery tasks; read `docs/vdiscovery.md` before enabling
  UDDI on a grid that already has vDiscovery, to avoid duplicate or
  fighting object writes.
- **Unified policy authoring** — with bidirectional sync on, operators edit
  zones in UDDI and the NIOS grid picks up the change.

## Architecture

```
  ┌──────────────────────────┐       HTTPS / API-key        ┌─────────────────────┐
  │ NIOS Grid Master (VIP)   │ ◀───────────────────────────▶│ UDDI CSP tenant API │
  │   + Grid Connector svc   │     (grid-outbound only)     │                     │
  └──────────────────────────┘                               └─────────────────────┘
             ▲                                                        ▲
             │ WAPI (grid:cloudapi)                                    │ UDDI Terraform
             │                                                         │ provider
  ┌──────────┴─────────────────────────────────────────────────────────┴────────┐
  │                       stacks/uddi-integration/                              │
  │                                                                             │
  │   null_resource.grid_connector_enable    (WAPI via $NIOS_GM_URL)            │
  │   terraform_data.preflight               (validates inputs + secret)        │
  │   null_resource.connector_status_poll    (WAPI cloudapi:cloudstatistics)    │
  │   (operator-supplied UDDI provider resources: tenant bindings, scopes)      │
  └─────────────────────────────────────────────────────────────────────────────┘
```

All state for the link lives in ONE phase-3 Terraform state, isolated from
phase-1 (infra) and phase-2 (grid objects) so a misconfigured UDDI binding
can't churn EC2 or grid-wide WAPI config.

## Provider source

The UDDI Terraform provider's registry path has moved across product
releases. Rather than hardcode a source + version that may age out, this
repo leaves it operator-supplied in `providers.tf.example`. Fill in:

```hcl
terraform {
  required_providers {
    uddi = {
      source  = "<current-UDDI-provider-source-per-your-Infoblox-team>"
      version = "<minimum-version>"
    }
  }
}
```

When your account team publishes an updated pinning, update
`providers.tf` and re-init.

## API key handling

UDDI auth is **User API Key** only (no OAuth, no SSO pass-through for the
API surface). Generate in the UDDI console under **Admin → API Keys**,
then store in **AWS Secrets Manager**:

```bash
aws secretsmanager create-secret \
  --name nios/uddi/api-key \
  --description "UDDI User API Key for <grid>" \
  --secret-string '<raw-key-value>'
```

Pass the ARN into the stack via `uddi_api_key_secret_arn`. The Terraform
run reads the secret's `secret_string` via `data
"aws_secretsmanager_secret_version"` — **plaintext never lands in state**.

Rotation: write a new version into the secret (`aws secretsmanager
put-secret-value ... --secret-string <new-key>`), then re-run
`terraform apply`. The `null_resource` triggers key on the secret version
ID, not the plaintext, so re-apply detects the rotation and re-PUTs the
NIOS Grid Connector config.

## WAPI field inventory

The NIOS-side WAPI endpoint is **`grid:cloudapi`** in 9.0.8+. Field names
the stack writes (operator-verifiable against your NIOS version):

| WAPI field             | Source                          |
|------------------------|---------------------------------|
| `enabled`              | literal `true`                   |
| `csp_url`              | `var.uddi_csp_url`               |
| `tenant_id`            | `var.uddi_tenant_id`             |
| `api_key`              | Secrets Manager secret string   |
| `display_name`         | `var.grid_display_name` (optional) |
| `bidirectional_sync`   | `var.enable_bidirectional_sync` |
| `sync_filter`          | derived from `var.sync_scope`   |

If your NIOS version's `grid:cloudapi` uses different field names, override
the endpoint and/or body shape via env var (`IB_CONNECTOR_ENDPOINT`) and a
small patch to `main.tf`. The stack is deliberately WAPI-loose so minor
renaming across point releases doesn't require provider updates.

## Operational caveats

### 1. Additive-only teardown

Like phase-2, this stack uses `null_resource + curl` for the WAPI writes.
`terraform destroy` does NOT unregister the grid from UDDI. To cleanly
decommission:

1. `terraform destroy` this stack (removes state; NIOS config untouched).
2. NIOS UI → **Grid → Grid Manager → Cloud Services → UDDI Connector →
   Disable + Remove**.
3. UDDI console → **Admin → Connected Grids → Unregister**.

### 2. vDiscovery ordering

If the grid has existing NIOS vDiscovery tasks (AWS / Azure / GCP) and you
enable UDDI's own cloud discovery, the two will fight over ownership of
discovered host records. Pick one. If UDDI is the new source of truth,
disable NIOS-side vDiscovery tasks before enabling UDDI's equivalents —
not after. See `docs/vdiscovery.md`.

### 3. Start read-only

`enable_bidirectional_sync = false` on first apply. Let UDDI see NIOS for
a week, validate the inventory matches expectations, then flip the flag.
Bidirectional write from day 1 on a large grid is how you end up with
duplicate zones and sideways policy drift.

### 4. Network path

The Grid Master must reach `uddi_csp_url` over TCP 443 from its **MGMT**
or **LAN1** interface (whichever your grid uses for outbound DNS-adjacent
traffic — follow your existing proxy / VPC endpoint pattern). If the grid
is in a private subnet with no NAT, use a VPC interface endpoint pointing
at the UDDI CSP or a corporate egress proxy. The status-poll null_resource
will time out if reachability is broken.

### 5. Multi-grid tenancies

One UDDI tenant can register multiple NIOS grids. Each gets its own
phase-3 Terraform state with a distinct `grid_display_name`. The `tenant_id`
is shared; the API key can be shared (single service account) or distinct
per grid (cleaner audit trail — recommended).

## Not automated

- **UDDI API key issuance** — portal-only, no programmatic endpoint.
- **Network path establishment** — the stack assumes reachability.
- **Grid-side license check** — the NIOS Grid Connector license must be
  present. Install via the phase-2 member_license / pool_license path.
- **UDDI tenant user / RBAC setup** — UDDI-side operation, out of scope
  for this repo.

## Related

- `stacks/uddi-integration/README.md` — the stack's apply flow.
- `docs/vdiscovery.md` — discovered-object ownership; the "state vs
  discovery" principle this integration follows.
