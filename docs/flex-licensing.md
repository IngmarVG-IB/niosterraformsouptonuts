# Flex Grid Activation licensing (expert opt-in)

> **⚠ Most readers skip this page.** The repo ships with the traditional per-member static
> licensing model by default. Continue here only if you have a **Flex Grid Activation**
> entitlement — typically tied to a Service Provider Licensing Agreement (SPLA). If you don't
> know what FLEX is, you almost certainly don't want it. Use the
> [default static licensing flow](license-registration.md) instead.

## What FLEX is (in one paragraph)

Flex Grid Activation is a **grid-wide** Infoblox license that covers a bundled set of features
(Grid, DNS, DHCP, DNS Cache Acceleration, DNS Traffic Control, Response Policy Zone,
Software Threat Protection, Threat Protection Update, NXD, CNAR) for every member in the
grid. Members run the **IB-FLEX** hardware type, which lets NIOS auto-scale its capacity tier
to whatever CPU/RAM the underlying VM has. After the GM has the grid-wide license installed,
new members require **no per-feature licenses** to join — the grid-wide license covers them.
Two variants exist:

- **Flex Grid Activation** — single-tenant, standard.
- **Flex Grid Activation for Managed Services** — multi-tenant, for service providers
  operating under an SPLA.

## When to pick FLEX

- You're an MSP / service provider operating DDI for multiple tenants.
- You have bought a FLEX entitlement through Infoblox sales (the License Portal has FLEX
  activation keys available under your account).
- You want capacity scaling that follows VM resizing without re-registering license SKUs.

## When NOT to pick FLEX

- **You need DNS Infrastructure Protection (DNS-IP / vADP / Threat Protection) on AWS.**
  IB-FLEX on AWS does not support DNS-IP or DNS Cache Acceleration. Static licensing is
  required for DNS-IP. See [dns-infrastructure-protection.md](dns-infrastructure-protection.md).
- You don't have a FLEX entitlement — the activation key won't exist for you.
- Your grid is small and per-member licensing is cheaper for your deployment.

## Hard rules

- **Static and FLEX CANNOT be mixed within one grid.** `licensing_mode` is a POP-level
  setting; every node in the POP shares it.
- **Reporting is orthogonal.** Reporting licensing (`nios` + `reporting` tokens) stays the
  same under either mode — the FLEX bundle does NOT include reporting. Reporting nodes in a
  FLEX grid still use the reporting tokens.
- **No DNS-IP or DCA on IB-FLEX AWS.** Even though SW-TP is in the FLEX bundle nominally,
  the IB-FLEX platform on AWS cannot run DNS Infrastructure Protection. The `grid_node`
  module's precondition blocks `sw_tp` / `tp_sub` in FLEX mode.

## How this repo models FLEX

### `licensing_mode` variable

Set once at the env root; flows through every node. Values:

| Value      | Meaning                                               |
|------------|-------------------------------------------------------|
| `static`   | **Default.** Traditional per-member licensing.        |
| `flex`     | Flex Grid Activation.                                 |
| `flex_msp` | Flex Grid Activation for Managed Services.           |

The `grid_node` module auto-derives the correct temp-license token set from the mode + role:

| Mode       | Role       | Auto-derived `temp_license` token set            |
|------------|------------|--------------------------------------------------|
| `static`   | gm/gmc/member | `["nios","enterprise","dns","dhcp","cloud"]`  |
| `static`   | reporting  | `["nios","reporting"]`                           |
| `flex`     | gm         | `["nios","enterprise","flex_grid"]`              |
| `flex`     | gmc/member | `["nios","enterprise"]` (grid-wide covers rest)  |
| `flex_msp` | gm         | `["nios","enterprise","flex_grid_ms"]`           |
| `flex_msp` | gmc/member | `["nios","enterprise"]`                          |
| any        | reporting  | `["nios","reporting"]`                           |

Explicit per-node `temp_licenses` overrides the auto-derive.

### `hardware_type: IB-FLEX` in user-data

When `licensing_mode ∈ {flex, flex_msp}`, the `grid_node` module renders
`hardware_type: IB-FLEX` into the `#infoblox-config` user-data blob. NIOS detects this at
first boot, configures the VM as an IB-FLEX appliance, and scales capacity to the VM's
resources.

## AWS cloning hazard — read this

Per the Infoblox FLEX deploy guide:

> *"A cloned VM does accept the `set temp_license` command but no license is set. With
> `show license` there is no trace of any license. This will later prevent the member to
> join the grid with no logging at the GM. This can then trigger a long network debug
> session."*

Every AWS instance launched from the same AMI is, to NIOS, functionally a clone. The module's
first-boot `#infoblox-config` user-data initializes each instance cleanly and sidesteps the
trap — **provided cloud-init runs and completes without error on first boot**. Do not:

- SSH into a FLEX appliance mid-cloud-init and run `set temp_license` manually.
- Launch multiple FLEX appliances from a pre-configured snapshot.
- Skip the `#infoblox-config` user-data step.

If a member fails to join silently, check `/var/log/cloud-init-output.log` on the member via
the EC2 serial console for user-data rendering errors before assuming it's a networking issue.

## Multiple reboots during FLEX bootstrap

Per the deploy guide, a FLEX member reboots **twice**:

1. After `set hardware-type IB-FLEX` takes effect (our user-data drives this via the
   `hardware_type` key).
2. After the grid-activation temp-license is applied.

Terraform's `aws_instance` completion does not mean NIOS is ready for grid join. Allow a few
extra minutes before running phase-2 `terraform apply` against a freshly-booted FLEX member.

## Portal workflow

Unlike static per-member licensing (which uses support.infoblox.com + hardware ID
registration), FLEX activation keys are obtained from the **Infoblox License Portal**:

1. Log into the portal as your customer account admin.
2. Under Flex Grid Activation, locate an unused activation key (one per grid).
3. Copy the key. You do **not** need to submit a hardware ID or LPC_UID — the FLEX activation
   is grid-wide.

Paste into `stacks/grid-objects/licenses.auto.tfvars`:

```hcl
# flex_grid_activation    = "<activation string>"
# flex_grid_activation_ms = false
```

Then apply phase-2 with `-parallelism=1` (see
[`stacks/grid-objects/README.md`](../stacks/grid-objects/README.md)).

The stack installs the activation string like any other license: it uploads the string as
a license file (`fileop?_function=uploadinit`, then the upload) and calls
`fileop?_function=update_licenses` with the upload token. The FLEX type is not sent to WAPI;
the license string encodes it, and `flex_grid_activation_ms` only labels the Terraform
resource. A rejected string fails the apply with WAPI's error (for example
"Invalid license"). The calls verify TLS by default; set `NIOS_CA_CERT`,
`NIOS_TLS_PINNED_PUBKEY`, or (fresh grid on its self-signed certificate only)
`NIOS_TLS_INSECURE=true` before applying.

## Post-install verification

`license:gridwide` is READ-ONLY in WAPI, but you can query it to confirm the installed
license:

Keep the password off the command line (a 0600 curl config file; `printf` is a shell
builtin, so the password does not reach a process argv) and verify TLS rather than using
`-k`:

```bash
( umask 077; printf 'user = "admin:%s"\n' "$PW" > ./nios.curlrc )

curl -sS --fail-with-body --config ./nios.curlrc --cacert "$NIOS_CA_CERT" \
  "https://$GM_VIP/wapi/v2.12/license:gridwide?type=FLEX_GRID_ACTIVATION" | jq .
```

Expected: an array with one object, `expiration_status` in `{EXPIRES, PERMANENT}`.

For MSP, swap the query to `type=FLEX_GRID_ACTIVATION_MS`.

## Reference

- **Authoritative PDF:** the Infoblox FLEX Grid deployment guide (March 2019; still
  structurally accurate for NIOS 9.x).
- [NIOS 9.0 License Types](https://docs.infoblox.com/space/nios90/1495400912)
- [About IB-FLEX (NIOS 9.0)](https://docs.infoblox.com/space/nios90/280667152)
- [license:gridwide WAPI](https://ipam.illinois.edu/wapidoc/objects/license.gridwide.html) —
  type enum includes `FLEX_GRID_ACTIVATION` and `FLEX_GRID_ACTIVATION_MS`.
- [Activating Flex Grid License for Managed Services (Infoblox PDF)](https://www.infoblox.com/wp-content/uploads/infoblox-deployment-guide-activating-flex-grid-license-for-managed-services.pdf)
