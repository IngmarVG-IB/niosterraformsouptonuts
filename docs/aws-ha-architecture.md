# AWS HA architecture for Infoblox NIOS 9.0.x

Infoblox cloud-HA on AWS is **single-AZ** and uses the EC2 API — not VRRP routing, not Lambda —
to move a floating VIP between the two peers on failover.

## Topology

```
             ┌────────────────── AZ-1 ──────────────────┐
             │                                          │
  MGMT subnet│   ┌──────────┐        ┌──────────┐       │
  (eth0)     │   │ node-A   │        │ node-B   │       │
             │   │  MGMT    │        │  MGMT    │       │
             │   │   eth0   │        │   eth0   │       │
             │   └────┬─────┘        └────┬─────┘       │
             │        │                   │             │
  data subnet│   ┌────┴─────┐        ┌────┴─────┐       │
  (eth1+eth2)│   │ LAN1 eth1│        │ LAN1 eth1│       │
             │   │ HA   eth2│<─VRRP─>│ HA   eth2│       │
             │   │    +VIP* │        │          │       │
             │   └──────────┘        └──────────┘       │
             └──────────────────────────────────────────┘

  *VIP is a secondary private IP on node-A's HA ENI at bootstrap.
   On failover, NIOS calls ec2:UnassignPrivateIpAddresses on A's ENI
   and ec2:AssignPrivateIpAddresses on B's ENI. If enable_vip_eip=true,
   the EIP follows via ec2:Associate/DisassociateAddress.

  GMC (Grid Master Candidate) sits in AZ-2 for multi-AZ resilience —
  the HA pair itself stays in AZ-1 because Infoblox does not support
  HA across AZs.
```

## Why single-AZ

NIOS HA was designed around VRRP on a shared L2 segment. On AWS, the only way to simulate a
shared L2 is a single subnet — and a subnet is bound to one AZ. Crossing AZs breaks the VRRP
VM-to-VM contract that the HA peers rely on for coordination (UDP 802 between the two HA ENIs).

## Why GMC in another AZ

An AZ failure still takes out the HA pair entirely. The **Grid Master Candidate** is the
DR mechanism: it holds a replicated copy of the Grid database and can be promoted to GM
manually after the primary AZ is declared dead. Place the GMC in a **different AZ from the HA
pair** so a single AZ outage can't eat both.

## Bootstrap sequence (what `terraform apply` does)

1. VPC, subnets (2 tiers per AZ: mgmt + data), IGW/NAT, Route53 private zone.
2. SGs (mgmt, lan1, ha). The HA SG carries everything addressed to the VIP:
   443 / 22 from the operator CIDRs, grid VPN 1194/2114 from members, VRRP 802
   between peers, and DNS/DHCP for HA member pairs.
3. IAM role + instance profile with the minimum cloud-HA policy attached (not inline).
4. KMS CMK (optional) for EBS encryption.
5. Per node: 2 or 3 ENIs → EBS → EC2 with rendered `#infoblox-config` user-data.

### 2-vs-3 ENI reconciliation

Two authoritative docs say two different things about vNIOS on AWS ENI counts,
and they are not actually in conflict — they describe different deployment
modes:

| Source                                 | What it says                | Mode              |
|----------------------------------------|-----------------------------|-------------------|
| AWS vNIOS Installation Guide (03/2026) | "Exactly two ENIs required" | **Non-HA**        |
| AWS vNIOS HA "About Deploying"         | "Additional HA ENI required"| **HA pair (9.0.4+)** |

Terraform behavior in this repo:

- `ha_enabled = false` → `grid_node` creates **2 ENIs**: `eth0 = MGMT`,
  `eth1 = LAN1`.
- `ha_enabled = true` → `grid_node` creates **3 ENIs**: `eth0 = MGMT`,
  `eth1 = LAN1`, `eth2 = HA` (where the floating VIP lives as a secondary
  private IP on the active peer).

Both the 2-ENI rule (non-HA) and the 3-ENI HA layout are correct — the
Installation Guide's stricter "no additional interfaces" phrasing predates
the HA feature going GA on AWS. If you read the two side by side, the
Installation Guide applies only to the simple case; the HA guide overrides
it when the feature is in use.
6. Node-A HA ENI gets an extra secondary IP = the floating VIP. Both HA ENIs
   ignore address changes after creation, so a failover causes no drift.
7. (Optional) EIP associated to that secondary IP.
8. With `ha_formation = "wapi"` (default): the HA formation below.

## HA formation (what `terraform apply` does after the instances launch)

Both nodes boot **standalone**: neither gets a cloud-init `gridmaster` block.
`terraform_data.ha_formation` in `modules/aws/ha_pair` then runs
`modules/aws/ha_pair/scripts/form-ha.sh` on the host running `terraform apply`.
The sequence below was measured on vNIOS 9.0.8 on AWS:

1. Wait for WAPI on node-A's LAN1 address. A freshly launched node took
   about 13.5 to 16 minutes to answer.
2. `PUT grid` on node-A: the grid shared secret (write-only field `secret`)
   and `dns_resolver_setting {resolvers: [<VPC CIDR base + 2>]}`.
3. `PUT member/<GM>` with `enable_ha: true`, `router_id`, `ha_on_cloud: true`,
   `ha_cloud_platform: "AWS"`, `vip_setting {address: VIP, subnet_mask,
   gateway}`, `node_info[]` (for each node: `lan_ha_port_setting {mgmt_lan:
   <LAN1>, ha_ip_address: <HA ENI IP>, ha_cloud_attribute: <HA ENI ID>}`),
   plus `use_dns_resolver_setting: true` and the same `dns_resolver_setting`
   on the member.
   NIOS checks the instance role against the IAM API when this is saved.
   Right after the resolver change it returned HTTP 400 "Unable to resolve
   the cloud endpoint for validation", and the same PUT worked 64 to 106 s
   later. The script retries every 15 s for up to 5 minutes.
4. NIOS restarts into HA mode. WAPI answered on the VIP about 207 s after
   the PUT.
5. On node-B's own LAN1 WAPI:
   `POST grid/<ref>?_function=join {grid_name, master: <VIP>, shared_secret}`.
   The pair reported ACTIVE/PASSIVE with both nodes `NODE_STATUS` WORKING
   about 255 s later. The script waits for that.

For `role = "member"` pairs, step 2 is skipped (the GM already has the secret).
Step 3 becomes `POST member` on the GM (`gridmaster_ip_addr`) with the same
fields plus `host_name`, `config_addr_type: "IPV4"` and `platform: "VNIOS"`,
and both nodes join against the GM.

Why not the cloud-init join: node-B would have to find the final shared
secret on the GM at its first boot, along with an HA member object that
already lists it. With both nodes launching in parallel, nothing
guarantees that.

Why the DNS resolver matters: NIOS resolves `ec2.<region>.amazonaws.com` and
`iam.amazonaws.com` through its own resolver. Once a cloud-HA pair exists,
**every** grid PUT, even `{"name": ...}`, fails with HTTP 400 "DNS resolver
cannot be deleted/disabled. A DNS resolver must be configured either at the
Grid level or member level for Cloud HA" unless the HA member also has a
member-level resolver. The formation sets both levels. `ha_pair` defaults the
resolver to the VPC's AmazonProvidedDNS (`dns_resolvers` overrides it).

The data subnets have no internet route unless `enable_nat_gateway = true`.
`modules/aws/pop` therefore adds interface endpoints with private DNS in the
GM pair's AZ (`enable_cloud_api_endpoints`, default true):
`com.amazonaws.<region>.ec2`, plus `com.amazonaws.iam` in us-east-1, the only
region that offers it. Outside us-east-1, NIOS needs an egress path to
`iam.amazonaws.com` (NAT or a proxy). The POP raises a plan-time warning if
it has none.

### Requirements on the host running `terraform apply`

- `bash`, `curl` 7.76 or newer (`--fail-with-body`), and `jq`.
- HTTPS (TCP 443) reach to both nodes' LAN1 addresses and the VIP: VPN, Direct
  Connect, or run Terraform inside the VPC. That host's address must be in
  `mgmt_ingress_cidrs`. With `mgmt_access_mode = "bastion_ssm"` and no network
  path, use `ha_formation = "manual"` and run the script from the bastion
  (it reads the same environment variables; see its header).
- TLS: the calls verify certificates by default. A fresh vNIOS has only a
  self-signed certificate (CN `www.infoblox.com`, no IP SAN), so plan fails
  until you either set `wapi_ca_cert_file` to a bundle that validates the
  node certificates or set `wapi_tls_insecure = true` explicitly for this
  one-time bootstrap on a private network.
- Credentials are passed to curl on stdin (`curl --config -`). Request bodies
  that carry the shared secret go through a mode-600 temp file. Nothing
  secret appears in argv.

Terraform hides local-exec output when sensitive values are involved, so
progress goes to `nios-ha-<pop>-<pair>.log` in the root module directory
(`ha_formation_log_file`, gitignored, no secrets). Run `tail -f` on it during
apply.

The formation runs once, when the pair is created or either instance is
replaced. It is idempotent: if the VIP already answers, it skips the HA save,
and it only joins nodes that are not yet WORKING. For an existing pair that
was set up by hand, the first apply after upgrading just checks it and
finishes.

### Manual formation (`ha_formation = "manual"`)

Both nodes still boot standalone. Run the five steps above yourself, either
as the WAPI calls shown or as the equivalent Grid Manager settings. The
simplest way is to run `modules/aws/ha_pair/scripts/form-ha.sh` by hand from
a host that can reach the nodes, for example the bastion. It takes the
environment variables listed in its header. Pass the passwords through the
environment, not on the command line.

After this, `stacks/grid-objects` can do the rest (zones, DHCP ranges,
permanent-license install) via WAPI.

## Failover test

```bash
# Stop node-A. NIOS on node-B detects the peer failure and calls EC2 to move the VIP.
aws ec2 stop-instances --instance-ids <node_a_instance_id>

# Monitor:
aws ec2 describe-network-interfaces --network-interface-ids <node_b_ha_eni_id> \
  --query 'NetworkInterfaces[0].PrivateIpAddresses'
# The VIP secondary IP should appear on node-B's HA ENI.
```

A controlled alternative is a forced failover over WAPI on the VIP:
`POST member/<ref>?_function=member_admin_operation {"operation": "FORCE_FAILOVER"}`.

Plan for about **90 s** of Grid Manager / WAPI outage on the VIP. Measured with a
forced failover on vNIOS 9.0.8 on AWS:

| After the trigger | Observed |
|---|---|
| ~6 s | VIP moved to node-B's HA ENI (EC2 API) |
| ~53 s | TCP 443 on the VIP unreachable for this long |
| ~81 s | WAPI on the VIP answering again, no intervention |
| ~3 min 20 s | NIOS starts serving a **new self-signed certificate** on the VIP |

After a failover:

- Clients that pin the certificate must re-pin once the new certificate appears,
  about 3 minutes after the failover, not right away.
- The VIP's SSH host key becomes the new ACTIVE node's key.
- `terraform plan` shows no changes: the HA ENIs ignore address changes, and the
  `vip_private_ip` output was captured at creation.

Stopping node-A, as above, adds the time node-B takes to declare its peer dead.
That case was not measured here.

> **NIOS 9.2.0 known issue NIOS-113149:** if HA nodes are stopped from the EC2
> console (or `aws ec2 stop-instances`) and started again after the HA member has
> joined the grid, the pair may not recover. Grid Manager shows the member as HA
> Broken/Offline, with one node in an error state at the emergency prompt. The
> workaround is one more reboot of the affected node. On 9.2.0, prefer the WAPI
> `FORCE_FAILOVER` test above to an EC2 stop/start. A separate 9.2.0 issue,
> NIOS-112813, shows "Required roles are missing" on AWS HA after an upgrade
> when ruleset 16 is set to manual update.

## Multi-region resilience

For multi-region, stand up an additional POP with a second GMC in the secondary region. Cross-
region HA is not supported — failover is GMC promotion (a deliberate human action), not an
automatic VRRP flip.
