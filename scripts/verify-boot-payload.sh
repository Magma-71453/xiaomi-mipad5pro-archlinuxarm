#!/usr/bin/env bash
# =============================================================================
# verify-boot-payload.sh - fail-closed verification of a delivered boot payload.
#
# One verifier for every entry point (scripts/build-release.sh, build-boot.yml
# and build-full-image.yml) so a released ESP can never be checked less strictly
# than a locally built one.
#
# It proves, from the bytes that will be flashed:
#   * the ESP is a 4096-byte-sector FAT32 with label ELISH_ESP and a sane BPB
#     (clusters >= 65525, total sectors * 4096 == file size);
#   * fsck.fat -n accepts it;
#   * EFI/BOOT/BOOTAA64.EFI is an AArch64 PE image;
#   * loader/loader.conf names an existing non-fallback default entry;
#   * every entry names the kernel, the right initramfs (normal or fallback) and
#     the right panel/fingerprint device tree, and boots root=PARTLABEL=linux rootfstype=f2fs;
#   * both initramfs files are present and non-empty;
#   * the kernel, all four device trees, the EFI binary and both initramfs images
#     inside the ESP are byte-identical to the release tree, when it is given;
#   * boot/u-boot.img is a valid Android boot image with an empty ramdisk and is
#     the ONLY boot_b artifact; the kernel payload is embedded in the ESP.
#
# Usage:
#   verify-boot-payload.sh --release-dir output/<date> [--manifest FILE]
#                          [--manifest-only] [--allow-missing-esp]
#   verify-boot-payload.sh --image boot/esp-csot.img [--size-mib 384]
#
# Options:
#   --release-dir DIR   output/<date> holding boot/ and kernel/ tree
#   --manifest FILE     also check the aggregate MANIFEST partition mapping
#   --manifest-only     only check --manifest (no ESP extraction)
#   --allow-missing-esp boot-only deliverable: no ESP images are expected
#   --image FILE        verify one ESP image in isolation (repeatable); used by
#                       scripts/make-esp-image.sh
#   --size-mib N        expected image size for --image
#   --help              this text
#
# Exit status is non-zero on the first failed check. Temporary files go to
# $VERIFY_WORK_DIR (default /var/tmp, never /tmp, which is tmpfs on Arch).
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

STAGE="init"
trap 'rc=$?; [ "$rc" -eq 0 ] || printf "[verify-boot-payload] FAILED stage=%s rc=%s\n" "$STAGE" "$rc" >&2' EXIT

log()  { printf '[verify-boot-payload] %s\n' "$*"; }
die()  { printf '[verify-boot-payload] ERROR: %s\n' "$*" >&2; exit 1; }
stage(){ STAGE="$1"; log "==== stage: $1 ===="; }

usage() { sed -n '2,39p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

RELEASE_DIR=""
MANIFEST=""
MANIFEST_ONLY=0
ALLOW_MISSING_ESP=0
IMAGES=()
EXPECT_SIZE_MIB=""

while [ $# -gt 0 ]; do
  case "$1" in
    --release-dir)      RELEASE_DIR="${2:-}"; shift 2 ;;
    --manifest)         MANIFEST="${2:-}"; shift 2 ;;
    --manifest-only)    MANIFEST_ONLY=1; shift ;;
    --allow-missing-esp) ALLOW_MISSING_ESP=1; shift ;;
    --image)            IMAGES+=("${2:-}"); shift 2 ;;
    --size-mib)         EXPECT_SIZE_MIB="${2:-}"; shift 2 ;;
    -h|--help)          usage; exit 0 ;;
    *) die "unknown argument: $1 (try --help)" ;;
  esac
done

if [ "$MANIFEST_ONLY" -eq 1 ]; then
  [ -n "$MANIFEST" ] || die "--manifest-only needs --manifest FILE"
fi
if [ -n "$MANIFEST" ] && [ -z "$RELEASE_DIR" ] && [ "$MANIFEST_ONLY" -eq 0 ]; then
  die "--manifest FILE is checked against --release-dir; pass --release-dir too, or use --manifest-only"
fi
if [ -z "$RELEASE_DIR" ] && [ "${#IMAGES[@]}" -eq 0 ]; then
  usage >&2
  die "nothing to verify: pass --release-dir or --image"
fi
if [ -n "$EXPECT_SIZE_MIB" ]; then
  case "$EXPECT_SIZE_MIB" in ''|*[!0-9]*) die "--size-mib must be a number" ;; esac
fi

need_cmd() {
  local c missing=""
  for c in "$@"; do command -v "$c" >/dev/null 2>&1 || missing="$missing $c"; done
  [ -z "$missing" ] || die "missing command(s):$missing (Arch: pacman -S dosfstools mtools python3)"
}
need_cmd od sha256sum stat python3

MTOOLS_SKIP_CHECK=1
export MTOOLS_SKIP_CHECK

WORK_PARENT=${VERIFY_WORK_DIR:-/var/tmp}
[ -d "$WORK_PARENT" ] && [ -w "$WORK_PARENT" ] || WORK_PARENT=${TMPDIR:-/tmp}
WORK=$(mktemp -d "$WORK_PARENT/verify-boot-payload.XXXXXX") || die "cannot create a work directory in $WORK_PARENT"
trap 'rc=$?; rm -rf -- "$WORK"; [ "$rc" -eq 0 ] || printf "[verify-boot-payload] FAILED stage=%s rc=%s\n" "$STAGE" "$rc" >&2' EXIT

sha_of() { sha256sum "$1" | cut -d' ' -f1; }

# The boot payload has two binary contracts that a byte-for-byte comparison
# cannot prove on its own: the kernel must be an uncompressed arm64 Image (the
# EFI stub is inside it), and every device tree must start with the FDT magic.
check_arm64_image() { # $1=file
  python3 - "$1" <<'PY' || die "$1 is not an uncompressed arm64 Image (EFI-stub kernel)"
import struct, sys
path = sys.argv[1]
with open(path, "rb") as handle:
    head = handle.read(64)
if len(head) < 64:
    sys.exit("too short for an arm64 Image header")
magic, = struct.unpack_from("<I", head, 56)
if magic != 0x644D5241:  # 'ARM\x64', little-endian at offset 56
    sys.exit("arm64 Image magic is 0x%08x, expected 0x644d5241 (gzip or wrong arch?)" % magic)
image_size, = struct.unpack_from("<Q", head, 16)
# image_size covers .bss, so it is normally LARGER than the file (NOBITS are not
# stored); it must simply be non-zero and sane for a 2 GiB boot partition.
if image_size == 0 or image_size > (2 << 30):
    sys.exit("Image header says image_size=%d, which is not a plausible kernel" % image_size)
PY
}

check_fdt() { # $1=file
  local magic
  magic=$(od -An -tx1 -N4 -- "$1" 2>/dev/null | tr -d ' \n')
  [ "$magic" = d00dfeed ] || die "$1 is not a device tree blob (magic '${magic:-none}', expected d00dfeed)"
}

# --------------------------------------------------------------- ESP checks --
bpb_check() { # $1=image
  python3 - "$1" <<'PY'
import os, struct, sys
path = sys.argv[1]
size = os.path.getsize(path)
with open(path, "rb") as handle:
    bpb = handle.read(512)
bps, = struct.unpack("<H", bpb[11:13])
spc = bpb[13]
reserved, = struct.unpack("<H", bpb[14:16])
fats = bpb[16]
root_entries, = struct.unpack("<H", bpb[17:19])
total16, = struct.unpack("<H", bpb[19:21])
total32, = struct.unpack("<I", bpb[32:36])
fat32_sectors, = struct.unpack("<I", bpb[36:40])
fstype = bpb[82:90].decode("ascii", "replace")
label = bpb[71:82].decode("ascii", "replace").rstrip()
errors = []
if bps != 4096:
    errors.append("bytes_per_sector is %d, expected 4096" % bps)
if spc not in (1, 2, 4, 8, 16, 32, 64, 128):
    errors.append("sectors_per_cluster %d is not a power of two" % spc)
if root_entries != 0:
    errors.append("root entry count %d is not 0 (not FAT32)" % root_entries)
if fstype.strip() != "FAT32":
    errors.append("filesystem type field is %r, expected 'FAT32'" % fstype)
if fat32_sectors == 0:
    errors.append("FAT size is 0")
if label != "ELISH_ESP":
    errors.append("label is %r, expected 'ELISH_ESP'" % label)
total = total16 if total16 else total32
if total == 0:
    errors.append("total sector count is 0")
else:
    clusters = (total - reserved - fats * fat32_sectors) // spc
    if clusters < 65525:
        errors.append("only %d clusters: not a valid FAT32 layout" % clusters)
    if total * bps != size:
        errors.append("BPB total sectors * %d = %d, but the file is %d bytes"
                      % (bps, total * bps, size))
print("bpb.bytes_per_sector = %d" % bps)
print("bpb.label = %s" % label)
print("bpb.fstype = %s" % fstype.strip())
print("bpb.clusters = %d" % ((total - reserved - fats * fat32_sectors) // spc if total else 0))
if errors:
    for err in errors:
        print("verify.error = %s" % err, file=sys.stderr)
    sys.exit(1)
PY
}

img_has() { # $1=image $2=::/path
  mdir -i "$1" </dev/null "$2" >/dev/null 2>&1
}

img_get() { # $1=image $2=::/path $3=host dest
  mcopy -n -i "$1" "$2" "$3" >/dev/null 2>&1
}

field_of() { # $1=file $2=key
  awk -v key="$2" '$1 == key { sub(/^[^ \t]+[ \t]+/, ""); print; exit }' "$1"
}

check_entry() { # $1=img $2=entry basename $3=panel $4=normal|fallback|debug [$5=dtb suffix]
  local img=$1 entry=$2 panel=$3 kind=$4 suffix=${5:-} src="$WORK/$2.txt"
  local want_initrd="/initramfs-linux-elish.img"
  [ "$kind" = fallback ] && want_initrd="/initramfs-linux-elish-fallback.img"
  mtype -i "$img" "::/loader/entries/$entry" > "$src" 2>/dev/null \
    || die "$img: cannot read loader/entries/$entry"

  local kernel initrd dtb options
  kernel=$(field_of "$src" linux)
  initrd=$(field_of "$src" initrd)
  dtb=$(field_of "$src" devicetree)
  options=$(field_of "$src" options)
  [ "$kernel" = "/vmlinuz-linux-elish" ] \
    || die "$img: $entry names linux '$kernel', expected /vmlinuz-linux-elish"
  [ "$initrd" = "$want_initrd" ] \
    || die "$img: $entry names initrd '$initrd', expected $want_initrd"
  [ "$dtb" = "/dtbs/qcom/sm8250-xiaomi-elish-$panel$suffix.dtb" ] \
    || die "$img: $entry names devicetree '$dtb', expected the $panel$suffix device tree"
  case " $options " in
    *" root=PARTLABEL=linux "*) ;;
    *) die "$img: $entry does not boot root=PARTLABEL=linux (options: $options)" ;;
  esac
  case " $options " in
    *" rootfstype=f2fs "*) ;;
    *) die "$img: $entry does not set rootfstype=f2fs (options: $options)" ;;
  esac
  case " $options " in
    *" root=/dev/"*) die "$img: $entry uses a device root instead of PARTLABEL=linux" ;;
  esac
  if [ "$kind" = debug ]; then
    case " $options " in
      *" elish.debug=1 "*) ;;
      *) die "$img: $entry is missing elish.debug=1 (options: $options)" ;;
    esac
    case " $options " in
      *" console=ttyGS0,115200 "*) ;;
      *) die "$img: $entry is missing console=ttyGS0,115200 (options: $options)" ;;
    esac
    case " $options " in
      *" irqchip.gicv3_pseudo_nmi=1 "*) ;;
      *) die "$img: $entry is missing irqchip.gicv3_pseudo_nmi=1 (options: $options)" ;;
    esac
    case " $options " in
      *" nowatchdog "*) die "$img: debug entry $entry must not set nowatchdog" ;;
    esac
  else
    case " $options " in
      *" elish.debug=1 "*) die "$img: non-debug entry $entry must not set elish.debug=1" ;;
    esac
    case " $options " in
      *" irqchip.gicv3_pseudo_nmi=1 "*) die "$img: non-debug entry $entry must not set irqchip.gicv3_pseudo_nmi=1" ;;
    esac
  fi
}

check_image() { # $1=image [$2=expected size MiB]
  local img=$1 size_mib=${2:-} base default image_panel
  # dosfstools + mtools are only needed once there is an ESP to read; a
  # boot-only release (U-Boot + kernel) must not require them.
  need_cmd fsck.fat mcopy mdir mtype
  base=$(basename "$img")
  [ -f "$img" ] || die "missing ESP image: $img"
  case "$base" in
    esp-csot.img) image_panel=csot ;;
    esp-boe.img) image_panel=boe ;;
    *) die "$img: expected an esp-csot.img or esp-boe.img image" ;;
  esac
  local size; size=$(stat -c %s "$img")
  [ "$size" -gt 0 ] || die "$img is empty"
  if [ -n "$size_mib" ]; then
    [ "$size" -eq $((size_mib * 1024 * 1024)) ] \
      || die "$img is $size bytes, expected $((size_mib * 1024 * 1024)) (--size-mib $size_mib)"
  fi
  log "$base: $((size / 1048576)) MiB"

  stage "bpb $base"
  bpb_check "$img" || die "$img: BPB is not a 4096-byte-sector FAT32 labelled ELISH_ESP"

  stage "fsck $base"
  fsck.fat -n "$img" </dev/null > "$WORK/$base.fsck.log" 2>&1 \
    || { cat "$WORK/$base.fsck.log" >&2; die "$img: fsck.fat rejected the image"; }

  stage "layout $base"
  local f
  for f in /EFI/BOOT/BOOTAA64.EFI /loader/loader.conf /vmlinuz-linux-elish \
           /initramfs-linux-elish.img /initramfs-linux-elish-fallback.img \
           /dtbs/qcom/sm8250-xiaomi-elish-csot.dtb \
           /dtbs/qcom/sm8250-xiaomi-elish-boe.dtb \
           /dtbs/qcom/sm8250-xiaomi-elish-csot-fpc.dtb \
           /dtbs/qcom/sm8250-xiaomi-elish-boe-fpc.dtb \
           "/loader/entries/arch-elish-$image_panel.conf" \
           "/loader/entries/arch-elish-$image_panel-debug.conf" \
           "/loader/entries/arch-elish-$image_panel-fallback.conf"; do
    img_has "$img" "::$f" || die "$img: missing $f"
  done
  # Only the panel's original three entries are allowed: no cross-panel
  # entries and no duplicate FPC/Goodix entry files.
  local epanel fp kind cand
  for epanel in csot boe; do
    for fp in "" "-fpc"; do
      for kind in "" "-debug" "-fallback"; do
        cand="arch-elish-$epanel$fp$kind.conf"
        [ "$cand" = "arch-elish-$image_panel$kind.conf" ] && continue
        img_has "$img" "::/loader/entries/$cand" \
          && die "$img: unexpected extra loader entry $cand (only standard/debug/fallback for $image_panel are allowed)"
      done
    done
  done
  # The U-Boot image belongs to boot_b only. If it ever lands in the ESP, the
  # operator can flash the wrong thing and the layout is not the verified one.
  for f in /u-boot.img /u-boot.bin /dtbo.img; do
    img_has "$img" "::$f" && die "$img: $f must not be inside the ESP (boot_b/dtbo only)"
  done

  stage "efi $base"
  img_get "$img" "::/EFI/BOOT/BOOTAA64.EFI" "$WORK/$base.BOOTAA64.EFI" \
    || die "$img: cannot extract EFI/BOOT/BOOTAA64.EFI"
  python3 - "$WORK/$base.BOOTAA64.EFI" <<'PY' || die "$img: BOOTAA64.EFI is not an AArch64 PE image"
import struct, sys
data = open(sys.argv[1], "rb").read()
if len(data) < 0x40 or data[:2] != b"MZ":
    sys.exit("not a PE image (no MZ header)")
pe = struct.unpack_from("<I", data, 0x3C)[0]
if data[pe:pe + 4] != b"PE\0\0":
    sys.exit("no PE header")
machine, = struct.unpack_from("<H", data, pe + 4)
if machine != 0xAA64:
    sys.exit("PE machine 0x%04x, expected 0xAA64 (AArch64)" % machine)
if b"systemd-boot" not in data:
    sys.exit("the EFI binary does not identify itself as systemd-boot")
PY

  stage "entries $base"
  mtype -i "$img" ::/loader/loader.conf > "$WORK/$base.loader.conf" 2>/dev/null \
    || die "$img: cannot read loader/loader.conf"
  default=$(field_of "$WORK/$base.loader.conf" default)
  [ -n "$default" ] || die "$img: loader/loader.conf has no default entry"
  case "$default" in
    arch-elish-csot.conf|arch-elish-boe.conf) ;;
    *) die "$img: loader/loader.conf defaults to '$default', expected a panel daily entry (never debug/fallback)" ;;
  esac
  img_has "$img" "::/loader/entries/$default" \
    || die "$img: loader/loader.conf default '$default' does not exist"
  if [ "$base" = "esp-csot.img" ]; then
    [ "$default" = "arch-elish-csot.conf" ] \
      || die "$img: defaults to '$default', but the CSOT image must default to arch-elish-csot.conf"
  elif [ "$base" = "esp-boe.img" ]; then
    [ "$default" = "arch-elish-boe.conf" ] \
      || die "$img: defaults to '$default', but the BOE image must default to arch-elish-boe.conf"
  fi
  img_get "$img" "::/loader/entries/arch-elish-$image_panel.conf" \
    "$WORK/$base.daily.conf" || die "$img: cannot read loader/entries/arch-elish-$image_panel.conf"
  local daily_dtb dtb_suffix
  daily_dtb=$(field_of "$WORK/$base.daily.conf" devicetree)
  case "$daily_dtb" in
    "/dtbs/qcom/sm8250-xiaomi-elish-$image_panel.dtb") dtb_suffix="" ;;
    "/dtbs/qcom/sm8250-xiaomi-elish-$image_panel-fpc.dtb") dtb_suffix="-fpc" ;;
    *) die "$img: daily entry names devicetree '$daily_dtb', expected a $image_panel fingerprint device tree" ;;
  esac
  check_entry "$img" "arch-elish-$image_panel.conf" "$image_panel" normal "$dtb_suffix"
  check_entry "$img" "arch-elish-$image_panel-debug.conf" "$image_panel" debug "$dtb_suffix"
  check_entry "$img" "arch-elish-$image_panel-fallback.conf" "$image_panel" fallback "$dtb_suffix"

  stage "initramfs $base"
  local initrd
  for initrd in initramfs-linux-elish.img initramfs-linux-elish-fallback.img; do
    img_get "$img" "::/$initrd" "$WORK/$base.$initrd" \
      || die "$img: cannot extract $initrd"
    [ -s "$WORK/$base.$initrd" ] || die "$img: $initrd is empty"
  done
  log "$base: 4K FAT32, fsck clean, 3 panel entries ($image_panel$dtb_suffix), EFI, kernel and both initramfs present"
}

# ----------------------------------------------------- release payload match --
check_release() {
  local dir=$1
  [ -d "$dir" ] || die "no such --release-dir: $dir"
  local boot=$dir/boot kernel=$dir/kernel
  [ -d "$boot" ] || die "$dir has no boot/ directory"
  [ -d "$kernel" ] || die "$dir has no kernel/ directory"

  stage "release inputs"
  local kref_img=$kernel/Image
  [ -f "$kref_img" ] || die "missing $kref_img"
  local panel d
  for panel in csot boe csot-fpc boe-fpc; do
    d=$kernel/dtbs/qcom/sm8250-xiaomi-elish-$panel.dtb
    [ -f "$d" ] || die "missing $d"
    check_fdt "$d"
  done
  check_arm64_image "$kref_img"
  [ -f "$boot/u-boot.img" ] || die "missing $boot/u-boot.img (boot_b must always carry U-Boot)"

  # The ESP stages the EFI-stub Image; a release tree should carry the same
  # bytes as kernel/Image. Refuse a boot/vmlinuz that drifted from the release.
  if [ -f "$boot/vmlinuz-linux-elish" ]; then
    [ "$(sha_of "$boot/vmlinuz-linux-elish")" = "$(sha_of "$kref_img")" ] \
      || die "$boot/vmlinuz-linux-elish does not match $kref_img"
  fi
  if [ -f "$kernel/Image.gz" ]; then
    python3 - "$kernel/Image.gz" "$kref_img" <<'PY' \
      || die "$kernel/Image.gz does not decompress to $kref_img"
import gzip, hashlib, sys
want = hashlib.sha256(open(sys.argv[2], "rb").read()).hexdigest()
got = hashlib.sha256(gzip.open(sys.argv[1], "rb").read()).hexdigest()
sys.exit(0 if want == got else "Image.gz content mismatch")
PY
  fi

  stage "u-boot"
  python3 "$SCRIPT_DIR/make-bootimg.py" --verify --input "$boot/u-boot.img" > "$WORK/u-boot.verify.log" 2>&1 \
    || { cat "$WORK/u-boot.verify.log" >&2; die "$boot/u-boot.img is not a valid Android boot image"; }
  grep -qx 'verify.status = OK' "$WORK/u-boot.verify.log" \
    || { cat "$WORK/u-boot.verify.log" >&2; die "$boot/u-boot.img failed make-bootimg.py --verify"; }
  grep -qx 'header.ramdisk_size = 0' "$WORK/u-boot.verify.log" \
    || die "$boot/u-boot.img carries a ramdisk; U-Boot must boot from the ESP, not from boot_b"

  local esps=()
  local f
  for f in "$boot"/esp-*.img; do
    [ -f "$f" ] && esps+=("$f")
  done
  if [ "${#esps[@]}" -eq 0 ]; then
    [ "$ALLOW_MISSING_ESP" -eq 1 ] \
      || die "no ESP image in $boot; a full delivery needs esp-csot.img and esp-boe.img (pass --allow-missing-esp for a boot-only delivery)"
    log "boot-only delivery: no ESP images, U-Boot and kernel payload verified"
    return 0
  fi
  [ "$ALLOW_MISSING_ESP" -eq 0 ] || die "ESP images exist in $boot; --allow-missing-esp is only for a boot-only delivery"
  [ "${#esps[@]}" -eq 2 ] || die "expected exactly esp-csot.img and esp-boe.img, found: ${esps[*]##*/}"
  for f in "$boot/esp-csot.img" "$boot/esp-boe.img"; do
    [ -f "$f" ] || die "missing $f (both panel images are required)"
  done

  for f in "$boot/esp-csot.img" "$boot/esp-boe.img"; do
    check_image "$f"
  done

  stage "match release"
  local img panel ref
  for img in "$boot/esp-csot.img" "$boot/esp-boe.img"; do
    # kernel
    img_get "$img" "::/vmlinuz-linux-elish" "$WORK/$(basename "$img").vmlinuz" \
      || die "$img: cannot extract the kernel"
    [ "$(sha_of "$WORK/$(basename "$img").vmlinuz")" = "$(sha_of "$kref_img")" ] \
      || die "$img: the kernel inside the ESP does not match $kref_img"
    # initramfs
    local initrd
    for initrd in initramfs-linux-elish.img initramfs-linux-elish-fallback.img; do
      [ -f "$boot/$initrd" ] || die "missing $boot/$initrd (the release must stage both initramfs images)"
      img_get "$img" "::/$initrd" "$WORK/$(basename "$img").$initrd" \
        || die "$img: cannot extract $initrd"
      [ "$(sha_of "$WORK/$(basename "$img").$initrd")" = "$(sha_of "$boot/$initrd")" ] \
        || die "$img: $initrd does not match $boot/$initrd"
    done
    # device trees
    for panel in csot boe csot-fpc boe-fpc; do
      ref=$kernel/dtbs/qcom/sm8250-xiaomi-elish-$panel.dtb
      img_get "$img" "::/dtbs/qcom/sm8250-xiaomi-elish-$panel.dtb" \
        "$WORK/$(basename "$img").$panel.dtb" \
        || die "$img: cannot extract the $panel device tree"
      [ "$(sha_of "$WORK/$(basename "$img").$panel.dtb")" = "$(sha_of "$ref")" ] \
        || die "$img: the $panel device tree does not match $ref"
    done
    # EFI, when the release tree also keeps the source binary
    if [ -f "$boot/BOOTAA64.EFI" ]; then
      [ "$(sha_of "$WORK/$(basename "$img").BOOTAA64.EFI")" = "$(sha_of "$boot/BOOTAA64.EFI")" ] \
        || die "$img: BOOTAA64.EFI does not match $boot/BOOTAA64.EFI"
    fi
  done
  log "release match: kernel, both initramfs images and all four device trees are the released bytes"
}

# --------------------------------------------------------- manifest mapping --
check_manifest() { # $1=manifest file
  local m=$1 dir=${RELEASE_DIR:-}
  [ -f "$m" ] || die "no such --manifest: $m"
  stage "manifest mapping"
  local rel target rest base n=0 boot_b=0 esp_csot=0 esp_boe=0
  local rels=()
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    rel=${line%%|*}
    rest=${line#*|}
    target=${rest%%|*}
    rel=$(printf '%s' "$rel" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    target=$(printf '%s' "$target" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    [ -n "$rel" ] || continue
    base=${rel##*/}
    n=$((n + 1))
    rels+=("$rel")
    case "$target" in
      boot_b|esp|linux|embedded|-) ;;
      *) die "$m: $rel has unknown flash target '$target'" ;;
    esac
    case "$base" in
      *dtbo*|*dtbo_b*|*_a.img) die "$m: $rel must never be a flashable target (dtbo_b is erase-only, slot _a is untouched)" ;;
    esac
    if [ "$target" = boot_b ]; then
      boot_b=$((boot_b + 1))
      [ "$rel" = "boot/u-boot.img" ] \
        || die "$m: only boot/u-boot.img may target boot_b, got $rel"
    elif [ "$base" = "u-boot.img" ]; then
      die "$m: boot/u-boot.img targets '$target', expected boot_b"
    fi
    if [ "$target" = esp ]; then
      case "$base" in
        esp-csot.img) esp_csot=$((esp_csot + 1)) ;;
        esp-boe.img)  esp_boe=$((esp_boe + 1)) ;;
        *) die "$m: only esp-csot.img and esp-boe.img may target esp, got $rel" ;;
      esac
    fi
    case "$base" in
      Image|Image.gz|*.dtb|modules.tar.zst)
        case "$target" in
          embedded|-) ;;
          *) die "$m: $rel targets '$target'; the kernel payload is embedded in the ESP and is never flashed on its own" ;;
        esac
        ;;
      esp-*.img)
        [ "$target" = esp ] || die "$m: $rel is an ESP image but targets '$target'" ;;
    esac
    if [ -n "$dir" ] && [ ! -f "$dir/$rel" ]; then
      die "$m: $rel is listed but absent from $dir"
    fi
  done < "$m"

  [ "$n" -gt 0 ] || die "$m lists no artifacts"
  [ "$boot_b" -eq 1 ] || die "$m: expected exactly one boot_b row (boot/u-boot.img), found $boot_b"
  [ "${rels[0]-}" = "boot/u-boot.img" ] || log "note: boot/u-boot.img is not the first row"
  if [ -n "$dir" ]; then
    if [ -f "$dir/boot/esp-csot.img" ] || [ -f "$dir/boot/esp-boe.img" ]; then
      [ "$esp_csot" -eq 1 ] || die "$m: esp-csot.img exists but is not mapped to esp"
      [ "$esp_boe" -eq 1 ]  || die "$m: esp-boe.img exists but is not mapped to esp"
    elif [ "$esp_csot" -ne 0 ] || [ "$esp_boe" -ne 0 ]; then
      die "$m: maps an ESP image that does not exist in $dir"
    fi
    # The kernel payload rows collect-manifest.sh always writes must keep the
    # embedded/- target, so no operator can mistake them for boot_b images.
    local need
    for need in kernel/Image kernel/Image.gz \
                kernel/dtbs/qcom/sm8250-xiaomi-elish-csot.dtb \
                kernel/dtbs/qcom/sm8250-xiaomi-elish-boe.dtb \
                kernel/dtbs/qcom/sm8250-xiaomi-elish-csot-fpc.dtb \
                kernel/dtbs/qcom/sm8250-xiaomi-elish-boe-fpc.dtb; do
      [ -f "$dir/$need" ] || continue
      printf '%s\n' "${rels[@]}" | grep -Fxq "$need" \
        || die "$m: $need exists but has no MANIFEST row"
    done
  fi
  log "$m: $n row(s), U-Boot is the only boot_b artifact, kernel payload embedded"
}

# -------------------------------------------------------------------- driver --
if [ "${#IMAGES[@]}" -gt 0 ]; then
  [ -z "$RELEASE_DIR" ] && [ -z "$MANIFEST" ] && [ "$MANIFEST_ONLY" -eq 0 ] \
    || die "--image cannot be combined with --release-dir/--manifest"
  for img in "${IMAGES[@]}"; do
    check_image "$img" "$EXPECT_SIZE_MIB"
  done
  log "all requested ESP images verified"
  exit 0
fi

[ "$MANIFEST_ONLY" -eq 0 ] && check_release "$RELEASE_DIR"
[ -n "$MANIFEST" ] && check_manifest "$MANIFEST"
log "boot payload verified${MANIFEST:+ (manifest mapping included)}"
