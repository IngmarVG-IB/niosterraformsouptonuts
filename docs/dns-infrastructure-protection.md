# DNS Infrastructure Protection (formerly vADP / ADP / Threat Protection)

## Naming history

Same product, three names depending on NIOS release:

| NIOS version | Name                                                    |
|--------------|---------------------------------------------------------|
| pre-8.x      | Advanced DNS Protection (ADP)                           |
| 8.x – 9.0.7  | virtual Advanced DNS Protection (vADP) / Threat Protection |
| **9.0.8+**   | **DNS Infrastructure Protection (DNS-IP)**              |

This doc uses the current name (DNS-IP). Older Infoblox documentation, log entries, and config
files still reference the older names — they mean the same thing.

## What it does

DNS-IP enforces threat-protection rules against inbound DNS traffic — volumetric attacks,
NXDOMAIN floods, DNS hijacking attempts, amplification, and similar. It runs as an engine
on each protected member and publishes attack telemetry to reporting.

## Licensing tokens (both required)

DNS-IP requires **two** temp-license tokens paired together:

- `sw_tp` — Software Threat Protection (the enforcement engine)
- `tp_sub` — Threat Protection Update subscription (required for ongoing rule updates; without
  it, the engine runs on a stale ruleset)

Neither token alone is useful — the engine without updates goes stale, and a subscription
without the engine has nothing to enforce. Declare them together.

## AWS support matrix

| Licensing mode | DNS-IP supported?           | Notes |
|----------------|-----------------------------|-------|
| `static`       | **Yes** (software-only)     | Add `sw_tp` and `tp_sub` to the node's `temp_licenses`. |
| `flex` / `flex_msp` | **NO** (hard limitation) | IB-FLEX on AWS does not support DNS-IP or DNS Cache Acceleration. The `grid_node` precondition blocks `sw_tp`/`tp_sub` in FLEX mode. |

**On AWS there is no hardware acceleration (no ADP/DPU analog).** NIOS runs the software-only
path, which is CPU-bound. If you're running DNS-IP heavily:

- Bump the node's `model` to give it more vCPU / RAM (IB-V1526 or IB-V2326 for busy grids).
- Or override with `instance_type_override` to a larger shape.

## Enabling DNS-IP on a static-mode node

`examples/prod-ha-gm-plus-gmc/nodes.tf` (or your equivalent env's node list) — pin the member's
`temp_licenses`:

```hcl
{
  name          = "mem-dns-a"
  role          = "member"
  services      = ["dns", "dhcp", "dns_ip"]    # service tag for clarity; NIOS enforces via license
  model         = "IB-V1526"                   # bumped for DNS-IP CPU load
  az            = var.availability_zones[0]
  ha_enabled    = false
  temp_licenses = ["nios", "enterprise", "dns", "dhcp", "cloud", "sw_tp", "tp_sub"]
},
```

Permanent licensing: register the member at <https://support.infoblox.com/> and request the
`SW-TP` and `Threat Protection Update` licenses for that hardware ID. Install via phase-2
(see [license-registration.md](license-registration.md)).

## After the licenses are installed

DNS-IP is a day-2 configuration feature — assigning rulesets, tuning thresholds, configuring
reporting pipelines. That is not a Terraform concern. The Infoblox deployment guide
"Advanced DNS Protection Ruleset Tuning" covers it.

## Related

- [FLEX licensing](flex-licensing.md) — the reason DNS-IP is unavailable on FLEX AWS.
- [Reporting deployment](reporting-deployment.md) — DNS-IP events publish to the reporting
  member.
- [Managing Licenses — NIOS 9.0](https://docs.infoblox.com/space/nios90/280667194)
- [Supported Threat Protection Appliances and Licensing Requirements](https://docs.infoblox.com/space/nios90/280662343)
