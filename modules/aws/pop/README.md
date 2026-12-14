# modules/aws/pop

Composite module that assembles a full Infoblox NIOS POP on AWS:

- VPC + subnets + optional TGW attachment
- Security groups
- IAM + optional KMS CMK
- HA Grid Master pair (single AZ per Infoblox requirement)
- A declarative list of standalone nodes (GMC, members, reporting) iterated via `for_each`
- Optional bastion, backup S3 bucket, CloudWatch alarms, Route53 private zone
- Grid-topology validator that emits best-practice preconditions + check warnings

This is the real production composition. Both `envs/aws-pop-us-east-1/` and
`examples/prod-ha-gm-plus-gmc/` consume it; don't call the child modules
(`modules/aws/vpc`, `modules/aws/ha_pair`, etc.) directly from an env root
unless you're deliberately breaking out of the POP pattern.

## Inputs

See `variables.tf`. The only required variable is `mgmt_ingress_cidrs` — everything
else has a defensible default.

## Outputs

See `outputs.tf`. Sensitive values (`_admin_password`, `_grid_shared_secret`) are
flagged `sensitive = true`; they exist so the env root can re-export them.

## Node list

The `local.nodes` list in `nodes.tf` is the declarative topology: HA GM pair +
GMC + two DNS/DHCP members + reporting. Edit this file to change the POP shape;
if you want a radically different topology, fork the module rather than
hollowing out the list.

## GM HA pair formation

Both GM nodes boot standalone, and `terraform apply` then forms the pair over WAPI from
the local host (`ha_formation = "wapi"`, default). That host needs HTTPS reach to the
nodes and the VIP, and an explicit TLS choice (`wapi_ca_cert_file` or
`wapi_tls_insecure = true`). `enable_cloud_api_endpoints` (default true) adds the EC2
and, in us-east-1, IAM interface endpoints that NIOS cloud HA needs. See
[docs/aws-ha-architecture.md](../../../docs/aws-ha-architecture.md).

Known gap: the standalone members (`gmc-a`, `mem-dns-*`, `rpt-a`) still join through the
cloud-init `gridmaster` block, pointed at the GM VIP. That join needs the GM's final
shared secret and a member object to exist on the GM when the member first boots.
Neither is guaranteed while everything launches in parallel. If a member does not show
up, pre-create its member object on the GM and call `grid?_function=join` on the
member, or use `scripts/join-member-via-mgmt-ssh.sh`.
