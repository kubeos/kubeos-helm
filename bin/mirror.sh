#!/bin/sh
# Mirror the pinned Helm deb into the KubeOS archive, unchanged.
#
# WHEN   once per Helm version, from the builder VM, in this repository checkout:
#            bin/mirror.sh --dry-run     # download and verify, publish nothing
#            bin/mirror.sh               # download, verify, publish
# WHY    A KubeOS node must not follow the Helm repository on its own: a Helm major
#        version changes the JSON the dashboard's Helm page reads, and the upstream
#        feed moves without warning. So the Helm repository is not configured on a
#        node at all; helm comes from repo.kubeos.in, copied byte for byte, and only
#        what PINNED lists can be reached by `apt upgrade`. This script is the only
#        thing that puts it there.
# SAFE   Downloads into a temporary directory, verifies the sha256 from PINNED, refuses
#        to publish a file that does not match, and never touches a node. Re-running it
#        is harmless: the archive publisher replaces a package's own stanza.
set -eu

HERE=$(unset CDPATH && cd -- "$(dirname -- "$0")/.." && pwd)
UPSTREAM=${KUBEOS_HELM_UPSTREAM:-https://packages.buildkite.com/helm-linux/helm-debian/any/pool/any/main/h/helm}
PUBLISHER=${KUBEOS_PUBLISHER:-/root/archive-publish.sh}
DRY_RUN=${KUBEOS_MIRROR_DRY_RUN:-0}

log() { printf 'mirror: %s\n' "$*"; }
die() { printf 'mirror: ERROR: %s\n' "$*" >&2; exit 1; }

case ${1:-} in
    --dry-run) DRY_RUN=1 ;;
    '') : ;;
    *) die "unknown argument: $1 (try --dry-run)" ;;
esac

[ -f "$HERE/PINNED" ] || die "no PINNED file next to bin/"
command -v curl >/dev/null 2>&1 || die "curl is not installed"
[ "$DRY_RUN" = 1 ] || [ -x "$PUBLISHER" ] || die "archive publisher not found: $PUBLISHER"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

COUNT=0
while read -r pkg ver sha _rest; do
    case "$pkg" in ''|'#'*) continue ;; esac
    deb="${pkg}_${ver}_amd64.deb"
    log "fetching $deb"
    curl -fsSL -o "$WORK/$deb" "$UPSTREAM/$deb" || die "download failed: $UPSTREAM/$deb"
    got=$(sha256sum "$WORK/$deb" | awk '{print $1}')
    [ "$got" = "$sha" ] || die "$deb does not match PINNED (want $sha, got $got)"
    log "  sha256 OK"
    if [ "$DRY_RUN" = 1 ]; then
        log "  would publish (dry run)"
    else
        KUBEOS_ARCHIVE_ALLOW_FOREIGN=1 "$PUBLISHER" "$WORK/$deb" || die "publishing $deb failed"
    fi
    COUNT=$((COUNT + 1))
done < "$HERE/PINNED"

[ "$COUNT" -gt 0 ] || die "PINNED listed no packages"
log "done: $COUNT package(s)"
