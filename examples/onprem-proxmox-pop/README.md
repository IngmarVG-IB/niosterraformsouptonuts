# examples/onprem-proxmox-pop

Runnable env root for a full **Proxmox VE** POP — HA GM pair + GMC + DNS/DHCP
members + IB-V5005 reporting — wrapping [`modules/proxmox/pop`](../../modules/proxmox/pop/).
The hypervisor analog of [`examples/prod-ha-gm-plus-gmc`](../prod-ha-gm-plus-gmc/)
(AWS).

## One-time Proxmox prerequisites

Per the module README, do these once per host before the first apply:

1. Upload the vNIOS qcow2, `qm importdisk` it, and convert the VM to a template
   (its VM ID becomes `template_vm_id`).
2. Enable the **snippets** content type on `snippets_storage_pool`
   (Datacenter → Storage → Edit → Content → Snippets).
3. Create the MGMT / LAN1 / HA bridges (`bridge_mgmt` / `bridge_lan1` /
   `bridge_ha`) on the PVE node(s).
4. Create an API token for Terraform, and ensure SSH access for snippet upload.

## Apply

```bash
cp terraform.tfvars.example terraform.tfvars && $EDITOR terraform.tfvars
export TF_VAR_proxmox_api_token='terraform@pve!tf=xxxxxxxx-xxxx-....'
# optional remote state:
cp backend.tf.example backend.tf && $EDITOR backend.tf

terraform init
terraform apply
```

After apply, complete HA pairing in the NIOS GUI on `gm-a` (Grid → Grid
Properties → Ports and Addresses → HA) using
`terraform output -raw grid_shared_secret`.

## Outputs

`node_ips`, `vm_ids`, `gm_lan1_private_ip`, and the sensitive `admin_password`
/ `grid_shared_secret`.

## Notes

- Both HA GM peers land on `node_name_gm` for VRRP L2 adjacency; the GMC goes
  on `node_name_gmc`. See [`modules/proxmox/grid_node/README.md`](../../modules/proxmox/grid_node/README.md).
- This is phase-1 (infra). Install permanent licenses and grid objects with
  [`stacks/grid-objects`](../../stacks/grid-objects/) afterward.
- Migrating an existing grid onto Proxmox? See
  [`docs/platform-migration.md`](../../docs/platform-migration.md) and
  [`stacks/migration`](../../stacks/migration/).
