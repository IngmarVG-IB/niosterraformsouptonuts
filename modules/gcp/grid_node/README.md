# modules/gcp/grid_node

Contract-compliant grid_node for **Google Cloud Platform**. Deploys a
vNIOS VM sized from the vNIOS for GCP spec tables, wires nic0 = MGMT and
nic1 = LAN1 (plus nic2 = HA for an HA pair), and delivers
`#infoblox-config` via `metadata.user-data`.

Pairs with `docs/grid_node_contract.md` — same required inputs and
outputs as AWS / Proxmox / KVM / VMware / OCI / Azure.

## One-shot prerequisites

1. **Subscribe to the Infoblox NIOS Marketplace listing** in your GCP
   project (Cloud Marketplace → search "Infoblox NIOS" → Enable).
   Alternatively, Infoblox shares a private GCE image — copy it into a
   project-shared family. Pass the resulting self-link as `var.image`.
   N4 machine types need a **gVNIC-enabled image** (guest OS feature
   `GVNIC`).
2. **VPCs and subnets** in the target region. LAN1 carries DNS/DHCP
   traffic; MGMT carries the GUI / SSH. For an HA pair, GCP allows one NIC
   per VPC, so MGMT, LAN1 and HA each need a subnet in **their own VPC**,
   with VPC peering between the LAN1 and HA VPCs.
3. **Service account.** Minimal scopes (logging + monitoring) by default.
   An HA pair needs the `cloud-platform` scope and the custom role from
   [`modules/gcp/ha_iam`](../ha_iam) (see below).
4. **Firewall rules** (operator-managed): TCP 22 / 443 from your admin
   prefix, UDP 53, UDP 1194 + 2114 for grid traffic, TCP 8787 for the API
   proxy, UDP 802 (VRRP) between HA peers, and egress to the Google APIs
   for HA failover. HA also needs a DNS resolver in Grid Properties that
   resolves the Google APIs (`169.254.169.254` if `metadata.google.internal`
   doesn't resolve).

## What this module provisions

- `google_compute_instance`, sized per model (table below).
- nic0 = MGMT, nic1 = LAN1, and nic2 = HA when `ha_enabled`.
- The HA VIP as a `/32` alias IP on node 1's HA NIC
  (`ha_vip_floats_here = true`, optional fixed `ha_vip_address`). NIOS moves
  the alias to the surviving node on failover, so the module ignores later
  changes to it.
- A reporting data disk on `role = "reporting"` (1000 GB on IB-V5005 by
  default, 250 GB minimum).
- Boot disk: 500 GB, Hyperdisk Balanced on N4 / SSD persistent disk on N1.
- gVNIC on N4, VirtIO on N1 (override with `nic_type`).
- Optional ephemeral public IP on MGMT (`enable_mgmt_public_ip`); default
  false — use IAP or a bastion.
- `#infoblox-config` rendered via `yamlencode`, passed as
  `metadata.user-data` (kebab-case, required by GCE cloud-init).
- Minimal labels matching the contract (`nios-pop`, `nios-role`,
  `nios-model`, etc.) — normalized to GCE's lowercase / underscore rules.

## What this module does NOT provision

- **The VPCs, subnets, peering and firewall rules** — operator-managed.
- **The service account and IAM** — pass the email in; for HA, use
  [`modules/gcp/ha_iam`](../ha_iam).
- **The Marketplace subscription / image** — one-shot operator setup.
- **HA formation in NIOS** — the module builds the infrastructure; join the
  pair in Grid Manager or over WAPI after both nodes boot.

## Sizing

From the vNIOS for GCP X6 and X5 spec tables. X6 models get the "Medium" N4
shape on NIOS 9.0.7+ and their N1 shape before 9.0.7; X5 and CP models only
have N1 shapes. `nios_version` (default `9.0.8`) picks the column.

| Model | NIOS 9.0.7+ | Before 9.0.7 |
|-------|-------------|--------------|
| IB-V926 | n4-standard-8 | n1-highmem-8 |
| IB-V1516 | n4-standard-16 | n1-highmem-16 |
| IB-V1526 | n4-highmem-16 | n1-highmem-16 |
| IB-V2326 | n4-standard-32 | n1-highmem-32 |
| IB-V4126 | n4-standard-80 | n1-highmem-64 |
| IB-V5005 (reporting, 9.2.0+) | n4-highmem-16 | n1-highmem-16 |
| IB-V825 / 1425 / 2225 / 4015 / 4025 | — | n1-highmem-2 / 4 / 8 / 16 / 16 |
| CP-V805 / 1405 / 2205 | — | n1-highmem-2 / 4 / 8 |

IB-V5005 sizing is user-defined in the spec; 16 vCPU / 128 GB matches the
other platforms in this repo. Any other model needs `machine_type_override`.

> **Changed in Dec 2026.** Earlier versions of this module used N2 machine
> types (not on Infoblox's GCP support list), pd-ssd on every shape, and
> 250 GB boot disks. Planning an existing instance against this version
> changes the machine type and the boot disk type, and a boot disk type
> change replaces the VM. Pin `machine_type_override`, `disk_type =
> "pd-ssd"`, `nic_type = "VIRTIO_NET"` and `disk_size_gb` to keep an
> existing node as it is.

## HA pair (NIOS 9.0.4+)

```hcl
module "gcp_ha_iam" {
  source  = "../../modules/gcp/ha_iam"
  project = "my-infoblox-project"
}

module "gm_a" {
  source = "../../modules/gcp/grid_node"
  # ... common inputs as in Usage below ...
  name               = "gm-a"
  role               = "gm"
  ha_enabled         = true
  ha_vip_floats_here = true            # node 1 only: carries the VIP
  ha_vip_address     = "10.30.0.10"    # optional; empty = GCP picks one
  ha_subnet          = google_compute_subnetwork.ha.self_link
  ha_network_tags    = ["nios-ha"]

  service_account_email  = module.gcp_ha_iam.service_account_email
  service_account_scopes = ["https://www.googleapis.com/auth/cloud-platform"]
}

module "gm_b" {
  source = "../../modules/gcp/grid_node"
  # ... same as gm_a, in the same zone, but:
  name               = "gm-b"
  ha_vip_floats_here = false
}
```

Form the pair in NIOS after both nodes boot, as in the "Adding an HA
Member" and "Configuring an HA Member Deployed on Public Cloud" topics.
Both nodes must share one service account bound to a **custom** role; NIOS
fails HA formation on predefined Google roles. HA on GCP is IPv4 only.
Unlike AWS, there's no automated formation script for GCP yet.

## Reporting (NIOS 9.2.0+)

Set `role = "reporting"`, `model = "IB-V5005"`, `nios_version = "9.2.0"`
(or later) and `gridmaster_ip_addr`. The module attaches a separate data
disk (`reporting_data_volume_gb`, default 1000) and renders the
`nios IB-V5005 reporting` temp license. Reporting members aren't HA pairs.

## Hard blocks (GCP-specific)

| Input | Rejected value | Why |
|-------|----------------|-----|
| `ha_enabled` | `true` on NIOS < 9.0.4, without `ha_subnet`, without the `cloud-platform` scope, or with two NICs in one VPC | GCP cloud-HA requirements. |
| `role` | `"reporting"` on NIOS < 9.2.0, or without IB-V5005 / `gridmaster_ip_addr` | Reporting on GCP landed in 9.2.0. |
| `machine_type` | N4 on NIOS < 9.0.7, or N4 with a non-Hyperdisk disk / non-gVNIC NIC | N4 support and N4 platform limits. |
| `reporting_data_volume_gb` | 1–249 | Docs minimum is 250 GB. |
| `enable_dhcp_for_gcp_clients` | `true` | Platform DHCP behavior blocks this; use on-prem DHCP relays instead. |

## Best-practice enforcement

| Practice | Enforcement |
|----------|-------------|
| SSD storage | `disk_type` validation — pd-ssd / pd-balanced / hyperdisk-* only. |
| Documented shapes | Model → machine type map; unknown models need `machine_type_override`. |
| HA prerequisites | Preconditions (version, three VPCs, scope); IAM via `modules/gcp/ha_iam`. |
| VIP survives failover | `ignore_changes` on the HA NIC alias IP. |
| No GCE-client DHCP | `enable_dhcp_for_gcp_clients` validation — rejects `true`. |
| No anycast DNS | Documented in `docs/anycast-dns.md` (no module-side enforcement). |
| Captive Portal dedicated | Precondition. |
| FLEX + DNS-IP incompatible | Precondition. |
| NTP configured | `check` block. |

## Known issues

- **DNS Cache Acceleration on 9.2.0** — NIOS-110655: enabling it on vNIOS
  for Google Cloud running 9.2.0 can cause instability and reboots. Leave
  it off on 9.2.0.
- **Custom hostnames** — vNIOS doesn't support the GCE custom hostname
  feature; the module doesn't set one.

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

## Tests

```bash
terraform -chdir=modules/gcp/grid_node init && terraform -chdir=modules/gcp/grid_node test
```

Plan-only with a mocked `google` provider: sizing, HA (NICs, VIP, three-VPC
and scope checks) and reporting.

## References

- [vNIOS for GCP](https://docs.infoblox.com/space/vniosgcp)
- [Deploying a vNIOS for Google Cloud Instance with HA](https://docs.infoblox.com/space/vniosgcp/639434755)
- [Prerequisites (HA permissions, firewall ports)](https://docs.infoblox.com/space/vniosgcp/35786159)
- [vNIOS Reporting Appliance on Google Cloud](https://docs.infoblox.com/space/vniosgcp/3115483143)
- [vNIOS for GCP X6](https://docs.infoblox.com/space/vniosspec/1488748597) / [X5](https://docs.infoblox.com/space/vniosspec/1488650431) specs
- [`docs/anycast-dns.md`](../../../docs/anycast-dns.md) — why GCP anycast isn't module-ized
- [`docs/grid_node_contract.md`](../../../docs/grid_node_contract.md)
