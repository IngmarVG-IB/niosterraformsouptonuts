# Joining a member over the MGMT interface

## The limitation

> **NIOS 9.2.0 changes this.** The 9.2.0 release notes (New Features) add a WAPI
> option, `use_mgmt_port`, for joining a member over its MGMT interface. On 9.2.0+
> that should replace the SSH workaround below. This repo hasn't been updated for it
> yet: check the exact function and fields in the 9.2.0 WAPI reference (WAPI 2.15),
> because `/wapi/v2.12` won't expose them. Everything below still applies to 9.0.x
> (9.0.9 included) and 9.1.x.

NIOS WAPI's `grid` object offers a `join` function
(`POST /wapi/v2.13/grid?_function=join`) — but it has **no `use_mgmt_port` flag**.
`join` only joins a new member via its **LAN1** interface.

For historical reasons the WAPI `join_mgm` function (used for Multi-Grid Master
joins) does support the `use_mgmt_port` flag, but it is not applicable to the regular
member-join flow. The **NIOS CLI `set membership` command** does support MGMT-port
joining via an interactive prompt — WAPI does not.

**Practical implication for AWS:** if your security posture isolates Grid
communications (UDP 1194 + 2114) to the MGMT subnet rather than LAN1, you cannot add
a new member to the grid via Terraform-driven WAPI calls. The
`gridmaster:` block in the module's `#infoblox-config` user-data uses LAN1 by
default and is the primary join path at first boot — it works fine as long as the GM
is reachable from the member's LAN1 IP at boot time. If it isn't, you need the
MGMT-port join workaround below.

## What this repo does by default

The module renders a standard `#infoblox-config` user-data blob with a
`gridmaster:` block. NIOS on the member boots, reads the user-data, and attempts to
join the grid via its own internal mechanism using the IP/token specified. This is
NOT a WAPI call — it's the same bootstrap path as any NIOS virtual appliance — and
it uses **LAN1** to reach the GM (`gm_ip` in the template resolves to
`module.gm_pair.vip_private_ip`, which is a LAN1-visible IP).

If your LAN1 is unreachable from the GM at boot time (e.g. isolated subnets with no
cross-subnet routing, or a policy that pushes Grid traffic to MGMT only), the
user-data join silently fails and the member never joins.

## Bootstrap MGMT join via `join_intf` (preferred where it works)

Since NIOS 8.1 the `#infoblox-config` `gridmaster` block accepts a `join_intf`
field (`lan1` or `mgmt`). The `grid_node` modules expose it as
`var.grid_join_interface` (default `lan1`); set it to `mgmt` and the member
requests an MGMT-port join at first boot:

```hcl
grid_join_interface = "mgmt"   # renders gridmaster.join_intf: mgmt
```

This covers the common isolated-Grid-on-MGMT case **at first boot** without the
SSH workaround below — as long as the GM is reachable from the member's MGMT IP
at boot. It does not help for members that already booted/failed to join, or for
adding members via WAPI (still LAN1-only); for those, use the workaround.

## Workaround: `scripts/join-member-via-mgmt-ssh.sh`

A helper that drives `set membership` over one SSH session with the `mgmt`
option, then watches the join on the GM over WAPI (HTTPS). Use it when WAPI
can't do the join and the default user-data path won't work in your topology.

```bash
export NIOS_GRID_SECRET="$(terraform -chdir=envs/aws-pop-us-east-1 output -raw _grid_shared_secret)"
export NIOS_ADMIN_PASSWORD="$(terraform -chdir=envs/aws-pop-us-east-1 output -raw _admin_password)"
./scripts/join-member-via-mgmt-ssh.sh \
  --member-host 10.64.8.42 \
  --gm-ip 10.64.8.47 \
  --ssh-key ~/.ssh/nios_admin_ed25519 \
  --ca-cert ./nios-ca.pem \
  --grid-name Infoblox
unset NIOS_GRID_SECRET NIOS_ADMIN_PASSWORD
```

Secrets come only from the environment. The old `--grid-shared-secret` and
`--admin-password` flags are rejected because argv leaks through `ps` and
shell history.

Flags:

- `--ssh-key /path/to/key` (required). vNIOS on AWS refuses password-only SSH
  for admin.
- `--member-host`: the address to SSH to. On AWS this is the member's
  **LAN1** IP, since vNIOS on AWS only accepts SSH there.
  `--member-lan1` overrides the address the GM lists for the member, if it is
  different.
- `--known-hosts FILE`: dedicated known_hosts (default `~/.ssh/known_hosts_nios`),
  used with `StrictHostKeyChecking=accept-new`. A changed key on a known address
  fails the connection. An HA VIP presents the ACTIVE node's key, so after a
  failover remove that entry deliberately (`ssh-keygen -R <ip> -f <file>`).
- `--ca-cert FILE` / `--insecure`: TLS for the WAPI poll. The certificate is
  verified by default. A self-signed NIOS certificate needs a CA file or an
  explicit `--insecure`.
- `--lan1-join`: force LAN1 join instead of MGMT (default is MGMT).
- `--wait-secs N`: how long to wait for the member to show WORKING on the GM
  (default 600). `--no-wait` skips the poll.
- `--allow-password-auth`: **not for AWS**. ssh prompts for the password on
  the terminal, for platforms that still accept password SSH.

### Caveats

- NIOS SSH is disabled by default. Set `remote_console_enabled = true` on the
  `grid_node` module (renders `remote_console_enabled: y`; the module default is off)
  and give the admin user your public key (`ssh_authorized_keys`, or the
  admin user's `ssh_keys` via WAPI).
- The script never polls TCP 22. A few SSH connects per second make NIOS drop
  SSH from that source for about 5 minutes (observed on vNIOS 9.0.8 on AWS).
  It opens one SSH session and then polls `member` on the GM's WAPI every 20 s.
- `set membership` always restarts the member. The script exits 1 if the member
  is not WORKING on the GM within `--wait-secs`.
- The interactive prompt sequence in the script is tuned for NIOS 9.0.8. If the
  prompts change in a later release, update the heredoc in the script accordingly.
- Wrapping this as a `null_resource + local-exec` in Terraform is possible but
  discouraged — CLI bootstrap drift is hard to reason about as state. Treat this as
  a manual/operational tool, not part of the core pipeline.

## When NOT to use this workaround

- If LAN1 is routable from the GM at boot time, the default user-data join is
  strictly simpler — use it.
- If you're adopting an already-joined member into Terraform management, this
  script doesn't help — that's a WAPI import problem covered in
  [../stacks/grid-objects/README.md](../stacks/grid-objects/README.md).
- If you want to change an already-joined member's join interface from LAN1 to
  MGMT, that's not what this is for either — that's a NIOS GUI operation (Grid →
  Members → Edit → Network → change interface binding, then save and reboot).
