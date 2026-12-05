#!/usr/bin/env bash
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BUILD_ROOT=${BUILD_ROOT:-$REPO/.build}
ARM_CHROOT=${ARM_CHROOT:-$BUILD_ROOT/aarch64-chroot}
QEMU=${QEMU:-$BUILD_ROOT/tools/qemu/usr/bin/qemu-aarch64-static}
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
[ -x "$QEMU" ] || die "qemu-aarch64-static missing: $QEMU"

ARM_CHROOT=$(realpath "$ARM_CHROOT")
work=$(mktemp -d "$ARM_CHROOT/tmp/elish-schedplace.XXXXXX")
trap 'if [ -n "${work:-}" ]; then if [ "$(id -u)" = 0 ]; then rm -rf -- "$work"; else sudo rm -rf -- "$work"; fi; fi' EXIT
inside=${work#"$ARM_CHROOT"}
install -m755 "$QEMU" "$work/qemu-aarch64-static"
cp -a "$SRC" "$work/src"
chroot_cmd=(chroot)
if [ "$(id -u)" -ne 0 ]; then chroot_cmd=(sudo chroot); fi
"${chroot_cmd[@]}" "$ARM_CHROOT" "$inside/qemu-aarch64-static" /usr/bin/make \
    -C "$inside/src" BUILD_DIR="$inside/out"
kind=$(LC_ALL=C file -b "$work/out/schedplace")
[[ "$kind" == *'ARM aarch64'* ]] || die "unexpected schedplace architecture: $kind"
install -D -m755 "$work/out/schedplace" "$OUT"
printf '%s: %s\n' "$OUT" "$kind"
