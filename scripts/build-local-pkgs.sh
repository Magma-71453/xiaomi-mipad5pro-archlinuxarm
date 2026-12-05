#!/usr/bin/env bash
# Build the locally patched packages under packages/local/ into .build/local-pkgs.
#
# These exist because a distro package needs a fix that has not been released
# upstream yet. Install them with pacman -U and pin the name in
# configs/rootfs/etc/pacman.conf (IgnorePkg) so a later -Syu keeps ours.
#
# Usage: sudo bash scripts/build-local-pkgs.sh [pkgname...]
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CHROOT=${CHROOT:-$REPO_ROOT/.build/aarch64-chroot}
OUT=${OUT:-$REPO_ROOT/.build/local-pkgs}

[ -d "$CHROOT" ] || { echo "error: missing aarch64 chroot at $CHROOT" >&2; exit 1; }
mkdir -p "$OUT"

pkgs=("$@")
[ ${#pkgs[@]} -gt 0 ] || pkgs=(libssc iio-sensor-proxy libgtop)

for name in "${pkgs[@]}"; do
    src=$REPO_ROOT/packages/local/$name
    [ -d "$src" ] || { echo "error: no such local package: $name" >&2; exit 1; }
    work=$CHROOT/tmp/localpkg-$name
    rm -rf "$work"
    mkdir -p "$work"
    # PKGBUILD sources are referenced by name, so ship the source tarball too.
    cp "$src/PKGBUILD" "$work/"
    cp "$src"/*.patch "$work/" 2>/dev/null || true
    pkgver=$(sed -n 's/^pkgver=//p' "$src/PKGBUILD")
    tarball=$work/libssc-$pkgver.tar.gz
    [ -f "$tarball" ] || curl -fsSL -o "$tarball" "https://codeberg.org/DylanVanAssche/libssc/archive/v$pkgver.tar.gz"
    chroot "$CHROOT" /bin/bash -c "chown -R builder:builder /tmp/localpkg-$name"
    chroot "$CHROOT" /usr/bin/su builder -c "cd /tmp/localpkg-$name && makepkg -f --nodeps --noconfirm"
    cp "$CHROOT/tmp/localpkg-$name"/*.pkg.tar.* "$OUT/"
    echo "built: $(ls -1 "$OUT" | grep "^$name-" | tail -1)"
done

echo "packages in $OUT:"
ls -1 "$OUT"
