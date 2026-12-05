#!/usr/bin/env bash
# Fetch the static aarch64 busybox that build-initramfs.sh packs as /bin/busybox.
#
# No binary is tracked in this repository, so a fresh clone has to obtain it once.
# Both the .deb and the binary inside it are pinned by sha256; a mismatch is a hard
# error, never a silent fallback.
#
# Usage: scripts/fetch-busybox-static.sh [--dest DIR] [--url URL] [--force]
set -uo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BUILD_ROOT=${BUILD_ROOT:-$REPO_ROOT/.build}
DEST=${BUILD_ROOT}/tools/busybox-static
URL=${BUSYBOX_URL:-http://ports.ubuntu.com/ubuntu-ports/pool/universe/b/busybox/busybox-static_1.38.0-3ubuntu5_arm64.deb}
DEB_SHA256=5e22d429bb61722261fd1bb37c7c9dc8a5fa9e157f4848e9549ede1ed3d2ea12
BIN_SHA256=f0e633e4b38b46b8bb4928489155c5edf3ca04beda2d555bbdd193e54e7c9315
FORCE=0

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
say() { printf '%s\n' "$*"; }

usage() {
    cat <<'USAGE'
usage: scripts/fetch-busybox-static.sh [options]
  --dest DIR   where to unpack the busybox tree (default: .build/tools/busybox-static)
  --url URL    override the .deb URL (the sha256 pins still apply)
  --force      download again even if the unpacked binary is already correct
USAGE
    exit 0
}

while [ $# -gt 0 ]; do
    case "$1" in
        --dest)  DEST=$2; shift 2 ;;
        --url)   URL=$2; shift 2 ;;
        --force) FORCE=1; shift ;;
        -h|--help) usage ;;
        *) die "unknown argument: $1" ;;
    esac
done

BIN=$DEST/root/usr/bin/busybox-static

sha_of() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

if [ "$FORCE" -eq 0 ] && [ -x "$BIN" ] && [ "$(sha_of "$BIN")" = "$BIN_SHA256" ]; then
    say "$BIN"
    exit 0
fi

command -v curl >/dev/null 2>&1 || die 'curl is required to fetch busybox'
command -v bsdtar >/dev/null 2>&1 || die 'bsdtar (libarchive) is required to unpack the .deb'
command -v sha256sum >/dev/null 2>&1 || die 'sha256sum is required'

CACHE=$DEST/.cache
DEB=$CACHE/busybox-static.deb
mkdir -p "$CACHE" || die "cannot create $CACHE"

if [ "$FORCE" -eq 1 ] || [ ! -f "$DEB" ] || [ "$(sha_of "$DEB")" != "$DEB_SHA256" ]; then
    rm -f "$DEB"
    say "fetching $(basename "$URL")"
    curl -fsSL --max-time 120 -o "$DEB" "$URL" || die "download failed: $URL"
    got=$(sha_of "$DEB")
    [ "$got" = "$DEB_SHA256" ] || die "sha256 mismatch for $(basename "$DEB"): got $got, expected $DEB_SHA256"
fi

WORK=$(mktemp -d) || die 'cannot create a temporary directory'
trap 'rm -rf "$WORK"' EXIT
bsdtar -xf "$DEB" -C "$WORK" data.tar.zst || die "$DEB is not a readable .deb"
mkdir -p "$DEST/root"
bsdtar -xf "$WORK/data.tar.zst" -C "$DEST/root" usr/bin/busybox-static || die 'data.tar.zst does not carry usr/bin/busybox-static'

[ -f "$BIN" ] || die "unpacked binary missing at $BIN"
got=$(sha_of "$BIN")
[ "$got" = "$BIN_SHA256" ] || die "sha256 mismatch for busybox-static: got $got, expected $BIN_SHA256"
chmod 0755 "$BIN"

rm -f "$DEB"
say "$BIN"
