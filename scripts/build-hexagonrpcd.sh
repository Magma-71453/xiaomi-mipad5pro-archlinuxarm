#!/usr/bin/env bash
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BUILD_ROOT=${BUILD_ROOT:-$REPO/.build}
ARM_CHROOT=${ARM_CHROOT:-$BUILD_ROOT/aarch64-chroot}
SOURCE=${HEXAGONRPC_SRC:-/tmp/hexagonrpc}
OUT=${HEXAGONRPCD_DIR:-$BUILD_ROOT/hexagonrpcd}
REVISION=da7a3742ab8d5273a281b70ee11f16fb2cb6a690
SONAME=libhexagonrpc.so.0.5

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

case "${1:-}" in
    -h|--help)
        echo 'Usage: build-hexagonrpcd.sh [BUILD_ROOT, ARM_CHROOT, HEXAGONRPC_SRC, HEXAGONRPCD_DIR via environment]'
        echo 'Requires an AArch64 build chroot, qemu-aarch64 binfmt on x86_64, and a linux-msm/hexagonrpc clone.'
        exit 0 ;;
    '') ;;
    *) die "unknown argument: $1" ;;
esac
git -C "$SOURCE" cat-file -e "$REVISION^{commit}" 2>/dev/null ||
    die "clone https://github.com/linux-msm/hexagonrpc.git into $SOURCE with commit $REVISION"
for tool in gcc meson ninja; do
    [ -x "$ARM_CHROOT/usr/bin/$tool" ] || die "ARM64 chroot missing /usr/bin/$tool: $ARM_CHROOT"
done
if [ "$(uname -m)" != aarch64 ]; then
    grep -qx enabled /proc/sys/fs/binfmt_misc/qemu-aarch64 2>/dev/null ||
        die 'enable qemu-aarch64 binfmt so chroot child processes can execute AArch64 programs'
fi

ARM_CHROOT=$(realpath "$ARM_CHROOT")
work=$(mktemp -d "$ARM_CHROOT/tmp/elish-hexagonrpcd.XXXXXX")
root=()
if [ "$(id -u)" -ne 0 ]; then root=(sudo); fi
trap '"${root[@]}" rm -rf -- "$work"' EXIT
inside=${work#"$ARM_CHROOT"}
mkdir -p "$work/src"
git -C "$SOURCE" archive "$REVISION" | tar -x -C "$work/src"

# 此提交的 daemon 仅依赖同项目的 libhexagonrpc 和 libc。libqrtr-glib、
# protobuf-c 和 libbsd 无需安装。Meson 禁用 wrap 下载，json-c 只影响可选工具。
"${root[@]}" unshare --mount --propagation private bash -eu -s -- "$ARM_CHROOT" "$inside" <<'GUEST'
chroot_dir=$1
inside=$2
mount -t tmpfs -o mode=0755 tmpfs "$chroot_dir/dev"
mknod -m 666 "$chroot_dir/dev/null" c 1 3
mknod -m 666 "$chroot_dir/dev/urandom" c 1 9
guest=(chroot "$chroot_dir" /usr/bin/env -i PATH=/usr/bin TMPDIR="$inside")
"${guest[@]}" /usr/bin/meson setup --wrap-mode=nodownload --prefix=/usr --libdir=lib \
    --buildtype=release "$inside/out" "$inside/src"
"${guest[@]}" /usr/bin/ninja -C "$inside/out"

# Meson install 会移除构建目录 RPATH，必须同时部署运行库的 SONAME 文件。
"${guest[@]}" DESTDIR="$inside/stage" /usr/bin/meson install -C "$inside/out" --no-rebuild
GUEST
for artifact in "usr/lib/$SONAME" usr/bin/hexagonrpcd; do
    kind=$(LC_ALL=C file -Lb "$work/stage/$artifact")
    [[ "$kind" == *'ARM aarch64'* ]] || die "unexpected architecture for $artifact: $kind"
    install -D -m755 "$work/stage/$artifact" "$OUT/${artifact##*/}"
done
LC_ALL=C file "$OUT/hexagonrpcd"
