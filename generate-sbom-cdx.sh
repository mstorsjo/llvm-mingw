#!/bin/sh
#
# Assembles the complete CycloneDX 1.7 SBOM (sbom.cdx.json) for an
# llvm-mingw toolchain distribution, from the per-component fragments
# recorded by generate-sbom-metadata.sh during the build.
#
# usage: generate-sbom-cdx.sh [prefix] [outdir]
#
# Reads $PREFIX/sbom/components.d/*.json (written by
# generate-sbom-metadata.sh as each component is built) and produces
# $PREFIX/sbom/sbom.cdx.json describing the whole distribution: the
# llvm-mingw framework itself (identified from the repo this script
# lives in, so forks record their own identity) containing every
# component that was actually recorded into this prefix.

set -e

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

DEST_PREFIX=$1
DEST_PREFIX=${DEST_PREFIX:-${PREFIX:-}}
if [ -z "$DEST_PREFIX" ]; then
    echo "usage: $0 [prefix] [outdir]" >&2
    exit 1
fi
OUTDIR=${2:-$DEST_PREFIX/sbom}
FRAGDIR=$OUTDIR/components.d

if [ ! -d "$FRAGDIR" ]; then
    echo "$0: No components.d in $OUTDIR; nothing was recorded, skipping" >&2
    exit 0
fi

# Aggregate identity: same derivation as generate-sbom-metadata.sh (the
# origin remote of the llvm-mingw checkout this script lives in), plus
# the aggregate's own pinned commit and human-readable version.
REMOTE_URL=$(git -C "$SCRIPT_DIR" remote get-url origin 2>/dev/null || true)

AGG_REPO=
case "$REMOTE_URL" in
    git@github.com:*)       AGG_REPO=${REMOTE_URL#git@github.com:} ;;
    ssh://git@github.com/*)  AGG_REPO=${REMOTE_URL#ssh://git@github.com/} ;;
    https://github.com/*)    AGG_REPO=${REMOTE_URL#https://github.com/} ;;
    http://github.com/*)     AGG_REPO=${REMOTE_URL#http://github.com/} ;;
esac
AGG_REPO=${AGG_REPO%\.git}
AGG_REPO=${AGG_REPO%/}
# Accept a plain owner/repo only (exactly one "/").
case "$AGG_REPO" in
    ""|*[!A-Za-z0-9._/-]*|*/*/*) AGG_REPO="" ;;
esac
AGG_REPO=${SBOM_OWNER_REPO:-${AGG_REPO:-mstorsjo/llvm-mingw}}

DIST_URL=${SBOM_DISTRIBUTION_URL:-https://github.com/$AGG_REPO}
AGG_HASH=$(git -C "$SCRIPT_DIR" rev-parse HEAD 2>/dev/null || true)
AGG_DESC=$(git -C "$SCRIPT_DIR" describe --tags --long 2>/dev/null || true)
[ -n "$AGG_DESC" ] || AGG_DESC=$AGG_HASH

UUID=
if [ -r /proc/sys/kernel/random/uuid ]; then
    UUID=$(cat /proc/sys/kernel/random/uuid)
elif command -v uuidgen >/dev/null; then
    # uuidgen on macOS prints an uppercase UUID; the CycloneDX schema
    # requires lowercase hex in serialNumber, so normalize it here.
    # (Explicit A-F range: byte-level, immune to locale collation.)
    UUID=$(uuidgen | tr 'ABCDEF' 'abcdef')
fi
if [ -z "$UUID" ]; then
    echo "$0: No source of UUIDs found (need /proc or uuidgen)" >&2
    exit 1
fi

TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# Collect the bom-refs of every recorded component; the fragments
# themselves are streamed into the document below (keeping their own
# formatting intact).
COMPONENT_REFS=
first=true
for f in "$FRAGDIR"/*.json; do
    [ -e "$f" ] || break
    ref=$(sed -n 's/.*"bom-ref": "\([^"]*\)".*/\1/p' "$f" | head -n 1)
    [ -n "$ref" ] || continue
    if $first; then first=false; else COMPONENT_REFS="$COMPONENT_REFS "; fi
    COMPONENT_REFS="$COMPONENT_REFS$f"
done
if [ -z "$COMPONENT_REFS" ]; then
    echo "$0: No usable component fragments in $FRAGDIR, skipping" >&2
    exit 0
fi

{
    printf '{\n'
    printf '\t"bomFormat": "CycloneDX",\n'
    printf '\t"specVersion": "1.7",\n'
    printf '\t"serialNumber": "urn:uuid:%s",\n' "$UUID"
    printf '\t"version": 1,\n'
    printf '\t"metadata": {\n'
    printf '\t\t"timestamp": "%s",\n' "$TIMESTAMP"
    printf '\t\t"lifecycles": [\n\t\t\t{\n\t\t\t\t"phase": "build"\n\t\t\t}\n\t\t],\n'
    printf '\t\t"tools": {\n'
    printf '\t\t\t"components": [\n'
    printf '\t\t\t\t{\n'
    printf '\t\t\t\t\t"type": "application",\n'
    printf '\t\t\t\t\t"name": "generate-sbom-cdx.sh",\n'
    printf '\t\t\t\t\t"version": "%s",\n' "$AGG_DESC"
    printf '\t\t\t\t\t"bom-ref": "org.llvm-mingw.sbom-generator"\n'
    printf '\t\t\t\t}\n\t\t\t]\n'
    printf '\t\t},\n'
    printf '\t\t"component": {\n'
    printf '\t\t\t"type": "framework",\n'
    printf '\t\t\t"bom-ref": "org.llvm-mingw",\n'
    printf '\t\t\t"name": "llvm-mingw",\n'
    printf '\t\t\t"version": "%s",\n' "$AGG_DESC"
    printf '\t\t\t"licenses": [\n\t\t\t\t{\n\t\t\t\t\t"license": {\n\t\t\t\t\t\t"id": "ISC"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t],\n'
    printf '\t\t\t"externalReferences": [\n'
    printf '\t\t\t\t{\n\t\t\t\t\t"type": "website",\n\t\t\t\t\t"url": "%s"\n\t\t\t\t},\n' "$DIST_URL"
    printf '\t\t\t\t{\n\t\t\t\t\t"type": "vcs",\n\t\t\t\t\t"url": "%s"\n\t\t\t\t},\n' "$DIST_URL"
    printf '\t\t\t\t{\n\t\t\t\t\t"type": "distribution",\n\t\t\t\t\t"url": "%s"\n\t\t\t\t},\n' "$DIST_URL"
    printf '\t\t\t\t{\n\t\t\t\t\t"type": "source-distribution",\n\t\t\t\t\t"url": "%s"\n\t\t\t\t}\n\t\t\t],\n' "${DIST_URL}/archive/${AGG_HASH}.zip"
    printf '\t\t\t"purl": "pkg:github/%s@%s"\n' "$AGG_REPO" "$AGG_HASH"
    printf '\t\t}\n'
    printf '\t},\n'
    printf '\t"components": [\n'
    prev=
    for f in $COMPONENT_REFS; do
        [ -n "$prev" ] && printf '%s,\n' "$prev"
        # $(cat) strips the fragment's trailing newline so the element
        # separator lands on the closing line, as in hand-written JSON.
        prev=$(cat "$f")
    done
    printf '%s\n' "$prev"
    printf '\t],\n'
    printf '\t"dependencies": [\n'
    printf '\t\t{\n'
    printf '\t\t\t"ref": "org.llvm-mingw",\n'
    printf '\t\t\t"dependsOn": [\n'
    prev=
    for f in $COMPONENT_REFS; do
        ref=$(sed -n 's/.*"bom-ref": "\([^"]*\)".*/\1/p' "$f" | head -n 1)
        [ -n "$prev" ] && printf '%s,\n' "$prev"
        prev=$(printf '\t\t\t\t"%s"' "$ref")
    done
    printf '%s\n' "$prev"
    printf '\t\t\t]\n'
    printf '\t\t}\n'
    printf '\t]\n'
    printf '}\n'
} > "$OUTDIR/sbom.cdx.json"

# Legacy intermediates from earlier iterations of the SBOM scripts;
# harmless to remove, kept out of the shipped tree.
rm -f "$OUTDIR/upstream-purls.txt" "$OUTDIR/upstream-components.json"

echo "$0: Assembled $OUTDIR/sbom.cdx.json (aggregate $AGG_REPO at $AGG_HASH)"
