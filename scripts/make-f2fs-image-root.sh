#!/usr/bin/env bash
# make-f2fs-image-root.sh — 用 loop 挂载方式生成 f2fs 根镜像（需要 root）。
#
# 为什么需要它：sload.f2fs 在本次 16 GiB rootfs 上会把部分大文件写坏
# （实测 usr/lib/systemd/libsystemd-shared-261.2-1.so 大小不变但 .dynamic 段被摧毁，
#  readelf 报 'no .dynamic section'，条目从 31 变 1；libcrypto/libpython 亦被写坏）。
# 因此改用「mkfs + 挂载 + tar 解包」这条不会碰数据的路径。
#
# 用法: sudo bash scripts/make-f2fs-image-root.sh
#   产物: output/<date>/gnome-rootfs/linux-rootfs-f2fs.img + 同名 .sha256 sidecar
#
# 最后一步（[9/9]）用与 initramfs 完全相同的参数跑一次首启 fsck 门禁
# (scripts/check-f2fs-image.sh --probe)。以前这里只做 mkfs/解包/补 superblock，
# 镜像未经验证就交付；设备首启报 [FSCK] Unreachable nat entries [Fail] 后
# 只能停在那里（B-173）。门禁失败时镜像不会被替换，旧镜像保持原样。
#
# 校验 sidecar 的对象是**解压后的 .img**：sha256sum -c 只认 linux-rootfs-f2fs.img.sha256，
# 不要用 .zst 的摘要去推断解压结果。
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

echo "[1/9] create $NEW ($SIZE)"
rm -f "$NEW"; truncate -s "$SIZE" "$NEW"
MKFS_BLOCK_ARGS=()
if mkfs.f2fs -h 2>&1 | grep -q -- '-b block_size'; then
    MKFS_BLOCK_ARGS=(-b 4096)
fi
echo "[2/9] mkfs.f2fs ${MKFS_BLOCK_ARGS[*]} -l linux"
mkfs.f2fs -f -l linux "${MKFS_BLOCK_ARGS[@]}" -O extra_attr,inode_checksum,flexible_inline_xattr "$NEW" >/dev/null
echo "[3/9] loop mount"
mount -o loop "$NEW" "$WORK"
echo "[4/9] extract $TAR (numeric owner, preserve modes/suid)"
tar --numeric-owner -xpf "$TAR" -C "$WORK"
# The archive already contains the configured overlay. Copying the checkout
# again replaces installed modes (e.g. /etc/hosts 0644) with host file modes.

sync
echo "[5/9] unmount"
umount "$WORK"
rmdir "$WORK"
echo "[6/9] host resize (optional)"
# Optional host-side resize when the target capacity is known. It must run
# BEFORE the sector-size patch: fsck.f2fs/resize.f2fs rewrite the superblock from
# the host file (BLKSSZGET is unavailable on a plain file), i.e. they put
# log_sectorsize back to 9/3. Measured: 12/0 -> resize -> 9/3.
RESIZE_TARGET=${RESIZE_TARGET-}
if [ -n "$RESIZE_TARGET" ] && [ "$RESIZE_TARGET" -gt 0 ]; then
    echo "[6/9] grow image to $RESIZE_TARGET bytes (sparse) + offline fsck/resize/fsck"
    truncate -s "$RESIZE_TARGET" "$NEW"
    # Each step must succeed: a resized-on-the-host image that failed half way
    # used to be shipped anyway (every step was '|| true'), and a filesystem
    # whose NAT side and inode tree disagree is exactly what the first-boot
    # fsck gate rejects on the device (bug.md B-173).
    fsck.f2fs -fp "$NEW" >/dev/null 2>&1 || { echo "fsck.f2fs failed before the host resize; refusing to ship this image" >&2; exit 1; }
    printf 'y\n' | resize.f2fs -f -F "$NEW" >/dev/null 2>&1 || { echo "resize.f2fs failed; refusing to ship this image" >&2; exit 1; }
    fsck.f2fs -fp "$NEW" >/dev/null 2>&1 || { echo "fsck.f2fs failed after the host resize; refusing to ship this image" >&2; exit 1; }
    echo "block_count after resize: $(fsck.f2fs -l "$NEW" 2>/dev/null | awk '/block_count/{print $2}')"
    echo "apparent size: $(stat -c %s "$NEW")  disk usage: $(du -h --apparent-size "$NEW" | cut -f1)/$(du -h "$NEW" | cut -f1)"
fi

echo "[7/9] patch f2fs sector-size words to 12/0 in both superblocks"
# Last byte-writer on purpose: this must come after every fsck/resize pass (they
# reset the field to 9/3 on a plain file) and before the gate that asserts 12/0.
printf '\x0c\x00\x00\x00\x00\x00\x00\x00' | dd of="$NEW" bs=1 seek=1032 conv=notrunc status=none
printf '\x0c\x00\x00\x00\x00\x00\x00\x00' | dd of="$NEW" bs=1 seek=5128 conv=notrunc status=none

echo "[8/9] gate: superblock self-consistency + the exact first-boot fsck probe"
# This is the same check the device runs before mounting linux (fail-closed,
# B-145/B-148). Until now the image left this script unverified: the only gate
# was CI's --f2fs-probe on a copy grown by +128 MiB, and the local
# build-release.sh path had no gate at all. The device then halted with
# '[FSCK] Unreachable nat entries [Fail]' for a BOE user (bug.md B-173).
GATE_ARGS=(--expect-label linux --require-sectorsize 4096 --probe)
if [ -z "$RESIZE_TARGET" ] || [ "$RESIZE_TARGET" -le 0 ]; then
    GATE_ARGS+=(--expect-bytes "$SIZE")
fi
PROBE_DIR=${PROBE_DIR:-${TMPDIR:-/var/tmp}}
if ! bash "$REPO_ROOT/scripts/check-f2fs-image.sh" \
        "${GATE_ARGS[@]}" --probe-dir "$PROBE_DIR" "$NEW"; then
    echo "FATAL: the finished image does not pass the first-boot gate; it was NOT published as $IMG" >&2
    echo "       (the previous $IMG, if any, is untouched; see .sload.bak for the sload-era copy)" >&2
    exit 1
fi

echo "[9/9] publish: $IMG + $IMG.sha256"
if [ -f "$IMG" ] && [ ! -f "$IMG.sload.bak" ]; then
    mv "$IMG" "$IMG.sload.bak"
fi
mv "$NEW" "$IMG"
digest=$(sha256sum "$IMG" | cut -d' ' -f1)
# The sidecar names the image by basename, like every other sidecar in
# output/<date>; `sha256sum "$IMG"` would embed this build host's absolute path
# and make the file awkward to use from the release directory.
printf '%s  %s\n' "$digest" "$(basename "$IMG")" > "$IMG.sha256"
printf '%s\n' "$digest"
echo "sidecar: $IMG.sha256 (verify the DECOMPRESSED image with it, not the .zst)"
echo "done: $IMG"
