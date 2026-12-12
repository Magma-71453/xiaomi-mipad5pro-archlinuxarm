#!/usr/bin/env bash
# tests/test-f2fs-image.sh - regression for the first-boot f2fs gate (B-173).
#
# The device refuses to mount `linux` unless `fsck.f2fs --dry-run -f -N
# --no-kernel-check` passes on the partition (configs/initramfs/init,
# fail-closed per B-145/B-148). A BOE user reported:
#
#     elish-init: resize: fsck_rc=1 resize_rc=skipped
#     elish-init: resize: [FSCK] Unreachable nat entries [Fail] [0x22200]
#
# This test builds real f2fs images with mkfs.f2fs + sload.f2fs (no root, no
# loop device), then asserts that:
#   * a complete image passes the very same gate the device runs
#     (scripts/check-f2fs-image.sh --probe), and that a host whose fsck.f2fs has
#     no `-N` (f2fs-tools 1.16.0, what ubuntu-24.04 ships) drops only that flag
#     instead of treating every image as damaged;
#   * an image file that is shorter than the filesystem it declares is rejected
#     before any fastboot call (static superblock check);
#   * an image whose data region is not on the "partition" (same size, zeroed
#     tail - what an interrupted flash or a truncated decompression leaves
#     behind) is rejected with a [FSCK] [Fail] report, i.e. the reproduce-not-
#     guess version of the field report;
#   * the sector-size contract (log 12/0 for 4096-byte sectors) is enforced;
#   * the release gate (build-release.sh --gate-image) accepts the raw image,
#     rejects 512-byte sectors, decompresses a .zst before judging it and refuses
#     a sidecar that does not describe those unpacked bytes;
#   * flash-elish.sh refuses such an image during preflight.
#
# It needs f2fs-tools (mkfs.f2fs, fsck.f2fs, sload.f2fs). When they are absent
# the step reports SKIP and succeeds: the rest of the suite must stay runnable
# on a host without f2fs-tools, but CI installs them so the gate is exercised.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
CHECK=$REPO/scripts/check-f2fs-image.sh
WORK=$(mktemp -d "${TMPDIR:-/tmp}/elish-f2fs-test.XXXXXX") || exit 1
trap 'rm -rf -- "$WORK"' EXIT
FAILED=0
# Debian/Ubuntu ship mkfs.f2fs, fsck.f2fs and sload.f2fs in /usr/sbin, which is
# not always on the PATH of a non-root CI runner: without this the whole step
# would silently report SKIP and lose its coverage.
PATH="$PATH:/usr/sbin:/sbin"

t_ok()  { printf '  PASS %s\n' "$*"; }
t_bad() { printf '  FAIL %s\n' "$*"; FAILED=$((FAILED + 1)); }
t_skip() { printf '  SKIP %s\n' "$*"; }

for tool in mkfs.f2fs fsck.f2fs sload.f2fs; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        t_skip "f2fs-tools not installed ($tool missing) - install f2fs-tools to run this gate"
        exit 0
    fi
done
[ -x "$CHECK" ] || { t_bad "missing $CHECK"; exit 1; }
if bash "$CHECK" --help >/dev/null 2>&1; then
    t_ok "check-f2fs-image.sh --help"
else
    t_bad "check-f2fs-image.sh --help failed"
fi

IMG_SIZE=$((128 * 1024 * 1024))
IMG=$WORK/full.img
TRUNC=$WORK/short.img
PARTIAL=$WORK/partial.img
TREE=$WORK/tree

# A tree with one large file so that "the tail was never written" lands on real
# data blocks and their node blocks, which is what turns into unreachable NAT
# entries on the device.
mkdir -p "$TREE/usr/share/doc" "$TREE/usr/bin"
dd if=/dev/zero of="$TREE/usr/share/doc/big.bin" bs=1M count=40 status=none
i=0
while [ "$i" -lt 120 ]; do
    printf 'file %s\n' "$i" > "$TREE/usr/bin/tool$i"
    i=$((i + 1))
done
# One hardlink pair, so the "Hard link checking" row has something to say.
ln "$TREE/usr/bin/tool0" "$TREE/usr/bin/tool0-link"

printf '== f2fs first-boot gate regression (B-173) ==\n'
truncate -s "$IMG_SIZE" "$IMG"
# `-b block_size` only exists in f2fs-tools 1.17.0; Ubuntu 24.04 (the CI runner)
# ships 1.16.0, whose default block size is 4096 anyway. Probe for the option
# exactly like scripts/make-f2fs-image-root.sh does, so this step can never turn
# the required CI job red just because the runner's f2fs-tools is older.
MKFS_BLOCK_ARGS=()
if mkfs.f2fs -h 2>&1 | grep -q -- '-b block_size'; then
    MKFS_BLOCK_ARGS=(-b 4096)
fi
if ! mkfs.f2fs -f -l linux "${MKFS_BLOCK_ARGS[@]}" -O extra_attr,inode_checksum,flexible_inline_xattr "$IMG" >"$WORK/mkfs.log" 2>&1; then
    t_bad "mkfs.f2fs failed: $(tail -3 "$WORK/mkfs.log" | tr '\n' ' ')"
    exit 1
fi
# sload.f2fs ends with its own fsck pass and returns 1 when it had to normalise
# the SIT bitmaps it just wrote (exit 1 is the documented, expected outcome for a
# normal populate; >1 is a real error). The delivery path follows it with a real
# `fsck.f2fs -f` fix pass, which is what this test reproduces.
sload_rc=0
sload.f2fs -f "$TREE" -P "$IMG" >"$WORK/sload.log" 2>&1 || sload_rc=$?
if [ "$sload_rc" -gt 1 ]; then
    t_bad "sload.f2fs exited $sload_rc: $(tail -3 "$WORK/sload.log" | tr '\n' ' ')"
    exit 1
fi
# sload leaves SIT/nat_bits state that fsck has to normalise; the delivery gate
# runs after that pass (build-rootfs.sh does the same).
if ! fsck.f2fs -f "$IMG" >"$WORK/fix.log" 2>&1; then
    t_bad "the post-sload fsck fix pass failed: $(grep -E '\[Fail\]' "$WORK/fix.log" | head -2 | tr '\n' ' ')"
    exit 1
fi
# make-f2fs-image-root.sh rewrites the sector words to 12/0 so the superblock
# matches the 4096-byte logical sectors the boot chain reports.
printf '\x0c\x00\x00\x00\x00\x00\x00\x00' | dd of="$IMG" bs=1 seek=1032 conv=notrunc status=none
printf '\x0c\x00\x00\x00\x00\x00\x00\x00' | dd of="$IMG" bs=1 seek=5128 conv=notrunc status=none

# 1. The complete image must pass the exact device gate.
if bash "$CHECK" --expect-bytes "$IMG_SIZE" --expect-label linux --require-sectorsize 4096 \
        --probe --probe-dir "$WORK" "$IMG" >"$WORK/clean.out" 2>&1; then
    t_ok "complete image passes the device fsck gate and the superblock contract"
    # The kernel can only mount f2fs whose block size equals the page size, so
    # assert 4096 was actually used (instead of relying on mkfs' default).
    if grep -q 'block_size=4096' "$WORK/clean.out"; then
        t_ok "image block size is 4096 (mkfs option or its default)"
    else
        t_bad "image block size is not 4096"
        sed 's/^/    /' "$WORK/clean.out" | head -4
    fi
else
    t_bad "complete image was rejected by the gate"
    sed 's/^/    /' "$WORK/clean.out" | head -20
fi

# 2. A file shorter than the filesystem it declares (stopped download /
#    interrupted `zstd -d`) must be refused without running fsck at all.

# 1b. f2fs-tools 1.17 added `-N`; 1.16.0 rejects it as an unknown option and
#     prints usage, which the checker would read as "the image is damaged".
#     Ubuntu 24.04 (the arm CI runner) ships 1.16.0, so the gate must drop only
#     that redundant flag there. The wrapper below behaves like 1.16.0: no -N in
#     its usage text, and any -N is an error.
WRAP=$WORK/fsck-pre117
cat > "$WRAP" <<'WRAPPER'
#!/usr/bin/env bash
# f2fs-tools 1.16.0 stand-in: `-N` does not exist (added in 1.17).
usage() {
    printf 'Usage: fsck.f2fs [options] device\n[options]:\n' >&2
    printf '  -f check/fix entire partition\n  --dry-run do not really fix corruptions\n' >&2
    printf '  --no-kernel-check skips detecting kernel change\n' >&2
}
for a in "$@"; do
    case $a in
        -h|--help) usage; exit 1 ;;
        -N) usage; exit 1 ;;
    esac
done
exec fsck.f2fs "$@"
WRAPPER
chmod +x "$WRAP"
if bash "$CHECK" --probe --probe-dir "$WORK" --fsck "$WRAP" "$IMG" >"$WORK/compat.out" 2>&1 &&
   grep -q 'has no -N (pre-1.17)' "$WORK/compat.out" &&
   grep -q -- '--dry-run -f --no-kernel-check' "$WORK/compat.out" &&
   grep -q 'first-boot fsck gate: clean' "$WORK/compat.out"; then
    t_ok "pre-1.17 host drops only -N and still passes the device gate"
else
    t_bad "pre-1.17 fsck compatibility fallback failed"
    sed 's/^/    /' "$WORK/compat.out" | head -15
fi
# On a 1.17 host the probe must keep the device's exact flag set.
fsck_usage=$(fsck.f2fs -h 2>&1 || true)
if printf '%s\n' "$fsck_usage" | grep -qE '^[[:space:]]*-N([[:space:]]|$)'; then
    if grep -q -- '--dry-run -f -N --no-kernel-check' "$WORK/clean.out"; then
        t_ok "1.17 host keeps the device flag set (-N included)"
    else
        t_bad "1.17 host dropped -N from the probe"
    fi
fi

cp --sparse=always "$IMG" "$TRUNC"
truncate -s $((IMG_SIZE / 4)) "$TRUNC"
if bash "$CHECK" --expect-label linux "$TRUNC" >"$WORK/short.out" 2>&1; then
    t_bad "a truncated image was accepted"
else
    if grep -q 'shorter than the filesystem it declares' "$WORK/short.out"; then
        t_ok "truncated image rejected by the superblock/block_count check"
    else
        t_bad "truncated image was rejected for the wrong reason"
        sed 's/^/    /' "$WORK/short.out" | head -10
    fi
fi

# 3. Same apparent size, but the tail was never written to the partition. This
#    is the B-173 shape: fsck sees NAT entries whose node blocks are zeroed.
cp --sparse=always "$IMG" "$PARTIAL"
truncate -s $((IMG_SIZE / 3)) "$PARTIAL"
truncate -s "$IMG_SIZE" "$PARTIAL"
if bash "$CHECK" --require-sectorsize 4096 --probe --probe-dir "$WORK" "$PARTIAL" >"$WORK/partial.out" 2>&1; then
    t_bad "an image with an unwritten tail was accepted"
else
    if grep -q 'first-boot fsck gate rejects' "$WORK/partial.out" &&
       grep -qE '^  \[FSCK\].*\[Fail\]' "$WORK/partial.out"; then
        t_ok "unwritten tail rejected by the probe with a [FSCK] [Fail] table"
        grep -E '^  \[FSCK\].*\[Fail\]' "$WORK/partial.out" | head -3 | sed 's/^/    /'
    else
        t_bad "unwritten tail was rejected without the expected fsck evidence"
        sed 's/^/    /' "$WORK/partial.out" | head -15
    fi
fi

# 4. The sector-size contract: the boot chain needs 4096-byte sectors (12/0),
#    so a mismatch must be reported instead of reaching fastboot.
if ! bash "$CHECK" --require-sectorsize 4096 "$IMG" >/dev/null 2>&1; then
    t_bad "sector-size contract rejected a correct 12/0 image"
elif bash "$CHECK" --require-sectorsize 512 "$IMG" >"$WORK/sector.out" 2>&1; then
    t_bad "sector-size contract accepted 512-byte sectors for a 12/0 image"
elif grep -q 'log_sectorsize' "$WORK/sector.out"; then
    t_ok "sector-size contract (12/0 for 4096-byte sectors) enforced"
else
    t_bad "sector-size failure message missing"
    sed 's/^/    /' "$WORK/sector.out" | head -10
fi

# 5. flash-elish.sh must refuse the truncated image before it builds a fastboot
#    command line, even in dry-run.
if bash "$REPO/scripts/flash-elish.sh" --root "$TRUNC" --dry-run \
        --fastboot /bin/true --flash-log "$WORK/FLASH-LOG" >"$WORK/flash.out" 2>&1; then
    t_bad "flash-elish.sh accepted a truncated root image"
elif grep -q 'incomplete or inconsistent' "$WORK/flash.out"; then
    t_ok "flash-elish.sh preflight refuses a truncated root image"
else
    t_bad "flash-elish.sh refused for the wrong reason"
    sed 's/^/    /' "$WORK/flash.out" | head -12
fi

# 6. The RESIZE_TARGET branch of make-f2fs-image-root.sh cannot be run here (the
#    loop mount needs root), but its operation sequence can, and that sequence is
#    what used to be `|| true`-ed away: fsck -fp, resize.f2fs -f -F, fsck -fp,
#    then the 12/0 patch, then the gate. It also pins the ordering constraint the
#    script depends on: fsck/resize reset log_sectorsize to 9/3 on a plain file,
#    so the patch must come last.
#    `resize.f2fs -f -F` only exists in 1.17: 1.16.0 (what Ubuntu 24.04 ships)
#    accepts just -d -i -o -s -t -V, so the grow sequence is SKIPped there with
#    the reason instead of failing. The initramfs packages 1.17.0 and
#    build-initramfs.sh --f2fs-probe asserts that version, so the device path is
#    unaffected.
GROWN=$WORK/grown.img
TARGET=$((IMG_SIZE + 64 * 1024 * 1024))
RESIZE_OK=1
resize_usage=$(resize.f2fs -h 2>&1 || true)
for opt in -f -F; do
    printf '%s\n' "$resize_usage" | grep -qE "^[[:space:]]*${opt}([[:space:]]|$)" || RESIZE_OK=0
done
if [ "$RESIZE_OK" -ne 1 ]; then
    t_skip "resize.f2fs has no -f/-F (pre-1.17): host grow sequence not exercised here (device and CI package 1.17.0)"
else
    cp --sparse=always "$IMG" "$GROWN"
    truncate -s "$TARGET" "$GROWN"
    if ! fsck.f2fs -fp "$GROWN" >"$WORK/grow1.log" 2>&1; then
        t_bad "host resize: pre-resize fsck -fp failed on a clean image"
    elif ! printf 'y\n' | resize.f2fs -f -F "$GROWN" >"$WORK/grow2.log" 2>&1; then
        t_bad "host resize: resize.f2fs -f -F failed on a clean image"
        tail -3 "$WORK/grow2.log" | sed 's/^/    /'
    elif ! fsck.f2fs -fp "$GROWN" >"$WORK/grow3.log" 2>&1; then
        t_bad "host resize: post-resize fsck -fp failed"
    elif [ "$(od -An -tu4 -j1032 -N4 "$GROWN" | tr -d ' \n')" = 9 ]; then
        t_ok "host resize resets log_sectorsize to 9/3 (the ordering constraint make-f2fs-image-root.sh documents)"
    else
        # Not a failure: the gate's 12/0 requirement is what matters. This only means
        # upstream f2fs-tools stopped rewriting the field, so the production comment
        # may be stale. Keep the gate coverage below either way.
        t_skip "host resize kept log_sectorsize=$(od -An -tu4 -j1032 -N4 "$GROWN" | tr -d ' \n') (f2fs-tools behaviour changed; re-read the ordering comment in make-f2fs-image-root.sh)"
    fi
    if [ -f "$GROWN" ]; then
        # The patch must come AFTER the resize, exactly like make-f2fs-image-root.sh.
        printf '\x0c\x00\x00\x00\x00\x00\x00\x00' | dd of="$GROWN" bs=1 seek=1032 conv=notrunc status=none
        printf '\x0c\x00\x00\x00\x00\x00\x00\x00' | dd of="$GROWN" bs=1 seek=5128 conv=notrunc status=none
        if ! bash "$CHECK" --expect-bytes "$TARGET" --require-sectorsize 4096 --probe \
                --probe-dir "$WORK" "$GROWN" >"$WORK/grown.out" 2>&1; then
            t_bad "host resize: a host-grown image was rejected by the gate"
            sed 's/^/    /' "$WORK/grown.out" | head -12
        elif ! grep -q "block_count=$((TARGET / 4096)) " "$WORK/grown.out"; then
            t_bad "host resize: block_count did not grow to the target size"
            sed 's/^/    /' "$WORK/grown.out" | head -4
        else
            t_ok "host resize sequence (fsck -fp -> resize -F -> fsck -fp -> 12/0 -> gate) ends in a gated image"
        fi
    fi
fi

# 7. The release gate: build-release.sh --gate-image is what stands between a
#    built image and a published asset. It must accept the raw image, enforce the
#    4096-byte sector contract, decompress a .zst before judging it (the .zst
#    digest proves nothing about the unpacked bytes, B-173) and refuse a sidecar
#    that does not describe those bytes.
REL=$WORK/release
RELIMG=$REL/linux-rootfs-f2fs.img
mkdir -p "$REL" "$WORK/release-build"
cp --sparse=always "$IMG" "$RELIMG"
release_gate() {
    bash "$REPO/scripts/build-release.sh" --gate-image "$1" \
        --probe-dir "$WORK" --build-dir "$WORK/release-build" 2>&1
}
want_sha=$(sha256sum "$RELIMG" | cut -d' ' -f1)
if out=$(release_gate "$RELIMG") && [ "$(printf '%s\n' "$out" | tail -1)" = "$want_sha" ]; then
    t_ok "release gate accepts the raw image and prints the unpacked digest"
else
    t_bad "release gate rejected a clean raw image or printed the wrong digest"
    printf '%s\n' "$out" | tail -8 | sed 's/^/    /'
fi

printf '\x09\x00\x00\x00\x03\x00\x00\x00' | dd of="$RELIMG" bs=1 seek=1032 conv=notrunc status=none
if out=$(release_gate "$RELIMG"); then
    t_bad "release gate accepted an image whose superblock says 512-byte sectors"
else
    if printf '%s\n' "$out" | grep -q 'log_sectorsize'; then
        t_ok "release gate enforces the 4096-byte sector contract"
    else
        t_bad "release gate rejected the 512-sector image without a log_sectorsize message"
        printf '%s\n' "$out" | tail -8 | sed 's/^/    /'
    fi
fi

# Restore the 12/0 superblock words, then publish it the way CI does: only the
# .zst plus a sidecar that names the unpacked image.
cp --sparse=always "$IMG" "$RELIMG"
zstd -q -3 -f -o "$RELIMG.zst" "$RELIMG"
printf '%s  linux-rootfs-f2fs.img\n' "$want_sha" > "$RELIMG.sha256"
rm -f -- "$RELIMG"
if out=$(release_gate "$RELIMG.zst") && printf '%s\n' "$out" | grep -q 'decompressing'; then
    t_ok "release gate decompresses the .zst and accepts the unpacked bytes"
else
    t_bad "release gate rejected the clean .img.zst"
    printf '%s\n' "$out" | tail -8 | sed 's/^/    /'
fi
printf 'deadbeef  linux-rootfs-f2fs.img\n' > "$RELIMG.sha256"
if out=$(release_gate "$RELIMG.zst"); then
    t_bad "release gate accepted a sidecar that does not describe the unpacked image"
else
    if printf '%s\n' "$out" | grep -q 'does not match the bytes'; then
        t_ok "release gate rejects a stale/foreign .sha256 sidecar"
    else
        t_bad "release gate rejected the bad sidecar for the wrong reason"
        printf '%s\n' "$out" | tail -8 | sed 's/^/    /'
    fi
fi
printf '%s  linux-rootfs-f2fs.img\n' "$want_sha" > "$RELIMG.sha256"
truncate -s $(( $(stat -c %s "$RELIMG.zst") / 2 )) "$RELIMG.zst"
if out=$(release_gate "$RELIMG.zst"); then
    t_bad "release gate accepted a truncated .zst"
else
    t_ok "release gate rejects a truncated .zst instead of publishing it"
fi

if [ "$FAILED" -ne 0 ]; then
    printf '== f2fs gate regression: %d failure(s) ==\n' "$FAILED"
    exit 1
fi
printf '== f2fs gate regression: all checks passed ==\n'
