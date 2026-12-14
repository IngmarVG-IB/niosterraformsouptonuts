# NIOS Scheduled Backup automation

Phase-1 (`modules/aws/backup_s3`) provisions the S3 bucket, IAM user, and
credentials secret. Phase-2 (`stacks/grid-objects/backup.tf`) wires NIOS to
actually *use* them by setting the grid's scheduled backup through WAPI.

There is no standalone scheduled-backup object in WAPI. The schedule is the
`scheduled_backup` struct on the singleton `grid` object, and `backup.tf` sets it with
one PUT on `grid/<ref>`. The PUT replaces the whole struct with the stack's values, so
edit the schedule through the stack, not by hand in Grid Manager.

Fields of `grid.scheduled_backup` (WAPI 2.12):

| Field | Set by this stack | Notes |
|-------|-------------------|-------|
| `enable` | yes (`true`) | |
| `backup_type` | yes | `LOCAL`, `TFTP`, `FTP`, `SCP` (the stack offers local, ftp, scp) |
| `backup_frequency` | yes | `DAILY`, `WEEKLY`, `HOURLY` (from `backup_frequency` Daily/Weekly/Hourly) |
| `weekday` | yes | `SUNDAY`..`SATURDAY` (from `backup_weekday` 0..6) |
| `hour_of_day` | yes | 0-23 |
| `minutes_past_hour` | yes | 0-59 (from `backup_minute_of_hour`) |
| `backup_server`, `username`, `path`, `keep_local_copy` | yes, for scp/ftp | |
| `password` | yes, for scp/ftp | write-only, never read back |
| `nios_data` | yes (`true`) | |
| `splunk_app_data` | yes (from `enable_reporting_backup`) | includes reporting data in the backup |
| `discovery_data` | no | |
| `use_keys`, `key_type`, `upload_keys`, `download_keys` | no | SSH-key authentication for SCP |
| `status` | read-only | |

## The three transport patterns for AWS

WAPI 2.12 `grid.scheduled_backup` accepts `backup_type ∈ {LOCAL, TFTP, FTP, SCP}` —
there is **no native S3 backup_type**. Closing the loop to S3 requires one of:

| Pattern                      | `backup_type`  | Operator must provide                     |
|------------------------------|----------------|-------------------------------------------|
| LOCAL + sidecar sync         | `local`        | A cron/systemd timer on an admin host that `aws s3 sync`s NIOS's local backup directory to the bucket |
| SCP to an S3 gateway host    | `scp`          | A small EC2 instance mounting the bucket via `s3fs` or `rclone`, exposed as SSH; gateway's IP, user, password |
| FTP to an FTP → S3 bridge    | `ftp`          | A legacy pattern; less common |
| Newer Grid Cloud-Storage     | (not via `scheduled_backup`) | On recent NIOS releases only; verify availability before relying on it |

This repo's phase-2 automation configures NIOS for any of the first three — it does
NOT provision the S3 gateway itself. That's an operator-side choice (gateway scale,
hardening, network placement) that varies enough per environment that hardcoding a
module for it would create friction.

## Minimal config: on-box backups only (fast to start)

Accept the default retention, stash backups on the GM's local volume. Good for short-
term audit & quick-restore, bad for long-term compliance. Set in `licenses.auto.tfvars`:

```hcl
backup_type           = "local"
backup_frequency      = "Daily"
backup_hour_of_day    = 2
backup_minute_of_hour = 37
```

`terraform apply -parallelism=1` and NIOS starts running the nightly backup.

## Remote backup via SCP gateway

Stand up an EC2 instance (t3.small suffices) in the same VPC:

1. Install `rclone` (simpler than `s3fs`).
2. Configure an `rclone` remote using the IAM credentials from
   `module.backup_s3.backup_credentials_secret_arn` (fetch from Secrets Manager).
3. Mount the bucket: `rclone mount nios-backup: /srv/nios-backup --daemon`.
4. Create a local user (e.g. `nios-backup`) whose home directory resolves to
   `/srv/nios-backup`, with a password (this stack uses password authentication).
5. Expose the gateway on port 22 reachable from the NIOS MGMT subnet.

Then in `licenses.auto.tfvars`:

```hcl
backup_type              = "scp"
backup_server            = "10.64.0.99"           # gateway's private IP
backup_user              = "nios-backup"
backup_password          = "<ssh-password>"       # this stack uses password auth
backup_path              = "/upload"
backup_frequency         = "Daily"
backup_hour_of_day       = 2
backup_minute_of_hour    = 37
backup_keep_local_copy   = true

enable_reporting_backup  = true                   # if you have an rpt-a node
```

NIOS connects over SCP, writes the backup file, the gateway's mount re-uploads it to
S3 transparently.

> **Security note:** NIOS also supports SSH-key authentication for SCP backups
> (`use_keys`, `key_type` and the key upload/download fields), but this stack uses password
> authentication only. Treat `backup_password` as sensitive (the variable is flagged
> `sensitive = true`) and rotate it periodically. The module's `triggers` key on a
> sha256 of the password so state changes when the password rotates, re-running the
> PUT against WAPI. The password reaches WAPI in the request body through a file
> descriptor, never on a command line.

## Reporting backup

WAPI 2.12 has no separate reporting backup record. `enable_reporting_backup = true` sets
`scheduled_backup.splunk_app_data`, which includes the reporting (Splunk app) data in the
same grid backup: same transport, credentials, schedule and path.

The reporting data tends to be large (1+ GiB on busy grids), so expect a bigger backup
file and size the gateway's bandwidth and storage for it.

## Verifying backups are running

Keep the password off the command line (a 0600 curl config file; `printf` is a shell
builtin, so the password does not reach a process argv) and verify TLS rather than using
`-k`:

```bash
( umask 077; printf 'user = "admin:%s"\n' "$PW" > ./nios.curlrc )

curl -sS --fail-with-body --config ./nios.curlrc --cacert "$NIOS_CA_CERT" \
  "https://$GM_VIP/wapi/v2.12/grid?_return_fields=scheduled_backup" \
  | jq '.[0].scheduled_backup'
```

`status` in the result is read-only and shows the state of the last or current run
(for example `IDLE`, `IN_PROGRESS`, `FINISHED`, `FAILED`).

## Manual on-demand backup

Run an on-demand backup from Grid Manager. This repo does not trigger backups.

## What this module does NOT do

- Provision the SCP gateway EC2 instance / rclone config / systemd units.
  (Deliberate — too many local variations. Ship your own IaC for it.)
- Manage backup **restore** — that's a NIOS UI-driven recovery operation.
- Rotate the NIOS admin password or the backup_password.
- Monitor backup success — wire `grid.scheduled_backup.status` into your
  existing observability (CloudWatch alarm via the monitoring module, or your
  own poller).

## Related

- [`modules/aws/backup_s3/`](../modules/aws/backup_s3/) — provisions the S3 bucket,
  IAM user, credentials secret.
- [`docs/reporting-deployment.md`](reporting-deployment.md) §3 — reporting-specific
  backup caveats.
- [`stacks/grid-objects/README.md`](../stacks/grid-objects/README.md) — phase-2
  operational reference.
