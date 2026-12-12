#!/usr/bin/env bash
# Fetch the elish hexagonfs (sensor registry/config, socinfo, DSP libraries).
#
# This is firmware data, so it is downloaded at build time instead of being
# tracked: <repo>/configs/rootfs only keeps the scripts that consume it. The
# commit is pinned because the tree is indexed by machine and a silent update
# would change what the sensor DSP loads.
#
# Usage: fetch-hexagonfs.sh [OUT_DIR]
#   OUT_DIR defaults to <repo>/.build/firmware/hexagonfs
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
URL=${HEXAGONFS_URL:-https://github.com/lujianhua/xiaomi-elish-firmware.git}
COMMIT=${HEXAGONFS_COMMIT:-51e9ac8cd91d88de43fb016530b9421a2713467a}
OUT=${1:-$REPO/.build/firmware/hexagonfs}

case "${1:-}" in -h|--help) sed -n "2,14p" "${BASH_SOURCE[0]}"; exit 0 ;; esac

for tool in git rsync; do
    command -v "$tool" >/dev/null || { printf 'error: %s is required\n' "$tool" >&2; exit 1; }
done

cache=${XDG_CACHE_HOME:-$HOME/.cache}/elish-hexagonfs
if [ ! -d "$cache/.git" ]; then
    rm -rf -- "$cache"
    git clone --quiet "$URL" "$cache"
fi
git -C "$cache" fetch --quiet origin "$COMMIT" || git -C "$cache" fetch --quiet origin
git -C "$cache" checkout --quiet "$COMMIT"

[ -d "$cache/hexagonfs/socinfo" ] || { printf 'error: checkout lacks hexagonfs/socinfo\n' >&2; exit 1; }
[ -d "$cache/hexagonfs/sensors/config" ] || { printf 'error: checkout lacks hexagonfs/sensors/config\n' >&2; exit 1; }

mkdir -p -- "$OUT"
rsync -a --delete --exclude .git/ "$cache/hexagonfs/" "$OUT/"
printf '%s: %s files, socinfo hw_platform=%s\n' "$OUT" \
    "$(find "$OUT" -type f | wc -l)" "$(cat "$OUT/socinfo/hw_platform" 2>/dev/null || echo unknown)"
