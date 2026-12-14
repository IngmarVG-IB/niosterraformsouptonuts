# modules/gcp/grid_node

Contract-compliant grid_node for **Google Cloud Platform**. Deploys a
vNIOS VM on an n2-standard / n2-highmem instance (model-derived), wires
two NICs (MGMT + LAN1 — **no HA NIC**, NIOS HA is unsupported on GCP),
and delivers `#infoblox-config` via `metadata.user-data`.

Pairs with `docs/grid_node_contract.md` — same required inputs and
outputs as AWS / Proxmox / KVM / VMware / OCI / Azure.

## One-shot prerequisites

1. **Subscribe to the Infoblox NIOS Marketplace listing** in your GCP
   project (Cloud Marketplace → search "Infoblox NIOS" → Enable).
   Alternatively, Infoblox shares a private GCE image — copy it into a
   project-shared family. Pass the resulting self-link as `var.image`.
2. **VPC + two subnets** in the target region. LAN1 carries DNS/DHCP
   traffic; MGMT carries the GUI / SSH.
3. **Service account** with minimal scopes (logging + monitoring by
   default). Operator grants anything else that NIOS needs per their
   operational model.

## What this module provisions

- `google_compute_instance` on n2-standard / n2-highmem (sized per model).
- Two `network_interface` blocks — nic0 = MGMT, nic1 = LAN1.
- Optional ephemeral public IP on MGMT (`enable_mgmt_public_ip`); default
  false — use IAP or a bastion.
- pd-ssd boot disk (overridable to pd-balanced / hyperdisk-balanced /
  hyperdisk-extreme).
- `#infoblox-config` rendered via `yamlencode`, passed as
  `metadata.user-data` (kebab-case, required by GCE cloud-init).
- Minimal labels matching the contract (`nios-pop`, `nios-role`,
  `nios-model`, etc.) — normalized to GCE's lowercase / underscore rules.

## What this module does NOT provision

- **The VPC, subnets, firewall rules** — operator-managed.
- **The service account and IAM bindings** — out of scope; pass email in.
- **The Marketplace subscription / image** — one-shot operator setup.
- **HA / VIP / floating IP** — not supported by NIOS on GCP. Resilience
  strategy on GCP is independent members across zones fronted by GCLB or
  a DNS-level load balancer.
- **Reporting** — not supported on GCP; `var.role` validation rejects it.

## Hard blocks (GCP-specific)

The module refuses to plan when any of these are true:

| Input | Rejected value | Why |
|-------|----------------|-----|
| `role` | `"reporting"` | Reporting (IB-V5005) is not supported on GCP. |
| `ha_enabled` | `true` | NIOS HA not supported on GCP — no VRRP, no cloud-HA API path. |
| `enable_dhcp_for_gcp_clients` | `true` | Platform DHCP behavior blocks this; use on-prem DHCP relays instead. |

## Best-practice enforcement

| Practice | Enforcement |
|----------|-------------|
| SSD storage | `disk_type` validation — pd-ssd / pd-balanced / hyperdisk-* only. |
| Two NICs only | Module has no HA NIC — impossible by construction. |
| No NIOS HA | `ha_enabled` validation — rejects `true`. |
| No GCE-client DHCP | `enable_dhcp_for_gcp_clients` validation — rejects `true`. |
| No anycast DNS | Documented in `docs/anycast-dns.md` (no module-side enforcement). |
| Captive Portal dedicated | Precondition. |
| FLEX + DNS-IP incompatible | Precondition. |
| NTP configured | `check` block. |

## Usage

```hcl
module "mem_dns_a" {
  source = "../../modules/gcp/grid_node"

  name           = "mem-dns-a"
  pop_name       = "ucentral1"
  role           = "member"
  services       = ["dns"]
  model          = "IB-V1516"
  licensing_mode = "static"

  project = "my-infoblox-project"
  zone    = "us-central1-a"
  image   = "projects/my-project/global/images/family/nios-9-0"

  mgmt_subnet = google_compute_subnetwork.mgmt.self_link
  data_subnet = google_compute_subnetwork.data.self_link

  mgmt_network_tags = ["nios-mgmt"]
  lan1_network_tags = ["nios-lan1"]

  service_account_email = google_service_account.nios.email

  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
  gridmaster_ip_addr = "10.20.0.10"
}
```

## References

- [vNIOS for GCP](https://docs.infoblox.com/space/vniosgcp)
- [`docs/anycast-dns.md`](../../../docs/anycast-dns.md) — why GCP anycast isn't module-ized
- [`docs/grid_node_contract.md`](../../../docs/grid_node_contract.md)
