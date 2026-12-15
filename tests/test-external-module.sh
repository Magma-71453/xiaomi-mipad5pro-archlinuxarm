#!/usr/bin/env bash
# test-external-module.sh — acceptance for linux-elish-headers: an install tree
# (usr/lib/modules/<krel>/build) must compile an out-of-tree aarch64 module and
# the resulting .ko must carry a vermagic whose prefix is <krel>.
#
# Search order for the headers install tree:
#   1. .build/kbuild/modinstall
#   2. output/*/kernel/linux-headers-*.tar.zst (extracted to a temp dir)
#   3. .build/linux-elish-prebuilt/headers
#
# The build runs on the host when clang/LLVM is present and the shipped aarch64
# Kbuild helpers (scripts/basic/fixdep, scripts/mod/modpost) can execute; on an
# x86_64 host without binfmt_misc they run through qemu-aarch64-static.
# Otherwise .build/aarch64-chroot is tried when root and binfmt_misc exist.
# Missing prerequisites print 'SKIP: <reason>' and exit 0; real failures exit 1.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
CHROOT=${CHROOT:-$REPO/.build/aarch64-chroot}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/elish-extmod.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT

skip() { printf 'SKIP: %s\n' "$*"; exit 0; }
die()  { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
show() { printf '%s' "${1#"$REPO"/}"; }

b64() {
  [ -r "$1" ] && grep -q '^enabled' "$1" 2>/dev/null
}

printf '== test-external-module ==\n'

# A staging root holds the tree at usr/lib/modules/<krel>/build; a modules_install
# tree (modinstall) uses lib/modules/<krel>/build. Only a real build/ tree counts.
build_in() {
  local root=$1 b
  local -a candidates=()
  shopt -s nullglob
  candidates=("$root"/usr/lib/modules/*/build "$root"/lib/modules/*/build)
  shopt -u nullglob
  for b in "${candidates[@]}"; do
    if [ -d "$b" ]; then
      printf '%s\n' "$b"
      return 0
    fi
  done
  return 1
}

BUILD=""
FOUND=""
if [ -d "$REPO/.build/kbuild/modinstall" ] &&
   BUILD=$(build_in "$REPO/.build/kbuild/modinstall"); then
  FOUND=modinstall
fi

if [ -z "$BUILD" ]; then
  n=0
  for tar in "$REPO"/output/*/kernel/linux-headers-*.tar.zst; do
    [ -e "$tar" ] || continue
    command -v bsdtar >/dev/null 2>&1 ||
      skip "found $(show "$tar") but bsdtar is not installed; cannot unpack headers"
    n=$((n + 1))
    dir="$WORK/tar-$n"
    mkdir -p "$dir" || die "cannot create $dir"
    bsdtar -x -f "$tar" -C "$dir" --no-same-owner || die "cannot extract $tar"
    if BUILD=$(build_in "$dir"); then
      FOUND=$(show "$tar")
      break
    fi
  done
fi

if [ -z "$BUILD" ] && [ -d "$REPO/.build/linux-elish-prebuilt/headers" ] &&
   BUILD=$(build_in "$REPO/.build/linux-elish-prebuilt/headers"); then
  FOUND=.build/linux-elish-prebuilt/headers
fi

[ -n "$BUILD" ] || skip "no linux-elish headers tree found (looked in .build/kbuild/modinstall, output/*/kernel/linux-headers-*.tar.zst, .build/linux-elish-prebuilt/headers)"

[ -f "$BUILD/include/config/kernel.release" ] ||
  die "incomplete headers tree (no include/config/kernel.release): $(show "$BUILD")"
krel=$(tr -d '[:space:]' < "$BUILD/include/config/kernel.release")
[[ "$krel" =~ ^[0-9][A-Za-z0-9._+-]*$ ]] || die "invalid kernelrelease '$krel' in $(show "$BUILD")"
case "$BUILD" in
  */usr/lib/modules/"$krel"/build|*/lib/modules/"$krel"/build) ;;
  *) die "$(show "$BUILD") is not a <root>/(usr/)lib/modules/$krel/build tree" ;;
esac
[ -f "$BUILD/Makefile" ] || die "incomplete headers tree (no Makefile): $(show "$BUILD")"
[ -s "$BUILD/Module.symvers" ] || die "incomplete headers tree (empty Module.symvers): $(show "$BUILD")"
for helper in basic/fixdep mod/modpost; do
  [ -f "$BUILD/scripts/$helper" ] || die "missing Kbuild helper scripts/$helper in $(show "$BUILD")"
done
printf 'headers: %s (kernelrelease %s, from %s)\n' "$(show "$BUILD")" "$krel" "$FOUND"

# Build from a copy so a read-only or nobody-owned cache is never written.
HDR="$WORK/hdr"
MOD="$WORK/mod"
mkdir -p "$HDR" "$MOD" || die "cannot create $HDR / $MOD"
REAL=$(cd "$BUILD" && pwd -P) || die "cannot resolve $BUILD"
cp -a "$REAL/." "$HDR/" || die "cannot copy headers tree from $REAL"
printf 'obj-m := hello.o\n' > "$MOD/Makefile" || die "cannot write module Makefile"
cat > "$MOD/hello.c" <<'EOF' || die "cannot write module source"
#include <linux/module.h>
#include <linux/kernel.h>

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("elish external module build test");

static int __init hello_init(void)
{
	pr_info("hello from the elish external module test\n");
	return 0;
}

static void __exit hello_exit(void)
{
}

module_init(hello_init);
module_exit(hello_exit);
EOF

LOG="$WORK/build.log"
HOST_WHY=""

host_llvm_ready() {
  local t
  for t in clang ld.lld llvm-ar llvm-nm llvm-objcopy llvm-strip; do
    command -v "$t" >/dev/null 2>&1 || { HOST_WHY="host is missing $t"; return 1; }
  done
  return 0
}

host_helpers_exec() {
  case "$(uname -m)" in
    aarch64|arm64) return 0 ;;
  esac
  b64 /proc/sys/fs/binfmt_misc/qemu-aarch64
}

QEMU=""
RUNNER=""
if host_llvm_ready; then
  if host_helpers_exec; then
    RUNNER=host
  elif QEMU=$(command -v qemu-aarch64-static 2>/dev/null) && [ -n "$QEMU" ]; then
    RUNNER=host-qemu
  else
    RUNNER=chroot
    HOST_WHY="aarch64 Kbuild helpers cannot execute on $(uname -m): no binfmt_misc qemu-aarch64 and no qemu-aarch64-static"
  fi
else
  RUNNER=chroot
fi

if [ "$RUNNER" = chroot ]; then
  [ -d "$CHROOT" ] || skip "${HOST_WHY:-host lacks clang/LLVM} and $(show "$CHROOT") does not exist"
  [ "$(id -u)" -eq 0 ] || skip "${HOST_WHY:-host lacks clang/LLVM}; running in $(show "$CHROOT") needs root"
  b64 /proc/sys/fs/binfmt_misc/qemu-aarch64 ||
    skip "$(show "$CHROOT") cannot execute aarch64 binaries on $(uname -m): no binfmt_misc qemu-aarch64"
  command -v unshare >/dev/null 2>&1 || skip "unshare is required to enter $(show "$CHROOT")"
  command -v chroot >/dev/null 2>&1 || skip "chroot is required for $(show "$CHROOT")"
  for t in make clang; do
    [ -x "$CHROOT/usr/bin/$t" ] || skip "$(show "$CHROOT") does not provide /usr/bin/$t for an LLVM=1 build"
  done
  [ -d "$CHROOT/mnt" ] || skip "$(show "$CHROOT") has no /mnt mountpoint for the temporary tree"
fi

rc=0
case "$RUNNER" in
  host)
    printf 'build: make -C <headers> M=<tmp> ARCH=arm64 LLVM=1 modules\n'
    make -C "$HDR" M="$MOD" ARCH=arm64 LLVM=1 modules >"$LOG" 2>&1 || rc=$?
    ;;
  host-qemu)
    printf 'build: make -C <headers> M=<tmp> ARCH=arm64 LLVM=1 modules (aarch64 Kbuild helpers via %s)\n' "$QEMU"
    make -C "$HDR" M="$MOD" ARCH=arm64 LLVM=1 modules \
      "FIXDEP=$QEMU $HDR/scripts/basic/fixdep" \
      "MODPOST=$QEMU $HDR/scripts/mod/modpost" >"$LOG" 2>&1 || rc=$?
    ;;
  chroot)
    printf 'build: make -C <headers> M=<tmp> ARCH=arm64 LLVM=1 modules in %s\n' "$(show "$CHROOT")"
    unshare --mount --propagation private bash -eu -s -- "$CHROOT" "$WORK" >"$LOG" 2>&1 <<'GUEST' || rc=$?
chroot_root=$1
work=$2
mount --bind "$work" "$chroot_root/mnt" || exit 125
exec chroot "$chroot_root" /usr/bin/make -C /mnt/hdr M=/mnt/mod ARCH=arm64 LLVM=1 modules
GUEST
    if [ "$rc" -eq 125 ]; then
      skip "cannot bind-mount the temporary tree into $(show "$CHROOT"); no mount permission in this environment"
    fi
    ;;
esac

if [ "$rc" -ne 0 ]; then
  tail -n 40 "$LOG" >&2
  die "out-of-tree module build failed (rc=$rc)"
fi

ko="$MOD/hello.ko"
if [ ! -s "$ko" ]; then
  tail -n 40 "$LOG" >&2
  die "make succeeded but hello.ko was not produced"
fi
printf '  ok  built hello.ko (%s bytes)\n' "$(stat -c %s "$ko")"

verm=$(strings "$ko" | grep -m1 '^vermagic=' || true)
[ -n "$verm" ] || die "no vermagic string in hello.ko"
case "$verm" in
  "vermagic=$krel"|"vermagic=$krel "*) ;;
  *) die "hello.ko vermagic does not start with kernelrelease $krel: $verm" ;;
esac
printf '  ok  %s (prefix matches kernelrelease %s)\n' "$verm" "$krel"
printf '== test-external-module: passed ==\n'
