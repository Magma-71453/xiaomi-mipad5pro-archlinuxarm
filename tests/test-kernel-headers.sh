#!/usr/bin/env bash
# (i) kernel headers gate: a build-host Kbuild helper must never be packaged or
#     installed as part of linux-elish-headers (B-183). Synthetic headers trees
#     and packages only, so no compiler or kernel build is needed.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
CHECK="$REPO/scripts/check-kernel-headers.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/elish-khdr.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
# shellcheck source=lib.sh
. "$HERE/lib.sh"

emit "test-kernel-headers: $CHECK"

command -v bsdtar >/dev/null 2>&1 || { bad "bsdtar is required for the package fixtures"; summary "test-kernel-headers"; exit 1; }
command -v zstd >/dev/null 2>&1 || { bad "zstd is required for the tar fixtures"; summary "test-kernel-headers"; exit 1; }

# elf <file> <machine>  (183 = EM_AARCH64, 62 = EM_X86_64)
elf() {
    python3 - "$1" "$2" <<'PY'
import struct, sys
data = bytearray(64)
data[0:4] = b"\177ELF"
data[4] = 2                      # ELFCLASS64
data[5] = 1                      # little endian
struct.pack_into("<H", data, 16, 2)          # ET_EXEC
struct.pack_into("<H", data, 18, int(sys.argv[2]))
open(sys.argv[1], "wb").write(data)
PY
}

# tree <dir> <machine> <krel>: a plausible linux-headers tree
tree() {
    local d=$1 machine=$2 krel=$3
    mkdir -p "$d/include/config" "$d/scripts/basic" "$d/scripts/mod"
    printf 'VERSION = 1\n' > "$d/Makefile"
    printf '0x0\tfoo\tvmlinux\tEXPORT_SYMBOL\n' > "$d/Module.symvers"
    printf '%s\n' "$krel" > "$d/include/config/kernel.release"
    elf "$d/scripts/basic/fixdep" "$machine"
    elf "$d/scripts/mod/modpost" "$machine"
}

stage() { # stage <root> <machine> <krel>
    tree "$1/usr/src/linux-headers-$3" "$2" "$3"
}

# pkgdir <dir> <machine> <krel> <declared-arch> <with-src-link>
pkgdir() {
    local d=$1 machine=$2 krel=$3 arch=$4 link=$5
    mkdir -p "$d"
    printf 'pkgname = linux-elish-headers\npkgver = 1.0-1\narch = %s\n' "$arch" > "$d/.PKGINFO"
    tree "$d/usr/lib/modules/$krel/build" "$machine" "$krel"
    mkdir -p "$d/usr/src"
    [ "$link" = 1 ] && ln -sfn "../lib/modules/$krel/build" "$d/usr/src/linux-elish"
    return 0
}

make_tar() { # make_tar <srcdir> <out.tar.zst>
    ( cd "$1" && bsdtar -cf - . ) | zstd -q -o "$2"
}

run_check() { # run_check <logfile> <args...>
    local log=$1
    shift
    bash "$CHECK" "$@" > "$log" 2>&1
}

# --- 1) accepted cases -------------------------------------------------------
stage "$WORK/good" 183 7.2.0
if run_check "$WORK/good.log" --headers "$WORK/good/usr/src/linux-headers-7.2.0"; then rc=0; else rc=$?; fi
assert_eq "aarch64 headers tree accepted" 0 "$rc"

if run_check "$WORK/goodroot.log" --root "$WORK/good" --krel 7.2.0; then rc=0; else rc=$?; fi
assert_eq "aarch64 staging root accepted (--krel matches)" 0 "$rc"

make_tar "$WORK/good" "$WORK/good.tar.zst"
if run_check "$WORK/goodtar.log" --tar "$WORK/good.tar.zst"; then rc=0; else rc=$?; fi
assert_eq "aarch64 headers tar accepted" 0 "$rc"

pkgdir "$WORK/pkggood" 183 7.2.0 aarch64 1
make_tar "$WORK/pkggood" "$WORK/pkg-good.pkg.tar.zst"
if run_check "$WORK/pkggood.log" --pkg "$WORK/pkg-good.pkg.tar.zst"; then rc=0; else rc=$?; fi
assert_eq "aarch64 linux-elish-headers package accepted" 0 "$rc"

# --- 2) build-host helpers are rejected --------------------------------------
stage "$WORK/x86" 62 7.2.0
if run_check "$WORK/x86.log" --headers "$WORK/x86/usr/src/linux-headers-7.2.0"; then rc=0; else rc=$?; fi
assert_eq "x86-64 helper tree rejected" 1 "$rc"
assert_contains "rejection names the offending helper" "scripts/basic/fixdep is x86-64, not aarch64" "$WORK/x86.log"

make_tar "$WORK/x86" "$WORK/x86.tar.zst"
if run_check "$WORK/x86tar.log" --tar "$WORK/x86.tar.zst"; then rc=0; else rc=$?; fi
assert_eq "x86-64 headers tar rejected" 1 "$rc"

pkgdir "$WORK/pkgx86" 62 7.2.0 aarch64 1
make_tar "$WORK/pkgx86" "$WORK/pkg-x86.pkg.tar.zst"
if run_check "$WORK/pkgx86.log" --pkg "$WORK/pkg-x86.pkg.tar.zst"; then rc=0; else rc=$?; fi
assert_eq "package carrying x86-64 helpers rejected" 1 "$rc"

# --- 3) incomplete or mismatched trees --------------------------------------
stage "$WORK/nofixdep" 183 7.2.0
rm -f "$WORK/nofixdep/usr/src/linux-headers-7.2.0/scripts/basic/fixdep"
if run_check "$WORK/nofixdep.log" --headers "$WORK/nofixdep/usr/src/linux-headers-7.2.0"; then rc=0; else rc=$?; fi
assert_eq "tree without fixdep rejected" 1 "$rc"
assert_contains "missing fixdep is named" "missing Kbuild helper scripts/basic/fixdep" "$WORK/nofixdep.log"

stage "$WORK/krel" 183 7.2.0
if run_check "$WORK/krel.log" --root "$WORK/krel" --krel 9.9.9; then rc=0; else rc=$?; fi
assert_eq "kernelrelease mismatch with the kernel package rejected" 1 "$rc"
assert_contains "mismatch names both releases" "headers tree is for 7.2.0 but the kernel being installed is 9.9.9" "$WORK/krel.log"

stage "$WORK/emptysym" 183 7.2.0
: > "$WORK/emptysym/usr/src/linux-headers-7.2.0/Module.symvers"
if run_check "$WORK/emptysym.log" --root "$WORK/emptysym"; then rc=0; else rc=$?; fi
assert_eq "tree without Module.symvers rejected" 1 "$rc"

stage "$WORK/badname" 183 7.2.0
mv "$WORK/badname/usr/src/linux-headers-7.2.0" "$WORK/badname/usr/src/linux-headers-6.0.0"
if run_check "$WORK/badname.log" --root "$WORK/badname"; then rc=0; else rc=$?; fi
assert_eq "directory name that disagrees with kernel.release rejected" 1 "$rc"
assert_contains "name mismatch is explained" "does not match kernelrelease 7.2.0" "$WORK/badname.log"

# --- 4) package metadata ----------------------------------------------------
pkgdir "$WORK/pkgarch" 183 7.2.0 x86_64 1
make_tar "$WORK/pkgarch" "$WORK/pkg-arch.pkg.tar.zst"
if run_check "$WORK/pkgarch.log" --pkg "$WORK/pkg-arch.pkg.tar.zst"; then rc=0; else rc=$?; fi
assert_eq "package declaring arch=x86_64 rejected" 1 "$rc"
assert_contains "declared arch is quoted" "declares arch=x86_64" "$WORK/pkgarch.log"

pkgdir "$WORK/pkgname" 183 7.2.0 aarch64 1
sed -i 's/^pkgname = .*/pkgname = linux-elish/' "$WORK/pkgname/.PKGINFO"
make_tar "$WORK/pkgname" "$WORK/pkg-name.pkg.tar.zst"
if run_check "$WORK/pkgname.log" --pkg "$WORK/pkg-name.pkg.tar.zst"; then rc=0; else rc=$?; fi
assert_eq "wrong pkgname rejected" 1 "$rc"

pkgdir "$WORK/pkgnolink" 183 7.2.0 aarch64 0
make_tar "$WORK/pkgnolink" "$WORK/pkg-nolink.pkg.tar.zst"
if run_check "$WORK/pkgnolink.log" --pkg "$WORK/pkg-nolink.pkg.tar.zst"; then rc=0; else rc=$?; fi
assert_eq "package without usr/src/linux-elish rejected" 1 "$rc"
assert_contains "missing module-build symlink is named" "usr/src/linux-elish" "$WORK/pkgnolink.log"

# --- 5) the real delivery still passes, when the tree is there --------------
real="$REPO/output/20261212/kernel/linux-headers-7.2.0.tar.zst"
if [ -f "$real" ]; then
    if run_check "$WORK/real.log" --tar "$real"; then rc=0; else rc=$?; fi
    assert_eq "delivered output/20261212 headers tar passes the gate" 0 "$rc"
else
    emit "output/20261212 headers tar absent; delivery check skipped"
fi

summary "test-kernel-headers"
