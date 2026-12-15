#!/usr/bin/env bash
# (a) boot image v0: build from 1 MiB kernel + ~4 KB ramdisk + two dtbs, then
# --verify; every header field and every segment SHA256 must match the inputs.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"
TOOL="$REPO/scripts/make-bootimg.py"
# One cmdline definition lives in scripts/lib/boot-cmdline (D-020): the generators
# and this expectation read it instead of repeating the string.
. "$REPO/scripts/lib/boot-cmdline"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

align() { local v=$1 p=$2; printf '%s' $(( (v + p - 1) / p * p )); }
field() { sed -n "s/^$1 = //p" "$2" | head -1; }

emit "test-bootimg: Android boot image v0 build + verify"

head -c 1048576 /dev/urandom > "$WORK/kernel"
head -c 4000 /dev/urandom | gzip -n -9 > "$WORK/ramdisk.gz"
head -c 8192 /dev/urandom > "$WORK/dtb-boe"
head -c 4096 /dev/urandom > "$WORK/dtb-csot"

KERNEL_SIZE=$(stat -c %s "$WORK/kernel")
RAMDISK_SIZE=$(stat -c %s "$WORK/ramdisk.gz")
assert_eq "kernel blob is 1 MiB" 1048576 "$KERNEL_SIZE"
assert_between "ramdisk blob around 4 KiB" 3800 4400 "$RAMDISK_SIZE"

# Expected kernel segment per D-018/B-022: "cat kernel dtb", i.e. ZERO padding
# between the kernel payload and each dtb (any padding makes ABL reject the
# image with "Failed to load/authenticate boot image: Load Error").
{
    cat "$WORK/kernel" "$WORK/dtb-boe" "$WORK/dtb-csot"
} > "$WORK/expected-kernel-segment"
EXPECT_KERNEL_SIZE=$(stat -c %s "$WORK/expected-kernel-segment")
RAMDISK_OFF=$(align $((4096 + EXPECT_KERNEL_SIZE)) 4096)
EXPECT_TOTAL=$(align $((RAMDISK_OFF + RAMDISK_SIZE)) 4096)

python3 "$TOOL" --kernel "$WORK/kernel" --ramdisk "$WORK/ramdisk.gz" \
    --dtb "$WORK/dtb-boe" --dtb "$WORK/dtb-csot" \
    --page-size 4096 --out "$WORK/boot.img" > "$WORK/build.log" 2>&1
assert_eq "generator exit status" 0 "$?"
IMAGE_SIZE=$(stat -c %s "$WORK/boot.img")
assert_eq "image size equals page-aligned layout" "$EXPECT_TOTAL" "$IMAGE_SIZE"
assert_eq "image size is a multiple of 4096" 0 $(( IMAGE_SIZE % 4096 ))

python3 "$TOOL" --verify --input "$WORK/boot.img" > "$WORK/verify.log" 2>"$WORK/verify.err"
assert_eq "verify exit status" 0 "$?"

assert_eq "header.magic" "ANDROID!" "$(field header.magic "$WORK/verify.log")"
assert_eq "header.header_version" 0 "$(field header.header_version "$WORK/verify.log")"
assert_eq "header.page_size" 4096 "$(field header.page_size "$WORK/verify.log")"
assert_eq "header.kernel_addr (deviceinfo 0x8000)" 0x00008000 "$(field header.kernel_addr "$WORK/verify.log")"
assert_eq "header.ramdisk_addr (deviceinfo 0x01000000)" 0x01000000 "$(field header.ramdisk_addr "$WORK/verify.log")"
assert_eq "header.tags_addr (deviceinfo 0x00000100)" 0x00000100 "$(field header.tags_addr "$WORK/verify.log")"
assert_eq "header.cmdline pins the rootfs by PARTLABEL and the CMA pool" "$CMDLINE" "$(field header.cmdline "$WORK/verify.log")"
assert_eq "header.kernel_size includes both dtbs" "$EXPECT_KERNEL_SIZE" "$(field header.kernel_size "$WORK/verify.log")"
assert_eq "header.ramdisk_size" "$RAMDISK_SIZE" "$(field header.ramdisk_size "$WORK/verify.log")"
assert_eq "header.second_size" 0 "$(field header.second_size "$WORK/verify.log")"
assert_eq "layout.kernel_offset" 4096 "$(field layout.kernel_offset "$WORK/verify.log")"
assert_eq "layout.ramdisk_offset" "$RAMDISK_OFF" "$(field layout.ramdisk_offset "$WORK/verify.log")"
assert_eq "layout.file_size" "$EXPECT_TOTAL" "$(field layout.file_size "$WORK/verify.log")"
assert_eq "layout.file_size_page_aligned" yes "$(field layout.file_size_page_aligned "$WORK/verify.log")"
assert_eq "verify.status" OK "$(field verify.status "$WORK/verify.log")"
assert_eq "default size limit is the 192 MiB boot_b partition" 201326592 "$(field layout.size_limit "$WORK/verify.log")"

assert_eq "kernel segment sha256 matches inputs" "$(sha256sum "$WORK/expected-kernel-segment" | cut -d' ' -f1)" \
    "$(field sha256.kernel_segment "$WORK/verify.log")"
assert_eq "ramdisk segment sha256 matches input" "$(sha256sum "$WORK/ramdisk.gz" | cut -d' ' -f1)" \
    "$(field sha256.ramdisk_segment "$WORK/verify.log")"
assert_eq "image sha256 matches file on disk" "$(sha256sum "$WORK/boot.img" | cut -d' ' -f1)" \
    "$(field sha256.file "$WORK/verify.log")"

assert_eq "header dump prints 15 header.* fields" 15 "$(grep -c '^header\.' "$WORK/verify.log")"
assert_eq "header dump prints 6 layout.* fields" 6 "$(grep -c '^layout\.' "$WORK/verify.log")"

# gzip kernel (the real Image.gz input): the dtb must follow the gzip stream
# with no padding; --verify must accept it.  This fixture needs a real FDT
# header (magic + totalsize) because --verify now walks the dtbs.
head -c 65536 /dev/urandom | gzip -n -9 > "$WORK/kernel.gz"
GZ_SIZE=$(stat -c %s "$WORK/kernel.gz")
{
    printf '\xd0\x0d\xfe\xed'          # FDT magic
    printf '\x00\x00\x00\x40'          # totalsize = 64 (big-endian)
    head -c 56 /dev/zero
} > "$WORK/dtb-fdt"
DTB_SIZE=$(stat -c %s "$WORK/dtb-fdt")
python3 "$TOOL" --kernel "$WORK/kernel.gz" --ramdisk "$WORK/ramdisk.gz" \
    --dtb "$WORK/dtb-fdt" --page-size 4096 --out "$WORK/boot-gz.img" > "$WORK/build-gz.log" 2>&1
assert_eq "gzip-kernel build exit status" 0 "$?"
python3 "$TOOL" --verify --input "$WORK/boot-gz.img" > "$WORK/verify-gz.log" 2>"$WORK/verify-gz.err"
assert_eq "gzip-kernel verify exit status" 0 "$?"
assert_eq "gzip kernel: dtb follows the gzip stream with no padding" \
    $(( GZ_SIZE + DTB_SIZE )) "$(field header.kernel_size "$WORK/verify-gz.log")"

# negative: padding between the gzip kernel and the dtb must be rejected
# (D-018/B-022: this exact shape caused ABL "Load Error" on the real device).
{ cat "$WORK/kernel.gz"; head -c 1489 /dev/zero; } > "$WORK/kernel-gz-padded"
python3 "$TOOL" --kernel "$WORK/kernel-gz-padded" --ramdisk "$WORK/ramdisk.gz" \
    --dtb "$WORK/dtb-fdt" --page-size 4096 --out "$WORK/boot-gz-padded.img" >/dev/null 2>&1
python3 "$TOOL" --verify --input "$WORK/boot-gz-padded.img" > "$WORK/bad-dtb.log" 2>"$WORK/bad-dtb.err"
assert_eq "verify rejects a dtb separated from the kernel by padding" 3 "$?"
assert_contains "the dtb-padding failure points at D-018/B-022" "immediately follow" "$WORK/bad-dtb.err"

# negative paths: corrupted padding and corrupted magic must be rejected
cp "$WORK/boot.img" "$WORK/bad-padding.img"
PAD_POS=$((RAMDISK_OFF + RAMDISK_SIZE))
if [ "$PAD_POS" -lt "$EXPECT_TOTAL" ]; then
    printf '\177' | dd of="$WORK/bad-padding.img" bs=1 seek="$PAD_POS" conv=notrunc status=none
    python3 "$TOOL" --verify --input "$WORK/bad-padding.img" > "$WORK/bad-pad.log" 2>"$WORK/bad-pad.err"
    assert_eq "verify rejects non-zero section padding" 3 "$?"
    assert_contains "padding failure is explained" "padding" "$WORK/bad-pad.err"
else
    bad "image had no tail padding byte to corrupt"
fi

cp "$WORK/boot.img" "$WORK/bad-magic.img"
printf 'XAMIRODN' | dd of="$WORK/bad-magic.img" bs=1 seek=0 conv=notrunc status=none
python3 "$TOOL" --verify --input "$WORK/bad-magic.img" > "$WORK/bad-magic.log" 2>&1
assert_eq "verify rejects a bad magic" 1 "$?"

# negative: the 192 MiB boot_b cap is enforced when building and when verifying
python3 "$TOOL" --kernel "$WORK/kernel" --ramdisk "$WORK/ramdisk.gz" --dtb "$WORK/dtb-csot" \
    --page-size 4096 --max-size 2048 --out "$WORK/too-big.img" > "$WORK/cap.log" 2>"$WORK/cap.err"
assert_eq "build refuses an image above the partition limit (exit 1)" 1 "$?"
assert_contains "the cap error explains the fix" "exceeds the" "$WORK/cap.err"
assert_contains "the cap error suggests compressing the initramfs" "compress the initramfs" "$WORK/cap.err"
assert_file_absent "no oversized image was written" "$WORK/too-big.img"

python3 "$TOOL" --verify --input "$WORK/boot.img" --max-size 2048 > "$WORK/capv.log" 2>"$WORK/capv.err"
assert_eq "verify rejects an image above the partition limit (exit 3)" 3 "$?"
assert_contains "verify names the limit" "boot_b partition limit" "$WORK/capv.err"

# U-Boot (boot_b) has no ramdisk: the kernel and its DTB are the whole payload and
# the initramfs lives on the ESP, so the builder must accept a missing --ramdisk
# and emit an empty ramdisk segment instead of refusing or gzip-warning.
head -c 32768 /dev/urandom | gzip -n -9 > "$WORK/uboot.gz"
UBOOT_SHA=$(stat -c %s "$WORK/uboot.gz")
python3 "$TOOL" --kernel "$WORK/uboot.gz" --dtb "$WORK/dtb-fdt" \
    --page-size 4096 --name elish-boot --out "$WORK/u-boot.img" \
    > "$WORK/uboot.log" 2> "$WORK/uboot.err"
assert_eq "U-Boot build without --ramdisk exits 0" 0 "$?"
assert_not_contains "no gzip warning for the empty ramdisk" "gzip magic" "$WORK/uboot.err"
python3 "$TOOL" --verify --input "$WORK/u-boot.img" > "$WORK/uboot-verify.log" 2> "$WORK/uboot-verify.err"
assert_eq "U-Boot image verifies" 0 "$?"
assert_eq "U-Boot header.ramdisk_size is 0" 0 "$(field header.ramdisk_size "$WORK/uboot-verify.log")"
assert_eq "U-Boot verify.status" OK "$(field verify.status "$WORK/uboot-verify.log")"
UBOOT_KSIZE=$(( UBOOT_SHA + DTB_SIZE ))
assert_eq "U-Boot kernel segment is kernel+dtb with no padding" "$UBOOT_KSIZE" \
    "$(field header.kernel_size "$WORK/uboot-verify.log")"
assert_eq "U-Boot layout.kernel_offset" 4096 "$(field layout.kernel_offset "$WORK/uboot-verify.log")"
UBOOT_RAMOFF=$(align $((4096 + UBOOT_KSIZE)) 4096)
assert_eq "U-Boot ramdisk starts page-aligned after the kernel segment" "$UBOOT_RAMOFF" \
    "$(field layout.ramdisk_offset "$WORK/uboot-verify.log")"
UBOOT_TOTAL=$(align "$UBOOT_RAMOFF" 4096)
assert_eq "U-Boot image is the page-aligned kernel+dtb segment" "$UBOOT_TOTAL" \
    "$(stat -c %s "$WORK/u-boot.img")"
{ cat "$WORK/uboot.gz" "$WORK/dtb-fdt"; } > "$WORK/uboot-segment"
assert_eq "U-Boot kernel segment sha256 matches kernel+dtb" \
    "$(sha256sum "$WORK/uboot-segment" | cut -d' ' -f1)" \
    "$(field sha256.kernel_segment "$WORK/uboot-verify.log")"

# boot cmdline environment overrides (D-020 / plan.md WP-A): pre-set
# ELISH_BOOT_LOGLEVEL / ELISH_BOOT_QUIET must win over the file defaults in
# both the bash helper and make-bootimg.py.
EMPTY_ENV=(env -u ELISH_BOOT_LOGLEVEL -u ELISH_BOOT_QUIET)
default_bash=$("${EMPTY_ENV[@]}" bash -c '. "$1"; printf "%s" "$CMDLINE"' _ "$REPO/scripts/lib/boot-cmdline")
assert_eq "default bash cmdline is loglevel=7 without quiet" \
    "rootwait root=PARTLABEL=linux rootfstype=f2fs console=tty0 loglevel=7 systemd.gpt_auto=no cma=256M" \
    "$default_bash"
"${EMPTY_ENV[@]}" python3 "$TOOL" --kernel "$WORK/kernel" --ramdisk "$WORK/ramdisk.gz" \
    --dtb "$WORK/dtb-boe" --dtb "$WORK/dtb-csot" --page-size 4096 --out "$WORK/boot-default.img" \
    > "$WORK/build-default.log" 2>&1
assert_eq "default-profile build exit status" 0 "$?"
"${EMPTY_ENV[@]}" python3 "$TOOL" --verify --input "$WORK/boot-default.img" \
    > "$WORK/verify-default.log" 2>"$WORK/verify-default.err"
assert_eq "default-profile verify exit status" 0 "$?"
assert_eq "make-bootimg.py default matches the bash helper" "$default_bash" \
    "$(field header.cmdline "$WORK/verify-default.log")"

override_bash=$(ELISH_BOOT_LOGLEVEL=4 ELISH_BOOT_QUIET=1 bash -c '. "$1"; printf "%s" "$CMDLINE"' _ "$REPO/scripts/lib/boot-cmdline")
assert_eq "bash helper honours ELISH_BOOT_LOGLEVEL=4 and ELISH_BOOT_QUIET=1" \
    "quiet rootwait root=PARTLABEL=linux rootfstype=f2fs console=tty0 loglevel=4 systemd.gpt_auto=no cma=256M" \
    "$override_bash"
ELISH_BOOT_LOGLEVEL=4 ELISH_BOOT_QUIET=1 python3 "$TOOL" --kernel "$WORK/kernel" \
    --ramdisk "$WORK/ramdisk.gz" --dtb "$WORK/dtb-boe" --dtb "$WORK/dtb-csot" \
    --page-size 4096 --out "$WORK/boot-env.img" > "$WORK/build-env.log" 2>&1
assert_eq "env-override build exit status" 0 "$?"
ELISH_BOOT_LOGLEVEL=4 ELISH_BOOT_QUIET=1 python3 "$TOOL" --verify --input "$WORK/boot-env.img" \
    > "$WORK/verify-env.log" 2>"$WORK/verify-env.err"
assert_eq "env-override verify exit status" 0 "$?"
assert_eq "make-bootimg.py honours the same env overrides" "$override_bash" \
    "$(field header.cmdline "$WORK/verify-env.log")"

summary "test-bootimg"
