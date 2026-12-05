#!/usr/bin/env bash
# make-f2fs-image-root.sh — 用 loop 挂载方式生成 f2fs 根镜像（需要 root）。
#
# 为什么需要它：sload.f2fs 在本次 16 GiB rootfs 上会把部分大文件写坏
# （实测 usr/lib/systemd/libsystemd-shared-261.2-1.so 大小不变但 .dynamic 段被摧毁，
#  readelf 报 'no .dynamic section'，条目从 31 变 1；libcrypto/libpython 亦被写坏）。
# 因此改用「mkfs + 挂载 + tar 解包」这条不会碰数据的路径。
#
# 用法: sudo bash scripts/make-f2fs-image-root.sh
#   产物: output/<date>/gnome-rootfs/linux-rootfs-f2fs.img（原文件备份为 .sload.bak）
set -euo pipefail
REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DATE=${OUTPUT_DATE:-$(date +%Y%m%d)}
RD=${OUT_DIR:-$REPO_ROOT/output/$DATE/gnome-rootfs}
TAR="$RD/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst"
IMG="$RD/linux-rootfs-f2fs.img"
# The default 8 GiB image grows to the partition size on first boot.
SIZE=${SIZE:-8589934592}
export PATH="$REPO_ROOT/.build/tools/f2fs-tools/usr/bin:$PATH"
export LD_LIBRARY_PATH="$REPO_ROOT/.build/tools/f2fs-tools/usr/lib:${LD_LIBRARY_PATH:-}"

[ -f "$TAR" ] || { echo "missing $TAR" >&2; exit 1; }
[ "$(id -u)" = 0 ] || { echo "run me with sudo (loop mount needs root)" >&2; exit 1; }
command -v mkfs.f2fs >/dev/null || { echo "mkfs.f2fs not found" >&2; exit 1; }

WORK=$(mktemp -d /var/tmp/elish-img.XXXXXX)
NEW="$RD/linux-rootfs-f2fs.img.rootnew"
cleanup() { mountpoint -q "$WORK" && umount "$WORK" || true; rmdir "$WORK" 2>/dev/null || true; }
trap cleanup EXIT

echo "[1/6] create $NEW ($SIZE)"
rm -f "$NEW"; truncate -s "$SIZE" "$NEW"
MKFS_BLOCK_ARGS=()
if mkfs.f2fs -h 2>&1 | grep -q -- '-b block_size'; then
    MKFS_BLOCK_ARGS=(-b 4096)
fi
echo "[2/6] mkfs.f2fs ${MKFS_BLOCK_ARGS[*]} -l linux"
mkfs.f2fs -f -l linux "${MKFS_BLOCK_ARGS[@]}" -O extra_attr,inode_checksum,flexible_inline_xattr "$NEW" >/dev/null
echo "[3/6] loop mount"
mount -o loop "$NEW" "$WORK"
echo "[4/6] extract $TAR (numeric owner, preserve modes/suid)"
tar --numeric-owner -xpf "$TAR" -C "$WORK"
# The archive already contains the configured overlay. Copying the checkout
# again replaces installed modes (e.g. /etc/hosts 0644) with host file modes.

sync
echo "[5/6] unmount"
umount "$WORK"
rmdir "$WORK"
echo "[6/6] patch f2fs sector-size words to 12/0 in both superblocks"
printf '\x0c\x00\x00\x00\x00\x00\x00\x00' | dd of="$NEW" bs=1 seek=1032 conv=notrunc status=none
printf '\x0c\x00\x00\x00\x00\x00\x00\x00' | dd of="$NEW" bs=1 seek=5128 conv=notrunc status=none
# Optional host-side resize when the target capacity is known.
RESIZE_TARGET=${RESIZE_TARGET-}
if [ -n "$RESIZE_TARGET" ] && [ "$RESIZE_TARGET" -gt 0 ]; then
    echo "[7/8] grow image to $RESIZE_TARGET bytes (sparse)"
    truncate -s "$RESIZE_TARGET" "$NEW"
    echo "[8/8] fsck + resize.f2fs + fsck (offline; -F skips the [y/n] dialogue)"
    fsck.f2fs -fp "$NEW" >/dev/null 2>&1 || true
    printf 'y\n' | resize.f2fs -f -F "$NEW" >/dev/null 2>&1 || true
    fsck.f2fs -fp "$NEW" >/dev/null 2>&1 || true
    echo "block_count after resize: $(fsck.f2fs -l "$NEW" 2>/dev/null | awk '/block_count/{print $2}')"
    echo "apparent size: $(stat -c %s "$NEW")  disk usage: $(du -h --apparent-size "$NEW" | cut -f1)/$(du -h "$NEW" | cut -f1)"
fi

if [ -f "$IMG" ] && [ ! -f "$IMG.sload.bak" ]; then
    mv "$IMG" "$IMG.sload.bak"
fi
mv "$NEW" "$IMG"
sha256sum "$IMG"
echo "done: $IMG"
