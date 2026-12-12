#!/usr/bin/env bash
# =============================================================================
# check-kernel-headers.sh — prove that a kernel headers tree is usable as an
#                           aarch64 package on the device.
#
# linux-elish-headers ships Kbuild helpers (scripts/basic/fixdep,
# scripts/mod/modpost, optionally scripts/genksyms/genksyms) that execute on the
# target when an out-of-tree module is built against /usr/src/linux-elish. A
# helper built for the build host installs without complaint and only fails
# there, so every stage that creates, packages or installs a headers tree asks
# this script instead of trusting the file layout.
#
# Usage:
#   check-kernel-headers.sh --headers DIR   [--krel KREL] [--quiet]
#   check-kernel-headers.sh --root DIR      [--krel KREL] [--quiet]
#   check-kernel-headers.sh --tar FILE      [--krel KREL] [--quiet]
#   check-kernel-headers.sh --pkg FILE      [--krel KREL] [--quiet]
#
#   --headers  a linux-headers-<krel> tree (Makefile, scripts/, include/)
#   --root     a staging root containing exactly one usr/src/linux-headers-<krel>
#   --tar      linux-headers-<krel>.tar.zst (extracted into a temp dir)
#   --pkg      a linux-elish-headers-*.pkg.tar.zst; also asserts pkgname,
#              arch = aarch64 and the /usr/lib/modules/<krel>/build +
#              /usr/src/linux-elish entries
#   --krel     expected kernelrelease (compare with the linux-elish package)
#
# Exit 0 only when every requested check passes. Needs bsdtar for --tar/--pkg.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/elf-arch.sh
. "$SCRIPT_DIR/lib/elf-arch.sh"

MODE=""
SRC=""
KREL_EXPECT=""
QUIET=0

usage() { sed -n '3,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
log()  { [ "$QUIET" = 1 ] || printf '[check-kernel-headers] %s\n' "$*"; }
die()  { printf '[check-kernel-headers] ERROR: %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --headers|--root|--tar|--pkg)
      [ -z "$MODE" ] || die "pass exactly one of --headers/--root/--tar/--pkg"
      MODE=${1#--}; SRC=${2:?}; shift 2 ;;
    --krel)  KREL_EXPECT=${2:?}; shift 2 ;;
    --quiet) QUIET=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown arg: $1 (try --help)" ;;
  esac
done
[ -n "$MODE" ] || { usage >&2; die "pass one of --headers/--root/--tar/--pkg"; }

TMP=""
cleanup() { [ -z "$TMP" ] || rm -rf -- "$TMP"; }
trap cleanup EXIT

# ---------------------------------------------------------------- locate tree -
case "$MODE" in
  headers)
    [ -d "$SRC" ] || die "--headers $SRC does not exist" ;;
  root)
    [ -d "$SRC" ] || die "--root $SRC does not exist" ;;
  tar|pkg)
    [ -f "$SRC" ] || die "--$MODE $SRC does not exist"
    command -v bsdtar >/dev/null 2>&1 || die "bsdtar is required to read $SRC"
    TMP=$(mktemp -d "${TMPDIR:-/tmp}/elish-headers-check.XXXXXX")
    log "extract $SRC"
    bsdtar -x -f "$SRC" -C "$TMP" --no-same-owner
    ;;
esac

if [ "$MODE" = pkg ]; then
  [ -f "$TMP/.PKGINFO" ] || die "no .PKGINFO in $SRC: not a pacman package"
  pkgname=$(sed -n 's/^pkgname = //p' "$TMP/.PKGINFO")
  pkgarch=$(sed -n 's/^arch = //p' "$TMP/.PKGINFO")
  [ "$pkgname" = linux-elish-headers ] ||
    die "$SRC is pkgname=$pkgname, expected linux-elish-headers"
  [ "$pkgarch" = aarch64 ] || die "$SRC declares arch=$pkgarch, expected aarch64"
  log "package linux-elish-headers arch=aarch64"
fi

if [ "$MODE" = headers ]; then
  TREE=$SRC
elif [ "$MODE" = pkg ]; then
  # The package installs the tree as <krel>/build (usr/src/linux-elish links here).
  shopt -s nullglob
  candidates=("$TMP"/usr/lib/modules/*/build)
  shopt -u nullglob
  [ "${#candidates[@]}" -eq 1 ] ||
    die "expected exactly one usr/lib/modules/*/build under $SRC, found ${#candidates[@]}"
  TREE=${candidates[0]}
else
  root=$TMP
  [ "$MODE" = root ] && root=$SRC
  shopt -s nullglob
  candidates=("$root"/usr/src/linux-headers-*)
  shopt -u nullglob
  [ "${#candidates[@]}" -eq 1 ] ||
    die "expected exactly one usr/src/linux-headers-* under $root, found ${#candidates[@]}"
  TREE=${candidates[0]}
fi

# ------------------------------------------------------------------ tree shape -
[ -f "$TREE/include/config/kernel.release" ] ||
  die "incomplete headers tree (no include/config/kernel.release): $TREE"
krel=$(cat "$TREE/include/config/kernel.release")
[[ "$krel" =~ ^[0-9][A-Za-z0-9._+-]*$ ]] || die "invalid kernelrelease in $TREE: $krel"
case "$(basename "$TREE")" in
  build) [ "$(basename "$(dirname "$TREE")")" = "$krel" ] ||
           die "package installs the tree under $(basename "$(dirname "$TREE")"), not $krel" ;;
  "linux-headers-$krel") ;;
  *) die "headers tree directory $(basename "$TREE") does not match kernelrelease $krel" ;;
esac
[ -n "$KREL_EXPECT" ] && [ "$krel" != "$KREL_EXPECT" ] &&
  die "headers tree is for $krel but the kernel being installed is $KREL_EXPECT"
[ -f "$TREE/Makefile" ] || die "incomplete headers tree (no Makefile): $TREE"
[ -s "$TREE/Module.symvers" ] || die "incomplete headers tree (empty Module.symvers): $TREE"
log "tree $TREE (kernelrelease $krel)"

if [ "$MODE" = pkg ]; then
  # The package is useless if the two paths a module build follows are absent.
  # Archive listings may carry a ./ prefix (bsdtar -C dir . does); normalise it.
  bsdtar -tf "$SRC" | sed 's|^\./||' >"$TMP/.entries"
  grep -qE "^usr/lib/modules/$krel/build/?$" "$TMP/.entries" ||
    die "$SRC has no usr/lib/modules/$krel/build entry"
  grep -qx 'usr/src/linux-elish' "$TMP/.entries" ||
    die "$SRC has no usr/src/linux-elish symlink (out-of-tree module builds follow it)"
  log "package entries: usr/lib/modules/$krel/build, usr/src/linux-elish"
fi

# --------------------------------------------------------------- helper arches -
# These run on the device. fixdep and modpost are mandatory for any module
# build; genksyms only exists for CONFIG_MODVERSIONS kernels.
for f in basic/fixdep mod/modpost; do
  [ -f "$TREE/scripts/$f" ] ||
    die "missing Kbuild helper scripts/$f in $TREE: out-of-tree module builds on the device need it"
done
for f in basic/fixdep mod/modpost genksyms/genksyms; do
  [ -f "$TREE/scripts/$f" ] || continue
  got=$(elf_arch "$TREE/scripts/$f")
  [ "$got" = aarch64 ] ||
    die "scripts/$f is $got, not aarch64: a build-host Kbuild helper cannot run on the device"
done
log "Kbuild helpers: $(elf_arch "$TREE/scripts/basic/fixdep") static fixdep + modpost$( [ -f "$TREE/scripts/genksyms/genksyms" ] && printf ' + genksyms')"

log "OK linux-headers-$krel"
