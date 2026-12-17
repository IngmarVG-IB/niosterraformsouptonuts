# grid_node module contract

A single variable contract all per-cloud `grid_node` modules must satisfy.
`modules/aws/grid_node` is the reference implementation; every other
cloud's `grid_node` stub (`gcp`, `azure`, `oci`, `vmware`, `hyperv`, `kvm`,
`openstack`, `nutanix`, `proxmox`, `openshift`) must present the same
variable names and semantics so that `modules/aws/pop`-style composites can
port across clouds by only swapping the source path.

## Required inputs (all clouds)

| Variable              | Type          | Purpose                                              | AWS default |
|-----------------------|---------------|------------------------------------------------------|-------------|
| `name`                | string        | Unique node name within the POP                      | (required)  |
| `pop_name`            | string        | POP identifier, used as name/tag prefix              | (required)  |
| `role`                | string enum   | `gm`/`gmc`/`member`/`reporting`/`captive_portal`     | (required)  |
| `services`            | list(string)  | Logical services tag list                            | `[]`        |
| `model`               | string        | vNIOS model (IB-V926, IB-V1516, IB-V5005, …)         | (required)  |
| `licensing_mode`      | string enum   | `static`/`flex`/`flex_msp`                           | `static`    |
| `ha_enabled`          | bool          | HA pair membership                                   | `false`     |
| `admin_password`      | string `sensitive` | Initial admin password                          | (required)  |
| `grid_shared_secret`  | string `sensitive` | Grid join token                                 | `""`        |
| `gridmaster_ip_addr`  | string        | GM address for a cloud-init join at first boot; empty = boot standalone (the GM, or a node that joins later over WAPI such as both AWS HA peers) | `""`        |
| `temp_licenses`       | list(string)  | Explicit override of the auto-derived token set      | `[]`        |
| `grid_join_interface` | string enum   | `lan1`/`mgmt` — member's GM-join interface → `gridmaster.join_intf` (NIOS 8.1+) | `lan1` |
| `tags`                | map(string)   | Additional tags/labels                               | `{}`        |

## Required outputs (all clouds)

| Output              | Type   | Meaning                                                   |
|---------------------|--------|-----------------------------------------------------------|
| `instance_id`       | string | Cloud / hypervisor instance identifier                    |
| `lan1_private_ip`   | string | Primary LAN1 IP (used as the `gridmaster_ip_addr` of downstream members) |
| `ha_private_ip`     | string | HA interface IP, or `""` when `ha_enabled = false`        |
| `vip_private_ip`    | string | Floating VIP on HA-enabled active peers, or `""`          |

## Cloud-specific extensions (allowed, not required)

Each cloud can add platform-specific inputs for resources that don't exist
on other clouds. These must NOT appear in the contract above:

- **AWS** — `ami_source`, `nios_version_prefix`, `private_ami_id`,
  `instance_type_override`, `kms_key_id`, `metadata_http_tokens`,
  `enable_route53_sync`, `allow_user_data_replacement`,
  `confirm_ntp_out_of_band`, `ebs_size_gb`, `ebs_type`, `reporting_data_volume_gb`,
  `mgmt_subnet_id` / `data_subnet_id`, `mgmt_sg_ids` / `lan1_sg_ids` / `ha_sg_ids`,
  `iam_instance_profile`, `ha_vip_floats_here`, `grid_master_certificate`, `ntp_servers`, `az`.
- **VMware** (implemented) — `datacenter`, `cluster`, `resource_pool`
  (optional), `folder` (optional), `datastore`, `datastore_is_ssd`,
  `template_vm_name`, `network_mgmt`/`network_lan1`/`network_ha`,
  `adapter_type` (vmxnet3 default), `mgmt_ipv4_cidr`/`mgmt_ipv4_gateway`,
  `lan1_ipv4_cidr`/`lan1_ipv4_gateway`, `ha_ipv4_cidr`, `disk_size_gb`,
  `reporting_data_volume_gb`, `thin_provisioned`, `cpu_reservation_enforced`,
  `cpu_mhz_per_vcpu`, `memory_reservation_enforced`, `hardware_version`,
  `ntp_servers`, `confirm_ntp_out_of_band`, `grid_master_certificate`.
  vSphere connection is set on the provider, not the module.
- **Hyper-V** (implemented) — `hyperv_host`, `base_vhdx_path`, `vm_path`,
  `switch_mgmt`/`switch_lan1`/`switch_ha`/`switch_lan2`, `disk_size_gb`,
  `reporting_data_volume_gb`, `disable_dynamic_memory`,
  `acknowledge_dynamic_memory_enabled`, `gm_role_allowed`,
  `cidata_iso_path`, `user_data_output_path`, `ntp_servers`,
  `confirm_ntp_out_of_band`, `grid_master_certificate`.
- **KVM** (implemented) — `storage_pool`, `storage_pool_is_ssd`,
  `base_volume_id`, `network_mgmt`/`network_lan1`/`network_ha`,
  `bridge_mode` (network | bridge), `mac_mgmt`/`mac_lan1`/`mac_ha`,
  `mgmt_ipv4_cidr`/`mgmt_ipv4_gateway`,
  `lan1_ipv4_cidr`/`lan1_ipv4_gateway`, `ha_ipv4_cidr`,
  `disk_size_gb`, `reporting_data_volume_gb`, `memory_backing`
  (default | locked | hugepages), `cpu_mode` (host-passthrough |
  host-model | custom) + `cpu_model`, `ntp_servers`,
  `confirm_ntp_out_of_band`, `grid_master_certificate`.
  `libvirt_uri` is set on the provider (not the module), so it's not in
  the variable list.
- **OpenStack** (implemented) — `availability_zone`, `flavor_name`,
  `flavor_map`, `image_name`, `volume_type`, `volume_type_must_be_ssd`,
  `disk_size_gb`, `reporting_data_volume_gb`,
  `network_mgmt`/`network_lan1`/`network_ha`,
  `mgmt_security_groups`/`lan1_security_groups`/`ha_security_groups`,
  `port_security_on_data_nics`, `ntp_servers`, `confirm_ntp_out_of_band`,
  `grid_master_certificate`.
- **GCP** (implemented) — `project`, `zone`, `machine_type_override`,
  `mgmt_subnet`, `data_subnet`, `mgmt_network_tags`/`lan1_network_tags`,
  `enable_mgmt_public_ip`, `enable_ip_forwarding`, `disk_size_gb`,
  `disk_type`, `nic_type`, `image`, `service_account_email`,
  `service_account_scopes`, `ntp_servers`, `confirm_ntp_out_of_band`,
  `grid_master_certificate`, `nios_version`, `ha_subnet`, `ha_network_tags`,
  `ha_vip_floats_here`, `ha_vip_address`, `reporting_data_volume_gb`.
  HA needs NIOS 9.0.4+, three VPCs and the cloud-platform scope; reporting
  needs NIOS 9.2.0+. Hard-block: `enable_dhcp_for_gcp_clients` (rejects true).
- **Azure** (implemented) — `location`, `resource_group_name`,
  `availability_zone`/`availability_set_id` (mutually exclusive),
  `vm_size_override`, `disk_size_gb`, `disk_storage_account_type`,
  `reporting_data_volume_gb`, `image_source` (marketplace|custom_image),
  `marketplace_publisher`/`marketplace_offer`/`marketplace_sku`/`marketplace_version`,
  `custom_image_id`, `mgmt_subnet_id`/`data_subnet_id`,
  `mgmt_nsg_id`/`lan1_nsg_id`/`ha_nsg_id`, `enable_accelerated_networking`,
  `user_assigned_identity_ids`, `ha_vip_floats_here`, `admin_username`,
  `ntp_servers`, `confirm_ntp_out_of_band`, `grid_master_certificate`.
  Hard-blocks: `enable_dhcp` (rejects true).
- **OCI** (implemented) — `compartment_ocid`, `availability_domain`,
  `fault_domain`, `shape_override`, `ocpus_override`, `memory_gbs_override`,
  `boot_volume_size_gbs`, `boot_volume_vpus_per_gb`,
  `reporting_data_volume_gb`, `image_ocid`,
  `mgmt_subnet_ocid`/`data_subnet_ocid`,
  `mgmt_nsg_ocids`/`lan1_nsg_ocids`/`ha_nsg_ocids`, `ha_vip_floats_here`,
  `ntp_servers`, `confirm_ntp_out_of_band`, `grid_master_certificate`.
- **Nutanix AHV** (implemented) — `cluster_name`, `image_name`,
  `subnet_mgmt`/`subnet_lan1`/`subnet_ha`, `disk_size_gb`,
  `reporting_data_volume_gb`, `ntp_servers`, `confirm_ntp_out_of_band`,
  `grid_master_certificate`.
- **Proxmox** (implemented) — `node_name`, `vm_id` (optional),
  `storage_pool`, `snippets_storage_pool`, `storage_pool_is_ssd`,
  `bridge_mgmt`/`bridge_lan1`/`bridge_ha`,
  `vlan_mgmt`/`vlan_lan1`/`vlan_ha`,
  `mgmt_ipv4_cidr`/`mgmt_ipv4_gateway`,
  `lan1_ipv4_cidr`/`lan1_ipv4_gateway`, `ha_ipv4_cidr`,
  `disk_size_gb`, `reporting_data_volume_gb`,
  `multiqueue`, `disable_proxmox_firewall_on_data`,
  `enable_proxmox_firewall_on_mgmt`, `cpu_type`, `numa_enabled`,
  `cpu_affinity_numa_node`, `ntp_servers`, `confirm_ntp_out_of_band`,
  `grid_master_certificate`.
- **OpenShift / KubeVirt** (implemented) — `namespace`, `image_pvc`,
  `storage_class`, `storage_access_mode`,
  `network_mgmt_nad`/`network_lan1_nad`/`network_ha_nad`,
  `disk_size_gb`, `reporting_data_volume_gb`, `node_selector`,
  `tolerations`, `ntp_servers`, `confirm_ntp_out_of_band`,
  `grid_master_certificate`.

### Spec-aligned `#infoblox-config` fields

Added to track the vNIOS cloud-init (`#infoblox-config`) field reference in
the Infoblox vNIOS installation guides:

- **`grid_join_interface`** (contract-level, all modules) — `lan1` (default) or
  `mgmt`; renders `gridmaster.join_intf`. Lets a member join over the MGMT port at
  first boot (NIOS 8.1+). See [`management-interface-join.md`](management-interface-join.md).
- **`ssh_authorized_keys`** (AWS only) — `list(string)`; renders
  `ssh_authorized_keys` for passwordless admin login (AWS, NIOS 8.6.1+).
- **`lan1_vlan_id`** (VMware / KVM / Proxmox — the modules that render a `lan1`
  block in user-data) — NIOS-level VLAN tag; renders `lan1.v4_vlan_id` (NIOS 8.4+).
  Use this *or* hypervisor NIC VLAN tagging (`vlan_lan1`), not both.

Deliberately not modeled yet: `lan2` (needs a 4th NIC wired per platform), IPv6
address fields in user-data (needs per-platform NIC v6 assignment), `mac` (mixed
SR-IOV/virtio; forces a reboot), and `payg` (internal automation only).

## Contract-level best-practice guards (across all clouds)

Every cloud module should emit a precondition / check for:

1. **Reporting role is not the GM** — `role == "reporting"` requires
   `gridmaster_ip_addr != ""` (reporting members NEVER run standalone).
2. **Captive-portal role is dedicated** — no `dns`/`dhcp`/`rpz` in
   `services` when `role == "captive_portal"`.
3. **FLEX + DNS-IP incompatible** — `licensing_mode ∈ {flex, flex_msp}`
   with `sw_tp` or `tp_sub` in `temp_licenses` fails (cloud-specific if
   DNS-IP is supported on that platform at all).
4. **IMDSv1 for NIOS < 9.1** — applies only to clouds with an IMDS
   equivalent (AWS). 9.1.0 documents IMDSv2 for AWS HA pairs only.
5. **ARM instance warn** — AWS only today; Azure Dpsv5 ARM and GCP Tau-T2A
   families should add the same soft-warn when the stubs are filled in.

The AWS `grid_node` implements all of these. Cloud stubs that become real
implementations must port them.

## Rationale

Without a shared contract, `modules/aws/pop`-style composites can't be
ported to another cloud without rewriting every module-call block. The
contract keeps the `source = "../grid_node"` substitution mechanical.

This doc is authoritative. If a cloud stub drifts, open a PR to either
align the stub or — when the drift is legitimately cloud-specific (e.g.,
GCP has no HA) — extend this table with the exception and a one-line
justification.

## Related

- `modules/aws/grid_node/variables.tf` — reference implementation.
