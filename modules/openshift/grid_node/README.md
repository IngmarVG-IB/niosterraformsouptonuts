# modules/openshift/grid_node

Contract-compliant grid_node for **Red Hat OpenShift via KubeVirt**
(OpenShift Virtualization). Deploys vNIOS as a VirtualMachine CRD with
Multus/OVN-K network attachments, a CDI-cloned root DataVolume, and
`cloudInitNoCloud` user-data delivery for `#infoblox-config`.

Pairs with `docs/grid_node_contract.md` — same required inputs and outputs
as AWS / VMware / Proxmox / KVM / OCI / Azure / GCP.

## One-shot prerequisites

1. **Install OpenShift Virtualization** (CNV operator) on the cluster.
2. **Upload the vNIOS qcow2 into a source PVC** in the target namespace:

   ```bash
   virtctl image-upload pvc nios-9-0-8-source \
     --image-path=nios-9.0.8.qcow2 \
     --size=50Gi \
     --access-mode=ReadOnlyMany \
     --storage-class=ocs-storagecluster-ceph-rbd \
     --namespace=<namespace>
   ```

   Pass the PVC name as `var.image_pvc`.

3. **NetworkAttachmentDefinitions**: create NADs for MGMT / LAN1 / optional
   HA in the target namespace (or cluster-scoped). These must be
   Multus-compatible bridge / OVN-K secondary-network definitions.

4. **StorageClass**: must support CDI cloning (CSI with clone capability).

5. **Node labels** (optional): label a pool of worker nodes for NIOS
   isolation and pass matchers via `var.node_selector`/`var.tolerations`.

## What this module provisions

- `DataVolume` for the root disk, cloned via CDI from the source PVC and
  resized to the per-model default.
- Optional `DataVolume` for the reporting data disk (blank, 1000 GiB on
  IB-V5005 / 500 GiB on other reporting roles).
- `VirtualMachine` (kubevirt.io/v1) with `runStrategy: Always`:
  - CPU sockets = model's vCPU count, 1 core per socket, 1 thread.
  - Memory guest = model's RAM; also reflected in `resources.requests`.
  - 2–3 virtio `bridge` interfaces bound to the supplied NADs.
  - `cloudInitNoCloud` volume with the rendered `#infoblox-config`.
  - Optional `nodeSelector` + `tolerations` for node pinning.

## What this module does NOT provision

- **CNV operator / OpenShift Virtualization** — cluster-admin level.
- **Source PVC with vNIOS image** — operator one-shot.
- **NADs / multus configs** — operator-managed.
- **Namespace / RBAC** — operator-managed.
- **VirtualMachineInstance status watching** — KubeVirt creates the VMI
  asynchronously; IPs surface in `.status.interfaces` post-apply.

## Best-practice enforcement (incl. Hybrid Multi-Cloud note)

| Practice | Enforcement |
|----------|-------------|
| VM (not bare pod) | Using KubeVirt's `VirtualMachine` CRD. |
| SSD storage | Operator-declared via `storage_class`; this module does not introspect. |
| CPU / memory requests set | Mirrored into `resources.requests`. |
| Same-L2 HA only | Operator wires the HA NAD; multi-cluster HA is documented as unsupported. |
| Dedicated nodes | Optional `nodeSelector` + `tolerations`. |
| Reporting never on GM | Precondition. |
| Captive Portal dedicated | Precondition. |
| FLEX + DNS-IP incompatible | Precondition. |
| IB-V5005 for reporting | Precondition. |
| NTP configured | `check` block. |

## Usage

```hcl
module "mem_dns_a" {
  source = "../../modules/openshift/grid_node"

  name           = "mem-dns-a"
  pop_name       = "ocp1"
  role           = "member"
  services       = ["dns"]
  model          = "IB-V1516"
  licensing_mode = "static"

  namespace          = "infoblox-nios"
  image_pvc          = "nios-9-0-8-source"
  storage_class      = "ocs-storagecluster-ceph-rbd"
  storage_access_mode = "ReadWriteMany"

  network_mgmt_nad = "nios-mgmt"
  network_lan1_nad = "nios-lan1"

  node_selector = { "infoblox.com/nios-worker" = "true" }
  tolerations = [{
    key      = "infoblox.com/nios-worker"
    operator = "Equal"
    value    = "true"
    effect   = "NoSchedule"
  }]

  gridmaster_ip_addr = "10.20.0.10"
  admin_password     = var.admin_password
  grid_shared_secret = var.grid_shared_secret
}
```

## References

- [KubeVirt / OpenShift Virtualization](https://kubevirt.io/)
- [`docs/grid_node_contract.md`](../../../docs/grid_node_contract.md)
