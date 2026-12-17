# niosterraformsouptonuts

[![ci](https://github.com/IngmarVG-IB/niosterraformsouptonuts/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/IngmarVG-IB/niosterraformsouptonuts/actions/workflows/ci.yml)

Soup-to-nuts Terraform for deploying **Infoblox NIOS 9.0.8+** grids across
cloud and hypervisor platforms. Common vNIOS / NIOS deployment best
practices are encoded as Terraform guardrails —
soft warnings via `check` blocks, hard fails via `lifecycle.precondition`.
All 11 platforms ship an implemented `grid_node` module conforming to a
shared contract. **AWS** is the reference implementation with the full
POP composite (HA pair, VPC, IAM, KMS, monitoring, Route 53, backup-to-S3);
**Proxmox** and **KVM** also ship a `pop` composite. The remaining 8
platforms ship the `grid_node` primitive — operators compose their own
POP topology.

This is a personal project. It is not affiliated with, endorsed by or supported
by Infoblox Inc. See [License](#license).

Beyond per-node provisioning, the repo includes a phase-2 WAPI stack for
grid-objects (licenses, backups, upgrade groups, MMDNS/DNSSEC guardrails),
a **Universal DDI integration stack**, a **platform-migration workflow**
(export a live grid to an editable template, provision a clean replacement,
carry data across via CSV — the redeploy-not-convert path for VMware→Proxmox
and similar moves), an **upgrade rehearsal** (a downscaled lab copy of a
production grid built from its backup, to run the upgrade on first), a grid-topology
validator that emits best-practice preconditions and warnings, and a
documentation set explaining the rationale behind each guardrail.

## Platform coverage

| Platform            | Status         | Module path                         |
|---------------------|----------------|-------------------------------------|
| AWS                 | **implemented** — full VPC / SGs / IAM / HA pair / KMS / bastion / backup_s3 / Route53 / monitoring / topology validator | `modules/aws/pop` (composite), `modules/aws/grid_node`, etc. |
| Proxmox VE          | **implemented** — grid_node + pop composite via `bpg/proxmox` | `modules/proxmox/pop`, `modules/proxmox/grid_node` |
| KVM / libvirt       | **implemented** — grid_node + pop composite via `dmacvicar/libvirt` | `modules/kvm/pop`, `modules/kvm/grid_node` |
| VMware ESXi         | **implemented** — grid_node via `hashicorp/vsphere` (clone-from-template, guestinfo cloud-init) | `modules/vmware/grid_node` |
| Azure               | **implemented** — grid_node via `hashicorp/azurerm` (marketplace / custom-image; HA via Managed Identity + floating secondary IP) | `modules/azure/grid_node` |
| GCP                 | **implemented** — grid_node via `hashicorp/google` (N4/N1 sizing; HA pair from NIOS 9.0.4 via a third NIC + alias-IP VIP and `gcp/ha_iam`; reporting from 9.2.0) | `modules/gcp/grid_node`, `modules/gcp/ha_iam` |
| OCI                 | **implemented** — grid_node + networking + pop composite + backup_oss via `oracle/oci` (VM.Standard3.Flex; dual-stack IPv4/IPv6; multi-segment LAN1; OCI OSS backup bucket + IAM) | `modules/oci/pop` (composite), `modules/oci/grid_node`, `modules/oci/networking`, `modules/oci/backup_oss` |
| Microsoft Hyper-V   | **implemented** — grid_node via `taliesins/hyperv` (Gen 2 VM, static memory, cidata ISO bootstrap) | `modules/hyperv/grid_node` |
| Nutanix AHV         | **implemented** — grid_node via `nutanix/nutanix` (Prism image clone + cloud-init) | `modules/nutanix/grid_node` |
| OpenStack           | **implemented** — grid_node via `terraform-provider-openstack/openstack` (boot-from-volume, config_drive) | `modules/openstack/grid_node` |
| Red Hat OpenShift (KubeVirt) | **implemented** — grid_node via `hashicorp/kubernetes` (VirtualMachine CRD + CDI DataVolume) | `modules/openshift/grid_node` |

All per-platform `grid_node` modules conform to the contract in
[`docs/grid_node_contract.md`](docs/grid_node_contract.md) — same variable
names, same outputs, same best-practice preconditions. To extend to a new
platform, drop a `grid_node/main.tf` against that provider and the
contract takes care of the rest.

## Why this exists

Standing up a production Infoblox Grid is a lot of moving parts — AMI /
qcow2 / VHDX image selection, temp-license bootstrap, HA topology
constraints (single-AZ on AWS; L2-adjacent on hypervisors), permanent-
license registration at support.infoblox.com (still a manual portal
step), per-POP state isolation, and dozens of vNIOS best-practice rules
that are well known but not trivial to encode.

This repo encodes them. Defaults are best-practice; every guardrail is a
variable with a sane default and documented deviation path. Soft warnings
via Terraform `check` blocks; hard fails via `lifecycle.precondition`.

## Phase split

| Phase | State | What it owns |
|-------|-------|-------------|
| 1 — infra | per-POP | Cloud / hypervisor resources: VMs, networking, IAM, security, storage. Brought up on `temp_license` for a 60-day runway. |
| 2 — grid-objects | per-POP (`stacks/grid-objects/`) | WAPI config: permanent licenses, network views, zones, networks, Scheduled Backup, upgrade groups, MMDNS/DNSSEC guardrails, EA bootstrap. |
| 3 — UDDI integration | per-grid (`stacks/uddi-integration/`) | Registers the NIOS grid with Infoblox Universal DDI via the Grid Connector WAPI. Optional phase. |

Phases have their own Terraform states so infra churn never touches
grid-object state and vice versa.

## Licensing model

- **BYOL is the default.** `temp_license` tokens in the `#infoblox-config`
  user-data give you a fully functional 60-day grid on day 1.
- **Permanent license registration is manual** at <https://support.infoblox.com/>
  (no public API). After phase-1 applies and the grid forms, run
  `scripts/collect-license-artifacts.sh` to harvest hardware IDs + LPC_UID,
  register at the portal, paste returned license strings into
  `stacks/grid-objects/licenses.auto.tfvars`, and run `terraform apply` on
  the phase-2 stack to install them via WAPI.
- **Expert path: Flex Grid Activation.** See
  [`examples/flex-grid/`](examples/flex-grid/) and
  [`docs/flex-licensing.md`](docs/flex-licensing.md). Static and FLEX
  cannot be mixed within a grid; default for new deployments is static.

Full walkthrough in [`docs/license-registration.md`](docs/license-registration.md).

## Best-practice topology (AWS showcase)

The showcase [`examples/prod-ha-gm-plus-gmc`](examples/prod-ha-gm-plus-gmc/)
(wrapping [`modules/aws/pop`](modules/aws/pop/)) deploys this topology in
a single AWS region across 3 AZs:

| Role       | Node       | Model      | AZ          | HA |
|------------|------------|------------|-------------|----|
| Grid Master (active/passive HA pair) | `gm-a`, `gm-b` | IB-V1516 | us-east-1a  | ✔  |
| Grid Master Candidate                | `gmc-a`   | IB-V1516 | us-east-1b  | —  |
| DNS/DHCP member                      | `mem-dns-a` | IB-V926 | us-east-1a  | —  |
| DNS/DHCP member                      | `mem-dns-b` | IB-V926 | us-east-1b  | —  |
| Reporting (IB-V5005 + 1000 GB data volume) | `rpt-a` | IB-V5005 | us-east-1c | — |

Deviate by editing `modules/aws/pop/nodes.tf` (or overriding the node list
from your env root), and toggling any of: `ami_source`,
`mgmt_access_mode` (`private` / `public_eip` / `bastion_ssm`),
`enable_vip_eip`, `enable_backup_s3`, `enable_kms_cmk`,
`enable_cw_alarms`, `enable_route53_internal`, `enable_nat_gateway`,
`transit_gateway_id`, `licensing_mode`.

See [`docs/node-list-schema.md`](docs/node-list-schema.md) for the node
variable contract and [`docs/reporting-deployment.md`](docs/reporting-deployment.md)
for reporting-specific caveats.

## Best-practice topology (Proxmox)

[`modules/proxmox/pop`](modules/proxmox/pop/) is the hypervisor analog —
HA GM pair + GMC + DNS/DHCP members + IB-V5005 reporting — built on
`bpg/proxmox`. Both HA GM peers share a Proxmox node for L2 adjacency
(Infoblox VRRP requires it); the GMC runs on a different node for fault
isolation. See the module README for the apply flow and the one-time
operator prerequisites (vNIOS template VM, snippets storage).

## Migrating an existing grid (VMware → Proxmox, and similar)

There is no in-place VM conversion for vNIOS — every platform move is a clean
**redeploy**. The migration workflow encodes that:

0. **Pre-flight (any-to-any):** [`examples/migration-preflight`](examples/migration-preflight/)
   (wrapping [`modules/migration_compat`](modules/migration_compat/)) checks a
   grid template against any target platform and **hard-fails with fixes** if
   the target can't host it (e.g. GCP reporting needs NIOS 9.2.0; Azure has no DHCP).
   Provider-free — `terraform plan`, no infra touched. See
   [docs/migration-compatibility.md](docs/migration-compatibility.md).
1. [`scripts/export-grid-template.sh`](scripts/export-grid-template.sh) reads a
   live source grid over WAPI and emits an editable
   [`grid-template.yaml`](docs/grid-template-schema.md).
2. Edit it (target placement, IPs — optionally a test IP first), then
   [`stacks/migration/`](stacks/migration/) provisions one clean vNIOS VM per
   member on the target (Proxmox today; source-swappable to any platform). It
   runs the compatibility gate first, so an apply can't build an incompatible
   topology.
3. [`scripts/export-grid-data.sh`](scripts/export-grid-data.sh) /
   [`import-grid-data.sh`](scripts/import-grid-data.sh) carry DNS/DHCP/IPAM data
   across via the NIOS CSV Job Manager.
4. Cut traffic over behind protocol-level redundancy; re-register licenses
   (new hardware IDs) via phase-2.

Full runbook: [docs/platform-migration.md](docs/platform-migration.md).
This mirrors how large VMware→Proxmox migrations are run in the field: migrate
the passive HA GM peer first, then the active, then members one-by-one.

## Rehearsing an upgrade on a lab copy of production

Run the upgrade on a copy of the grid before you run it on the grid. The
workflow needs one file, a Grid backup, and never contacts production. The lab
is downscaled: the Grid Master holds the whole production database, and a
handful of nodes join it (5 by default: one Grid Master Candidate and one
member of each kind), not one VM per production member.

0. [`scripts/lab-sanitize-backup.sh`](scripts/lab-sanitize-backup.sh) writes
   a copy of the backup without the Infoblox Portal join token. A lab restore is
   not a production restore: with the token, lab nodes running DNS Forwarding
   Proxy or NIOS Grid Connector show up in the production Portal account.
1. [`scripts/lab-template-from-backup.sh`](scripts/lab-template-from-backup.sh)
   reads the backup (through `tourniquet backup dump`) and writes a lab grid
   template: the sample of members, roles, models, the NIOS release, lab
   addresses.
2. [`stacks/upgrade-lab/`](stacks/upgrade-lab/) builds a lab Grid Master on an
   isolated network.
3. [`scripts/lab-restore-backup.sh`](scripts/lab-restore-backup.sh) restores the
   backup onto it (a forced restore that keeps the lab address) and gives the
   members their lab addresses.
4. `stacks/upgrade-lab` builds the sampled members; they join. The rest stay
   offline in the lab grid.
5. [Tourniquet](https://tourniquet.route2uddi.com) assesses the lab grid and
   runs the upgrade, with the pre-checks and the order it would use in
   production.

Full runbook, including what has and has not been run on real appliances:
[docs/upgrade-rehearsal.md](docs/upgrade-rehearsal.md).

## Operational reading

- [docs/platform-migration.md](docs/platform-migration.md) — redeploy-not-convert migration runbook (protocol-redundancy cutover, test-IP swap, CSV data reload, license re-registration).
- [docs/migration-compatibility.md](docs/migration-compatibility.md) — any-to-any platform capability matrix; which source→target combos are blocked and the fix for each.
- [docs/grid-template-schema.md](docs/grid-template-schema.md) — the `grid-template.yaml` manifest consumed by the migration workflow.
- [docs/dependency-security.md](docs/dependency-security.md) — provider supply-chain review: version ceilings, lock-file guidance, WAPI TLS.
- [docs/grid_node_contract.md](docs/grid_node_contract.md) — the shared variable contract across all per-platform `grid_node` modules.
- [docs/aws-ha-architecture.md](docs/aws-ha-architecture.md) — single-AZ HA on AWS + 2-vs-3 ENI reconciliation.
- [docs/cidr-planning.md](docs/cidr-planning.md) — non-overlapping CIDR allocation across POPs + `scripts/check-cidr-overlap.sh`.
- [docs/backup-automation.md](docs/backup-automation.md) — NIOS Scheduled Backup + SCP-to-S3 gateway pattern.
- [docs/upgrade-orchestration.md](docs/upgrade-orchestration.md) — upgrade groups (`upgradegroup`) managed from a variable, with auto-derivation from the phase-1 node list. Upgrades themselves run outside this repo.
- [docs/upgrade-rehearsal.md](docs/upgrade-rehearsal.md) — a downscaled lab copy of production from its backup, restored and upgraded with Tourniquet before the production change.
- [docs/scavenging.md](docs/scavenging.md) — DNS/DHCP scavenging best practices.
- [docs/management-interface-join.md](docs/management-interface-join.md) — MGMT-port WAPI join limitation + SSH workaround.
- [docs/dns-infrastructure-protection.md](docs/dns-infrastructure-protection.md) — vADP / DNS-IP licensing on AWS.
- [docs/anycast-dns.md](docs/anycast-dns.md) — anycast-on-AWS recipe (BGP + loopback) and why this repo doesn't module-ize it.
- [docs/uddi-integration.md](docs/uddi-integration.md) — Universal DDI integration architecture + WAPI field inventory.
- [docs/vdiscovery.md](docs/vdiscovery.md) — don't-fight-discovered-objects rule.
- [docs/bootstrap-userdata.md](docs/bootstrap-userdata.md) — `#infoblox-config` key reference.
- [docs/flex-licensing.md](docs/flex-licensing.md) — Flex Grid Activation (expert path).
- [docs/marketplace-subscription.md](docs/marketplace-subscription.md) — one-time AWS Marketplace accept.

## Repo layout

```
modules/
  aws/
    pop/              composite — the canonical production composition
    grid_node/        per-node AWS primitive
    grid_topology/    grid-wide validator (cloud-agnostic; reused by other pops)
    vpc/ security/ iam/ kms/ backup_s3/ monitoring/ route53_internal/ bastion_ssm/ ha_pair/
  proxmox/
    pop/              composite (HA GM + GMC + members + reporting)
    grid_node/        bpg/proxmox-backed VM
  kvm/
    pop/              composite (HA GM + GMC + members + reporting)
    grid_node/        dmacvicar/libvirt-backed domain
  vmware/
    grid_node/        hashicorp/vsphere-backed VM (clone + guestinfo)
  azure/
    grid_node/        hashicorp/azurerm-backed VM (marketplace / custom image)
  gcp/
    grid_node/        hashicorp/google-backed VM (2 NICs, no HA, no reporting)
  oci/
    pop/              composite — networking + all grid nodes for a POP
    grid_node/        oracle/oci-backed instance (VM.Standard3.Flex; dual-stack IPv6)
    networking/       VCN, multi-segment subnets, NSGs, route tables
    backup_oss/       OCI Object Storage backup bucket + IAM dynamic group
  hyperv/
    grid_node/        taliesins/hyperv-backed Gen 2 VM (cidata ISO bootstrap)
  nutanix/
    grid_node/        nutanix/nutanix-backed VM (Prism image clone)
  openstack/
    grid_node/        terraform-provider-openstack/openstack-backed instance (boot-from-volume)
  openshift/
    grid_node/        hashicorp/kubernetes-backed KubeVirt VirtualMachine CRD
  migration_compat/   any-to-any migration validator (capability matrix; provider-free)
envs/
  aws-pop-us-east-1/  real per-POP env root for us-east-1
  azure-pop-eastus/   stub root
  gcp-pop-us-central1/ stub root
  oci-pop-us-ashburn-1/ implemented root (multi-segment LAN1, IPv6, backup_oss)
stacks/
  grid-objects/       phase-2 WAPI stack (licenses, backups, upgrade groups, guardrails)
  uddi-integration/   phase-3 Universal DDI integration
  migration/          template-driven provisioning of a replacement grid (redeploy migration)
  upgrade-lab/        downscaled lab copy of a production grid from its backup, for an upgrade rehearsal
examples/
  prod-ha-gm-plus-gmc/ AWS showcase (wraps modules/aws/pop)
  onprem-proxmox-pop/  Proxmox showcase (wraps modules/proxmox/pop)
  lab-single-gm/       AWS lab POC (non-HA, single-AZ)
  flex-grid/           FLEX-licensing expert example
  multi-region/        pattern recipe for multi-POP grids
  migration-preflight/ any-to-any compatibility check (provider-free; terraform plan)
docs/                 22 operational guides (see Operational reading above)
scripts/
  bootstrap-tfstate.sh         one-time S3 + DynamoDB backend bootstrap
  collect-license-artifacts.sh WAPI harvest for support-portal registration
  check-cidr-overlap.sh        cross-POP overlap detection (Python ipaddress)
  join-member-via-mgmt-ssh.sh  SSH workaround for WAPI's LAN1-only grid-join
  export-grid-template.sh      snapshot a live grid → editable grid-template.yaml
  export-grid-data.sh          CSV export of DNS/DHCP/IPAM data (CSV Job Manager)
  import-grid-data.sh          CSV import into the replacement grid
  lab-sanitize-backup.sh       remove the Infoblox Portal join token from a Grid backup (lab restores only)
  lab-template-from-backup.sh  Grid backup → downscaled lab grid template (upgrade rehearsal)
  lab-restore-backup.sh        forced restore onto the lab Grid Master + lab fix-ups + Tourniquet inventory
```

## Quickstart (AWS)

```bash
# One-time per AWS account
scripts/bootstrap-tfstate.sh     # create the S3 bucket + DynamoDB lock table
# Subscribe to Infoblox NIOS BYOL in AWS Marketplace (click-through, once per account)
# See docs/marketplace-subscription.md

# Stand up a POP
cd examples/prod-ha-gm-plus-gmc   # or your env root under envs/
terraform init
terraform apply

# Harvest license artifacts once the grid has formed
ADMIN_PASSWORD=<pw> scripts/collect-license-artifacts.sh --gm-vip <vip> > licenses-todo.csv

# Register at support.infoblox.com, then install returned strings via WAPI
cd ../../stacks/grid-objects
cp licenses.auto.tfvars.example licenses.auto.tfvars
# edit licenses.auto.tfvars with portal-returned strings
terraform init
terraform apply -parallelism=1
```

## Quickstart (Proxmox)

```bash
# One-time per Proxmox host:
#   - Upload vNIOS qcow2; qm create + qm importdisk + qm template
#   - Enable "snippets" content type on the storage pool
# Then invoke modules/proxmox/pop from your own env root.
# See modules/proxmox/pop/README.md for the full flow + example caller.
```

## Prerequisites

- Terraform **≥ 1.6** (for `optional()` object attributes + native tests)
- Platform-specific tooling:
  - **AWS**: `aws` CLI, IAM/EC2/S3/DynamoDB/KMS/Route53/CloudWatch/SNS, Marketplace subscription
  - **Proxmox**: `bpg/proxmox` provider, admin API access, `jq`, SSH to PVE nodes for one-off `qm` commands
  - **KVM**: `dmacvicar/libvirt` provider, admin access to libvirt, qcow2 staged as a base volume
  - **VMware**: `hashicorp/vsphere` provider, vCenter API access, vNIOS OVA imported as a template VM
  - **Azure**: `hashicorp/azurerm` provider, subscription + resource group, Marketplace agreement accepted, user-assigned Managed Identity for HA
  - **GCP**: `hashicorp/google` provider, project with Marketplace listing enabled (or shared vNIOS image), service account
  - **OCI**: `oracle/oci` provider, compartment OCID, vNIOS qcow2 imported as a custom image
  - **Hyper-V**: `taliesins/hyperv` provider, WinRM to the Hyper-V host, vNIOS VHDX imported; operator-built cidata.iso for first-boot config
  - **Nutanix AHV**: `nutanix/nutanix` provider, Prism access, vNIOS qcow2 registered in image service
  - **OpenStack**: `terraform-provider-openstack/openstack` provider, Keystone credentials, vNIOS qcow2 in Glance, pre-created Nova flavors and SSD Cinder volume type
  - **OpenShift/KubeVirt**: `hashicorp/kubernetes` provider, CNV operator installed, vNIOS qcow2 in a source PVC, Multus/OVN-K NADs for each interface
- Infoblox support-portal login for license registration (all platforms)
- `gh` CLI only if you're mirroring this repo

## Status

- **AWS**: reference implementation; full POP composite + submodules (VPC, IAM, KMS, monitoring, Route 53, backup-to-S3, bastion, HA pair, topology validator); production-ready.
- **Proxmox, KVM**: full POP composite (HA GM + GMC + members + reporting); production-ready pending the one-time vNIOS template VM / base volume prep documented in each module's README.
- **VMware, Azure, GCP, OCI, Hyper-V, Nutanix AHV, OpenStack, OpenShift/KubeVirt**: `grid_node` implemented to the same contract as AWS. Operators compose their own POP and complete the documented one-shot prerequisites (OVA / Marketplace subscription / qcow2 import / custom image / source PVC / flavor + volume type creation).
- **Phase-2 grid-objects**: WAPI-driven; additive-only destroy (destroying the phase-2 state does NOT unregister licenses / upgrade groups / backups from the live grid — see the stack's README).
- **Phase-3 UDDI integration**: scaffolding with documented WAPI field inventory; operator supplies the Terraform provider source (see `stacks/uddi-integration/providers.tf.example`).

## Key references

- [Infoblox vNIOS AWS Installation Guide (PDF)](https://docs.infoblox.com/download/attachments/15433781/Installation_Guide_for_vNIOS_for_AWS.pdf?download=true)
- [Managing Licenses — NIOS 9.0](https://docs.infoblox.com/space/nios90/280667194)
- [AWS Marketplace — Infoblox NIOS BYOL](https://aws.amazon.com/marketplace/pp/prodview-jsmupkq6ul6gm)
- [vNIOS for Proxmox X6 Series specs](https://docs.infoblox.com/space/vniosspec/1857781969/vNIOS+for+Proxmox+X6+Series)
- [vNIOS for KVM X6 Series specs](https://docs.infoblox.com/space/vniosspec/1488552080/vNIOS+for+KVM+X6+Series)
- [infobloxopen/infoblox Terraform provider](https://registry.terraform.io/providers/infobloxopen/infoblox/latest)

## License

Apache License 2.0, copyright 2026 Ingmar Van Glabbeek. See [`LICENSE`](LICENSE)
and [`NOTICE`](NOTICE). Infoblox, NIOS and Universal DDI are trademarks of
Infoblox Inc. and are used only to describe what this code deploys. The code is
provided as is, without warranty or support.
