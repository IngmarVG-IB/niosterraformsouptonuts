# Permanent-license registration (manual, one-time per member)

Infoblox licensing has **no public REST API**. You stand up the Grid with 60-day temp licenses
(baked into the bootstrap user-data) and then register permanent licenses via the Infoblox
support portal. This doc walks through the end-to-end flow.

## Prerequisites

- Grid is up and the UI reachable (either via bastion SSM port-forward, EIP, or VPN).
- You have an Infoblox **support account** at <https://support.infoblox.com/>.
- The licenses you purchased from Infoblox are visible under "My Licenses" / the order number.

## Terminology

| Term           | What it is                                                            |
|----------------|-----------------------------------------------------------------------|
| Hardware ID    | Per-appliance unique ID. **Same value as the Serial Number** for vNIOS. Required for static licenses. |
| LPC_UID        | License Pool Container Unique ID. Grid-level. Required for dynamic (pool) licenses. |
| Static license | License bound to a specific member's hardware ID. Common.             |
| Dynamic license| Floating license from a pool, assigned by the Grid Master at startup. Recommended for large grids. |

## Step 1 — Harvest hardware IDs and LPC_UID

Once the Grid is formed (temp_license allows this for 60 days), run:

```bash
# The script reads the password from ADMIN_PASSWORD (or NIOS_PASSWORD), which keeps
# it off the command line. TLS is verified by default: set NIOS_CA_CERT or
# NIOS_TLS_PINNED_PUBKEY, or NIOS_TLS_INSECURE=true for a fresh grid that is still
# on its self-signed certificate.
export ADMIN_PASSWORD="$(terraform -chdir=envs/aws-pop-us-east-1 output -raw _admin_password)"
./scripts/collect-license-artifacts.sh \
  --gm-vip "$(terraform -chdir=envs/aws-pop-us-east-1 output -raw gm_vip_private_ip)" \
  > licenses-todo.csv
```

Output:

```csv
name,role,model,hardware_id,lpc_uid
gm-a,gm,IB-V1516,5250a5ab7b3d4c98a1e0d11f,ibap-lpc-5a7e72c7b3e0
gm-b,gm,IB-V1516,5a7e72c7b3e0f4c98a1e0d11,ibap-lpc-5a7e72c7b3e0
gmc-a,gmc,IB-V1516,98a1e0d11f5250a5ab7b3d4c,ibap-lpc-5a7e72c7b3e0
mem-dns-a,member,IB-V926,7b3d4c98a1e0d11f5250a5ab,ibap-lpc-5a7e72c7b3e0
...
```

## Step 2 — Register **static** licenses in the support portal

For each member:

1. <https://support.infoblox.com/> → log in.
2. **Licenses** → **Submit a license key registration form**.
3. Paste the member's `hardware_id` into both the **Serial Number** and **Hardware ID** fields.
4. Select the purchased model and feature set (must match what you bought).
5. Submit. The returned license key(s) arrive by email or on-screen.

Copy each returned license string.

## Step 3 — (Optional) Register **dynamic** pool licenses

1. Open a support case with Infoblox.
2. Provide the Grid's **LPC_UID** from the CSV.
3. Support emails back the dynamic license string(s).

## Step 4 — Paste returned strings into the phase-2 tfvars

```bash
cd stacks/grid-objects
cp licenses.auto.tfvars.example licenses.auto.tfvars
```

Edit `licenses.auto.tfvars`:

```hcl
member_licenses = {
  "gm-a"      = { license_string = "<string from portal>" },
  "gm-b"      = { license_string = "<string from portal>" },
  "gmc-a"     = { license_string = "<string from portal>" },
  "mem-dns-a" = { license_string = "<string from portal>" },
  "mem-dns-b" = { license_string = "<string from portal>" },
  "rpt-a"     = { license_string = "<string from portal>" },
}

pool_licenses = {
  "grid-vnios-pool" = {
    license_string = "<pool string from Infoblox Support>"
    type           = "vnios"
  }
  "grid-dns-pool" = {
    license_string = "<pool string from Infoblox Support>"
    type           = "dns"
  }
}
```

## Step 5 — Apply phase-2

```bash
cd stacks/grid-objects
cp backend.tf.example backend.tf   # (edit bucket/key)
cp providers.tf.example providers.tf # (edit GM VIP and admin password)
terraform init
terraform apply -parallelism=1
```

The provider has no license resource, so the stack installs each string through WAPI
directly: it uploads the string as a license file (`fileop?_function=uploadinit`, then the
upload) and calls `fileop?_function=update_licenses` with the upload token. NIOS matches each
license to the member it was issued for, so the `member_licenses` keys are only labels, and
the pool `type` is not sent to WAPI (the string encodes it). A rejected string fails the
apply with WAPI's error (for example "Invalid license"). Set the `NIOS_*` environment
variables, including one of the TLS options, as described in
[`stacks/grid-objects/README.md`](../stacks/grid-objects/README.md).

## Step 6 — Verify

In the NIOS UI: **Administration → Licenses**. Every member should show
`License Status: Active` with no 60-day expiry. Dynamic pool licenses appear in the Grid's
license pool container.

## FLEX deployments

If you applied phase-1 with `licensing_mode = "flex"` or `"flex_msp"`, **do not follow the
static flow above** — FLEX uses a different, single-key portal workflow. See
[flex-licensing.md](flex-licensing.md).

## Gotchas

- **Hardware ID = Serial Number**. Paste the SAME value into both fields on the portal.
- **Pool licenses are not supported as temporary licenses.** You cannot "try before you buy" a
  pool.
- **Dynamic licenses key on LPC_UID, not hardware ID**. Moving a member to a different Grid
  invalidates its pool lease.
- If a member is replaced (e.g. terraform apply recreates an instance because the AMI changed),
  its hardware ID changes → its static license becomes invalid → re-register on the portal.
- The support portal has no public API. This step is unavoidable unless/until Infoblox exposes
  one.
