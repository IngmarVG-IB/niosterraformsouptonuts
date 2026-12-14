# modules/aws/grid_node

One vNIOS EC2 instance: MGMT (eth0) and LAN1 (eth1) ENIs, plus an HA (eth2) ENI
when `ha_enabled = true`. The root volume is encrypted, and the `#infoblox-config`
user data is rendered with `yamlencode`. Usually called through `modules/aws/ha_pair`
or `modules/aws/pop`, not directly. Inputs are in `variables.tf`, outputs in
`outputs.tf`, and the user-data keys are in
[docs/bootstrap-userdata.md](../../../docs/bootstrap-userdata.md).

Defaults worth knowing:

- Root volume: 500 GB. The NIOS 9.x Marketplace images ship a 500 GB root snapshot,
  and EC2 cannot launch a smaller root volume from it, so smaller values fail at plan.
- `ami_source`: `byol` (product code `3mxm4sgum7uvec7luih8suh79`) or `payg`
  (`2i7vmq8kv70docrnvkyks5rwj`). A precondition rejects an image from the wrong
  listing.
- `remote_console_enabled`: false. SSH to vNIOS on AWS is key-only and goes to the
  LAN1 address.
- No cloud-init join unless `gridmaster_ip_addr` is set.

## Secrets in user data and state

NIOS cloud-init takes the initial admin password as plain text in user data
(`default_admin_password`). Members that join through cloud-init also carry the grid
shared secret (`gridmaster.token`). `admin_password`, `grid_shared_secret` and
`grid_master_certificate` are `sensitive = true`, which keeps them out of plan output
and logs. They still end up in two places:

1. **EC2 user data.** Anyone with `ec2:DescribeInstanceAttribute` on the instance
   can read it in clear text, and so can any process on the instance that reads the
   metadata service (IMDS; NIOS 9.0.x needs IMDSv1).
2. **Terraform state and plan files.** The AWS provider keeps only a SHA-1 hash of
   `user_data` on `aws_instance`. But wherever the password comes from a resource
   it is stored in clear text: `random_password` in `modules/aws/pop`, or a
   Secrets Manager / SSM data source in your root. Saved plan files (`-out`) also
   contain the full user data.

Cloud-init has no way around this. Mitigate it:

- Keep state in an encrypted backend with tight access.
  `scripts/bootstrap-tfstate.sh` creates an S3 bucket with versioning, default
  encryption (SSE-S3) and public access blocked. Switch it to SSE-KMS with a key
  that only the deploy role can use, and limit the bucket policy to that role. Do
  not keep state on laptops or in git.
- Limit `ec2:DescribeInstanceAttribute` (and console access to user data) to the
  people who would hold the admin password anyway.
- **Rotate the admin password after first boot**, in Grid Manager or with WAPI
  `PUT adminuser/<ref> {"password": ...}`. Rotate the grid shared secret too
  (`PUT grid/<ref> {"secret": ...}`) once all members have joined. After rotation,
  the values in user data and state are stale. They no longer unlock anything, but
  treat them as compromised.
- Do not change `admin_password` in Terraform to rotate it. `user_data` drift is
  ignored by default. With `allow_user_data_replacement = true`, the change would
  replace the instance.
