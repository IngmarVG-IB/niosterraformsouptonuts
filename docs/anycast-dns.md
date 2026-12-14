# Anycast DNS recipe (NIOS on AWS)

Anycast DNS on NIOS uses **BGP peering from each DNS member** to advertise a shared service
address from multiple points in the network. Clients resolve the anycast address via the
closest path; if one member fails, BGP withdraws the route and traffic shifts to another.

This is a deployment recipe — not new Terraform code. Anycast-on-AWS involves enough
site-specific decisions (BGP peer design, route propagation, AS numbers) that encoding a
"one size fits all" anycast module would create more friction than it removes.

## Architectural options on AWS

AWS does not natively expose L3 routing underneath a VPC, so anycast on vNIOS uses one of
three patterns:

1. **Transit Gateway + route propagation** — each DNS member announces its anycast loopback
   into a TGW route table via a BGP-speaking appliance. Most faithful to on-prem anycast.
2. **Application Load Balancer + weighted Route 53** — simulates anycast with AWS-native
   load balancing. Simpler; loses the "fail over in BGP convergence time" property.
3. **Multi-region Route 53 latency-based routing** — pointing clients at the closest regional
   VIP, not true anycast but operationally similar for end users.

This repo assumes **pattern 1** if you use anycast; patterns 2 and 3 are outside its scope
(they're AWS-native traffic management, not NIOS anycast).

## Per-member configuration (pattern 1)

For each DNS member that participates in anycast:

### 1. Add a loopback interface with the anycast IP

NIOS supports loopback interfaces via the GUI (Grid → Members → Network → Loopback)
or via WAPI `member:loopback` / `networksetting`. Assign the anycast IP (e.g.
`100.64.53.53`) to a loopback on each member.

Best practice: use an IP from an unused range (100.64.0.0/10 for carrier-grade NAT is a
common choice for anycast-internal space; don't collide with RFC 1918 VPC CIDRs).

### 2. Enable BGP on the member

WAPI: `member:bgp`. Configure:

- AS number (your private AS or the anycast AS)
- Router ID
- Hold-timer (default 30s typically OK)
- Neighbor(s) = the BGP speaker in front of the member (a TGW router, a CSR1000v, etc.)

### 3. Announce the loopback into BGP

Set the member's BGP `redistribute_connected = true` (or explicit network statement) so the
loopback IP gets advertised to peers.

### 4. Route the anycast prefix across the VPCs

On the TGW route table, propagate the `/32` (or `/24` block) that contains your anycast IP
from each POP's VPC attachment. Clients hitting the anycast IP from any attached VPC will
get routed to the closest announcing member.

## Why not Terraform this end-to-end

- `member:bgp` has ~20 fields with tight interdependencies; getting them wrong breaks the
  control plane and requires GUI recovery. Humans-in-the-loop is safer.
- TGW BGP peering to NIOS requires either a BGP-capable router (cloud CSR, Aviatrix, etc.)
  or AWS Cloud WAN; the bridge device varies per enterprise.
- Anycast IP allocation is organization-wide and rarely fits neatly in per-POP tfvars.

Ship Terraform modules for the **supporting pieces** (loopback IP allocation on each member,
TGW route table propagation) only if your organization has converged on a pattern.

## Health-aware anycast (optional)

BGP withdraws the route when the NIOS process dies hard (the BGP session drops). For
softer failures (DNS service hung but daemon running), add a health-check loop:

1. External monitor (CloudWatch alarm, Lambda) queries each member's DNS port.
2. On failed check, the monitor pushes a route-map update to the BGP speaker that increases
   the member's announcement metric / prepends AS-path, effectively steering traffic away.
3. The member is not torn down — just steered around until it recovers.

Again, this is operational tooling outside the scope of this repo.

## Gotchas

- **Anycast + UDP 53 is ~fine; anycast + TCP 53 (AXFR, large responses) needs attention.**
  Long-lived TCP sessions can flap to a different member mid-stream if routing changes. For
  AXFR targets, prefer a unicast address.
- **BGP session latency to ECS lambda failovers is faster than route convergence in TGW.**
  Pattern 2 (ALB + R53) is faster for shallow failures; pattern 1 is faster for deep
  failures (entire member/AZ).
- **Don't anycast the GM.** Grid comms traffic must terminate on a specific member's
  LAN1 address, not a shared anycast IP.

## Recommended reading before implementing

- Infoblox deployment guide "Anycast with NIOS" (Infoblox support portal, version-
  specific — 9.0.x has updated BGP fields vs. 8.x).
- AWS "BGP on Transit Gateway" whitepaper.
- Your organization's network team's anycast IP allocation plan.

## Related

- `docs/cidr-planning.md` — VPC CIDR allocation across POPs (anycast IPs sit outside these).
- `docs/upgrade-orchestration.md` — anycast members should be in their own upgrade group,
  upgraded strictly sequentially to preserve anycast coverage throughout the rollout.
