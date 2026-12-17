# Bootstrap user-data (`#infoblox-config`)

Every NIOS AMI (BYOL and PAYG) consumes a YAML cloud-init blob headed by `#infoblox-config`.
`modules/aws/grid_node` renders this at plan time via `yamlencode` (no template file).
The full field spec is the vNIOS cloud-init (`#infoblox-config`) field reference in the Infoblox vNIOS installation guides.

## Reference keys

| Key                       | Required | Notes                                                              |
|---------------------------|----------|--------------------------------------------------------------------|
| `remote_console_enabled`  | no       | `y` or `n`. Enables the NIOS remote console (CLI over SSH; vNIOS on AWS accepts key auth only, on the LAN1 address). The spec default is `y`; `grid_node` renders `n` unless `var.remote_console_enabled = true`. |
| `default_admin_password`  | yes      | Initial admin password. NIOS forces change on first login.         |
| `temp_license`            | BYOL     | Space-separated list: `nios <model> <tokens...>`. For IB-V (SoT) models `nios` **must** be immediately followed by the model. Absent on PAYG. |
| `gridmaster.ip_addr`      | members  | Private IP of the GM / Grid VIP to join.                           |
| `gridmaster.token`        | members  | Shared Grid secret.                                                |
| `gridmaster.certificate`  | optional | GM certificate PEM. Leave empty to let NIOS auto-discover.         |
| `hardware_type`           | no       | `IB-FLEX` for Flex Grid deployments. See [flex-licensing.md](flex-licensing.md) — expert path only. |
| `ntp_servers`             | strongly recommended | YAML list of NTP servers. NIOS grid encryption drifts without consistent time across members; the module defaults to AWS Time Sync (`169.254.169.123`) + `pool.ntp.org` and emits a plan-time warning if the list is empty. |
| `gridmaster.join_intf`    | no       | `lan1` (default) or `mgmt` — interface the member joins the GM on (NIOS 8.1+). Set via `var.grid_join_interface`. See [management-interface-join.md](management-interface-join.md). |
| `ssh_authorized_keys`     | no (AWS) | List of SSH public keys for passwordless admin login (AWS-only, NIOS 8.6.1+). Set via `var.ssh_authorized_keys`. |
| `lan1.v4_vlan_id`         | no       | NIOS-level VLAN tag for LAN1 (NIOS 8.4+; VMware/KVM/Proxmox). Set via `var.lan1_vlan_id`. Use this *or* hypervisor NIC tagging, not both. |

## BYOL GM bootstrap

```yaml
#infoblox-config

remote_console_enabled: n     # y only if you need the CLI over SSH
default_admin_password: MyStrongPassword!
temp_license: nios IB-V1516 enterprise dns dhcp cloud
```

## BYOL member bootstrap

```yaml
#infoblox-config

remote_console_enabled: n     # y only if you need the CLI over SSH
default_admin_password: MyStrongPassword!
temp_license: nios IB-V926 enterprise dns dhcp cloud
gridmaster:
  ip_addr: 10.64.8.47          # GM VIP (or LAN1 IP of the GM before HA is configured)
  token: <grid-shared-secret>
```

## PAYG bootstrap (either role)

On PAYG AMIs, licenses are bundled — **omit `temp_license`**. Everything else is the same.

## Temp-license feature tokens (NIOS 9.0.x)

### For DNS/DHCP-serving members (GM, GMC, regular members)

Typical set for a full-function 60-day trial:

```
nios enterprise dns dhcp cloud
```

### For reporting nodes (IB-V5005)

Reporting is a grid-wide licensed capability, **not** a per-member SKU. Reporting nodes take
only two tokens:

```
nios reporting
```

Do **NOT** add `enterprise` on a reporting node — it doesn't apply. See
[reporting-deployment.md](reporting-deployment.md) for the full reporting licensing story.

### DNS Infrastructure Protection (static mode only)

DNS-IP (formerly vADP / Threat Protection) needs both tokens together:

```
sw_tp tp_sub
```

NOT supported on FLEX AWS. See [dns-infrastructure-protection.md](dns-infrastructure-protection.md).

### Additional tokens (add per-node as needed)

```
cloud_api       # Cloud API integration
dca             # DNS Cache Acceleration
dtc             # DNS Traffic Control
fireeye         # FireEye integration
flex_grid       # Flex Grid activation
flex_grid_ms    # Flex Grid on Microsoft-managed DNS
ms_management   # Microsoft DNS/DHCP management
qrd             # Query Redirection
rpz             # RPZ (Response Policy Zones)
sec_eco         # Security Ecosystem
sw_tp           # Software Threat Protection
threat_anl      # Threat Analytics
tp_sub          # Threat Protection subscription
```

**Remember:** temp_license gives 60 days. After that NIOS stops serving traffic until a
**permanent license** is installed — see [license-registration.md](license-registration.md).

## IMDS

NIOS 9.0.x requires IMDSv1 (`metadata_options.http_tokens = "optional"`), and 9.0.9 does not
change that. The module default is already correct. The NIOS 9.1.0 release notes add IMDSv2
support for AWS HA pairs; they say nothing about IMDSv2-only on a standalone node, so test
`metadata_http_tokens = "required"` on 9.1.0+ before relying on it.

## Admin password rules (NIOS 9.0.9 / 9.2.0)

- **9.2.0** checks the cloud-init `default_admin_password` against a complexity rule: at least
  8 characters with one lowercase, one uppercase, one digit and one symbol from `!@#$%^&*()`.
  A password that fails only produces an error in the logs, so the node comes up with an
  admin password you didn't intend.
- **9.0.9** raises the minimum to 16 characters (same four classes), enforced on the next
  password change, and turns on account lockout for local admins after 5 failed logins with
  **Never Unlock** set.

The generated passwords (`random_password.admin` in the POP composites, examples and
migration stack) are 24 characters with every class and only those symbols. If you pass
your own `admin_password`, meet the same rule. The WAPI polling loops in
`modules/aws/ha_pair/scripts/form-ha.sh` and `scripts/join-member-via-mgmt-ssh.sh` stop
on HTTP 401 instead of retrying, so a wrong password can't lock the account.
