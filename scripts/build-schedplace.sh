#!/usr/bin/env bash
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BUILD_ROOT=${BUILD_ROOT:-$REPO/.build}
ARM_CHROOT=${ARM_CHROOT:-$BUILD_ROOT/aarch64-chroot}
# The emulator is only needed on an x86_64 host. Prefer the cached copy under
# .build/tools, but fall back to the host package: qemu-aarch64-static lives in
# /usr/bin on both Arch and Debian/Ubuntu, and demanding the cache path made the
# script fail on hosts that have the emulator installed.
if [ -n "${QEMU:-}" ]; then
    QEMU=$QEMU
elif [ -x "$BUILD_ROOT/tools/qemu/usr/bin/qemu-aarch64-static" ]; then
    QEMU=$BUILD_ROOT/tools/qemu/usr/bin/qemu-aarch64-static
else
    QEMU=$(command -v qemu-aarch64-static || echo "$BUILD_ROOT/tools/qemu/usr/bin/qemu-aarch64-static")
fi
OUT=${SCHEDPLACE_BIN:-$BUILD_ROOT/schedplace/schedplace}
SRC=$REPO/perf/schedplace

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

case "${1:-}" in
    -h|--help) echo 'Usage: build-schedplace.sh [BUILD_ROOT, ARM_CHROOT, QEMU, SCHEDPLACE_BIN via environment]'; exit 0 ;;
    '') ;;
    *) die "unknown argument: $1" ;;
esac
if [ ! -d "$SRC" ]; then
    echo 'warning: perf/schedplace missing; build skipped' >&2
    exit 0
fi
for tool in gcc make; do
    [ -x "$ARM_CHROOT/usr/bin/$tool" ] || die "ARM64 chroot missing /usr/bin/$tool: $ARM_CHROOT"
done
ARM_CHROOT=$(realpath "$ARM_CHROOT")
native=0
if [ "$(uname -m)" = aarch64 ]; then
    native=1
else
    [ -x "$QEMU" ] || die "qemu-aarch64-static missing: $QEMU"
fi
work=$(mktemp -d "$ARM_CHROOT/tmp/elish-schedplace.XXXXXX")
trap 'if [ -n "${work:-}" ]; then if [ "$(id -u)" = 0 ]; then rm -rf -- "$work"; else sudo rm -rf -- "$work"; fi; fi' EXIT
inside=${work#"$ARM_CHROOT"}
cp -a "$SRC" "$work/src"
root=()
if [ "$(id -u)" -ne 0 ]; then root=(sudo); fi
if [ "$native" = 1 ]; then
    # Native aarch64: no qemu-user in the way, but the chroot still needs a usable
    # /dev and must not inherit the caller's mounts.
    "${root[@]}" unshare --mount --propagation private bash -eu -s -- "$ARM_CHROOT" "$inside" <<'GUEST'
chroot_dir=$1
inside=$2
mount -t tmpfs -o mode=0755 tmpfs "$chroot_dir/dev"
mknod -m 666 "$chroot_dir/dev/null" c 1 3
mknod -m 666 "$chroot_dir/dev/urandom" c 1 9
chroot "$chroot_dir" /usr/bin/env -i PATH=/usr/bin TMPDIR="$inside" \
    /usr/bin/make -C "$inside/src" BUILD_DIR="$inside/out"
GUEST
else
    install -m755 "$QEMU" "$work/qemu-aarch64-static"
    chroot_cmd=(chroot)
    [ "$(id -u)" -eq 0 ] || chroot_cmd=(sudo chroot)
    "${chroot_cmd[@]}" "$ARM_CHROOT" "$inside/qemu-aarch64-static" /usr/bin/make \
        -C "$inside/src" BUILD_DIR="$inside/out"
fi
kind=$(LC_ALL=C file -b "$work/out/schedplace")
[[ "$kind" == *'ARM aarch64'* ]] || die "unexpected schedplace architecture: $kind"
install -D -m755 "$work/out/schedplace" "$OUT"
printf '%s: %s\n' "$OUT" "$kind"
