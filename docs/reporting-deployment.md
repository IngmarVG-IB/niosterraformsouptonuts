# Deploying the Infoblox reporting appliance (IB-V5005)

This repo treats **IB-V5005** as the default model for `role == "reporting"` because it is
Infoblox's purpose-built reporting appliance. Deviating (e.g. running reporting on a general-
purpose IB-V2326) triggers a Terraform **precondition failure** that blocks the apply —
set `instance_type_override` explicitly to acknowledge and proceed.

The sections below are the caveats every operator should read **before** rolling out a
reporting node.

## What Terraform does for a reporting node

When a `nodes[]` entry has `role = "reporting"` and `model = "IB-V5005"`:

- EC2 instance launches on **r5.4xlarge** (16 vCPU, 128 GiB RAM, EBS-optimized) by default. Override
  via `instance_type_override` (e.g. `r5d.4xlarge` for local NVMe scratch, `r5.8xlarge` for heavy
  concurrent reports).
- Root EBS = 500 GB gp3 (same as other members; the NIOS AMI root snapshot is 500 GB and EC2 cannot shrink it).
- **Separate reporting data volume** = 1000 GiB gp3, attached as `/dev/sdf`. Size via
  `reporting_data_volume_gb`. NIOS 9.x auto-detects and mounts the secondary block device for the
  reporting DB.
- Security group opens the reporting service ports intra-VPC only (7000, 7089, 7887, 8000, 8089,
  9185, 9997) when `enable_reporting_ports = true` on the `security` module (the showcase sets
  this automatically when a reporting node is present).

## Caveats

### 1. Licensing

**Reporting is a grid-wide licensed capability, not a per-member SKU.** Reporting nodes need
only two temp_license tokens: **`nios`** and **`reporting`**. Specifically do **NOT** include
`enterprise` on a reporting node — that token is for full DNS/DHCP-serving grid members.

```hcl
{
  name          = "rpt-a"
  role          = "reporting"
  model         = "IB-V5005"
  az            = var.availability_zones[2]
  ha_enabled    = false
  temp_licenses = ["nios", "reporting"]
}
```

After the 60-day temp expires, register the IB-V5005's hardware ID at
<https://support.infoblox.com/> and the grid's LPC_UID for the permanent reporting
entitlement. Because reporting is grid-wide, the permanent license typically applies at the
grid level (pool) rather than per-member — confirm with your Infoblox account team which
model your order uses. See [license-registration.md](license-registration.md) for the
end-to-end flow.

**Reporting is NOT in the Flex Grid Activation bundle.** Reporting licensing stays identical
in either licensing_mode; if you're on FLEX, the reporting node still uses `["nios",
"reporting"]` and installs its permanent license alongside (not instead of) the Flex Grid
Activation key. See [flex-licensing.md](flex-licensing.md).

#### Cloud support matrix for IB-V5005 reporting

| Cloud | Reporting (IB-V5005) supported?  | Enforcement in this repo |
|-------|----------------------------------|--------------------------|
| AWS   | **Yes**                          | Primary target — see the showcase. |
| Azure | **Yes** (same feature parity)    | `modules/azure/grid_node` stub — fill in per the Azure vNIOS install guide. No guard needed. |
| GCP   | **No** (unsupported by Infoblox) | `modules/gcp/grid_node` has a `reporting_supported` variable that rejects `true`. |
| OCI   | **No** (unsupported by Infoblox) | `modules/oci/grid_node` has the same guard. |

Operators with a multi-cloud grid should place the reporting member on the AWS or Azure POP
and let the other POPs feed it via grid replication.

### 2. Storage grows — plan for retention

The reporting DB is a **Splunk-backed** time-series store. It grows linearly with
(events/sec × avg-event-bytes × retention-days). Rules of thumb:

| DNS query rate | Retention | Expected DB size |
|----------------|-----------|------------------|
| 1k QPS avg     | 30 days   | ~100 GiB         |
| 1k QPS avg     | 365 days  | ~1 TiB           |
| 10k QPS avg    | 90 days   | ~2–3 TiB         |
| 100k QPS avg   | 90 days   | 20+ TiB          |

The default 1000 GiB volume is sized for a mid-sized grid with 30–90 day retention. For
heavier workloads, bump `reporting_data_volume_gb` up front — **EBS gp3 can grow online**,
but NIOS may need a reboot to recognize the new size.

Set a **retention policy** in the NIOS UI (Reporting → Settings → Data Retention) once the
appliance is up. Without a retention policy the DB grows unbounded.

### 3. Backup and disaster recovery — include reporting data in the NIOS backup

The grid's scheduled backup is the `scheduled_backup` struct on the singleton `grid` object
(there is no standalone scheduled-backup object in WAPI). By default it captures grid config,
zones and DHCP state (`nios_data`). WAPI 2.12 has **no separate reporting backup record**:
reporting data is included in the same backup by setting `splunk_app_data = true`. Use that
rather than relying on EBS snapshots, because:

- The NIOS-native backup is consistent with the reporting engine's state.
- Restore integrates with the standard NIOS restore flow.
- A crash-consistent EBS snapshot of a live Splunk index can come back with partial writes that
  require manual repair.

#### Shape of the struct (WAPI 2.12)

`grid.scheduled_backup`, set with one PUT on `grid/<ref>` (the PUT replaces the struct):

| Field               | Type    | Notes                                                             |
|---------------------|---------|-------------------------------------------------------------------|
| `enable`            | bool    | Turn the schedule on                                              |
| `backup_type`       | enum    | `LOCAL`, `TFTP`, `FTP`, `SCP`                                     |
| `backup_server`     | string  | Remote host IP/FQDN                                               |
| `username` / `password` | string | Remote credentials (password write-only)                       |
| `use_keys` / `key_type` | bool / enum | SSH-key authentication for SCP (not used by this repo)    |
| `path`              | string  | Remote directory                                                  |
| `backup_frequency`  | enum    | `DAILY`, `WEEKLY`, `HOURLY`                                       |
| `weekday`           | enum    | `SUNDAY` .. `SATURDAY`, for weekly                                |
| `hour_of_day`       | 0–23    | Hour                                                              |
| `minutes_past_hour` | 0–59    | Minute                                                            |
| `keep_local_copy`   | bool    | Keep a local copy even when using remote transport                |
| `nios_data`         | bool    | Grid database                                                     |
| `splunk_app_data`   | bool    | **Reporting data**                                                |
| `discovery_data`    | bool    | Network discovery data                                            |
| `status`            | enum    | Read-only                                                         |

Notice what is **not** in the field list: **no native `S3` backup_type**. WAPI 2.12
`scheduled_backup` does not have first-class AWS S3 transport.

#### Pointing the backup (with reporting data) at the S3 bucket

Three practical patterns (pick one based on your environment):

1. **SCP through an S3 gateway host** (most portable): stand up a small EC2 instance with
   `s3fs`/`rclone` mounting `modules/aws/backup_s3.bucket_name`. Point NIOS at it with
   `backup_type = "SCP"`. Add the gateway host to the `backup_s3` IAM user's policy.
2. **Cloud-storage Grid feature** (recent NIOS): newer NIOS releases expose an AWS S3 backup
   target in Grid Properties. Configure it there with the credentials from
   `backup_s3.backup_credentials_secret_arn`. Verify availability for your NIOS version before
   committing — the option comes and goes across point releases.
3. **LOCAL + sidecar sync**: NIOS writes backups to local disk; an external cron-driven sync
   script on the GM (or a separate uploader) pushes to S3. Simplest, but adds a moving part.

The phase-2 stack configures pattern 1 or 3 declaratively: set `backup_type` and the remote
fields, plus `enable_reporting_backup = true` to include the reporting data (it sets
`splunk_app_data`). See [`backup-automation.md`](backup-automation.md) and
`stacks/grid-objects/backup.tf`. The gateway host itself is yours to provide.

To check what the grid has (password in a 0600 curl config file rather than on the command
line, TLS verified):

```bash
( umask 077; printf 'user = "admin:%s"\n' "$PW" > ./nios.curlrc )

curl -sS --fail-with-body --config ./nios.curlrc --cacert "$NIOS_CA_CERT" \
  "https://$GM_VIP/wapi/v2.12/grid?_return_fields=scheduled_backup" \
  | jq '.[0].scheduled_backup'
```

#### HA for reporting

Beyond backup, the reporting service also supports a **primary/standby replicated pair**.
Terraform-side it's two `role = "reporting"` entries in the node list; the replication pairing
is a GUI/WAPI step on the Grid Master.

### 4. Exclusive role — don't co-locate services

The reporting role is **exclusive**. A reporting appliance cannot also serve DNS or DHCP — NIOS
rejects the configuration. Keep `services = ["reporting"]` on reporting nodes; don't mix
`["reporting", "dns"]`.

### 5. HA model is different from the GM

The reporting service does **not** use the cloud-HA VIP pattern used by the Grid Master. For
HA reporting, deploy a **primary + standby** pair of reporting members and enable replication
in NIOS (Reporting → Settings → Reporting Replication). Terraform-side this is just two
`role = "reporting"` entries in the node list; the replication pairing is a GUI/WAPI step.

### 6. Instance sizing is workload-dependent

`r5.4xlarge` handles ~50–100 concurrent dashboard users and ingestion rates up to ~5k events/sec
without breaking a sweat. Above that, bump to `r5.8xlarge` / `r5.12xlarge` or consider
`r5d.4xlarge` for NVMe-backed scratch (speeds up index compaction / search). Undersized
instances show up as slow dashboards and growing `splunkd`-queue backlogs.

### 7. Port exposure — keep it internal

The reporting ports (7000, 7089, 7887, 8000, 8089, 9185, 9997) are opened **only to the VPC
CIDR** by `modules/aws/security`. Do NOT widen these to operator ranges or the public internet:

- **8000 / 8089** are Splunk Web and management — authenticated, but still high-value targets
  if exposed.
- **9997** is the Splunk forwarder input — an attacker who can reach it can inject arbitrary
  log data, polluting reports.

Operators reach reporting dashboards **via the Grid Master UI** (proxied), not directly against
the reporting member.

### 8. AMI and version compatibility

IB-V5005 is only available on NIOS 8.6.x and later. This repo targets 9.0.8+, so you're fine.
When upgrading NIOS across major versions, always upgrade the reporting member **last** — the
reporting DB schema can change and forward-migrate, but can't roll back.

### 9. You cannot shrink the data volume

EBS volumes can grow online but cannot shrink. If you over-size the reporting volume, the only
way to reduce cost is to stand up a new reporting member with a smaller volume, replicate,
then decommission the old one. Size conservatively the first time.

### 10. Cost

r5.4xlarge + 1000 GiB gp3 runs roughly:

- Compute: ~$730/month on-demand (us-east-1, April 2026 pricing). Reserved instances cut this
  50–70%.
- Storage: ~$80/month (1000 GiB gp3 baseline 3000 IOPS / 125 MiB/s). Plus snapshots.

Budget accordingly — reporting tends to be the most expensive single node in a small grid.

## Verifying the reporting setup post-apply

1. `terraform output node_ips` → find `rpt-a` IP.
2. SSM into the bastion, then from the Grid Master UI, navigate
   **Grid → Members → rpt-a → Status** and confirm the member shows "Running" and "Reporting".
3. **Reporting → System → Reporting Members** should list `rpt-a`.
4. Run a quick dashboard (Reporting → Dashboards → DNS Top Queries) — should return data after
   a few minutes of ingest.
5. Check the mounted data volume:
   ```bash
   aws ec2 describe-volumes --filters "Name=attachment.instance-id,Values=<rpt-a-id>" \
     --query 'Volumes[].[VolumeId,Size,Attachments[0].Device]' --output table
   ```
   Should show the 1000 GiB volume attached at `/dev/sdf`.

## References

- [Infoblox NIOS Reporting and Analytics Guide](https://docs.infoblox.com/display/nios90/Reporting+and+Analytics)
- [Reporting Ports — Infoblox NIOS 9.0](https://docs.infoblox.com/space/nios90/ports-reference)
- `modules/aws/grid_node/main.tf` — `local.reporting_data_volume_gb` logic
- `modules/aws/security/main.tf` — `enable_reporting_ports` + `local.reporting_ports`
