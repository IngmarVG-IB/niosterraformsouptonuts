#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# Cross-POP CIDR overlap detection.
#
# HCL has no native CIDR-overlap function, so the vpc module can only catch
# exact-match collisions at plan time. For proper overlap testing across
# multiple POPs, run this script — it walks every supplied tfstate, extracts
# each VPC's CIDR (from the `vpc_cidr` output / state), and uses Python's
# ipaddress module to test pairwise overlap.
#
# Usage:
#   ./scripts/check-cidr-overlap.sh <path-to-tfstate> [<path> ...]
#
#   # Or, with terraform_remote_state bucket paths (requires aws cli configured):
#   ./scripts/check-cidr-overlap.sh \
#     s3://bucket/niosterraformsouptonuts/use1/stack-1-infra.tfstate \
#     s3://bucket/niosterraformsouptonuts/usw2/stack-1-infra.tfstate \
#     s3://bucket/niosterraformsouptonuts/euw1/stack-1-infra.tfstate
#
# Exits 0 if no overlaps, 1 if any two CIDRs overlap, 2 on usage/parse error.
# ---------------------------------------------------------------------------
set -euo pipefail

if [ $# -lt 2 ]; then
    cat <<EOF
Usage: $0 <tfstate-or-s3-url> <tfstate-or-s3-url> [<more> ...]

Needs at least 2 states to compare. Local paths and s3:// URIs both work.
Each state must have a top-level \`vpc_cidr\` output (present in envs/aws-pop-*).
EOF
    exit 2
fi

which python3 >/dev/null 2>&1 || {
    echo "error: python3 is required for proper CIDR overlap testing" >&2
    exit 2
}
which jq >/dev/null 2>&1 || {
    echo "error: jq is required" >&2
    exit 2
}

tmpdir="$(mktemp -d)"
trap 'rm -rf "${tmpdir}"' EXIT

# Fetch each state, extract its vpc_cidr output, and build a (label,cidr) list.
manifest="${tmpdir}/manifest.txt"
: > "${manifest}"

for src in "$@"; do
    case "${src}" in
        s3://*)
            label="$(basename "${src%%/stack-1-infra.tfstate}")"
            dest="${tmpdir}/${label}.tfstate"
            aws s3 cp --only-show-errors "${src}" "${dest}"
            ;;
        *)
            label="$(basename "$(dirname "${src}")")"
            dest="${src}"
            ;;
    esac

    cidr="$(jq -r '.outputs.vpc_cidr.value // .outputs.node_ips.value // "MISSING"' "${dest}" 2>/dev/null)"
    if [ "${cidr}" = "MISSING" ] || [ -z "${cidr}" ]; then
        # Fall back to scanning the state for the first aws_vpc resource.
        cidr="$(jq -r '[.resources[]? | select(.type=="aws_vpc") | .instances[0].attributes.cidr_block][0] // empty' "${dest}")"
    fi
    if [ -z "${cidr}" ]; then
        echo "warn: could not extract vpc_cidr from ${src} (${label})" >&2
        continue
    fi
    printf '%s\t%s\n' "${label}" "${cidr}" >> "${manifest}"
done

if [ ! -s "${manifest}" ]; then
    echo "error: no CIDRs extracted" >&2
    exit 2
fi

echo ">>> CIDRs under test:"
sed 's/\t/  \t/' "${manifest}"
echo

python3 - "${manifest}" <<'PY'
import sys, ipaddress

manifest = sys.argv[1]
entries = []
with open(manifest) as f:
    for line in f:
        line = line.rstrip('\n')
        if not line:
            continue
        label, cidr = line.split('\t')
        try:
            entries.append((label, ipaddress.ip_network(cidr, strict=False)))
        except ValueError as e:
            print(f"error: {label} has invalid CIDR '{cidr}': {e}", file=sys.stderr)
            sys.exit(2)

overlaps = []
for i in range(len(entries)):
    for j in range(i + 1, len(entries)):
        (la, a), (lb, b) = entries[i], entries[j]
        if a.overlaps(b):
            overlaps.append((la, a, lb, b))

if overlaps:
    print(">>> OVERLAPS DETECTED:")
    for la, a, lb, b in overlaps:
        print(f"    {la} ({a}) overlaps {lb} ({b})")
    sys.exit(1)

print(">>> OK: no CIDR overlaps across the supplied POPs.")
PY
