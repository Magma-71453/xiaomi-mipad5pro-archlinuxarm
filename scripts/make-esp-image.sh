#!/usr/bin/env bash
# =============================================================================
# make-esp-image.sh — build the flashable FAT32 ESP (systemd-boot) for elish.
#
# The image is written to the FAT partition boot_b/Linux ESP and holds only what
# systemd-boot needs: EFI/BOOT/BOOTAA64.EFI, loader.conf, normal/debug/fallback
# entries per panel variant and the kernel payload it boots.
#
# Rootless: mkfs.fat on a plain file + mtools (mmd/mcopy/mdir). If dosfstools or
# mtools is missing on the host, the x86_64 Arch packages are fetched into
# .build/tools by reading the repo database, so a version bump cannot break the
# pinned filenames.
#
# Usage:
#   make-esp-image.sh --boot-dir <dir> --efi <file> --out-dir <dir>
#                     [--size-mib 384] [--panel both|csot|boe]
#                     [--fp-variant fpc|goodix] [--cmdline <string>] [--help]
#
# --boot-dir  directory holding vmlinuz-linux-elish (or Image),
#             BOTH initramfs-linux-elish.img and initramfs-linux-elish-fallback.img,
#             and dtbs/qcom/*.dtb. A missing or empty initramfs is a hard error:
#             the loader entries point at those files, so an ESP built without
#             them cannot boot.
# --efi       systemd-boot aarch64 binary (BOOTAA64.EFI)
# --fp-variant  default fingerprint DT/entry: fpc (default) or goodix; both
#               variants and both panels are always included in the image
# =============================================================================
set -euo pipefail

STAGE="init"
trap 'rc=$?; echo "[make-esp-image] FAILED stage=${STAGE} rc=${rc}" >&2' ERR

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="${ROOT_DIR:-$REPO_DIR}"
MIRROR="${MIRROR:-https://geo.mirror.pkgbuild.com}"
TOOLS_DIR="${TOOLS_DIR:-$ROOT_DIR/.build/tools}"
PKG_DL_DIR="${PKG_DL_DIR:-$ROOT_DIR/.build/dl/pkg}"

BOOT_DIR=""
EFI_BIN=""
OUT_DIR=""
SIZE_MIB=384
PANEL="both"
FP_VARIANT="${FP_VARIANT:-fpc}"
# Default kernel cmdline: scripts/lib/boot-cmdline (shared with make-bootimg.py
# and build-uboot.sh so the three generators cannot drift apart).
# shellcheck source=lib/boot-cmdline
. "$SCRIPT_DIR/lib/boot-cmdline"
LABEL="ELISH_ESP"

usage() { cat <<'EOF'
usage: make-esp-image.sh --boot-dir <dir> --efi <file> --out-dir <dir>
                         [--size-mib 384] [--panel both|csot|boe]
                         [--fp-variant fpc|goodix] [--cmdline <string>] [--help]

  --boot-dir   vmlinuz-linux-elish (or Image), initramfs-linux-elish{,-fallback}.img,
               dtbs/qcom/*.dtb; both initramfs files are required
  --efi        systemd-boot aarch64 EFI binary (BOOTAA64.EFI)
  --out-dir    where esp-csot.img / esp-boe.img are written
  --size-mib   image size in MiB (default 384; FAT32 with 4096-byte sectors
               needs >= 320: 256 MiB leaves fewer than 65525 clusters and the
               BPB check rejects it)
  --panel      both (default), csot or boe
  --fp-variant fpc (default) or goodix: which fingerprint DT the panel's
               daily/default entry boots; both variants are always shipped
  --cmdline    kernel command line for the loader entries
  --help       this text

Products: esp-<panel>.img, esp-<panel>.img.sha256 (4096-byte-sector FAT32,
label ELISH_ESP, verified with fsck.fat -n, a BPB check and mdir, then
scripts/verify-boot-payload.sh --image: EFI, default/fallback entries, both
initramfs and the root=PARTLABEL=linux contract).
env: ROOT_DIR MIRROR TOOLS_DIR PKG_DL_DIR
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --boot-dir) BOOT_DIR="${2:?}"; shift 2 ;;
    --efi)      EFI_BIN="${2:?}"; shift 2 ;;
    --out-dir)  OUT_DIR="${2:?}"; shift 2 ;;
    --size-mib) SIZE_MIB="${2:?}"; shift 2 ;;
    --panel)    PANEL="${2:?}"; shift 2 ;;
    --fp-variant) FP_VARIANT="${2:?}"; shift 2 ;;
    --cmdline)  CMDLINE="${2:?}"; shift 2 ;;
    -h|--help)  usage; exit 0 ;;
    *) echo "[make-esp-image] unknown arg: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log()   { printf '[make-esp-image] %s\n' "$*"; }
die()   { printf '[make-esp-image] ERROR: %s\n' "$*" >&2; exit 1; }
stage() { STAGE="$1"; log "==== stage: $1 ===="; }

[ -n "$BOOT_DIR" ] && [ -n "$EFI_BIN" ] && [ -n "$OUT_DIR" ] || { usage >&2; die "--boot-dir, --efi and --out-dir are required"; }
case "$PANEL" in both|csot|boe) ;; *) die "--panel must be both, csot or boe (got $PANEL)" ;; esac
case "$FP_VARIANT" in fpc|goodix) ;; *) die "--fp-variant must be fpc or goodix (got $FP_VARIANT)" ;; esac
case "$SIZE_MIB" in ''|*[!0-9]*) die "--size-mib must be a number" ;; esac
# FAT32 needs >= 65525 clusters. With 4096-byte sectors and one sector per
# cluster, 256 MiB yields only 65408 clusters (mkfs.fat produces a volume the
# BPB check rejects), while 320 MiB yields 84416. Keep 320 as the floor.
MIN_SIZE_MIB=320
[ "$SIZE_MIB" -ge "$MIN_SIZE_MIB" ] ||
  die "--size-mib $SIZE_MIB is too small for a 4096-byte-sector FAT32 image (need >= $MIN_SIZE_MIB)"

BOOT_DIR="$(cd "$BOOT_DIR" && pwd)" || die "no such --boot-dir"
EFI_BIN="$(cd "$(dirname "$EFI_BIN")" && pwd)/$(basename "$EFI_BIN")"
[ -f "$EFI_BIN" ] || die "no such --efi: $EFI_BIN"
mkdir -p "$OUT_DIR"

KERNEL=""
for candidate in "$BOOT_DIR/vmlinuz-linux-elish" "$BOOT_DIR/vmlinuz" "$BOOT_DIR/Image"; do
  [ -f "$candidate" ] && { KERNEL="$candidate"; break; }
done
[ -n "$KERNEL" ] || die "no kernel in $BOOT_DIR (expected vmlinuz-linux-elish or Image)"

DTBS=()
for p in csot boe csot-fpc boe-fpc; do
  d="$BOOT_DIR/dtbs/qcom/sm8250-xiaomi-elish-$p.dtb"
  [ -f "$d" ] || die "missing dtb: $d"
  DTBS+=("$d")
done

INITRD="$BOOT_DIR/initramfs-linux-elish.img"
INITRD_FB="$BOOT_DIR/initramfs-linux-elish-fallback.img"
missing_initrds=()
for candidate in "$INITRD" "$INITRD_FB"; do
  [ -s "$candidate" ] || missing_initrds+=("$candidate")
done
if [ "${#missing_initrds[@]}" -gt 0 ]; then
  die "missing or empty initramfs: ${missing_initrds[*]} — both /boot/initramfs-linux-elish.img and /boot/initramfs-linux-elish-fallback.img are required; the loader entries point at them and an ESP without them cannot boot"
fi
log "initramfs: $INITRD"
log "initramfs (fallback): $INITRD_FB"

# ------------------------------------------------------------ host tools -----
extract_pkg() { # $1=pkg file
  mkdir -p "$TOOLS_DIR"
  if command -v bsdtar >/dev/null 2>&1; then
    bsdtar -xf "$1" -C "$TOOLS_DIR" --no-same-owner
  else
    tar --zstd -xf "$1" -C "$TOOLS_DIR" --no-same-owner
  fi
}

# Resolve the current package filename from the repo database instead of
# hard-coding a version: the mirrors only keep the latest build.
resolve_pkg() { # $1=package name -> prints repo filename
  local name="$1" repo db entry urlfile
  # The databases are cached next to the packages, so the directory must exist
  # before the first download even when nothing has been fetched yet.
  mkdir -p "$PKG_DL_DIR"
  for repo in core extra; do
    db="$PKG_DL_DIR/$repo.db"
    if [ ! -f "$db" ]; then
      curl -fL --retry 3 -o "$db" "$MIRROR/$repo/os/x86_64/$repo.db" || continue
    fi
    entry="$(bsdtar -tf "$db" 2>/dev/null | grep -E "^${name}-[0-9][^/]*/desc$" | head -1)"
    [ -n "$entry" ] || continue
    urlfile="$(bsdtar -xOf "$db" "$entry" | grep -A1 '^%FILENAME%$' | tail -1)"
    [ -n "$urlfile" ] || continue
    printf '%s/%s\n' "$repo" "$urlfile"
    return 0
  done
  return 1
}

fetch_pkg() { # $1=package name, $2=command it provides
  local name="$1" cmd="$2" rel file
  command -v "$cmd" >/dev/null 2>&1 && return 0
  # The fallback downloads x86_64 Arch packages, so it can only rescue an
  # x86_64 host (e.g. Arch). On an aarch64 CI runner the tools must come from
  # the distribution instead of silently installing the wrong architecture.
  case "$(uname -m)" in
    x86_64) ;;
    *) die "$cmd is missing and this host is $(uname -m): install the $name package (e.g. apt-get install -y dosfstools mtools) — the Arch repo fallback is x86_64-only" ;;
  esac
  rel="$(resolve_pkg "$name")" || die "cannot resolve $name in the Arch repo databases"
  file="${rel##*/}"
  mkdir -p "$PKG_DL_DIR"
  if [ ! -f "$PKG_DL_DIR/$file" ]; then
    log "fetch $name: $file"
    # The filename may carry the pacman epoch as %3A in the URL path.
    curl -fL --retry 3 --retry-delay 3 -o "$PKG_DL_DIR/$file" \
      "$MIRROR/${rel%%/*}/os/x86_64/${file//:/%3A}" || die "cannot download $file"
  fi
  extract_pkg "$PKG_DL_DIR/$file"
  export PATH="$TOOLS_DIR/usr/bin:$PATH"
  command -v "$cmd" >/dev/null 2>&1 || die "$name did not provide $cmd"
}

ensure_tools() {
  stage tools
  export PATH="$TOOLS_DIR/usr/bin:$PATH"
  fetch_pkg dosfstools mkfs.fat
  fetch_pkg dosfstools fsck.fat
  fetch_pkg mtools mcopy
  for t in mkfs.fat fsck.fat mmd mcopy mdir; do
    command -v "$t" >/dev/null 2>&1 || die "missing tool after fetch: $t"
  done
  log "mkfs.fat=$(command -v mkfs.fat) mcopy=$(command -v mcopy)"
}

# --------------------------------------------------------------- payload -----
DAILY_CMDLINE_EXTRA="nowatchdog workqueue.watchdog_thresh=0"
DEBUG_CMDLINE_EXTRA="elish.debug=1 ignore_loglevel irqchip.gicv3_pseudo_nmi=1 workqueue.watchdog_thresh=30 sysrq_always_enabled systemd.debug-shell=1"

build_daily_cmdline() {
  printf '%s %s' "$CMDLINE" "$DAILY_CMDLINE_EXTRA"
}

build_debug_cmdline() {
  local base="$CMDLINE"
  case " $base " in
    *" console=tty0 "*) base="${base/console=tty0/console=ttyGS0,115200 console=tty0}" ;;
    *) base="$base console=ttyGS0,115200 console=tty0" ;;
  esac
  printf '%s %s' "$base" "$DEBUG_CMDLINE_EXTRA"
}

write_loader_conf() { # $1=dest  $2=default entry
  # Default boots standard daily mode; timeout 3 gives enough time on the
  # tablet menu (Volume-Up / keyboard) to select debug mode manually.
  printf 'default %s\ntimeout 3\nconsole-mode max\neditor no\n' "$2" >"$1"
}

write_entry() { # $1=dest $2=title $3=initrd basename $4=panel [$5=options]
  local initrd_line="" opts="${5:-$(build_daily_cmdline)}"
  [ -n "$3" ] && initrd_line="initrd $3"$'\n'
  {
    printf 'title   %s\n' "$2"
    printf 'linux   /vmlinuz-linux-elish\n'
    printf '%s' "$initrd_line"
    printf 'devicetree /dtbs/qcom/sm8250-xiaomi-elish-%s.dtb\n' "$4"
    printf 'options %s\n' "$opts"
  } >"$1"
}

verify_image() { # $1=image
  local img="$1" size
  size="$(stat -c%s "$img")"
  [ "$size" -eq $((SIZE_MIB * 1024 * 1024)) ] ||
    die "$img is $size bytes, expected $((SIZE_MIB * 1024 * 1024))"

  # Redirect stdin: fsck.fat on a 4096-byte-sector volume otherwise waits
  # for a terminal answer even with -n.
  fsck.fat -n "$img" </dev/null >"$img.fsck.log" 2>&1 ||
    { cat "$img.fsck.log" >&2; die "fsck.fat rejected $img"; }
  log "fsck.fat: clean"

  # The whole point of this builder is a 4096-byte-sector FAT32: check the BPB
  # directly, because fsck.fat accepts 512-byte sectors too.
  python3 - "$img" <<'PY'
import struct, sys
path = sys.argv[1]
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
print("bpb.bytes_per_sector = %d" % bps)
print("bpb.sectors_per_cluster = %d" % spc)
print("bpb.label = %s" % label)
print("bpb.fstype = %s" % fstype.strip())
print("bpb.clusters = %d" % ((total - reserved - fats * fat32_sectors) // spc if total else 0))
if errors:
    for err in errors:
        print("verify.error = %s" % err, file=sys.stderr)
    sys.exit(1)
PY
  log "BPB: 4096-byte sectors, FAT32"

  # Every file the loader entry names has to be reachable through the FAT
  # driver U-Boot and systemd-boot will use.
  local must=(/EFI/BOOT/BOOTAA64.EFI /loader/loader.conf /vmlinuz-linux-elish
              /dtbs/qcom/sm8250-xiaomi-elish-csot.dtb /dtbs/qcom/sm8250-xiaomi-elish-boe.dtb
              /dtbs/qcom/sm8250-xiaomi-elish-csot-fpc.dtb /dtbs/qcom/sm8250-xiaomi-elish-boe-fpc.dtb
              /loader/entries/arch-elish-csot.conf /loader/entries/arch-elish-csot-debug.conf
              /loader/entries/arch-elish-csot-fallback.conf
              /loader/entries/arch-elish-csot-fpc.conf /loader/entries/arch-elish-csot-fpc-debug.conf
              /loader/entries/arch-elish-csot-fpc-fallback.conf
              /loader/entries/arch-elish-boe.conf /loader/entries/arch-elish-boe-debug.conf
              /loader/entries/arch-elish-boe-fallback.conf
              /loader/entries/arch-elish-boe-fpc.conf /loader/entries/arch-elish-boe-fpc-debug.conf
              /loader/entries/arch-elish-boe-fpc-fallback.conf)
  local f
  for f in "${must[@]}"; do
    mdir -i "$img" </dev/null "::${f}" >/dev/null 2>&1 ||
      die "$img: ${f} is missing or unreadable by mtools"
  done
  for f in /initramfs-linux-elish.img /initramfs-linux-elish-fallback.img; do
    mdir -i "$img" </dev/null "::${f}" >/dev/null 2>&1 ||
      die "$img: ${f} is missing or unreadable by mtools"
  done
  log "mdir: all loader files present"
}

build_one() { # $1=panel
  local panel="$1" img="$OUT_DIR/esp-$1.img" work def
  stage "esp-$panel"
  log "create $img ($SIZE_MIB MiB)"
  rm -f -- "$img"
  truncate -s "$((SIZE_MIB * 1024 * 1024))" "$img"
  mkfs.fat -F 32 -S 4096 -n "$LABEL" "$img" >"$OUT_DIR/mkfs-$panel.log" 2>&1 ||
    { cat "$OUT_DIR/mkfs-$panel.log" >&2; die "mkfs.fat failed for $img"; }

  work="$(mktemp -d "$OUT_DIR/.esp-$panel.XXXXXX")"
  trap 'rm -rf -- "${work:-}"' RETURN
  mkdir -p "$work/loader/entries" "$work/dtbs/qcom"
  cp -- "$EFI_BIN" "$work/BOOTAA64.EFI"
  cp -- "$KERNEL" "$work/vmlinuz-linux-elish"
  [ -n "$INITRD" ] && cp -- "$INITRD" "$work/initramfs-linux-elish.img"
  [ -n "$INITRD_FB" ] && cp -- "$INITRD_FB" "$work/initramfs-linux-elish-fallback.img"
  cp -- "${DTBS[@]}" "$work/dtbs/qcom/"

  if [ "$FP_VARIANT" = fpc ]; then
    def="arch-elish-$panel-fpc.conf"
  else
    def="arch-elish-$panel.conf"
  fi
  write_loader_conf "$work/loader/loader.conf" "$def"
  local daily_opts debug_opts
  daily_opts="$(build_daily_cmdline)"
  debug_opts="$(build_debug_cmdline)"
  for p in csot boe; do
    write_entry "$work/loader/entries/arch-elish-$p.conf" \
      "Arch Linux elish ($p panel)" "/initramfs-linux-elish.img" "$p" "$daily_opts"
    write_entry "$work/loader/entries/arch-elish-$p-debug.conf" \
      "Arch Linux elish ($p panel, debug mode)" "/initramfs-linux-elish.img" "$p" "$debug_opts"
    write_entry "$work/loader/entries/arch-elish-$p-fallback.conf" \
      "Arch Linux elish ($p panel, fallback initramfs)" "/initramfs-linux-elish-fallback.img" "$p" "$daily_opts"
    write_entry "$work/loader/entries/arch-elish-$p-fpc.conf" \
      "Arch Linux elish ($p panel, FPC fingerprint)" "/initramfs-linux-elish.img" "$p-fpc" "$daily_opts"
    write_entry "$work/loader/entries/arch-elish-$p-fpc-debug.conf" \
      "Arch Linux elish ($p panel, FPC fingerprint, debug mode)" "/initramfs-linux-elish.img" "$p-fpc" "$debug_opts"
    write_entry "$work/loader/entries/arch-elish-$p-fpc-fallback.conf" \
      "Arch Linux elish ($p panel, FPC fingerprint, fallback initramfs)" "/initramfs-linux-elish-fallback.img" "$p-fpc" "$daily_opts"
  done

  # mtools ignores the geometry checks a 4K-sector FAT trips over; the actual
  # filesystem was already validated by fsck.fat and the BPB check below.
  export MTOOLS_SKIP_CHECK=1
  mmd -i "$img" ::/EFI ::/EFI/BOOT ::/loader ::/loader/entries ::/dtbs ::/dtbs/qcom ||
    die "mmd failed for $img"
  mcopy -o -i "$img" "$work/BOOTAA64.EFI" ::/EFI/BOOT/BOOTAA64.EFI || die "mcopy EFI failed"
  mcopy -o -i "$img" "$work/vmlinuz-linux-elish" ::/vmlinuz-linux-elish || die "mcopy kernel failed"
  [ -n "$INITRD" ] && { mcopy -o -i "$img" "$work/initramfs-linux-elish.img" ::/initramfs-linux-elish.img || die "mcopy initramfs failed"; }
  [ -n "$INITRD_FB" ] && { mcopy -o -i "$img" "$work/initramfs-linux-elish-fallback.img" ::/initramfs-linux-elish-fallback.img || die "mcopy fallback initramfs failed"; }
  mcopy -o -i "$img" "$work"/dtbs/qcom/*.dtb ::/dtbs/qcom/ || die "mcopy dtbs failed"
  mcopy -o -i "$img" "$work/loader/loader.conf" ::/loader/loader.conf || die "mcopy loader.conf failed"
  mcopy -o -i "$img" "$work"/loader/entries/*.conf ::/loader/entries/ || die "mcopy entries failed"

  verify_image "$img"
  # One shared verifier for the packaging step and every release entry point:
  # the entries, the AArch64 systemd-boot PE, the default entry and both
  # initramfs files are checked from the bytes inside the image, not from the
  # copy that was just written into $work.
  bash "$SCRIPT_DIR/verify-boot-payload.sh" --image "$img" --size-mib "$SIZE_MIB" ||
    die "verify-boot-payload.sh rejected $img"
  ( cd "$OUT_DIR" && sha256sum "esp-$panel.img" >"esp-$panel.img.sha256" )
  log "esp-$panel.img $(stat -c%s "$img") bytes  $(cut -d' ' -f1 "$OUT_DIR/esp-$panel.img.sha256")"
  rm -rf -- "$work"
  trap - RETURN
}

ensure_tools

case "$PANEL" in
  both) build_one csot; build_one boe ;;
  *)    build_one "$PANEL" ;;
esac

stage done
log "OUT_DIR $OUT_DIR"
