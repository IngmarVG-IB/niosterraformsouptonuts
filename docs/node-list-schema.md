# `nodes` list schema

Each POP declares its Grid topology as a list of node objects. The showcase example
(`examples/prod-ha-gm-plus-gmc/nodes.tf`) defines the list inline for clarity; you can also
externalize it into a `nodes.auto.tfvars` file for easier operator editing.

## Object shape

```hcl
{
  name           = string               # unique within the POP; becomes Name tag
  role           = "gm"|"gmc"|"member"|"reporting"|"captive_portal"
  services       = list(string)         # ["dns","dhcp","rpz","tp","dtc","reporting"]
  model          = string               # IB-V926 | IB-V1516 | IB-V1526 | IB-V2326 | IB-V4126 | IB-V5005 (reporting) | ...
  az             = string               # must match an AZ key in var.availability_zones
  ha_enabled     = bool                 # true only for members of an HA pair
  ha_peer        = optional(string)     # name of paired node (both sides reference each other)
  gridmaster_ref = optional(string)     # "self" on the GM; GM's logical name on members/GMC
  temp_licenses  = optional(list(string))
  tags           = optional(map(string))
}
```

## Examples

### Single standalone GM (lab)

```hcl
nodes = [
  { name = "gm", role = "gm", model = "IB-V926", az = "us-east-1a", ha_enabled = false },
]
```

### HA GM pair + GMC + 2 members

```hcl
nodes = [
  { name = "gm-a",     role = "gm",     model = "IB-V1516", az = "us-east-1a", ha_enabled = true, ha_peer = "gm-b" },
  { name = "gm-b",     role = "gm",     model = "IB-V1516", az = "us-east-1a", ha_enabled = true, ha_peer = "gm-a" },
  { name = "gmc-a",    role = "gmc",    model = "IB-V1516", az = "us-east-1b", ha_enabled = false },
  { name = "mem-a",    role = "member", model = "IB-V926",  az = "us-east-1a", ha_enabled = false, services = ["dns","dhcp"] },
  { name = "mem-b",    role = "member", model = "IB-V926",  az = "us-east-1b", ha_enabled = false, services = ["dns","dhcp"] },
]
```

## Validation rules the modules enforce

- `role == "gm"` appears **at most once** per POP. (HA pair is still logically one GM.)
- `ha_enabled = true` nodes **must share the AZ** with their `ha_peer` (Infoblox requirement).
- `ha_peer` references must be symmetric (both sides point at each other).
- `gmc` should be placed in a **different AZ from the GM pair** (warning, not error — deliberate
  deviation is allowed).
- `role == "reporting"` defaults to model **IB-V5005** — the dedicated Infoblox reporting
  appliance. Using a non-V5005 model for the reporting role fails a Terraform precondition and
  blocks the apply; set `instance_type_override` explicitly to acknowledge and proceed. See
  [reporting-deployment.md](reporting-deployment.md) for the full caveat list.
- `licensing_mode` is set **at the env root**, not per node — mixing static and FLEX within a
  grid is not a supported pattern. The per-node `temp_licenses` override still works under any
  mode, but consider whether your override matches the mode (e.g. don't ship DNS/DHCP tokens
  on a FLEX member where the grid-wide license already covers them). See
  [flex-licensing.md](flex-licensing.md).
- `role == "captive_portal"` is a **dedicated-member role** per Infoblox best practice: the
  grid_node module precondition blocks dns/dhcp/rpz in the `services` list for captive-portal
  members. Put captive portal on its own member; don't try to co-host.

## Services and what they mean here

`services` is a **logical tag**, not an enforcement mechanism. It is propagated to EC2 tags
(`nios:services`) so cloud inventory tools can see which member runs what. NIOS itself is
configured (enable DNS, enable DHCP, assign RPZ zones, etc.) in the phase-2 `stacks/grid-objects`
stack via WAPI.
