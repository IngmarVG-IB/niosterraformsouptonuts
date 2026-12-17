#!/usr/bin/env bash
# ============================================================================
# Sanitize a Grid backup for a LAB restore: remove the Infoblox Portal join
# token, so a lab grid restored from it cannot register in the customer's
# Infoblox Portal account (docs/upgrade-rehearsal.md).
#
#   ./scripts/lab-sanitize-backup.sh --in prod.bak --out prod.lab.bak
#   ./scripts/lab-sanitize-backup.sh --check prod.lab.bak
#
# Why: a backup holds the join token of the Grid and of every member that
# overrides it. Restored on a grid that can reach the internet, DNS Forwarding
# Proxy, Cloud Grid Management and the services deployed from the Portal
# (NIOS Grid Connector among them) come up with that token, and the lab nodes
# appear as hosts in the production account. Isolation prevents it; this
# removes the cause, so a lab that turns out to have a way out stays harmless.
#
# What it changes, in onedb.xml inside the archive and nowhere else:
#   - every join token (Grid level and member overrides) is emptied, and the
#     member switches that say "use my own token" are turned off;
#   - the legacy per-node Portal access key is emptied;
#   - Cloud Grid Management and Infoblox IQ are turned off where the backup has
#     a switch for them: both depend on the token, and NIOS refuses to remove
#     the token while Cloud Grid Management is on.
# Nothing else in the backup is touched: every other file is copied as it is.
#
# The input file is never modified. The values removed are never printed.
#
# FOR LAB RESTORES ONLY. A production restore, a Grid Master replacement or a
# migration needs the join token: restore the original backup there.
#
# Exit codes: 0 done (or --check: clean), 10 --check: Portal credentials
# present, 12 something could not be removed and no output was written,
# 2 usage or unreadable file. Needs python3.
# ============================================================================
set -euo pipefail

IN=""
OUT=""
CHECK=""
FORCE=false

usage() {
    cat <<EOF
Usage: $0 --in BACKUP [--out FILE] [--force]
       $0 --check BACKUP

  --in BACKUP    the Grid backup to sanitize (.bak, .tar.gz); never modified
  --out FILE     the sanitized copy (default: BACKUP with .lab.bak)
  --force        overwrite --out if it exists
  --check FILE   only report: exit 0 when the backup holds no Portal join
                 token or access key, 10 when it does

For lab restores only: a production restore needs the original backup.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --in)      IN="$2"; shift 2;;
        --out)     OUT="$2"; shift 2;;
        --check)   CHECK="$2"; shift 2;;
        --force)   FORCE=true; shift;;
        -h|--help) usage; exit 0;;
        *) echo "unknown arg: $1" >&2; exit 2;;
    esac
done

command -v python3 >/dev/null 2>&1 || { echo "error: python3 is required" >&2; exit 2; }
if [ -n "${CHECK}" ] && [ -n "${IN}" ]; then echo "error: give --in or --check, not both" >&2; exit 2; fi
if [ -z "${CHECK}" ] && [ -z "${IN}" ]; then usage >&2; exit 2; fi
src="${CHECK:-${IN}}"
[ -r "${src}" ] || { echo "error: cannot read ${src}" >&2; exit 2; }
if [ -z "${CHECK}" ]; then
    if [ -z "${OUT}" ]; then
        case "${IN}" in
            *.tar.gz) OUT="${IN%.tar.gz}.lab.bak";;
            *.*)      OUT="${IN%.*}.lab.bak";;
            *)        OUT="${IN}.lab.bak";;
        esac
    fi
    [ "${OUT}" != "${IN}" ] || { echo "error: --out must differ from --in" >&2; exit 2; }
    if [ -e "${OUT}" ] && [ "${FORCE}" != true ]; then
        echo "error: ${OUT} exists (use --force to overwrite)" >&2; exit 2
    fi
fi

# The sanitized copy is still a production backup: keep it private.
umask 077

# -I: isolated mode, so nothing in the current directory can shadow a
# standard-library module.
python3 -I - "${src}" "${OUT}" "${CHECK:+check}" <<'PY'
import copy
import gzip
import os
import re
import sys
import tarfile
import tempfile

src, out, mode = sys.argv[1], sys.argv[2], sys.argv[3]
check_only = mode == "check"

END = b"</OBJECT>"
# Cheap test first: most objects have nothing to do with the Portal.
TRIGGER = re.compile(rb"join_token|csp_access_key|federation|infoblox_iq|cloud_grid_management", re.I)
PROPERTY = re.compile(rb"<PROPERTY\b[^>]*>")
ATTR_NAME = re.compile(rb'\bNAME="([^"]*)"')
ATTR_VALUE = re.compile(rb'(\bVALUE=")([^"]*)(")')
BOOLEANS = (b"true", b"false")

# Secrets: the value is emptied.
SECRET = re.compile(r"^(csp_access_key|.*join_token)$")
# Switches that only make sense with a token: turned off.
TOKEN_SWITCH = re.compile(r"^(use|override|enable)_.*join_token$")
# Cloud Grid Management ("federation" in the database and in WAPI) and Infoblox IQ.
CLOUD_SWITCH = re.compile(
    r"^(enable_federation|federation_enabled|(enable_)?cloud_grid_management(_enabled)?"
    r"|(enable_)?infoblox_iq(_enabled)?)$"
)
# Booleans that mention the token but are not a credential or a dependency of one.
LEAVE = {"enable_force_sync_join_token_to_gmc", "force_sync_join_token_to_gmc"}


class Findings:
    def __init__(self):
        self.rows = []       # (object type, object name, property, action)
        self.secrets = set() # values removed, for the residue scan; never printed
        self.stuck = []      # properties that hold a credential and could not be rewritten

    @property
    def credentials(self):
        return [r for r in self.rows if r[3] in ("emptied", "holds a value")]


def describe(obj):
    kind = re.search(rb'NAME="__type"\s+VALUE="([^"]*)"', obj)
    label = None
    for key in (b"host_name", b"name"):
        m = re.search(rb'NAME="' + key + rb'"\s+VALUE="([^"]*)"', obj)
        if m:
            label = m.group(1).decode("utf-8", "replace")
            break
    kind = kind.group(1).decode("utf-8", "replace").rsplit(".", 1)[-1] if kind else "?"
    return kind, label or "-"


def process(obj, found):
    """One <OBJECT>...</OBJECT>: return it with the Portal credentials removed."""
    if not TRIGGER.search(obj):
        return obj
    kind, label = None, None

    def rewrite(match):
        nonlocal kind, label
        tag = match.group(0)
        name = ATTR_NAME.search(tag)
        if not name:
            return tag
        prop = name.group(1).decode("utf-8", "replace")
        low = prop.lower()
        if low in LEAVE or not (SECRET.match(low) or TOKEN_SWITCH.match(low) or CLOUD_SWITCH.match(low)):
            return tag
        if kind is None:
            kind, label = describe(obj)
        value = ATTR_VALUE.search(tag)
        if not value:
            # A property written as element text instead of a VALUE attribute.
            if SECRET.match(low) and not TOKEN_SWITCH.match(low):
                found.stuck.append((kind, label, prop))
            return tag
        current = value.group(2)
        if TOKEN_SWITCH.match(low) or CLOUD_SWITCH.match(low):
            if current.lower() != b"true":
                return tag
            if check_only:
                action = "holds a value" if TOKEN_SWITCH.match(low) else "is on"
            else:
                action = "turned off"
            found.rows.append((kind, label, prop, action))
            return tag[: value.start(2)] + b"false" + tag[value.end(2):]
        # A secret. A boolean under such a name is a switch this script does not know: leave it.
        if not current or current.lower() in BOOLEANS:
            return tag
        found.secrets.add(current)
        found.rows.append((kind, label, prop, "holds a value" if check_only else "emptied"))
        return tag[: value.start(2)] + tag[value.end(2):]

    return PROPERTY.sub(rewrite, obj)


def transform(reader, writer, found):
    """Stream onedb.xml object by object; the file can be several gigabytes."""
    buf = b""
    while True:
        chunk = reader.read(1 << 20)
        if not chunk:
            break
        buf += chunk
        pos, parts = 0, []
        while True:
            end = buf.find(END, pos)
            if end < 0:
                break
            end += len(END)
            parts.append(process(buf[pos:end], found))
            pos = end
        if writer is not None:
            writer.write(b"".join(parts))
        buf = buf[pos:]
    if writer is not None:
        writer.write(buf)


def is_onedb(name):
    return name.rstrip("/").rsplit("/", 1)[-1] in ("onedb.xml", "onedb.xml.gz")


def open_archive(path):
    with open(path, "rb") as fh:
        head = fh.read(8)
    if head.startswith(b"Salted__"):
        sys.exit(f"error: {path} looks like an OpenSSL-encrypted backup; decrypt it first.")
    try:
        return tarfile.open(path, mode="r:*"), head.startswith(b"\x1f\x8b")
    except tarfile.TarError:
        sys.exit(f"error: {path} is not a NIOS backup archive (tar or tar.gz).")


def residue(path, secrets):
    """Members of the archive that still hold one of the removed values, also inside gzip."""
    needles = [s for s in secrets if len(s) >= 12]
    if not needles:
        return []
    keep = max(len(n) for n in needles) - 1
    hits = []
    archive, _ = open_archive(path)
    with archive:
        for member in archive:
            if not member.isfile():
                continue
            raw = archive.extractfile(member)
            head = raw.read(2)
            raw.seek(0)
            streams = [raw]
            if head == b"\x1f\x8b":
                streams.append(gzip.GzipFile(fileobj=archive.extractfile(member)))
            for stream in streams:
                tail = b""
                try:
                    while True:
                        chunk = stream.read(1 << 20)
                        if not chunk:
                            break
                        window = tail + chunk
                        if any(n in window for n in needles):
                            hits.append(member.name)
                            break
                        tail = window[-keep:] if keep else b""
                except (OSError, EOFError):
                    pass  # not really gzip, or truncated: the raw scan already covered it
                if member.name in hits:
                    break
    return hits


def report(found, header):
    print(header)
    if not found.rows:
        print("  nothing: the backup holds no Infoblox Portal join token or access key.")
        return
    width = max(len(f"{k} {n}") for k, n, _, _ in found.rows)
    for kind, label, prop, action in found.rows:
        print(f"  {f'{kind} {label}':<{width}}  {prop}: {action}")


found = Findings()
archive, gzipped = open_archive(src)
seen_onedb = False

if check_only:
    with archive:
        for member in archive:
            if member.isfile() and is_onedb(member.name):
                seen_onedb = True
                stream = archive.extractfile(member)
                if member.name.endswith(".gz"):
                    stream = gzip.GzipFile(fileobj=stream)
                transform(stream, None, found)
    if not seen_onedb:
        sys.exit(f"error: no onedb.xml in {src}: not a Grid backup.")
    report(found, f"{src}:")
    if found.credentials or found.stuck:
        print("This backup holds Infoblox Portal credentials. Sanitize it before a lab restore:")
        print(f"  scripts/lab-sanitize-backup.sh --in {src}")
        sys.exit(10)
    sys.exit(0)

out_dir = os.path.dirname(os.path.abspath(out))
fd, partial = tempfile.mkstemp(prefix=".lab-sanitize-", dir=out_dir)
os.close(fd)
try:
    with archive, tarfile.open(
        partial, format=tarfile.GNU_FORMAT, **({"mode": "w:gz", "compresslevel": 6} if gzipped else {"mode": "w"})
    ) as target:
        for member in archive:
            if not member.isfile():
                target.addfile(member)
                continue
            if not is_onedb(member.name):
                target.addfile(member, archive.extractfile(member))
                continue
            seen_onedb = True
            with tempfile.TemporaryFile(dir=out_dir) as scratch:
                reader = archive.extractfile(member)
                if member.name.endswith(".gz"):
                    with gzip.GzipFile(fileobj=scratch, mode="wb", mtime=0) as packed:
                        transform(gzip.GzipFile(fileobj=reader), packed, found)
                else:
                    transform(reader, scratch, found)
                scratch.flush()
                rewritten = copy.copy(member)
                rewritten.size = scratch.tell()
                scratch.seek(0)
                target.addfile(rewritten, scratch)
    if not seen_onedb:
        sys.exit(f"error: no onedb.xml in {src}: not a Grid backup.")
    if found.stuck:
        for kind, label, prop in found.stuck:
            print(f"error: {kind} {label}: {prop} is stored in a form this script cannot rewrite.", file=sys.stderr)
        sys.exit(12)
    left = residue(partial, found.secrets)
    if left:
        print("error: a removed value is also stored outside onedb.xml, in: " + ", ".join(sorted(set(left))), file=sys.stderr)
        print("       No sanitized backup was written. Use a lab with no way out, or ask Infoblox Support.", file=sys.stderr)
        sys.exit(12)
    os.replace(partial, out)
    partial = None
finally:
    if partial and os.path.exists(partial):
        os.unlink(partial)

report(found, f"{src} -> {out}")
if found.rows:
    print("The values removed are no longer in the copy. The original file is unchanged and still holds them.")
print("For a lab restore only. A production restore or a migration needs the original backup.")
PY
