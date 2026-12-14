# ============================================================================
# v2 -> v3 provider migration (infobloxopen/infoblox 2.x -> 3.x)
#
# v3 renamed infoblox_ipv4_network to infoblox_network. This `moved` block
# hands existing v2 state to the new type; the provider converts it, so the
# networks are neither destroyed nor recreated. infoblox_network_view and
# infoblox_zone_auth kept their names, and the provider upgrades their state
# automatically, so they need no block.
#
# Keep this file until every state that used this stack on v2 has run one
# `terraform apply` on v3. It is a no-op for fresh v3 states.
# ============================================================================

moved {
  from = infoblox_ipv4_network.this
  to   = infoblox_network.this
}
