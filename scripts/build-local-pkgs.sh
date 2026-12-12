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

fetch_source() {
    local name=$1 pkgver=$2 work=$3 tarball url
    case "$name" in
        libssc)
            tarball="$work/libssc-$pkgver.tar.gz"
            url="https://codeberg.org/DylanVanAssche/libssc/archive/v$pkgver.tar.gz"
            ;;
        iio-sensor-proxy)
            tarball="$work/iio-sensor-proxy-$pkgver.tar.gz"
            url="https://gitlab.freedesktop.org/hadess/iio-sensor-proxy/-/archive/$pkgver/iio-sensor-proxy-$pkgver.tar.gz"
            ;;
        libgtop)
            tarball="$work/libgtop-$pkgver.tar.xz"
            url="https://download.gnome.org/sources/libgtop/${pkgver%.*}/libgtop-$pkgver.tar.xz"
            ;;
        *)
            return 0
            ;;
    esac
    [ -f "$tarball" ] || curl -fsSL --retry 3 --retry-delay 3 --connect-timeout 15 --max-time 180 -o "$tarball" "$url"
}

for name in "${pkgs[@]}"; do
    src=$REPO_ROOT/packages/local/$name
    [ -d "$src" ] || { echo "error: no such local package: $name" >&2; exit 1; }
    work=$CHROOT/tmp/localpkg-$name
    rm -rf "$work"
    mkdir -p "$work"
    cp "$src/PKGBUILD" "$work/"
    cp "$src"/*.patch "$work/" 2>/dev/null || true
    pkgver=$(sed -n "s/^pkgver=//p" "$src/PKGBUILD" | head -1)
    fetch_source "$name" "$pkgver" "$work"

    unshare --mount --propagation private bash -eu -s -- "$CHROOT" "$name" <<'GUEST'
chroot_dir=$1
name=$2
mount --bind /dev "$chroot_dir/dev"
if [ -d /dev/pts ] && [ -d "$chroot_dir/dev/pts" ]; then
    mount --bind /dev/pts "$chroot_dir/dev/pts"
fi
mkdir -p "$chroot_dir/proc"
mount -t proc proc "$chroot_dir/proc"
chroot "$chroot_dir" /bin/bash -eu -c "id -u builder >/dev/null 2>&1 || useradd -m -s /bin/bash builder"
chroot "$chroot_dir" /bin/bash -eu -c "chown -R builder:builder /tmp/localpkg-$name"
chroot "$chroot_dir" /usr/bin/su -s /bin/bash builder -c "cd /tmp/localpkg-$name && makepkg -f --nodeps --noconfirm"
GUEST

    built=""
    for f in "$work"/*.pkg.tar.*; do
        [ -f "$f" ] || continue
        case "$(basename "$f")" in
            *-debug-*.pkg.tar.*) continue ;;
        esac
        cp "$f" "$OUT/"
        built="$OUT/$(basename "$f")"
    done
    [ -n "$built" ] || { echo "error: makepkg produced no package for $name" >&2; exit 1; }
    echo "built: $(basename "$built")"

    # Install newly built libssc into the build chroot so downstream packages (iio-sensor-proxy) link against it.
    if [ "$name" = "libssc" ]; then
        bsdtar -xpf "$built" -C "$CHROOT" --no-xattrs --no-acls --exclude=.PKGINFO --exclude=.BUILDINFO --exclude=.MTREE --exclude=.INSTALL
    fi
done

echo "packages in $OUT:"
ls -1 "$OUT"
