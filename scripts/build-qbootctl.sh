#!/usr/bin/env bash
# =============================================================================
# build-qbootctl.sh — build qbootctl (A/B slot control) for xiaomi-elish
#
#   Why: the rootfs switches slots through /usr/local/bin/qbootctl
#   (`qbootctl -s a|b`, docs/decisions.md D-009). No drzee package exists, so the
#   binary is cross-built here and installed into the device overlay by
#   scripts/make-device-overlay.sh --bin-dir <this directory>.
#
#   Source : linux-msm/qbootctl, pinned commit AND pinned archive sha256, so CI
#            and a local build compile the same tree.
#   Build  : meson + ninja + gcc inside the AArch64 chroot (the same chroot the
#            local packages and schedplace use). qbootctl needs only libc and the
#            kernel headers, so no extra libraries are required.
#   Output : <out>/qbootctl (AArch64, executable)
#
# Usage: build-qbootctl.sh [--help]
#   env: BUILD_ROOT ARM_CHROOT DL_DIR QBOOTCTL_SRC QBOOTCTL_DIR
#        QBOOTCTL_REV QBOOTCTL_URL QBOOTCTL_SHA256
# =============================================================================
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BUILD_ROOT=${BUILD_ROOT:-$REPO/.build}
ARM_CHROOT=${ARM_CHROOT:-$BUILD_ROOT/aarch64-chroot}
DL_DIR=${DL_DIR:-$BUILD_ROOT/dl}
SOURCE=${QBOOTCTL_SRC:-}
OUT=${QBOOTCTL_DIR:-$BUILD_ROOT/qbootctl}
REVISION=${QBOOTCTL_REV:-39a6e6daaf029fb0a083777679a15ea2c18f72de}
TARBALL_URL=${QBOOTCTL_URL:-https://codeload.github.com/linux-msm/qbootctl/tar.gz}
TARBALL_SHA256=${QBOOTCTL_SHA256:-9dc68fdc00309dacedaf5077d83c673f531c4abce37a65453830455b8de8b67b}

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
log() { printf '[build-qbootctl] %s\n' "$*"; }

case "${1:-}" in
    -h|--help)
        echo 'Usage: build-qbootctl.sh [--help]'
        echo 'Builds qbootctl (A/B slot switch helper) inside the AArch64 chroot.'
        echo 'env: BUILD_ROOT ARM_CHROOT DL_DIR QBOOTCTL_SRC QBOOTCTL_DIR'
        echo '     QBOOTCTL_REV QBOOTCTL_URL QBOOTCTL_SHA256'
        echo 'Requires an AArch64 chroot with base-devel + meson + ninja, and'
        echo 'qemu-aarch64 binfmt on x86_64.'
        exit 0 ;;
    '') ;;
    *) die "unknown argument: $1" ;;
esac

[ -d "$ARM_CHROOT" ] || die "missing AArch64 chroot at $ARM_CHROOT"
for tool in gcc meson ninja; do
    [ -x "$ARM_CHROOT/usr/bin/$tool" ] ||
        die "AArch64 chroot missing /usr/bin/$tool: install it once with 'chroot $ARM_CHROOT pacman -Sy --needed base-devel meson ninja'"
done
if [ "$(uname -m)" != aarch64 ]; then
    grep -qx enabled /proc/sys/fs/binfmt_misc/qemu-aarch64 2>/dev/null ||
        die 'enable qemu-aarch64 binfmt so chroot child processes can execute AArch64 programs'
fi

ARM_CHROOT=$(realpath "$ARM_CHROOT")
work=$(mktemp -d "$ARM_CHROOT/tmp/elish-qbootctl.XXXXXX")
root=()
if [ "$(id -u)" -ne 0 ]; then root=(sudo); fi
trap '"${root[@]}" rm -rf -- "$work"' EXIT
inside=${work#"$ARM_CHROOT"}
mkdir -p "$work/src"

if [ -n "$SOURCE" ]; then
    # A local clone: build exactly the pinned revision, never the working tree.
    [ -d "$SOURCE/.git" ] || die "QBOOTCTL_SRC is not a git clone: $SOURCE"
    git -C "$SOURCE" cat-file -e "$REVISION^{commit}" 2>/dev/null ||
        die "commit $REVISION missing from $SOURCE (git -C $SOURCE fetch origin)"
    git -C "$SOURCE" archive "$REVISION" | tar -x -C "$work/src"
    log "source: $SOURCE @ $REVISION"
else
    # The upstream repository is on GitLab, which sits behind Cloudflare and
    # refuses plain curl, so the official GitHub mirror is used instead.
    mkdir -p "$DL_DIR"
    tarball=$DL_DIR/qbootctl-$REVISION.tar.gz
    if [ ! -f "$tarball" ]; then
        log "download $TARBALL_URL/$REVISION"
        curl -fsSL --retry 3 --retry-delay 3 --connect-timeout 15 --max-time 180 \
            -o "$tarball.part" "$TARBALL_URL/$REVISION" || die "cannot download qbootctl $REVISION"
        mv -f "$tarball.part" "$tarball"
    fi
    got=$(sha256sum "$tarball" | cut -d' ' -f1)
    [ "$got" = "$TARBALL_SHA256" ] ||
        die "sha256 mismatch for $tarball (got $got, expected $TARBALL_SHA256); remove the file to re-download, or update QBOOTCTL_SHA256 together with QBOOTCTL_REV"
    tar -xzf "$tarball" -C "$work/src" --strip-components=1 --no-same-owner
    log "source: $(basename "$tarball") @ $REVISION (sha256 ok)"
fi

# /dev is a private tmpfs so no device node of the caller leaks into the build,
# and meson runs with --wrap-mode=nodownload: the pinned tree must build offline.
"${root[@]}" unshare --mount --propagation private bash -eu -s -- "$ARM_CHROOT" "$inside" <<'GUEST'
chroot_dir=$1
inside=$2
mount -t tmpfs -o mode=0755 tmpfs "$chroot_dir/dev"
mknod -m 666 "$chroot_dir/dev/null" c 1 3
mknod -m 666 "$chroot_dir/dev/urandom" c 1 9
guest=(chroot "$chroot_dir" /usr/bin/env -i PATH=/usr/bin TMPDIR="$inside")
"${guest[@]}" /usr/bin/meson setup --wrap-mode=nodownload --buildtype=release "$inside/out" "$inside/src"
"${guest[@]}" /usr/bin/ninja -C "$inside/out"
GUEST

kind=$(LC_ALL=C file -Lb "$work/out/qbootctl")
[[ "$kind" == *'ARM aarch64'* ]] || die "unexpected qbootctl architecture: $kind"
install -D -m755 "$work/out/qbootctl" "$OUT/qbootctl"
printf '%s: %s\n' "$OUT/qbootctl" "$kind"
