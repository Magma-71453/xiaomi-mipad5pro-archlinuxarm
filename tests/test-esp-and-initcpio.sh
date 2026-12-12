#!/usr/bin/env bash
# (d) ESP image + first-boot initramfs hook
#
# Part 1 (behavioural, real filesystem): scripts/make-esp-image.sh must produce
#   the two panel ESP images the tablet boots from: 4K-sector FAT32 (the UFS
#   reports 4096-byte logical sectors, so a 512-byte BPB is unreadable), a clean
#   fsck.fat -n, systemd-boot plus one entry per panel and per slot, the kernel,
#   both initramfs files and both device trees.
#   Needs dosfstools + mtools; in CI they are installed, on a host without them
#   this part is SKIPPED (and reported as such, never silently passed).
#
# Part 2 (behavioural, no device): configs/rootfs/usr/lib/initcpio/hooks/
#   elish-f2fs-resize, sourced directly with its documented test overrides, must
#   keep the B-173 contract: an already grown filesystem is a no-op, a clean one
#   is grown after the exact fsck gate, a failing fsck stops the boot without
#   writing, elish.noresize=1 bypasses the step, and the late hook persists
#   /var/log/resize.log.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

ESP_TOOL="$REPO/scripts/make-esp-image.sh"
HOOK="$REPO/configs/rootfs/usr/lib/initcpio/hooks/elish-f2fs-resize"

emit "test-esp-and-initcpio: ESP image layout + elish-f2fs-resize hook"

# =============================================================================
# Part 1 - ESP image
# =============================================================================
esp_tools_ok=1
missing_tool=""
for tool in mkfs.fat fsck.fat mcopy mdir mtype; do
    command -v "$tool" >/dev/null 2>&1 || { esp_tools_ok=0; missing_tool=$tool; }
done

if [ ! -f "$ESP_TOOL" ]; then
    bad "scripts/make-esp-image.sh is missing (the ESP is the only boot filesystem)"
else
    # Fixtures: everything scripts/build-rootfs.sh stages in /boot.
    mkdir -p "$WORK/boot/dtbs/qcom"
    head -c 262144 /dev/urandom > "$WORK/boot/vmlinuz-linux-elish"
    head -c 65536 /dev/urandom | gzip -n -9 > "$WORK/boot/initramfs-linux-elish.img"
    head -c 32768 /dev/urandom | gzip -n -9 > "$WORK/boot/initramfs-linux-elish-fallback.img"
    for panel in csot boe; do
        { printf '\xd0\x0d\xfe\xed'; printf '\x00\x00\x00\x40'; head -c 56 /dev/zero; } \
            > "$WORK/boot/dtbs/qcom/sm8250-xiaomi-elish-$panel.dtb"
    done
    head -c 131072 /dev/urandom > "$WORK/BOOTAA64.EFI"

    if [ "$esp_tools_ok" -eq 0 ]; then
        if [ "${CI:-}" = "true" ]; then
            bad "missing $missing_tool: CI must install dosfstools and mtools"
        else
            printf '  SKIP ESP image build: %s is not installed (dosfstools + mtools)\n' "$missing_tool"
        fi
    else
        mkdir -p "$WORK/out"
        bash "$ESP_TOOL" --boot-dir "$WORK/boot" --efi "$WORK/BOOTAA64.EFI" \
            --out-dir "$WORK/out" --size-mib 384 --panel both \
            > "$WORK/esp.log" 2>&1
        assert_eq "make-esp-image.sh --panel both exits 0" 0 "$?"

        for panel in csot boe; do
            img="$WORK/out/esp-$panel.img"
            if [ ! -f "$img" ]; then
                bad "esp-$panel.img was not created (see $WORK/esp.log)"
                continue
            fi
            pass "esp-$panel.img exists"
            assert_eq "esp-$panel.img is 384 MiB" 402653184 "$(stat -c %s "$img")"
            assert_eq "esp-$panel.img BPB bytes_per_sector is 4096" 4096 \
                "$(od -An -tu2 -j11 -N2 -- "$img" | tr -d ' \n')"
            if fsck.fat -n "$img" > "$WORK/fsck-$panel.log" 2>&1; then
                pass "esp-$panel.img passes fsck.fat -n"
            else
                bad "esp-$panel.img fails fsck.fat -n: $(tail -2 "$WORK/fsck-$panel.log" | tr '\n' ' ')"
            fi
            if MTOOLS_SKIP_CHECK=1 mdir -i "$img" ::/ > "$WORK/mdir-$panel.log" 2>&1; then
                pass "mdir reads the esp-$panel image root"
            else
                bad "mdir cannot read the esp-$panel image root"
            fi
            for path in ::/EFI/BOOT/BOOTAA64.EFI ::/loader/loader.conf ::/loader/entries \
                        ::/vmlinuz-linux-elish ::/initramfs-linux-elish.img \
                        ::/initramfs-linux-elish-fallback.img ::/dtbs/qcom; do
                if MTOOLS_SKIP_CHECK=1 mdir -i "$img" "$path" >/dev/null 2>&1; then
                    pass "esp-$panel contains $path"
                else
                    bad "esp-$panel is missing $path"
                fi
            done
            MTOOLS_SKIP_CHECK=1 mdir -i "$img" ::/loader/entries > "$WORK/entries-$panel.log" 2>&1
            for entry in arch-elish-csot.conf arch-elish-csot-fallback.conf \
                         arch-elish-boe.conf arch-elish-boe-fallback.conf; do
                if grep -qi -- "$entry" "$WORK/entries-$panel.log"; then
                    pass "esp-$panel carries $entry"
                else
                    bad "esp-$panel is missing loader/entries/$entry"
                fi
            done
            MTOOLS_SKIP_CHECK=1 mtype -i "$img" ::/loader/loader.conf > "$WORK/loader-$panel.conf" 2>/dev/null
            assert_contains "esp-$panel loader.conf defaults to the $panel entry" \
                "default arch-elish-$panel.conf" "$WORK/loader-$panel.conf"
            assert_contains "esp-$panel loader.conf sets timeout 3" "timeout 3" "$WORK/loader-$panel.conf"
            assert_contains "esp-$panel loader.conf sets console-mode max" "console-mode max" "$WORK/loader-$panel.conf"
            assert_contains "esp-$panel loader.conf disables the editor" "editor no" "$WORK/loader-$panel.conf"
            MTOOLS_SKIP_CHECK=1 mtype -i "$img" ::/loader/entries/arch-elish-$panel.conf \
                > "$WORK/entry-$panel.conf" 2>/dev/null
            assert_contains "esp-$panel entry names the kernel" "/vmlinuz-linux-elish" "$WORK/entry-$panel.conf"
            assert_contains "esp-$panel entry names the initramfs" "initrd /initramfs-linux-elish.img" "$WORK/entry-$panel.conf"
            assert_contains "esp-$panel entry names its device tree" \
                "devicetree /dtbs/qcom/sm8250-xiaomi-elish-$panel.dtb" "$WORK/entry-$panel.conf"
            assert_contains "esp-$panel entry keeps systemd.gpt_auto=no (B-029)" \
                "systemd.gpt_auto=no" "$WORK/entry-$panel.conf"
            assert_contains "esp-$panel entry keeps the 256 MiB CMA pool" "cma=256M" "$WORK/entry-$panel.conf"
            MTOOLS_SKIP_CHECK=1 mtype -i "$img" ::/loader/entries/arch-elish-$panel-fallback.conf \
                > "$WORK/entry-$panel-fb.conf" 2>/dev/null
            assert_contains "esp-$panel fallback entry uses the fallback initramfs" \
                "initrd /initramfs-linux-elish-fallback.img" "$WORK/entry-$panel-fb.conf"
            if [ -f "$img.sha256" ]; then
                assert_eq "esp-$panel.img.sha256 matches the image" \
                    "$(sha256sum "$img" | cut -d' ' -f1)" "$(awk 'NR==1 {print $1}' "$img.sha256")"
            else
                bad "esp-$panel.img.sha256 sidecar is missing"
            fi
        done

        rm -rf "$WORK/out-single"; mkdir -p "$WORK/out-single"
        bash "$ESP_TOOL" --boot-dir "$WORK/boot" --efi "$WORK/BOOTAA64.EFI" \
            --out-dir "$WORK/out-single" --size-mib 320 --panel csot > "$WORK/esp-single.log" 2>&1
        assert_eq "make-esp-image.sh --panel csot exits 0" 0 "$?"
        assert_file_absent "--panel csot does not build the BOE image" "$WORK/out-single/esp-boe.img"
        if [ -f "$WORK/out-single/esp-csot.img" ]; then
            assert_eq "--size-mib 320 is honoured" 335544320 \
                "$(stat -c %s "$WORK/out-single/esp-csot.img")"
        else
            bad "make-esp-image.sh --panel csot did not create esp-csot.img"
        fi
        bash "$ESP_TOOL" --help >/dev/null 2>&1
        assert_eq "make-esp-image.sh --help exits 0" 0 "$?"
    fi
fi

# =============================================================================
# Part 2 - elish-f2fs-resize hook (behavioural, no device)
#
# The hook documents its test overrides: ELISH_SYSFS_ROOT, ELISH_DEV_DIR,
# ELISH_FSCK_BIN, ELISH_RESIZE_BIN, ELISH_RESIZE_LOG, ELISH_FAIL_ACTION,
# ELISH_CMDLINE (a file, not a value), ELISH_NEWROOT and ELISH_MOUNTS.
# =============================================================================
if [ ! -f "$HOOK" ]; then
    bad "configs/rootfs/usr/lib/initcpio/hooks/elish-f2fs-resize is missing"
else
    # Only the f2fs superblock fields are read (magic at 1024, block count at
    # 1060); the filesystem itself is never fsck-ed here because ELISH_FSCK_BIN is
    # a scripted fake, so no mkfs.f2fs is required.
    make_f2fs_fixture() {   # $1=path $2=block count (4096-byte blocks)
        truncate -s $(( $2 * 4096 )) "$1"
        printf '\x10\x20\xf5\xf2' | dd of="$1" bs=1 seek=1024 conv=notrunc status=none
        python3 -c 'import struct,sys
path, blocks = sys.argv[1], int(sys.argv[2])
with open(path, "r+b") as fh:
    fh.seek(1060)
    fh.write(struct.pack("<Q", blocks))' "$1" "$2"
    }

    # devtmpfs-shaped device directory plus the sysfs size the hook reads.
    make_device_fixture() {   # $1=case dir $2=fs blocks $3=partition sectors (512 B)
        mkdir -p "$1/dev/disk/by-partlabel" "$1/sysfs/class/block/sda12"
        make_f2fs_fixture "$1/dev/sda12" "$2"
        ln -sfn ../../sda12 "$1/dev/disk/by-partlabel/linux"
        printf '%s\n' "$3" > "$1/sysfs/class/block/sda12/size"
        printf 'DEVNAME=sda12\nPARTNAME=linux\n' > "$1/sysfs/class/block/sda12/uevent"
        printf '1\n' > "$1/sysfs/class/block/sda12/partition"
        printf 'quiet root=PARTLABEL=linux\n' > "$1/cmdline"
    }

    # Fake fsck/resize: emit exactly the rows the gate parses, and count calls.
    mkdir -p "$WORK/bin"
    cat > "$WORK/bin/fsck.f2fs" <<'FAKE'
#!/bin/sh
printf 'fsck %s\n' "$*" >> "$FAKE_CALLS"
case "${FAKE_FSCK_MODE:-clean}" in
  clean)
    cat <<'REPORT'
[FSCK] Unreachable nat entries                        [Ok..] [0x0]
[FSCK] SIT valid block bitmap checking                [Ok..]
[FSCK] other corrupted bugs                           [Ok..]
Done: 0.041 secs
REPORT
    exit 0 ;;
  damaged)
    cat <<'REPORT'
[FSCK] Unreachable nat entries                        [Fail] [0x22200]
[FSCK] other corrupted bugs                           [Ok..]
[FIX] (12) 0x1234 nat
Done: 0.041 secs
REPORT
    exit 1 ;;
esac
FAKE
    cat > "$WORK/bin/resize.f2fs" <<'FAKE'
#!/bin/sh
printf 'resize %s\n' "$*" >> "$FAKE_CALLS"
exit "${FAKE_RESIZE_RC:-0}"
FAKE
    chmod +x "$WORK/bin/fsck.f2fs" "$WORK/bin/resize.f2fs"

    # hook_case_setup <name> <fs blocks> <partition sectors>
    hook_case_setup() {
        local name=$1 blocks=$2 sectors=$3
        local dir="$WORK/case-$name"
        rm -rf "$dir"; mkdir -p "$dir"
        make_device_fixture "$dir" "$blocks" "$sectors"
        : > "$dir/calls"
    }

    # hook_case_run <name> [extra env assignments...]
    hook_case_run() {
        local name=$1; shift
        local dir="$WORK/case-$name"
        (
            set +u
            # shellcheck disable=SC1090
            . "$HOOK"
            export ELISH_SYSFS_ROOT="$dir/sysfs"
            export ELISH_DEV_DIR="$dir/dev"
            export ELISH_CMDLINE="$dir/cmdline"
            export ELISH_FSCK_BIN="$WORK/bin/fsck.f2fs"
            export ELISH_RESIZE_BIN="$WORK/bin/resize.f2fs"
            export ELISH_RESIZE_LOG="$dir/resize.log"
            export ELISH_FAIL_ACTION=return
            export ELISH_WAIT_SECONDS=0
            export FAKE_CALLS="$dir/calls"
            for assignment in "$@"; do export "$assignment"; done
            run_hook
        ) > "$dir/hook.out" 2>&1
        HOOK_RC=$?
    }

    # run_hook_case <name> <fs blocks> <partition sectors> [extra env assignments...]
    run_hook_case() {
        local name=$1 blocks=$2 sectors=$3; shift 3
        hook_case_setup "$name" "$blocks" "$sectors"
        hook_case_run "$name" "$@"
    }

    # 1) filesystem already fills the partition -> no fsck, no resize
    run_hook_case grown 100 800
    assert_eq "already grown filesystem: run_hook returns 0" 0 "$HOOK_RC"
    assert_eq "already grown filesystem runs neither fsck nor resize" "" "$(cat "$WORK/case-grown/calls")"
    assert_contains "the hook says the filesystem already fills the partition" \
        "already fills the partition" "$WORK/case-grown/hook.out"

    # 2) clean but too small -> fsck gate passes, resize -f -F runs once
    run_hook_case grow 100 8000
    assert_eq "clean image below the partition size: run_hook returns 0" 0 "$HOOK_RC"
    assert_contains "the fsck gate ran with the device flag set" \
        "fsck --dry-run -f -N --no-kernel-check" "$WORK/case-grow/calls"
    assert_contains "resize.f2fs ran with -f -F" "resize -f -F" "$WORK/case-grow/calls"
    assert_contains "the log records a passing fsck and a completed resize" \
        "resize_rc=0" "$WORK/case-grow/resize.log"
    assert_contains "the fsck output is kept in the log" "other corrupted bugs" \
        "$WORK/case-grow/resize.log"

    # 3) damaged image -> fail-closed: no resize, failure reported, log kept
    run_hook_case damaged 100 8000 FAKE_FSCK_MODE=damaged
    assert_contains "a failing fsck is reported as FATAL" "FATAL:" "$WORK/case-damaged/hook.out"
    assert_contains "the recovery path names fastboot --set-active=a" \
        "fastboot --set-active=a" "$WORK/case-damaged/hook.out"
    if grep -q '^resize' "$WORK/case-damaged/calls"; then
        bad "resize ran even though fsck failed"
    else
        pass "no resize after a failing fsck"
    fi
    assert_contains "the failing [FSCK] row is kept in the log" "Unreachable nat entries" \
        "$WORK/case-damaged/resize.log"
    assert_contains "the log records that the resize was skipped" "resize_rc=skipped" \
        "$WORK/case-damaged/resize.log"
    # elish_resize_root() itself has to report the failure: that is what stops the
    # boot in the default halt mode (ELISH_FAIL_ACTION=return only makes it return).
    (
        set +u
        . "$HOOK"
        export ELISH_SYSFS_ROOT="$WORK/case-damaged/sysfs"
        export ELISH_DEV_DIR="$WORK/case-damaged/dev"
        export ELISH_FSCK_BIN="$WORK/bin/fsck.f2fs"
        export ELISH_RESIZE_BIN="$WORK/bin/resize.f2fs"
        export ELISH_RESIZE_LOG="$WORK/case-damaged/resize2.log"
        export ELISH_FAIL_ACTION=return
        export FAKE_CALLS="$WORK/case-damaged/calls2"
        export FAKE_FSCK_MODE=damaged
        elish_resize_root "$WORK/case-damaged/dev/disk/by-partlabel/linux"
    ) > "$WORK/case-damaged/resize2.out" 2>&1
    assert_eq "elish_resize_root returns non-zero on a damaged image" 1 "$?"

    # 4) elish.noresize=1 on the command line bypasses the whole step
    hook_case_setup noresize 100 8000
    printf 'quiet root=PARTLABEL=linux elish.noresize=1\n' > "$WORK/case-noresize/cmdline"
    hook_case_run noresize
    assert_eq "elish.noresize=1 returns 0" 0 "$HOOK_RC"
    assert_eq "elish.noresize=1 touches neither fsck nor resize" "" \
        "$(cat "$WORK/case-noresize/calls")"
    assert_contains "elish.noresize=1 is announced" "disabled by elish.noresize=1" \
        "$WORK/case-noresize/hook.out"

    # 5) late hook persists the staged log into /var/log on the real root
    late="$WORK/case-grow/late"
    mkdir -p "$late/etc" "$late/var/log"
    printf 'dev /sysroot f2fs rw,relatime 0 0\n' > "$WORK/case-grow/mounts"
    (
        set +u
        . "$HOOK"
        export ELISH_RESIZE_LOG="$WORK/case-grow/resize.log"
        export ELISH_NEWROOT="$late"
        export ELISH_MOUNTS="$WORK/case-grow/mounts"
        run_latehook
    ) > "$WORK/case-grow/late.out" 2>&1
    assert_eq "run_latehook returns 0" 0 "$?"
    if grep -q 'resize_rc=' "$late/var/log/resize.log" 2>/dev/null; then
        pass "the resize log is appended to /var/log/resize.log on the new root"
    else
        bad "run_latehook did not persist the resize log into /var/log/resize.log"
    fi

    # 6) the preset and the mkinitcpio drop-in are the only source of truth for
    #    HOOKS/COMPRESSION, and the install hook ships the f2fs tools.
    preset="$REPO/configs/rootfs/etc/mkinitcpio.d/linux-elish.preset"
    dropin="$REPO/configs/rootfs/etc/mkinitcpio.conf.d/elish.conf"
    install_hook="$REPO/configs/rootfs/usr/lib/initcpio/install/elish-f2fs-resize"
    if [ -f "$preset" ]; then
        assert_contains "the preset builds the default initramfs" \
            "/boot/initramfs-linux-elish.img" "$preset"
        assert_contains "the preset builds the fallback initramfs" \
            "/boot/initramfs-linux-elish-fallback.img" "$preset"
    else
        bad "configs/rootfs/etc/mkinitcpio.d/linux-elish.preset is missing"
    fi
    if [ -f "$dropin" ]; then
        assert_contains "the drop-in runs elish-f2fs-resize before anything mounts" \
            "HOOKS=(base udev elish-firmware elish-f2fs-resize block filesystems)" "$dropin"
        if grep -v '^[[:space:]]*#' "$dropin" | grep -q 'autodetect'; then
            bad "the mkinitcpio drop-in enables autodetect (the initramfs would differ per build host)"
        else
            pass "the mkinitcpio drop-in has no active autodetect hook"
        fi
    else
        bad "configs/rootfs/etc/mkinitcpio.conf.d/elish.conf is missing"
    fi
    if [ -f "$install_hook" ]; then
        assert_contains "the install hook ships fsck.f2fs" "add_binary fsck.f2fs" "$install_hook"
        assert_contains "the install hook ships resize.f2fs" "add_binary resize.f2fs" "$install_hook"
    else
        bad "configs/rootfs/usr/lib/initcpio/install/elish-f2fs-resize is missing"
    fi
fi

summary "test-esp-and-initcpio"
