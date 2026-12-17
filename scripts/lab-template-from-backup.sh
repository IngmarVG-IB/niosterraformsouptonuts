#!/usr/bin/env bash
# ============================================================================
# Generate a LAB grid template (docs/grid-template-schema.md) from a Grid
# BACKUP, as the first step of an upgrade rehearsal (docs/upgrade-rehearsal.md).
#
#   ./scripts/lab-template-from-backup.sh --backup prod.bak \
#       --lab-cidr 10.250.0.0/24 > stacks/upgrade-lab/grid-template.yaml
#
# The topology (members, roles, HA, models, NIOS release) is read from the
# backup by `tourniquet backup dump`, so the production grid is never
# contacted. Every lab node gets an address in ONE flat lab subnet; after the
# restore, scripts/lab-restore-backup.sh gives the restored member objects
# those addresses.
#
# The lab is a DOWNSCALED copy by default: a handful of nodes that stand for
# the whole grid, not one VM per production member.
#   --members sample (default): the Grid Master, one Grid Master Candidate and
#       one member of each service profile (DNS, DHCP, DNS+DHCP, ...), the most
#       common profile first, up to --max-nodes nodes (default 5);
#   --members gm:  the Grid Master only;
#   --members all: every standalone member except reporting;
#   --include REGEX adds members by host name, on top of any of these.
# The Grid Master is one standalone node, also when production runs an HA Grid
# Master. Every member without a lab VM is listed as a comment with the lab
# address reserved for it, so building it later is an uncomment. Members of an
# HA pair are listed but not buildable yet: they stay offline in the lab.
#
# Reads only. Needs python3 and, with --backup, tourniquet on PATH.
# ============================================================================
set -euo pipefail

BACKUP=""
DUMP=""
LAB_CIDR="10.250.0.0/24"
LAB_GATEWAY=""
FIRST_HOST="10"
MEMBERS="sample"
MAX_NODES="5"
INCLUDES=()
GM_MODEL=""
MEMBER_MODEL="IB-V926"
POP_NAME="upgrade-lab"
TARGET_PLATFORM="proxmox"
TOURNIQUET="${TOURNIQUET:-tourniquet}"

usage() {
    cat <<EOF
Usage: $0 (--backup FILE | --dump FILE) [options] > grid-template.yaml

Source (one of):
  --backup FILE            Grid backup (.tar.gz, .bak) or onedb.xml; read with
                           'tourniquet backup dump'
  --dump FILE              output of 'tourniquet backup dump' made earlier

Lab addressing:
  --lab-cidr CIDR          the flat, isolated lab subnet (default: 10.250.0.0/24)
  --lab-gateway IP         LAN1 gateway written to every node (default: the
                           first host of --lab-cidr; give it to the jump host)
  --first-host N           host number of the Grid Master; members follow in
                           backup order (default: 10)

Which members get a lab VM (the rest stay offline in the lab grid):
  --members sample|gm|all  sample (default): a downscaled lab. The Grid
                           Master, one Grid Master Candidate and one member of
                           each service profile, the most common first, up to
                           --max-nodes nodes
                           gm: the Grid Master only
                           all: every standalone member except reporting
  --max-nodes N            size of the sample, the Grid Master included
                           (default: 5)
  --include REGEX          also build members whose host name matches, on top
                           of the above (repeatable; never an HA member)

Sizing:
  --gm-model MODEL         lab Grid Master model (default: production's model
                           when it is a vNIOS model, else IB-V1516)
  --member-model MODEL     lab model for every other node (default: IB-V926)

Other:
  --pop-name NAME          grid.pop_name, the VM name prefix (default: upgrade-lab)
  --target-platform NAME   target.platform (default: proxmox)
  --tourniquet PATH        tourniquet executable (default: tourniquet, or
                           \$TOURNIQUET)
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --backup)          BACKUP="$2"; shift 2;;
        --dump)            DUMP="$2"; shift 2;;
        --lab-cidr)        LAB_CIDR="$2"; shift 2;;
        --lab-gateway)     LAB_GATEWAY="$2"; shift 2;;
        --first-host)      FIRST_HOST="$2"; shift 2;;
        --members)         MEMBERS="$2"; shift 2;;
        --max-nodes)       MAX_NODES="$2"; shift 2;;
        --include)         INCLUDES+=("$2"); shift 2;;
        --gm-model)        GM_MODEL="$2"; shift 2;;
        --member-model)    MEMBER_MODEL="$2"; shift 2;;
        --pop-name)        POP_NAME="$2"; shift 2;;
        --target-platform) TARGET_PLATFORM="$2"; shift 2;;
        --tourniquet)      TOURNIQUET="$2"; shift 2;;
        -h|--help)         usage; exit 0;;
        *) echo "unknown arg: $1" >&2; exit 2;;
    esac
done

if [ -n "${BACKUP}" ] && [ -n "${DUMP}" ]; then
    echo "error: give --backup or --dump, not both" >&2; exit 2
fi
if [ -z "${BACKUP}" ] && [ -z "${DUMP}" ]; then
    echo "error: --backup FILE or --dump FILE required" >&2; exit 2
fi
case "${MEMBERS}" in
    sample|gm|all) ;;
    *) echo "error: --members must be sample, gm or all" >&2; exit 2;;
esac
case "${MAX_NODES}" in
    ''|*[!0-9]*|0) echo "error: --max-nodes must be a number, 1 or more" >&2; exit 2;;
esac
command -v python3 >/dev/null 2>&1 || { echo "error: python3 is required" >&2; exit 2; }

tmpdir="$(mktemp -d)"
trap 'rm -rf "${tmpdir}"' EXIT

if [ -n "${BACKUP}" ]; then
    [ -r "${BACKUP}" ] || { echo "error: cannot read ${BACKUP}" >&2; exit 2; }
    command -v "${TOURNIQUET}" >/dev/null 2>&1 || {
        echo "error: ${TOURNIQUET} not found. Install Tourniquet (https://tourniquet.route2uddi.com)," >&2
        echo "       or run 'tourniquet backup dump' elsewhere and pass its output with --dump." >&2
        exit 2
    }
    DUMP="${tmpdir}/dump.json"
    # The dump holds the whole grid model (names, addresses): keep it private.
    ( umask 077; "${TOURNIQUET}" backup dump -o "${DUMP}" "${BACKUP}" >&2 )
fi
[ -r "${DUMP}" ] || { echo "error: cannot read ${DUMP}" >&2; exit 2; }

includes_file="${tmpdir}/includes"
: > "${includes_file}"
for rx in ${INCLUDES[@]+"${INCLUDES[@]}"}; do printf '%s\n' "${rx}" >> "${includes_file}"; done

# -I: isolated mode, so nothing in the current directory (which may hold an
# extracted backup) can shadow a standard-library module.
python3 -I - "${DUMP}" "${LAB_CIDR}" "${LAB_GATEWAY}" "${FIRST_HOST}" "${MEMBERS}" \
    "${includes_file}" "${GM_MODEL}" "${MEMBER_MODEL}" "${POP_NAME}" "${TARGET_PLATFORM}" \
    "${MAX_NODES}" <<'PY'
import ipaddress
import json
import re
import sys
from datetime import datetime, timezone

(dump_path, lab_cidr, lab_gateway, first_host, scope, includes_path,
 gm_model, member_model, pop_name, platform, max_nodes) = sys.argv[1:12]
max_nodes = int(max_nodes)


def die(msg):
    sys.stderr.write(f"error: {msg}\n")
    sys.exit(2)


def q(value):
    """A YAML double-quoted scalar (JSON strings are valid YAML)."""
    return json.dumps("" if value is None else str(value))


def one_line(value):
    return re.sub(r"\s+", " ", str(value or "")).strip()


with open(dump_path, encoding="utf-8") as fh:
    grid = json.load(fh)
members = grid.get("members") or []
if not members:
    die("the backup's grid model has no members")

try:
    net = ipaddress.ip_network(lab_cidr, strict=True)
except ValueError as exc:
    die(f"--lab-cidr: {exc}")
if net.version != 4:
    die("--lab-cidr must be an IPv4 network")
try:
    gateway = ipaddress.ip_address(lab_gateway) if lab_gateway else net.network_address + 1
except ValueError as exc:
    die(f"--lab-gateway: {exc}")
if gateway not in net:
    die(f"--lab-gateway {gateway} is not inside {net}")
if not first_host.isdigit():
    die("--first-host must be a number")
if not re.fullmatch(r"[a-z0-9-]{2,16}", pop_name):
    die("--pop-name must be 2-16 chars, lowercase letters, digits and hyphens")
model_re = re.compile(r"^(IB|TE|CP)-V[0-9]+[a-z]?$")
for label, model in (("--gm-model", gm_model), ("--member-model", member_model)):
    if model and not model_re.fullmatch(model):
        die(f"{label} {model!r} is not a vNIOS model such as IB-V926")
try:
    includes = [re.compile(line) for line in open(includes_path, encoding="utf-8").read().splitlines() if line]
except re.error as exc:
    die(f"--include: {exc}")

gms = [m for m in members if m.get("role") == "grid_master"]
if len(gms) != 1:
    die(f"expected one Grid Master in the backup, found {len(gms)}")
ordered = gms + [m for m in members if m.get("role") != "grid_master"]

# One lab address per member, in backup order, whether it is built or not, so
# uncommenting a member later never moves another member's address.
addresses = {}
host = int(first_host)
last_usable = int(net.broadcast_address) - int(net.network_address) - 1
for m in ordered:
    while True:
        if host > last_usable:
            die(f"{net} has no room for {len(ordered)} members from host {first_host}; use a larger --lab-cidr")
        ip = net.network_address + host
        host += 1
        if ip != gateway:
            break
    addresses[m["host_name"]] = ip

names = {}
taken = set()
for m in ordered:
    base = re.sub(r"[^a-z0-9-]+", "-", m["host_name"].split(".")[0].lower()).strip("-") or "node"
    name, n = base, 2
    while name in taken:
        name, n = f"{base}-{n}", n + 1
    taken.add(name)
    names[m["host_name"]] = name


def is_reporting(m):
    return any(s.get("key") == "reporting" and s.get("enabled") for s in m.get("services") or [])


def template_role(m):
    if m.get("role") == "grid_master":
        return "gm"
    if is_reporting(m):
        return "reporting"
    if m.get("role") == "grid_master_candidate":
        return "gmc"
    return "member"


def template_services(m):
    role = template_role(m)
    if role == "reporting":
        return ["reporting"]
    keys = [s["key"] for s in m.get("services") or [] if s.get("enabled") and s.get("key") in ("dns", "dhcp")]
    return (["grid"] if role in ("gm", "gmc") else []) + keys


def source_model(m):
    models = [a.get("model") for a in m.get("appliances") or [] if a.get("model")]
    return models[0] if models else None


def lab_model(m):
    role = template_role(m)
    src = source_model(m)
    if role == "gm":
        if gm_model:
            return gm_model
        return src if src and model_re.fullmatch(src) else "IB-V1516"
    if role == "reporting":
        return src if src and model_re.fullmatch(src) else "IB-V5005"
    return member_model


def profile(m):
    """What a member does, for the sample: its enabled services."""
    keys = sorted(s["key"] for s in m.get("services") or [] if s.get("enabled") and s.get("key") != "reporting")
    return " + ".join(keys) if keys else "no services"


def included(m):
    return any(rx.search(m["host_name"]) for rx in includes)


def pick_sample():
    """host name -> why it is in the downscaled lab. One Grid Master Candidate, then one member
    per service profile, the profile most members share first, members with no service last."""
    chosen = {}
    room = max_nodes - 1  # the Grid Master
    candidates = [m for m in ordered if template_role(m) == "gmc" and not m.get("ha")]
    if candidates and room > 0:
        others = sum(1 for m in ordered if template_role(m) == "gmc") - 1
        chosen[candidates[0]["host_name"]] = (
            "the lab's Grid Master Candidate" + (f" (production has {others} more)" if others else "")
        )
        room -= 1
    groups = {}
    for m in ordered:
        if template_role(m) == "member":
            groups.setdefault(profile(m), []).append(m)
    ranked = sorted(groups.items(), key=lambda kv: (kv[0] == "no services", -len(kv[1])))
    for name, group in ranked:
        standalone = [m for m in group if not m.get("ha")]
        if not standalone:
            left_out.append(f"{name}: all {len(group)} members are HA pairs, none buildable")
            continue
        if room <= 0:
            left_out.append(f"{name}: {len(group)} members, no room in --max-nodes {max_nodes}")
            continue
        pick = next((m for m in standalone if included(m)), standalone[0])
        doing = "with no service enabled" if name == "no services" else f"running {name}"
        chosen[pick["host_name"]] = f"stands for {len(group)} member{'s' if len(group) != 1 else ''} {doing}"
        room -= 1
    return chosen


left_out = []
sample = pick_sample() if scope == "sample" else {}


def built(m):
    """(build it?, the reason either way)"""
    role = template_role(m)
    if role == "gm":
        return True, ""
    if m.get("ha"):
        return False, "HA pair: not buildable by this workflow yet, stays offline in the lab"
    if m["host_name"] in sample:
        return True, sample[m["host_name"]]
    if included(m):
        return True, "added with --include"
    if role in ("gmc", "member") and scope == "all":
        return True, ""
    if role == "reporting":
        return False, "reporting member: left offline (--include its host name to build it)"
    if scope == "sample":
        return False, f"not in the sample: another member stands for its profile ({profile(m)})" if role == "member" \
            else "not in the sample: the lab has one Grid Master Candidate"
    return False, f"not in --members {scope}"


def entry(m, comment=False):
    pre = "  # " if comment else "  "
    lan1 = "{}/{}".format(addresses[m["host_name"]], net.prefixlen)
    lines = [
        f"- name: {q(names[m['host_name']])}",
        f"  host_name: {q(m['host_name'])}",
        f"  role: {q(template_role(m))}",
        f"  services: {json.dumps(template_services(m))}",
        f"  model: {q(lab_model(m))}",
        f"  lan1_ipv4_cidr: {q(lan1)}",
        f"  lan1_ipv4_gateway: {q(gateway)}",
    ]
    return "\n".join(pre + line for line in lines)


def describe(m):
    bits = [m.get("role", "member").replace("_", " ")]
    if m.get("ha"):
        bits.append("HA pair")
    src = source_model(m)
    if src:
        bits.append(src)
    lan = [a.get("lan_ip") for a in m.get("appliances") or [] if a.get("lan_ip")]
    prod = m.get("vip") or (lan[0] if lan else None)
    if prod:
        bits.append(f"production {prod}")
    return ", ".join(bits)


full_version = one_line(grid.get("nios_version"))
release = re.match(r"\d+\.\d+\.\d+", full_version)
release = release.group(0) if release else ""
gm = gms[0]
build, skip = [], []
for m in ordered:
    ok, why = built(m)
    (build if ok else skip).append((m, why))

out = []
out.append(f"""# Generated by scripts/lab-template-from-backup.sh ({datetime.now(timezone.utc):%Y-%m-%dT%H:%M:%SZ})
# from a backup of grid {q(one_line(grid.get('name')))}: NIOS {full_version or 'unknown'}, {len(members)} members,
# {grid.get('object_count', 'unknown')} database objects.
#
# This describes an UPGRADE LAB, not a replacement grid: {len(build)} of the {len(members)} members
# get a lab VM, each with an address in the lab subnet {net}, and join a
# Grid Master that is restored from the backup. The other members stay
# offline in the lab grid. Runbook: docs/upgrade-rehearsal.md.
#
# REVIEW before applying:
#   - the lab subnet must be ISOLATED from production (no route, no shared L2);
#   - the vNIOS image or template must be NIOS {release or '<the backup release>'}, the release of the backup;
#   - set the target.{platform} placement below;
#   - the Grid Master model: a restore needs room for the production database.
schema_version: 1

grid:
  name: {q(one_line(grid.get('name')) or 'Infoblox')}
  pop_name: {q(pop_name)}
  licensing_mode: "static"   # static | flex | flex_msp: match production
  nios_version: {q(release or '9.0.8')}
  ntp_servers:
    - {q(gateway)}             # an NTP source inside the lab (the jump host), or remove""")

out.append(f"""
target:
  platform: {q(platform)}""")
if platform == "proxmox":
    out.append("""  proxmox:
    node_name: "pve1"            # TODO: PVE cluster node
    storage_pool: "local-lvm"    # TODO: SSD-backed pool
    snippets_storage_pool: "local"
    template_vm_id: 9000         # TODO: vNIOS template VM at the backup's release
    bridge_mgmt: "vmbr-lab"      # TODO: the ISOLATED lab bridge
    bridge_lan1: "vmbr-lab"      # TODO: the ISOLATED lab bridge""")
else:
    out.append(f"""  {platform}:
    # TODO: fill in {platform} placement per docs/grid_node_contract.md.
    # stacks/migration (which stacks/upgrade-lab wraps) provisions Proxmox
    # today; see stacks/migration/README.md, "Retargeting another platform".""")

out.append("\nmembers:")
for m, why in build:
    out.append(f"  # {describe(m)}")
    if why:
        out.append(f"  # {why}")
    if m is gm and m.get("ha"):
        out.append("  # Production runs an HA Grid Master; the lab Grid Master is one node.")
    out.append(entry(m))
    out.append("")

if skip:
    out.append("  # ------------------------------------------------------------------------")
    out.append("  # Members that get NO lab VM. They stay offline in the restored lab grid and")
    out.append("  # are declared offline to Tourniquet. To build one, uncomment its entry (the")
    out.append("  # lab address is already reserved for it) and apply again.")
    out.append("  # ------------------------------------------------------------------------")
    for m, why in skip:
        out.append(f"  # {m['host_name']}: {describe(m)}")
        out.append(f"  #   {why}")
        if not m.get("ha"):
            out.append(entry(m, comment=True))
        out.append("")

print("\n".join(out).rstrip() + "\n")

sys.stderr.write(
    f"lab template: {len(build)} of {len(members)} members get a lab VM in {net} "
    f"(gateway {gateway}); {len(skip)} stay offline.\n"
)
for m, why in build:
    sys.stderr.write(f"  {names[m['host_name']]:<16} {m['host_name']}" + (f"  ({why})" if why else "") + "\n")
for line in left_out:
    sys.stderr.write(f"  not sampled: {line}\n")
if any("no room" in line for line in left_out):
    sys.stderr.write("  Raise --max-nodes or use --include REGEX to add a member of a profile that was not sampled.\n")
ha_gmcs = [m["host_name"] for m, _ in skip if m.get("role") == "grid_master_candidate"]
if ha_gmcs:
    sys.stderr.write(
        "note: Grid Master Candidates without a lab VM: " + ", ".join(ha_gmcs) + ".\n"
        "      scripts/lab-restore-backup.sh clears their candidate flag in the lab grid,\n"
        "      because Tourniquet never leaves an offline candidate out of an upgrade.\n"
    )
PY
