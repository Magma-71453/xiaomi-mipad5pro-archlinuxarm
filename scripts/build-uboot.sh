#!/usr/bin/env bash
# =============================================================================
# build-uboot.sh — build the U-Boot payload that goes into boot_b for
#                  xiaomi-elish (SM8250) and wrap it in an Android v0 boot image.
#
#   config : qcom_defconfig + configs/uboot/elish.config (merge_config)
#   image  : u-boot-nodtb.bin.gz immediately followed by the elish CSOT DTB,
#            with NO padding (docs/decisions.md D-018), packed by
#            scripts/make-bootimg.py; there is no ramdisk.
#   output : <OUT_DIR>/u-boot.img, u-boot.img.sha256, + rows in --manifest
#
# Usage: build-uboot.sh [--rebuild] [--fetch] [--out-dir <dir>]
#                       [--manifest <file>] [--help]
#
# Toolchain: native aarch64 uses gcc; x86_64 uses aarch64-linux-gnu-gcc when
# installed and otherwise clang + lld with CROSS_COMPILE=aarch64-linux-gnu-
# (U-Boot derives --target from CROSS_COMPILE). No root, no system packages.
# =============================================================================
set -euo pipefail

STAGE="init"
trap 'rc=$?; echo "[build-uboot] FAILED stage=${STAGE} rc=${rc}" >&2' ERR

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_DIR="${ROOT_DIR:-$REPO_DIR}"

UBOOT_TAG="${UBOOT_TAG:-v2026.10}"
UBOOT_URL="${UBOOT_URL:-https://github.com/u-boot/u-boot/archive/refs/tags/${UBOOT_TAG}.tar.gz}"
UBOOT_SHA256="${UBOOT_SHA256:-f943a88389c8fd70a6b0d061a88267465e143c7ca6ea2b75837ab20f5b60c739}"
FRAGMENT="${FRAGMENT:-$REPO_DIR/configs/uboot/elish.config}"
PATCH_DIR="${PATCH_DIR:-$REPO_DIR/configs/uboot/patches}"
DTB_NAME="${DTB_NAME:-sm8250-xiaomi-elish-csot.dtb}"

DL_DIR="${DL_DIR:-$ROOT_DIR/.build/dl}"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/.build/uboot}"
SRC_DIR="${SRC_DIR:-$BUILD_DIR/src/u-boot-${UBOOT_TAG#v}}"
OBJ_DIR="${OBJ_DIR:-$BUILD_DIR/obj}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/output/$(date +%Y%m%d)/uboot}"
MANIFEST="${MANIFEST:-$OUT_DIR/MANIFEST.boot}"
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 8)}"
TARBALL="$DL_DIR/u-boot-${UBOOT_TAG}.tar.gz"

REBUILD=0
FORCE_FETCH=0

usage() { cat <<'EOF'
usage: build-uboot.sh [--rebuild] [--fetch] [--out-dir <dir>] [--manifest <file>] [--help]

  --rebuild        remove $OBJ_DIR before building (source tree is kept)
  --fetch          re-download the pinned U-Boot tarball even if it is cached
  --out-dir <dir>  output directory (default: <repo>/output/<date>/uboot)
  --manifest <f>   manifest file to update (default: <out-dir>/MANIFEST.boot)
  --help           this text

Products: u-boot.img (boot_b Android v0 image), u-boot.img.sha256, manifest rows.
env: ROOT_DIR DL_DIR BUILD_DIR SRC_DIR OBJ_DIR JOBS UBOOT_TAG UBOOT_URL UBOOT_SHA256
     FRAGMENT DTB_NAME
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --rebuild)     REBUILD=1; shift ;;
    --fetch)       FORCE_FETCH=1; shift ;;
    --out-dir)     OUT_DIR="${2:?}"; MANIFEST="$OUT_DIR/MANIFEST.boot"; shift 2 ;;
    --manifest)    MANIFEST="${2:?}"; shift 2 ;;
    -h|--help)     usage; exit 0 ;;
    *) echo "[build-uboot] unknown arg: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log()   { printf '[build-uboot] %s\n' "$*"; }
die()   { printf '[build-uboot] ERROR: %s\n' "$*" >&2; exit 1; }
stage() { STAGE="$1"; log "==== stage: $1 ===="; }

# --------------------------------------------------------------- toolchain ---
# Printed before anything is built so a failed compile immediately shows which
# compiler was picked and whether the fallback happened silently.
detect_toolchain() {
  stage toolchain
  local host_arch; host_arch="$(uname -m)"
  TC_ENV=()
  if [ "$host_arch" = "aarch64" ] || [ "$host_arch" = "arm64" ]; then
    if command -v gcc >/dev/null 2>&1; then
      log "native aarch64 gcc: $(gcc -dumpversion 2>/dev/null || echo gcc)"
    elif command -v clang >/dev/null 2>&1; then
      TC_ENV=(CROSS_COMPILE= CC=clang LD=ld.lld AR=llvm-ar NM=llvm-nm
              OBJCOPY=llvm-objcopy STRIP=llvm-strip OBJDUMP=llvm-objdump READELF=llvm-readelf)
      log "native aarch64 clang: $(clang --version | head -1)"
    else
      die "no aarch64 compiler on this host (install gcc or clang)"
    fi
    return 0
  fi

  if command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
    TC_ENV=(CROSS_COMPILE=aarch64-linux-gnu-)
    log "cross gcc: $(aarch64-linux-gnu-gcc -dumpversion)"
    return 0
  fi

  command -v clang >/dev/null 2>&1 || die "no aarch64-linux-gnu-gcc and no clang"
  command -v ld.lld >/dev/null 2>&1 || die "no ld.lld for the clang fallback"
  # U-Boot appends -no-integrated-as to CLANG_FLAGS whenever CROSS_COMPILE is
  # set, which makes clang invoke $(CROSS_COMPILE)as -- absent on a host without
  # aarch64 binutils. Passing CLANG_FLAGS on the command line wins over the
  # Makefile assignment, so clang keeps --target and uses its own assembler.
  TC_ENV=(CROSS_COMPILE=aarch64-linux-gnu- CC=clang LD=ld.lld AR=llvm-ar
          NM=llvm-nm OBJCOPY=llvm-objcopy STRIP=llvm-strip OBJDUMP=llvm-objdump
          READELF=llvm-readelf CLANG_FLAGS=--target=aarch64-linux-gnu)
  log "cross clang: $(clang --version | head -1) --target=aarch64-linux-gnu"
}

# ------------------------------------------------------------------ source ---
verify_tarball() {
  [ -f "$TARBALL" ] || return 1
  [ "$(sha256sum "$TARBALL" | cut -d' ' -f1)" = "$UBOOT_SHA256" ]
}

fetch_source() {
  stage fetch
  mkdir -p "$DL_DIR"
  if [ "$FORCE_FETCH" = 0 ] && [ -d "$SRC_DIR" ] && [ -f "$SRC_DIR/Makefile" ]; then
    log "source tree cached: $SRC_DIR"
    return 0
  fi
  if [ "$FORCE_FETCH" = 1 ] || ! verify_tarball; then
    log "download $UBOOT_URL"
    rm -f -- "$TARBALL"
    curl -fL --retry 3 --retry-delay 5 -o "$TARBALL" "$UBOOT_URL" || die "download failed"
  fi
  verify_tarball "$TARBALL" || die "sha256 mismatch for $TARBALL"
  [ -f "$SRC_DIR/Makefile" ] && return 0
  mkdir -p "$SRC_DIR"
  log "extract -> $SRC_DIR"
  tar -xzf "$TARBALL" -C "$SRC_DIR" --no-same-owner --strip-components=1 || die "extract failed"
  [ -f "$SRC_DIR/Makefile" ] || die "unexpected tarball layout"
}

apply_patches() {
  stage patches
  [ -d "$PATCH_DIR" ] || { log "no patch dir: $PATCH_DIR"; return 0; }
  local files=() stamp="$SRC_DIR/.elish-uboot-patchset" want p
  shopt -s nullglob; files=("$PATCH_DIR"/*.patch); shopt -u nullglob
  [ "${#files[@]}" -gt 0 ] || { log "no patches in $PATCH_DIR"; return 0; }
  want="$(for p in "${files[@]}"; do printf '%s %s\n' "$(basename "$p")" "$(sha256sum <"$p" | cut -d' ' -f1)"; done | sha256sum | cut -d' ' -f1)"
  if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$want" ]; then
    log "patch set already applied: $want"
    return 0
  fi
  for p in "${files[@]}"; do
    # Idempotent: a cached source tree may already carry the patch.
    if patch -p1 -d "$SRC_DIR" --forward --dry-run --reverse --silent <"$p" >/dev/null 2>&1; then
      log "already applied: $(basename "$p")"
      continue
    fi
    log "apply: $(basename "$p")"
    patch -p1 -d "$SRC_DIR" --forward --batch --fuzz=0 <"$p" ||
      die "$(basename "$p") does not apply to u-boot ${UBOOT_TAG}"
  done
  printf '%s\n' "$want" >"$stamp"
}

configure() {
  stage configure
  [ -f "$FRAGMENT" ] || die "config fragment not found: $FRAGMENT"
  mkdir -p "$OBJ_DIR"
  local mk=(make -C "$SRC_DIR" O="$OBJ_DIR" "${TC_ENV[@]}")
  log "qcom_defconfig"
  "${mk[@]}" qcom_defconfig >"$BUILD_DIR/defconfig.log" 2>&1 || die "qcom_defconfig failed"
  log "merge $(basename "$FRAGMENT")"
  ( cd "$SRC_DIR" && KCONFIG_CONFIG="$OBJ_DIR/.config" \
      ./scripts/kconfig/merge_config.sh -m -O "$OBJ_DIR" "$OBJ_DIR/.config" "$FRAGMENT" ) \
      >"$BUILD_DIR/merge.log" 2>&1 || die "merge_config failed"
  "${mk[@]}" olddefconfig >"$BUILD_DIR/olddefconfig.log" 2>&1 || die "olddefconfig failed"

  # The payload is worthless without an EFI runtime and the elish DTB, and a
  # silent olddefconfig downgrade is the usual way that happens.
  local sym
  for sym in CONFIG_EFI_LOADER=y CONFIG_EFI_DT_FIXUP=y CONFIG_UFS_QCOM=y \
             CONFIG_PHY_QCOM_QMP_UFS=y CONFIG_VIDEO_SIMPLE=y CONFIG_FS_FAT=y \
             CONFIG_USE_PREBOOT=y CONFIG_BOOTSTD_FULL=y CONFIG_BOOTSTD_BOOTCOMMAND=y \
             CONFIG_CMD_BOOTMENU=y CONFIG_BUTTON_QCOM_PMIC=y CONFIG_BUTTON_KEYBOARD=y \
             CONFIG_DM_KEYBOARD=y; do
    grep -qx "$sym" "$OBJ_DIR/.config" || die "missing $sym in $OBJ_DIR/.config"
  done
  # The default environment text file is what actually boots: preboot must scan
  # SCSI (the UFS partition shows up there) and bootcmd must enter the EFI boot
  # manager that runs systemd-boot from the ESP.
  local envf
  envf="$(sed -n 's/^CONFIG_ENV_DEFAULT_ENV_TEXT_FILE="\(.*\)"/\1/p' "$OBJ_DIR/.config")"
  [ -n "$envf" ] || die "no CONFIG_ENV_DEFAULT_ENV_TEXT_FILE: the default environment would have no bootcmd"
  grep -q '^preboot=scsi scan' "$SRC_DIR/$envf" ||
    die "$envf: preboot does not run 'scsi scan' (UFS is a SCSI device)"
  grep -q 'bootefi bootmgr' "$SRC_DIR/$envf" ||
    die "$envf: bootcmd does not enter 'bootefi bootmgr' (systemd-boot hand-off)"
  log "boot env: preboot='$(sed -n 's/^preboot=//p' "$SRC_DIR/$envf")' bootcmd='$(sed -n 's/^bootcmd=//p' "$SRC_DIR/$envf")'"
  grep -q "^CONFIG_DEFAULT_DEVICE_TREE=\"qcom/${DTB_NAME%.dtb}\"" "$OBJ_DIR/.config" ||
    die "DEFAULT_DEVICE_TREE is not qcom/${DTB_NAME%.dtb}"
  log "config ready: DEFAULT_DEVICE_TREE=$(sed -n 's/^CONFIG_DEFAULT_DEVICE_TREE="\(.*\)"/\1/p' "$OBJ_DIR/.config")"
}

build() {
  stage build
  local log_file="$BUILD_DIR/build.log" t0 t1 rc
  : >"$log_file"
  t0="$(date +%s)"
  set +e
  make -C "$SRC_DIR" O="$OBJ_DIR" "${TC_ENV[@]}" -j"$JOBS" 2>&1 | tee "$log_file"
  rc="${PIPESTATUS[0]}"
  set -e
  t1="$(date +%s)"
  [ "$rc" -eq 0 ] || die "make failed (rc=$rc) after $((t1 - t0))s; see $log_file"
  log "build ok in $((t1 - t0))s ($(grep -c 'warning:' "$log_file" || true) warnings)"
}

# ----------------------------------------------------------------- package ---
collect_dtb() {
  local f
  for f in "$OBJ_DIR/dts/upstream/src/arm64/qcom/$DTB_NAME" \
           "$OBJ_DIR/arch/arm/dts/$DTB_NAME" \
           "$OBJ_DIR/dts/upstream/$DTB_NAME"; do
    [ -f "$f" ] && { printf '%s\n' "$f"; return 0; }
  done
  die "built DTB not found: $DTB_NAME (looked under $OBJ_DIR/dts and arch/arm/dts)"
}

write_manifest() {
  local ts name sha size tmp
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  tmp="$(mktemp "$OUT_DIR/.manifest.XXXXXX")"
  {
    printf '# MANIFEST.boot — 可刷入 U-Boot 产物 | 字段: 路径|目标分区|SHA256|构建时间(UTC)|大小(字节)\n'
    printf '# 生成: scripts/build-uboot.sh (module=boot)  uboot=%s  dtb=%s\n' "$UBOOT_TAG" "$DTB_NAME"
    # boot/ prefix: --out-dir is output/<date>/boot, which is what
    # collect-manifest.sh and build-release.sh walk.
    for name in u-boot.img u-boot.img.sha256; do
      sha="$(sha256sum "$OUT_DIR/$name" | cut -d' ' -f1)"
      size="$(stat -c%s "$OUT_DIR/$name")"
      printf 'boot/%s|boot_b|%s|%s|%s\n' "$name" "$sha" "$ts" "$size"
    done
  } >"$tmp"
  mkdir -p "$(dirname "$MANIFEST")"
  ( flock 9
    local keep="$tmp.keep"
    if [ -f "$MANIFEST" ]; then grep -v -E '^(boot/|#)' "$MANIFEST" >"$keep" || :; else : >"$keep"; fi
    head -2 "$tmp" >"$MANIFEST.new"
    [ -s "$keep" ] && cat "$keep" >>"$MANIFEST.new"
    tail -n +3 "$tmp" >>"$MANIFEST.new"
    mv -f "$MANIFEST.new" "$MANIFEST"
    rm -f "$keep"
  ) 9>"$MANIFEST.lock"
  rm -f "$tmp"
  log "MANIFEST: $MANIFEST"
}

pack_image() {
  stage package
  local nodtb="$OBJ_DIR/u-boot-nodtb.bin" dtb gz="$OBJ_DIR/u-boot-nodtb.bin.gz"
  [ -f "$nodtb" ] || die "missing $nodtb (is CONFIG_OF_SEPARATE enabled?)"
  dtb="$(collect_dtb)"
  gzip -9 -n -c "$nodtb" >"$gz"
  mkdir -p "$OUT_DIR"
  log "kernel: $(stat -c%s "$gz") bytes gz + dtb $(stat -c%s "$dtb") bytes, no padding (D-018)"
  # No --ramdisk: an empty segment, U-Boot has no initramfs.
  python3 "$REPO_DIR/scripts/make-bootimg.py" \
    --kernel "$gz" --dtb "$dtb" \
    --cmdline "quiet" --name "u-boot" \
    --out "$OUT_DIR/u-boot.img" >"$BUILD_DIR/pack.log" 2>&1 ||
    { cat "$BUILD_DIR/pack.log" >&2; die "make-bootimg.py failed"; }
  python3 "$REPO_DIR/scripts/make-bootimg.py" --verify --input "$OUT_DIR/u-boot.img" \
    >"$BUILD_DIR/verify.log" 2>&1 ||
    { cat "$BUILD_DIR/verify.log" >&2; die "u-boot.img failed verification"; }
  grep -qx 'verify.status = OK' "$BUILD_DIR/verify.log" || die "verify.status is not OK"
  ( cd "$OUT_DIR" && sha256sum u-boot.img >u-boot.img.sha256 )
  write_manifest
  log "u-boot.img $(stat -c%s "$OUT_DIR/u-boot.img") bytes  $(cut -d' ' -f1 "$OUT_DIR/u-boot.img.sha256")"
  log "OUT_DIR $OUT_DIR"
}

main() {
  if [ "$REBUILD" = 1 ]; then
    stage clean
    log "--rebuild: removing $OBJ_DIR"
    rm -rf -- "$OBJ_DIR"
  fi
  mkdir -p "$BUILD_DIR"
  detect_toolchain
  fetch_source
  apply_patches
  configure
  build
  pack_image
  stage done
}

main
