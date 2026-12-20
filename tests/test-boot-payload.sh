#!/usr/bin/env bash
# (h) Boot payload verification - the fail-closed gate every release entry uses.
#
# Part 1: scripts/make-esp-image.sh refuses to build an ESP when either
#   initramfs image is missing or empty (it used to warn and produce an ESP
#   whose loader entries point at files that are not there).
# Part 2: scripts/verify-boot-payload.sh accepts a real 4K FAT32 ESP and rejects
#   a released ESP whose kernel, initramfs or entries do not match the release
#   tree; it also rejects a MANIFEST that maps anything but u-boot.img to boot_b.
# Part 3: scripts/collect-manifest.sh maps the kernel payload to 'embedded' so
#   the manifest can never tell an operator to flash a kernel over boot_b.
#
# Needs dosfstools + mtools; on a host without them the ESP part is SKIPPED (and
# reported as such); in CI missing tools are a failure.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

ESP_TOOL="$REPO/scripts/make-esp-image.sh"
VERIFY="$REPO/scripts/verify-boot-payload.sh"
COLLECT="$REPO/scripts/collect-manifest.sh"

emit "test-boot-payload: fail-closed ESP, release match and boot_b mapping"

for tool in mkfs.fat fsck.fat mcopy mdir mtype; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        if [ "${CI:-}" = "true" ]; then
            bad "missing $tool: CI must install dosfstools and mtools"
        else
            printf '  SKIP ESP payload tests: %s is not installed (dosfstools + mtools)\n' "$tool"
            summary "test-boot-payload (skipped)"
            exit $?
        fi
    fi
done

# ---------------------------------------------------------------- fixtures ---
mkdir -p "$WORK/boot/dtbs/qcom"
# An uncompressed arm64 Image: the verifier checks the EFI-stub image header
# (image_size at 16, 'ARM\x64' at 56), not just the hash.
make_image_fixture() { # $1=path [$2=size]
    python3 - "$1" "${2:-262144}" <<'PY'
import os, struct, sys
path, size = sys.argv[1], int(sys.argv[2])
data = bytearray(os.urandom(size))
struct.pack_into("<Q", data, 16, size)
struct.pack_into("<I", data, 56, 0x644D5241)
with open(path, "wb") as handle:
    handle.write(data)
PY
}
make_image_fixture "$WORK/boot/vmlinuz-linux-elish" 262144
head -c 65536 /dev/urandom | gzip -n -9 > "$WORK/boot/initramfs-linux-elish.img"
head -c 32768 /dev/urandom | gzip -n -9 > "$WORK/boot/initramfs-linux-elish-fallback.img"
for panel in csot boe csot-fpc boe-fpc; do
    { printf '\xd0\x0d\xfe\xed'; printf '\x00\x00\x00\x40'; head -c 56 /dev/zero; } \
        > "$WORK/boot/dtbs/qcom/sm8250-xiaomi-elish-$panel.dtb"
done

# A real systemd-boot binary is an AArch64 PE image that carries its own name.
# The verifier checks that, so a random blob is not a valid fixture any more.
python3 - "$WORK/BOOTAA64.EFI" <<'PY'
import struct, sys
data = bytearray(4096)
data[0:2] = b"MZ"
struct.pack_into("<I", data, 0x3C, 0x40)
data[0x40:0x44] = b"PE\0\0"
struct.pack_into("<H", data, 0x44, 0xAA64)
data[0x200:0x20C] = b"systemd-boot"
with open(sys.argv[1], "wb") as handle:
    handle.write(data)
PY

# ------------------------------------------------- 1) initramfs is required ---
emit "make-esp-image refuses an ESP without both initramfs images"
mkdir -p "$WORK/boot-missing" "$WORK/out-missing"
cp -a "$WORK/boot/vmlinuz-linux-elish" "$WORK/boot/dtbs" "$WORK/boot-missing/"
cp -a "$WORK/boot/initramfs-linux-elish.img" "$WORK/boot-missing/"
bash "$ESP_TOOL" --boot-dir "$WORK/boot-missing" --efi "$WORK/BOOTAA64.EFI" \
    --out-dir "$WORK/out-missing" --size-mib 320 --panel csot \
    > "$WORK/missing.log" 2>&1
assert_eq "missing fallback initramfs: make-esp-image fails" 1 "$?"
assert_contains "the failure names the missing fallback initramfs" \
    "initramfs-linux-elish-fallback.img" "$WORK/missing.log"
assert_file_absent "no half-built ESP is left behind" "$WORK/out-missing/esp-csot.img"

: > "$WORK/boot-missing/initramfs-linux-elish-fallback.img"
bash "$ESP_TOOL" --boot-dir "$WORK/boot-missing" --efi "$WORK/BOOTAA64.EFI" \
    --out-dir "$WORK/out-missing" --size-mib 320 --panel csot \
    > "$WORK/empty.log" 2>&1
assert_eq "empty fallback initramfs: make-esp-image fails" 1 "$?"
assert_contains "the failure says the initramfs is empty" \
    "empty initramfs" "$WORK/empty.log"

# --------------------------------------------------- 2) build + verify ESPs ---
emit "4K FAT32 ESP: payload verifier accepts the built bytes"
mkdir -p "$WORK/out"
bash "$ESP_TOOL" --boot-dir "$WORK/boot" --efi "$WORK/BOOTAA64.EFI" \
    --out-dir "$WORK/out" --size-mib 320 --panel both > "$WORK/esp.log" 2>&1
assert_eq "make-esp-image.sh --panel both exits 0" 0 "$?"

bash "$VERIFY" --image "$WORK/out/esp-csot.img" --size-mib 320 > "$WORK/verify-csot.log" 2>&1
assert_eq "verifier accepts esp-csot.img" 0 "$?"
assert_contains "the verifier reports the 4K FAT32 label" "bpb.label = ELISH_ESP" "$WORK/verify-csot.log"

bash "$VERIFY" --image "$WORK/out/esp-csot.img" --size-mib 384 > "$WORK/verify-size.log" 2>&1
assert_eq "verifier rejects a wrong --size-mib" 1 "$?"

# A loader entry that no longer boots PARTLABEL=linux must be rejected, even
# when the file exists on the FAT volume: the verifier reads the entry itself.
# (Applied to the release copy below, after the release match has passed.)

# ---------------------------------------------- 3) release-tree consistency ---
emit "verifier matches the ESP payload to the release tree"
REL="$WORK/release"
mkdir -p "$REL/boot" "$REL/kernel/dtbs/qcom"
cp -a "$WORK/boot/vmlinuz-linux-elish" "$REL/boot/"
cp -a "$WORK/boot/initramfs-linux-elish.img" "$WORK/boot/initramfs-linux-elish-fallback.img" "$REL/boot/"
cp -a "$WORK/boot/dtbs/qcom/." "$REL/kernel/dtbs/qcom/"
cp -a "$WORK/boot/vmlinuz-linux-elish" "$REL/kernel/Image"
gzip -n -9 -c "$REL/kernel/Image" > "$REL/kernel/Image.gz"
ln "$WORK/out/esp-csot.img" "$REL/boot/esp-csot.img"
ln "$WORK/out/esp-boe.img" "$REL/boot/esp-boe.img"
python3 "$REPO/scripts/make-bootimg.py" --kernel "$REL/kernel/Image" \
    --dtb "$REL/kernel/dtbs/qcom/sm8250-xiaomi-elish-csot.dtb" \
    --out "$REL/boot/u-boot.img" > "$WORK/bootimg.log" 2>&1
assert_eq "fixture U-Boot image builds" 0 "$?"

bash "$VERIFY" --release-dir "$REL" > "$WORK/verify-release.log" 2>&1
assert_eq "verifier accepts a consistent release tree" 0 "$?"

# The ESP still carries the original kernel, so a release kernel that drifted
# must fail even though kernel/Image and boot/vmlinuz still agree with each other.
make_image_fixture "$REL/kernel/Image" 262144
cp -a "$REL/kernel/Image" "$REL/boot/vmlinuz-linux-elish"
gzip -n -9 -c "$REL/kernel/Image" > "$REL/kernel/Image.gz"
bash "$VERIFY" --release-dir "$REL" > "$WORK/verify-kernel.log" 2>&1
assert_eq "verifier rejects a kernel that differs from the ESP bytes" 1 "$?"
assert_contains "the failure names the kernel mismatch" "does not match" "$WORK/verify-kernel.log"

# A loader entry that no longer boots PARTLABEL=linux must be rejected, even
# when the file exists on the FAT volume: the verifier reads the entry itself.
printf 'title broken\nlinux /vmlinuz-linux-elish\ninitrd /initramfs-linux-elish.img\ndevicetree /dtbs/qcom/sm8250-xiaomi-elish-csot.dtb\noptions root=/dev/sda12 rw\n' \
    > "$WORK/arch-elish-csot.conf"
MTOOLS_SKIP_CHECK=1 mcopy -o -i "$REL/boot/esp-csot.img" "$WORK/arch-elish-csot.conf" \
    ::/loader/entries/arch-elish-csot.conf >/dev/null 2>&1
bash "$VERIFY" --image "$REL/boot/esp-csot.img" --size-mib 320 > "$WORK/verify-entry.log" 2>&1
assert_eq "verifier rejects an entry with a device root" 1 "$?"
assert_contains "the failure names PARTLABEL=linux" "PARTLABEL=linux" "$WORK/verify-entry.log"

# boot-only deliverables stay allowed, but only explicitly.
cp -al "$REL" "$WORK/release-boot-only"
rm -f "$WORK/release-boot-only/boot/esp-csot.img" "$WORK/release-boot-only/boot/esp-boe.img"
bash "$VERIFY" --release-dir "$WORK/release-boot-only" > "$WORK/verify-noesp.log" 2>&1
assert_eq "a boot-only tree without ESPs is refused by default" 1 "$?"
bash "$VERIFY" --release-dir "$WORK/release-boot-only" --allow-missing-esp \
    > "$WORK/verify-bootonly.log" 2>&1
assert_eq "--allow-missing-esp accepts a boot-only tree" 0 "$?"

# ------------------------------------------------------- 4) manifest mapping ---
emit "MANIFEST keeps U-Boot as the only boot_b artifact"
# Run the real collector in a throwaway repo layout, never in output/.
mkdir -p "$WORK/manifest-repo/scripts" "$WORK/manifest-repo/output/20260101"
cp -a "$COLLECT" "$WORK/manifest-repo/scripts/collect-manifest.sh"
M="$WORK/manifest-repo/output/20260101"
mkdir -p "$M/boot" "$M/kernel/dtbs/qcom" "$M/gnome-rootfs"
for f in boot/u-boot.img boot/esp-csot.img boot/esp-boe.img \
         kernel/Image kernel/Image.gz kernel/modules.tar.zst \
         kernel/dtbs/qcom/sm8250-xiaomi-elish-csot.dtb \
         kernel/dtbs/qcom/sm8250-xiaomi-elish-boe.dtb \
         kernel/dtbs/qcom/sm8250-xiaomi-elish-csot-fpc.dtb \
         kernel/dtbs/qcom/sm8250-xiaomi-elish-boe-fpc.dtb \
         gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst; do
    printf 'fixture %s\n' "$f" > "$M/$f"
done
printf 'fixture config\n' > "$M/kernel/config-0.0.0-test"
bash "$WORK/manifest-repo/scripts/collect-manifest.sh" --date 20260101 \
    > "$WORK/collect.log" 2>&1
assert_eq "collect-manifest.sh runs on the fixture tree" 0 "$?"
assert_contains "boot/u-boot.img is mapped to boot_b" \
    "boot/u-boot.img | boot_b" "$M/MANIFEST"
assert_contains "kernel/Image is embedded, never boot_b" \
    "kernel/Image | embedded" "$M/MANIFEST"
assert_contains "the DTBs are embedded, never boot_b" \
    "kernel/dtbs/qcom/sm8250-xiaomi-elish-csot.dtb | embedded" "$M/MANIFEST"

bash "$VERIFY" --release-dir "$M" --manifest "$M/MANIFEST" --manifest-only \
    > "$WORK/verify-manifest.log" 2>&1
assert_eq "verifier accepts the collected MANIFEST mapping" 0 "$?"

# Three concrete mis-mappings an operator could otherwise follow.
cp -a "$M/MANIFEST" "$WORK/MANIFEST.bad-kernel"
sed -i 's#^kernel/Image | embedded#kernel/Image | boot_b#' "$WORK/MANIFEST.bad-kernel"
bash "$VERIFY" --release-dir "$M" --manifest "$WORK/MANIFEST.bad-kernel" --manifest-only \
    > "$WORK/bad-kernel.log" 2>&1
assert_eq "verifier rejects Image mapped to boot_b" 1 "$?"

cp -a "$M/MANIFEST" "$WORK/MANIFEST.bad-uboot"
sed -i 's#^boot/u-boot.img | boot_b#boot/u-boot.img | embedded#' "$WORK/MANIFEST.bad-uboot"
bash "$VERIFY" --release-dir "$M" --manifest "$WORK/MANIFEST.bad-uboot" --manifest-only \
    > "$WORK/bad-uboot.log" 2>&1
assert_eq "verifier rejects a MANIFEST with no boot_b row" 1 "$?"

cp -a "$M/MANIFEST" "$WORK/MANIFEST.bad-dtbo"
printf 'boot/dtbo.img | esp | %064d | 1 | 2026-01-01T00:00:00Z\n' 0 >> "$WORK/MANIFEST.bad-dtbo"
bash "$VERIFY" --release-dir "$M" --manifest "$WORK/MANIFEST.bad-dtbo" --manifest-only \
    > "$WORK/bad-dtbo.log" 2>&1
assert_eq "verifier rejects a dtbo row" 1 "$?"

summary "test-boot-payload"
