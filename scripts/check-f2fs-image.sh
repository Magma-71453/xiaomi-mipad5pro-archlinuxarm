#!/usr/bin/env bash
# check-f2fs-image.sh - host-side self-check for the elish f2fs root image.
#
# WHY THIS EXISTS (bug.md B-173 family):
#   The first-boot initramfs refuses to mount `linux` unless the on-device f2fs
#   passes `fsck.f2fs --dry-run -f -N --no-kernel-check` (fail-closed, B-145 /
#   B-148). A user then sees:
#
#       elish-init: resize: fsck_rc=1 resize_rc=skipped
#       elish-init: resize: [FSCK] Unreachable nat entries [Fail] [0x22200]
#       elish-init: FATAL: First-boot f2fs check or resize failed. ...
#
#   That table means the NAT/nat_bits side of the filesystem and the inode tree
#   on the partition disagree.  It is what you get when the bytes on `linux` are
#   not a complete copy of the built image: a truncated download or `zstd -d`
#   that stopped early, a flash that wrote only a prefix, or an image that was
#   never fsck-clean in the first place.  `sha256sum -c` on the .img.zst proves
#   only the *compressed* file; it cannot see a bad decompression.
#
#   So every step that produces, packages or flashes the image runs this check:
#     * the superblock must describe a filesystem that fits inside the file
#       (block_count * block_size <= file size) - catches truncation without
#       needing a sidecar checksum;
#     * with --probe, the exact fsck invocation the initramfs will run must pass
#       on a sparse copy, which is what actually gates the first boot.
#       f2fs-tools 1.17 added `-N`; a host tool that predates it (1.16.0, what
#       ubuntu-24.04 ships) rejects the flag and prints usage, so with --probe
#       only that redundant flag is dropped there and the chosen arguments are
#       printed.  The initramfs ships 1.17.0, so the device gate is unchanged.
#
# usage: check-f2fs-image.sh [options] IMAGE
#   --expect-bytes N         require the file size to be exactly N bytes
#   --expect-label NAME      require this f2fs volume label (elish: "linux")
#   --require-sectorsize N   require log_sectorsize == log2(N) and
#                            log_sectorsize + log_sectors_per_block == log2(block)
#                            (elish UFS reports 4096-byte logical sectors, so the
#                            superblock must say 4096/1: log 12/0)
#   --probe                  run the initramfs first-boot fsck gate on a copy
#   --probe-dir DIR          put the probe copy here (default: /var/tmp).
#                            Never default to /tmp: on Arch and many CI images
#                            /tmp is a RAM-backed tmpfs, so an 8 GiB probe copy
#                            exhausts memory instead of disk. Needs about one
#                            image worth of free space unless the filesystem
#                            supports reflink (cp --reflink=auto).
#   --fsck PATH              fsck.f2fs to use for --probe (default: f2fs-tools)
#   -q, --quiet              only print the failure report
#   -h, --help               this text
#
# exit codes: 0 clean, 1 inconsistent/incomplete image, 2 usage or not an f2fs
# image at all (the ext4 fallback is deliberately not handled here).
set -uo pipefail

PROG=${0##*/}
IMAGE=
EXPECT_BYTES=
EXPECT_LABEL=
REQUIRE_SECTOR_SIZE=
PROBE=0
PROBE_DIR=${PROBE_DIR:-/var/tmp}
FSCK_BIN=${FSCK:-}
QUIET=0

SB_OFF=1024
SB_MAGIC_OFF=$((SB_OFF + 0))
SB_LSS_OFF=$((SB_OFF + 8))
SB_LSPB_OFF=$((SB_OFF + 12))
SB_LOG_BS_OFF=$((SB_OFF + 16))
SB_BLOCK_COUNT_OFF=$((SB_OFF + 36))
SB_LABEL_OFF=$((SB_OFF + 124))
F2FS_MAGIC=f2f52010

say()  { [ "$QUIET" -eq 1 ] || printf '%s\n' "$*"; }
warn() { printf '%s: warning: %s\n' "$PROG" "$*" >&2; }
die_usage() { printf '%s: %s\n' "$PROG" "$*" >&2; usage_hint >&2; exit 2; }
die_bad()   { printf '%s: FAIL: %s\n' "$PROG" "$*" >&2; exit 1; }

usage_hint() {
    printf 'usage: %s [--expect-bytes N] [--expect-label NAME] [--require-sectorsize N] [--probe] [--probe-dir DIR] [--fsck PATH] [-q] IMAGE\n' "$PROG"
}

usage() {
    sed -n '2,50p' "$0" | sed 's/^# \{0,1\}//'
}

u32() { od -An -tu4 -j"$2" -N4 -- "$1" 2>/dev/null | tr -d ' \n'; }
u64() { od -An -tu8 -j"$2" -N8 -- "$1" 2>/dev/null | tr -d ' \n'; }
hex32() { od -An -tx4 -j"$2" -N4 -- "$1" 2>/dev/null | tr -d ' \n'; }

while [ $# -gt 0 ]; do
    case $1 in
        --expect-bytes)        EXPECT_BYTES=${2:?-}; shift 2 ;;
        --expect-label)        EXPECT_LABEL=${2:?-}; shift 2 ;;
        --require-sectorsize)  REQUIRE_SECTOR_SIZE=${2:?-}; shift 2 ;;
        --probe)               PROBE=1; shift ;;
        --probe-dir)           PROBE_DIR=${2:?-}; shift 2 ;;
        --fsck)                FSCK_BIN=${2:?-}; shift 2 ;;
        -q|--quiet)            QUIET=1; shift ;;
        -h|--help)             usage; exit 0 ;;
        -*)                    die_usage "unknown option: $1" ;;
        *)                     [ -z "$IMAGE" ] || die_usage "more than one image given"
                               IMAGE=$1; shift ;;
    esac
done

[ -n "$IMAGE" ] || die_usage "no image given"
[ -f "$IMAGE" ] || die_usage "not a regular file: $IMAGE"
read -r SIZE < <(stat -c %s -- "$IMAGE") || die_usage "cannot stat $IMAGE"
[ "${SIZE:-0}" -ge 1064 ] || die_bad "image is only $SIZE bytes: not a f2fs image"

MAGIC=$(hex32 "$IMAGE" "$SB_MAGIC_OFF")
if [ "$MAGIC" != "$F2FS_MAGIC" ]; then
    printf '%s: not an f2fs image: superblock magic at %d is 0x%s, expected 0x%s\n' \
        "$PROG" "$SB_MAGIC_OFF" "${MAGIC:-?}" "$F2FS_MAGIC" >&2
    exit 2
fi

LOG_BS=$(u32 "$IMAGE" "$SB_LOG_BS_OFF")
LSS=$(u32 "$IMAGE" "$SB_LSS_OFF")
LSPB=$(u32 "$IMAGE" "$SB_LSPB_OFF")
BLOCK_COUNT=$(u64 "$IMAGE" "$SB_BLOCK_COUNT_OFF")
for v in LOG_BS LSS LSPB BLOCK_COUNT; do
    case ${!v} in ''|*[!0-9]*) die_bad "cannot read superblock field $v from $IMAGE" ;; esac
done

if [ "$LOG_BS" -lt 9 ] || [ "$LOG_BS" -gt 16 ]; then
    die_bad "superblock log_blocksize=$LOG_BS is outside 9..16"
fi
BLOCK_SIZE=$((1 << LOG_BS))
FS_BYTES=$((BLOCK_COUNT * BLOCK_SIZE))

# The decisive static test: the filesystem the superblock declares must fit in
# the file.  A truncated download / interrupted `zstd -d` / partial flash shows
# up here even when no checksum sidecar exists.
if [ "$FS_BYTES" -gt "$SIZE" ]; then
    printf '%s: FAIL: image is shorter than the filesystem it declares\n' "$PROG" >&2
    printf '  file        : %s (%s bytes)\n' "$IMAGE" "$SIZE" >&2
    printf '  superblock  : block_count=%s block_size=%s -> %s bytes\n' \
        "$BLOCK_COUNT" "$BLOCK_SIZE" "$FS_BYTES" >&2
    printf '  missing     : %s bytes\n' "$((FS_BYTES - SIZE))" >&2
    printf '  This is a truncated image (download or decompression stopped early).\n' >&2
    printf '  Re-download it and verify the sha256 of the decompressed .img, then flash again.\n' >&2
    exit 1
fi

if [ -n "$EXPECT_BYTES" ] && [ "$SIZE" != "$EXPECT_BYTES" ]; then
    die_bad "image size $SIZE != expected $EXPECT_BYTES bytes"
fi

LABEL=$(dd if="$IMAGE" bs=1 skip="$SB_LABEL_OFF" count=16 status=none 2>/dev/null | tr -d '\000')
if [ -n "$EXPECT_LABEL" ] && [ "$LABEL" != "$EXPECT_LABEL" ]; then
    die_bad "volume label '${LABEL}' != expected '$EXPECT_LABEL'"
fi

if [ -n "$REQUIRE_SECTOR_SIZE" ]; then
    # log2 without bc/printf trickery: the values we care about are 512/4096.
    case $REQUIRE_SECTOR_SIZE in
        512)  WANT_LSS=9 ;;
        1024) WANT_LSS=10 ;;
        2048) WANT_LSS=11 ;;
        4096) WANT_LSS=12 ;;
        *)    die_usage "--require-sectorsize supports 512..4096 only" ;;
    esac
    WANT_LSPB=$(( LOG_BS - WANT_LSS ))
    if [ "$WANT_LSPB" -lt 0 ] || [ "$LSS" != "$WANT_LSS" ] || [ "$LSPB" != "$WANT_LSPB" ]; then
        die_bad "superblock says log_sectorsize=$LSS log_sectors_per_block=$LSPB; this boot chain needs $WANT_LSS/$WANT_LSPB for $REQUIRE_SECTOR_SIZE-byte sectors"
    fi
fi

say "check-f2fs-image: $IMAGE"
say "  size=$SIZE bytes  block_count=$BLOCK_COUNT  block_size=$BLOCK_SIZE  fs_bytes=$FS_BYTES"
say "  label='${LABEL}'  log_sectorsize=$LSS  log_sectors_per_block=$LSPB"

if [ "$PROBE" -eq 1 ]; then
    if [ -z "$FSCK_BIN" ]; then
        FSCK_BIN=$(command -v fsck.f2fs || true)
    fi
    [ -n "$FSCK_BIN" ] && [ -x "$FSCK_BIN" ] ||
        die_usage "--probe needs fsck.f2fs (install f2fs-tools or pass --fsck)"
    mkdir -p "$PROBE_DIR" || die_usage "cannot create probe dir $PROBE_DIR"
    # fsck.f2fs may rewrite checkpoint mirror blocks even with --dry-run, so the
    # delivered image itself is never handed to it.
    probe=$(mktemp "$PROBE_DIR/check-f2fs.XXXXXX.img") || die_usage "mktemp failed in $PROBE_DIR"
    probe_log=$probe.log
    trap 'rm -f -- "$probe" "$probe_log"' EXIT INT TERM

    # f2fs-tools 1.17 added `-N` (answer "No" for all questions). 1.16 and older
    # reject it as an unknown option and print usage, which would read as "the
    # image is damaged". Keep the device's exact flag set when the host tool has
    # it, and drop only the redundant -N when it does not: the initramfs ships
    # 1.17.0, so the gate the device applies is unchanged either way.
    probe_args=(--dry-run -f -N --no-kernel-check)
    # `fsck.f2fs -h` prints usage and exits 1, and this script runs with
    # pipefail, so the usage text is captured first: piping it straight into
    # grep -q would leave the pipeline failing on fsck's own exit status and the
    # fallback would always win.
    fsck_usage=$("$FSCK_BIN" -h 2>&1 || true)
    if ! printf '%s\n' "$fsck_usage" | grep -qE '^[[:space:]]*-N([[:space:]]|$)'; then
        probe_args=(--dry-run -f --no-kernel-check)
        say "  fsck.f2fs has no -N (pre-1.17); dropping it from the probe flags"
    fi

    say "  probing the first-boot gate on a copy: $FSCK_BIN ${probe_args[*]}"
    say "  fsck version: $("$FSCK_BIN" -V 2>&1 | head -1)"
    say "  copy target: $PROBE_DIR (needs about $((SIZE / 1048576)) MiB of free space)"
    # An interrupted cp would leave a short copy and produce a misleading fsck
    # failure, so space/copy problems are reported as such.
    { cp --reflink=auto --sparse=always -- "$IMAGE" "$probe" &&
      [ "$(stat -c %s -- "$probe")" = "$SIZE" ]; } 2>/dev/null || {
        free_kb=$(df -Pk -- "$PROBE_DIR" 2>/dev/null | awk 'NR==2 {print $4}')
        die_bad "cannot make a $((SIZE / 1048576)) MiB probe copy of $IMAGE in $PROBE_DIR${free_kb:+ (only $((free_kb / 1024)) MiB free)}; pass --probe-dir with more space or --reflink-capable FS"
    }

    # Same flag set, same library path contract and same report parser as
    # configs/rootfs/usr/lib/initcpio/hooks/elish-f2fs-resize: this is the gate
    # the device applies, not a friendlier host variant.
    rc=0
    LC_ALL=C "$FSCK_BIN" "${probe_args[@]}" "$probe" </dev/null > "$probe.log" 2>&1 || rc=$?
    report=$probe.log
    ok=0
    if [ "$rc" -eq 0 ] && awk '
        /\[Fail\]|^\[(ASSERT|FIX)\]/ { damaged = 1 }
        /^\[FSCK\] Unreachable nat entries/ { seen_nat = 1
            if ($0 !~ /\[Ok\.\.\][[:space:]]+\[0x0\]/) damaged = 1 }
        /^\[FSCK\] other corrupted bugs/ { seen_sum = 1
            if ($0 !~ /\[Ok\.\.\]/) damaged = 1 }
        /^Done: / { done = 1 }
        END { exit !(seen_nat && seen_sum && done && !damaged) }
    ' "$report"; then
        ok=1
    fi
    if [ "$ok" -ne 1 ]; then
        fix_rows=$(grep -c -E '^\[FIX\]' "$report" 2>/dev/null || true)
        assert_rows=$(grep -c -E '^\[ASSERT\]' "$report" 2>/dev/null || true)
        printf '%s: FAIL: the first-boot fsck gate rejects %s (exit %d)\n' "$PROG" "$IMAGE" "$rc" >&2
        printf '  probe args: %s %s\n' "$FSCK_BIN" "${probe_args[*]}" >&2
        printf '  --- [FSCK] summary rows ---\n' >&2
        grep -E '^\[FSCK\]' "$report" 2>/dev/null | grep -v 'Check node ' | sed 's/^/  /' >&2
        printf '  --- proposed repairs: %s [FIX] and %s [ASSERT] row(s), none applied ---\n' \
            "${fix_rows:-0}" "${assert_rows:-0}" >&2
        grep -E '^\[(FIX|ASSERT)\]|^Error:' "$report" 2>/dev/null | head -6 | sed 's/^/  /' >&2
        printf '  --- last 3 lines ---\n' >&2
        tail -3 "$report" 2>/dev/null | sed 's/^/  /' >&2
        printf '  The device would halt before mounting linux. Fix the image, do not flash it.\n' >&2
        exit 1
    fi
    say "  first-boot fsck gate: clean (exit 0, no [Fail]/[FIX] rows)"
fi

say "check-f2fs-image: OK"
exit 0
