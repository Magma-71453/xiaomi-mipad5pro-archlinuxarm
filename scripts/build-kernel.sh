#!/usr/bin/env bash
# =============================================================================
# build-kernel.sh — 为 xiaomi-elish (SM8250) 交叉编译 postmarketOS 内核 (aarch64)
#
#   工具链: LLVM (clang/lld/llvm-*)，ARCH=arm64，OUT-OF-TREE (O=)
#   源码  : qualcomm-sm8250/linux  sm8250-<ver> 归档
#   config: pmaports main 的 config-postmarketos-qcom-sm8250.aarch64（仓库内）
#
#   幂等: 已下载/已解压/已配置则跳过；--rebuild 丢弃目标树后重编。
#   产物: <OUT>/Image.gz <OUT>/Image <OUT>/dtbs/qcom/*.dtb <OUT>/modules.tar.zst
#         <OUT>/linux-headers-<krel>.tar.zst <OUT>/config-<ver> <OUT>/SHA256SUMS
#         + <MANIFEST>（与其他模块合并）
#   中间产物全部位于 $BUILD_DIR（默认 .build/kbuild）。
# =============================================================================
set -euo pipefail
# Never emit world-writable modules/headers if invoked under a permissive umask.
umask 022

STAGE="init"
trap 'rc=$?; echo "[build-kernel] FAILED stage=${STAGE} rc=${rc}" >&2; echo "[build-kernel] see logs under ${BUILD_DIR:-?}" >&2' ERR

# ---------------------------------------------------------------- 参数/路径 --
REPO_DIR="${REPO_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# The cache tree (.build/) belongs to the checkout, not to its parent: a bare run
# in a worktree used to write into a shared <worktrees>/.build. Every other
# script already defaults here, and CI passes ROOT_DIR=$GITHUB_WORKSPACE.
ROOT_DIR="${ROOT_DIR:-$REPO_DIR}"

# elish-7.3.8 = mainline v7.3.8 + the sm8250-7.3.0 fork device delta
# (cumulative patch-7.3.8.xz on the fork tree; drivers/power/supply/qcom_smbx.c
# merged by hand, see docs/kernel-7.3.8-review.md and docs/findings/kernel.md).
# PUBLISHING PENDING: the tarball is not uploaded yet (github work deferred by
# the user). Local builds use the populated SRC_DIR or .build/dl/'s copy, whose
# bytes match KERNEL_SHA512 below.
KERNEL_TAG="${KERNEL_TAG:-elish-7.3.8}"
KERNEL_SRC_NAME="${KERNEL_SRC_NAME:-linux-$KERNEL_TAG}"
CFG_REL_NAME="${CFG_REL_NAME:-$(printf '%s' "$KERNEL_TAG" | sed -e 's/^elish-//' -e 's/^sm8250-//')}"
SRC_URL="${SRC_URL:-https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/releases/download/kernel-elish-7.3.8/linux-elish-7.3.8.tar.gz}"
KERNEL_SHA512="${KERNEL_SHA512:-3b9d89effded10222a842794a3d62a3aa47babadc95fd0fd3eb82c25e017ba8fb5efc1f3a9d8872760de2511ae3044aa8c759b89b151aa74a270fc3b54397ddf}"
V4L2LOOPBACK_VER="${V4L2LOOPBACK_VER:-0.15.4}"
V4L2LOOPBACK_URL="${V4L2LOOPBACK_URL:-https://github.com/v4l2loopback/v4l2loopback/archive/refs/tags/v${V4L2LOOPBACK_VER}.tar.gz}"
V4L2LOOPBACK_SHA256="${V4L2LOOPBACK_SHA256:-21a17702648aa6a937b88a93bd71ef9f547815ead28719cafcfcc247396643dc}"
CFG_IN="${CFG_IN:-$REPO_DIR/configs/kernel/config-postmarketos-qcom-sm8250.aarch64}"
# 相对上游 pmaports config 的本地修正，按文件名顺序合并（见 configs/kernel/fragments/）
FRAG_DIR="${FRAG_DIR:-$REPO_DIR/configs/kernel/fragments}"
# 需要打到上游源码上的本地补丁，按文件名顺序以 -p1 打（见 configs/kernel/patches/）
PATCH_DIR="${PATCH_DIR:-$REPO_DIR/configs/kernel/patches}"

DL_DIR="${DL_DIR:-$ROOT_DIR/.build/dl}"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/.build/kbuild}"
SRC_DIR="${SRC_DIR:-$BUILD_DIR/src/$KERNEL_SRC_NAME}"
OBJ_DIR="${OBJ_DIR:-$BUILD_DIR/obj}"
MODROOT="${MODROOT:-$BUILD_DIR/modinstall}"
TOOLS_DIR="${TOOLS_DIR:-$ROOT_DIR/.build/tools}"
OUT_DIR="${OUT_DIR:-$REPO_DIR/output/${OUTPUT_DATE:-$(date +%Y%m%d)}/kernel}"
MANIFEST="${MANIFEST:-$(dirname "$OUT_DIR")/MANIFEST.kernel}"
LOG_FILE="${LOG_FILE:-$BUILD_DIR/build.log}"
JOBS="${JOBS:-16}"
ARCH="${ARCH:-arm64}"
DTB_VARIANTS=(csot boe csot-fpc boe-fpc)
# Tune for the Cortex-A77 performance cluster; the ISA baseline comes from the
# kernel config (in-kernel -mcpu flags), so this stays portable to the A55s.
ELISH_KCFLAGS="${ELISH_KCFLAGS:--mtune=cortex-a77}"
HEADERS_SYSROOT="${HEADERS_SYSROOT:-$ROOT_DIR/.build/aarch64-chroot}"

TARBALL="$DL_DIR/$KERNEL_SRC_NAME.tar.gz"
REBUILD=0
FORCE_FETCH=0
HEADERS_ONLY=0
KREL=""
# aarch64 GCC version dir used to rebuild the exported Kbuild helpers on a cross
# host; empty on a native aarch64 host, where the build's own helpers are target
# executables already.
HEADERS_GCC_DIR=""

usage() { cat <<'EOF'
用法: build-kernel.sh [--rebuild] [--fetch] [--headers-only] [--help]
  --headers-only  复用已编译的 $SRC_DIR / $OBJ_DIR，仅导出头文件并更新产物清单
  --rebuild  删除目标树 $OBJ_DIR / $MODROOT 与 build.log 后完整重编（源码保留）
  --fetch    强制重新下载源码归档
环境变量覆盖: ROOT_DIR REPO_DIR DL_DIR BUILD_DIR SRC_DIR OBJ_DIR MODROOT TOOLS_DIR
             OUT_DIR MANIFEST JOBS ARCH KERNEL_TAG SRC_URL KERNEL_SHA512 CFG_IN FRAG_DIR PATCH_DIR
             KERNEL_W
  ELISH_KCFLAGS    extra compiler flags passed as KCFLAGS to the kernel build
                   (default: -mtune=cortex-a77)
  KERNEL_W=1       build with W=1 (wider warning coverage; pair with
                   scripts/check-kernel-quality.sh --w1-log on the build log)
  HEADERS_SYSROOT  aarch64 GCC sysroot used to rebuild the Kbuild helpers linux-elish-headers
                   ships (default: .build/aarch64-chroot; required on an x86_64 host)
EOF
}

for arg in "$@"; do
  case "$arg" in
    --rebuild) REBUILD=1 ;;
    --fetch)   FORCE_FETCH=1 ;;
    --headers-only) HEADERS_ONLY=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "[build-kernel] unknown arg: $arg" >&2; usage; exit 2 ;;
  esac
done

log()  { printf '[build-kernel] %s\n' "$*"; }
die()  { printf '[build-kernel] ERROR: %s\n' "$*" >&2; exit 1; }
stage(){ STAGE="$1"; log "==== stage: $1 ===="; }

# --------------------------------------------------------------- 依赖工具链 --
# Require host-native tools: an Arch x86_64 package cannot fix an Ubuntu arm64 runner.
prepare_tools() {
  stage tools
  export PATH="$TOOLS_DIR/usr/bin:$PATH"
  for t in bc clang ld.lld llvm-ar llvm-nm llvm-objcopy pahole flex bison make python3 perl; do
    command -v "$t" >/dev/null 2>&1 || die "missing native build tool: $t (see docs/rebuild.md)"
  done
  log "bc=$(command -v bc) dtc=$(command -v dtc || echo none)"
}

# The linux-elish-headers package ships Kbuild helpers that run on the device, so
# a cross host has to rebuild them for aarch64. Check the sysroot up front: the
# previous fallback exported host executables and the failure only appeared on
# the device's first out-of-tree module build.
find_headers_gcc_dir() {
  local d
  for d in "$HEADERS_SYSROOT"/usr/lib/gcc/aarch64-*/*; do
    [ -f "$d/crtbeginT.o" ] && { printf '%s\n' "$d"; return 0; }
  done
  return 1
}

prepare_headers_tools() {
  case "$(uname -m)" in aarch64|arm64) return 0 ;; esac
  HEADERS_GCC_DIR=$(find_headers_gcc_dir) || HEADERS_GCC_DIR=""
  [ -n "$HEADERS_GCC_DIR" ] ||
    die "no aarch64 GCC sysroot under $HEADERS_SYSROOT (need usr/lib/gcc/aarch64-*/<ver>/crtbeginT.o) to build the aarch64 Kbuild helpers that linux-elish-headers ships; build the chroot described in docs/rebuild.md or set HEADERS_SYSROOT"
  log "headers helpers: aarch64 GCC sysroot $HEADERS_GCC_DIR"
}

# ------------------------------------------------------------------ 源码获取 --
verify_tarball() { # $1=文件
  [ -f "$1" ] || return 1
  local got; got="$(sha512sum "$1" | cut -d' ' -f1)"
  [ "$got" = "$KERNEL_SHA512" ]
}

fetch_source() {
  stage fetch
  mkdir -p "$DL_DIR"
  if [ "$FORCE_FETCH" = 0 ] && [ -f "$SRC_DIR/Makefile" ]; then
    # An extracted tree is what actually gets compiled, and upstream drops old
    # tag archives: without this a rebuild dies on a 404 for a tree that is
    # already on disk.
    log "source tree cached, skipping tarball: $SRC_DIR"
    return 0
  fi
  if [ "$FORCE_FETCH" = 0 ] && verify_tarball "$TARBALL"; then
    log "tarball cached & sha512 ok: $(stat -c%s "$TARBALL") bytes"
    return 0
  fi
  log "download $SRC_URL"
  curl -fL --retry 3 --retry-delay 5 -C - -o "$TARBALL" "$SRC_URL" || die "download failed"
  verify_tarball "$TARBALL" || die "sha512 mismatch for $TARBALL"
  log "tarball sha512 ok: $(stat -c%s "$TARBALL") bytes"
}

extract_source() { # $1=1: 解压时把 mtime 设为当前时间（补丁集变化后强制全量重编）
  local touch_opt=()
  [ "${1:-0}" = 1 ] && touch_opt=(-m)
  stage extract
  if [ -f "$SRC_DIR/Makefile" ]; then
    log "source tree cached: $SRC_DIR"
  else
    mkdir -p "$(dirname "$SRC_DIR")"
    log "extract -> $(dirname "$SRC_DIR")"
    tar -xzf "$TARBALL" -C "$(dirname "$SRC_DIR")" --no-same-owner "${touch_opt[@]}" || die "extract failed"
    if [ ! -d "$SRC_DIR" ] && [ -d "$(dirname "$SRC_DIR")/$KERNEL_SRC_NAME" ]; then
      mv "$(dirname "$SRC_DIR")/$KERNEL_SRC_NAME" "$SRC_DIR"
    fi
    [ -f "$SRC_DIR/Makefile" ] || die "unexpected archive layout under $(dirname "$SRC_DIR")"
    : >"$SRC_DIR/.elish-pristine"
  fi
  local v; v="$(grep -m1 '^VERSION' "$SRC_DIR/Makefile")"
  log "Makefile $v"
}

# ------------------------------------------------------------------- 补丁 ----
# 把 $PATCH_DIR/*.patch 按文件名顺序 -p1 打到源码树（cwd = SRC_DIR）。
# 幂等：源码树是缓存的（extract_source 只在缺失时解压），所以先做一次"反向 dry-run"
# 判断补丁是否已打过——打过就跳过，否则第二次运行会撞 "previously applied"。
#
# 缓存的源码树记录补丁集摘要（$SRC_DIR/.elish-patchset）。补丁内容或文件集合变化后
# 不能在旧树上增量打（修改过的补丁反向 dry-run 不再匹配），此时从已校验的归档重新
# 解压干净树再整套重打；没有摘要的旧缓存树在打补丁失败时同样回退到重新解压。
patchset_digest() { # $@=补丁文件
  local p
  for p in "$@"; do
    printf '%s %s\n' "$(basename "$p")" "$(sha256sum <"$p" | cut -d' ' -f1)"
  done | sha256sum | cut -d' ' -f1
}

refresh_pristine_source() {
  log "re-extract pristine source: $SRC_DIR"
  if ! verify_tarball "$TARBALL"; then
    log "download $SRC_URL"
    curl -fL --retry 3 --retry-delay 5 -o "$TARBALL" "$SRC_URL" \
      || die "patch set changed but $TARBALL is missing and cannot be downloaded"
    verify_tarball "$TARBALL" || die "sha512 mismatch for $TARBALL"
  fi
  rm -rf -- "$SRC_DIR"
  extract_source 1
  stage patches
}

apply_patch_files() { # $@=补丁文件；失败返回非零，不 die
  local p applied=0 skipped=0
  for p in "$@"; do
    # --fuzz=0 on both the probe and the apply: patch(1) otherwise accepts a hunk
    # that "fits" two lines away, which is how B-168 silently moved the TDM code
    # into PRIMARY_TDM_RX_0. A hunk that needs fuzz does not belong here.
    if patch -p1 -d "$SRC_DIR" --forward --dry-run --reverse --fuzz=0 --silent <"$p" >/dev/null 2>&1; then
      log "already applied: $(basename "$p")"
      skipped=$((skipped + 1))
      continue
    fi
    log "apply: $(basename "$p")"
    if ! patch -p1 -d "$SRC_DIR" --forward --batch --fuzz=0 --silent <"$p"; then
      log "patch failed: $p（被拒的 hunk 见 $SRC_DIR 下的 *.rej）"
      return 1
    fi
    applied=$((applied + 1))
  done
  log "patches: applied=$applied already-present=$skipped"
}

# One definition of "the tree carries the patch set": scripts/check-kernel-patches.sh
# reverses the whole series on a copy of the files it touches. It is shared with the
# host tests and build-release.sh, so local and CI agree on what counted.
verify_patchset() { # $1=tree $2=record file (optional)
  local args=(--patches "$PATCH_DIR" --tree "$1" --quiet)
  [ -z "${2:-}" ] || args+=(--record "$2")
  bash "$REPO_DIR/scripts/check-kernel-patches.sh" "${args[@]}"
}

apply_and_verify_patchset() {
  local files=("$@")
  if ! apply_patch_files "${files[@]}"; then
    [ -f "$SRC_DIR/.elish-pristine" ] && die "patches do not apply to a pristine tree"
    refresh_pristine_source
    apply_patch_files "${files[@]}" || die "patches do not apply to a pristine tree"
  fi
  verify_patchset "$SRC_DIR" "$OBJ_DIR/elish-patchset" \
    || die "the patched tree does not contain the complete patch set (see above)"
}

apply_patches() {
  stage patches
  local files=("$PATCH_DIR"/*.patch) want stamp="$SRC_DIR/.elish-patchset"
  want=$(patchset_digest "${files[@]}")
  # A stamp file only records what a previous run *believed*. Verify it: a cached
  # tree can be half-patched (interrupted apply, manual edit, fuzzy hunk) and still
  # carry a matching stamp, and then a release would claim patches that are not in
  # the image. When verification fails the tree is re-extracted rather than patched
  # on top, because the mismatch makes the tree's state unknown.
  if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$want" ] && verify_patchset "$SRC_DIR" "$OBJ_DIR/elish-patchset"; then
    log "patch set unchanged and verified: $want"
  else
    if [ -f "$stamp" ]; then
      log "cached tree does not carry the current patch set ($(cat "$stamp") -> $want); re-extracting"
      refresh_pristine_source
    fi
    apply_and_verify_patchset "${files[@]}"
  fi
  printf '%s\n' "$want" >"$stamp"
  rm -f -- "$SRC_DIR/.elish-pristine"
  # The speaker dai-link uses TERTIARY_TDM_RX_0 (q6afe id 56). PRIMARY_TDM_RX_0
  # has an identical codec loop, so a fuzzy apply can drop the RX-slot channel
  # map, the CS35L41 PLL reference clock (B-176) or the whole codec loop into the
  # wrong branch: that compiles fine, leaves every amplifier on its power-on
  # default and the speakers silent. Verify the placement of the whole set
  # instead of trusting the hunk offsets.
  if [ -f "$SRC_DIR/sound/soc/qcom/sm8250.c" ]; then
    awk '
      /case TERTIARY_TDM_RX_0:/ { inside = 1; next }
      inside && /^\tcase [A-Z]/ { inside = 0 }
      inside && /for_each_rtd_codec_dais\(rtd/ { loops++ }
      inside && /snd_soc_dai_set_channel_map\(codec_dai/ { cmap = 1 }
      inside && /snd_soc_component_set_sysclk\(codec_dai->component/ { clk = 1 }
      END { exit((loops == 1 && cmap && clk) ? 0 : 1) }
    ' "$SRC_DIR/sound/soc/qcom/sm8250.c" ||
      die "TERTIARY_TDM_RX_0 must hold exactly one codec loop with the RX-slot channel map and the CS35L41 component sysclk; TDM RX-slot setup is misplaced or duplicated (elish speakers)"
    # The compiled default has to match the values verified on the device
    # (B-034/B-059/B-221: rx_mask=0x03 enables TDM slots 0/1, so left=0,
    # right=1; side comes from the DT sound-name-prefix L/R).
    # configs/rootfs/etc/modprobe.d/50-snd-soc-sm8250.conf repeats them.
    grep -q '^static int right_slot = 1;$' "$SRC_DIR/sound/soc/qcom/sm8250.c" ||
      die "right_slot default is not 1 in sm8250.c (elish right-hand amplifiers)"
    grep -q "prefix\[1\] == 'L'" "$SRC_DIR/sound/soc/qcom/sm8250.c" ||
      die "sm8250.c does not select the speaker side from the DT sound-name-prefix (elish left/right groups)"
    ! grep -q 'sm8250_amp_addr' "$SRC_DIR/sound/soc/qcom/sm8250.c" ||
      die "broken sm8250_amp_addr I2C parser is back in sm8250.c"
  fi
  if [ -f "$SRC_DIR/drivers/gpu/drm/msm/disp/dpu1/dpu_crtc.c" ]; then
    ! grep -q 'hdr: no atomic state' "$SRC_DIR/drivers/gpu/drm/msm/disp/dpu1/dpu_crtc.c" ||
      die "per-frame 'hdr: no atomic state' dev_info is still present in dpu_crtc.c (bug.md B-171)"
  fi
  if [ -f "$SRC_DIR/drivers/gpu/drm/panel/panel-novatek-nt36523.c" ]; then
    awk '
      /elish_boe_modes\[\]/ { mode = "boe" }
      /elish_csot_modes\[\]/ { mode = "csot" }
      mode && /\.clock = DIV_ROUND_UP\(.*120, 1000\)/ { ok[mode] = 1; mode = "" }
      END { exit((ok["boe"] && ok["csot"]) ? 0 : 1) }
    ' "$SRC_DIR/drivers/gpu/drm/panel/panel-novatek-nt36523.c" ||
      die "elish panel modes are not using DIV_ROUND_UP(..., 1000) for 120 Hz clock (bug.md B-171)"
  fi
  if [ -f "$SRC_DIR/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi" ]; then
    awk '
      function delta(s,    o, c) {
        o = gsub(/\{/, "{", s)
        c = gsub(/\}/, "}", s)
        return o - c
      }
      {
        d = delta($0)
        if (!cam_depth && /^[[:space:]]*camera_wide: camera@10[[:space:]]*\{/) {
          cam_depth = d
          next
        }
        if (cam_depth > 0) {
          if (cam_depth == 1 && /^[[:space:]]*flash-leds = <&rear_flash>;/)
            has_link = 1
          cam_depth += d
          if (cam_depth < 0) cam_depth = 0
        }
        if (!flash_depth && /^[[:space:]]*&pm8150l_flash[[:space:]]*\{/) {
          flash_depth = d
          next
        }
        if (flash_depth > 0) {
          if (flash_depth == 1 && /^[[:space:]]*rear_flash: led-0[[:space:]]*\{/)
            has_led = 1
          flash_depth += d
          if (flash_depth < 0) flash_depth = 0
        }
      }
      END { exit((has_link && has_led) ? 0 : 1) }
    ' "$SRC_DIR/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi" ||
      die "camera_wide is missing flash-leds = <&rear_flash> or pm8150l_flash is missing rear_flash label (patch 0010, bug.md B-203)"
  fi
  if [ -f "$SRC_DIR/drivers/media/i2c/ov13b10.c" ]; then
    awk '
      /^static int ov13b10_get_selection\(/ { has_fn = 1 }
      /^static const struct v4l2_subdev_pad_ops ov13b10_pad_ops[[:space:]]*=/ { in_ops = 1; next }
      in_ops && /^\};/ { in_ops = 0 }
      in_ops && /^[[:space:]]*\.get_selection = ov13b10_get_selection,/ { has_op = 1 }
      END { exit((has_fn && has_op) ? 0 : 1) }
    ' "$SRC_DIR/drivers/media/i2c/ov13b10.c" ||
      die "ov13b10.c is missing ov13b10_get_selection implementation or pad_ops wiring (patch 0011, bug.md B-202)"
  fi
  if [ -f "$SRC_DIR/drivers/media/i2c/ov8856.c" ]; then
    awk '
      /^static int ov8856_get_selection\(/ { has_fn = 1 }
      /^static const struct v4l2_subdev_pad_ops ov8856_pad_ops[[:space:]]*=/ { in_ops = 1; next }
      in_ops && /^\};/ { in_ops = 0 }
      in_ops && /^[[:space:]]*\.get_selection = ov8856_get_selection,/ { has_op = 1 }
      END { exit((has_fn && has_op) ? 0 : 1) }
    ' "$SRC_DIR/drivers/media/i2c/ov8856.c" ||
      die "ov8856.c is missing ov8856_get_selection implementation or pad_ops wiring (patch 0011, bug.md B-202)"
  fi
  if [ -f "$SRC_DIR/sound/soc/codecs/cs35l41.c" ]; then
    grep -q 'static bool no_hibernate = true;' "$SRC_DIR/sound/soc/codecs/cs35l41.c" ||
      die "cs35l41.c is missing the runtime-hibernate bypass (patch 0018, speaker wake fix)"
    grep -q 'cs35l41_pup_diag' "$SRC_DIR/sound/soc/codecs/cs35l41.c" ||
      die "cs35l41.c is missing the PUP timeout diagnostics (patch 0017, speaker bring-up)"
    grep -q 'params_physical_width(params)' "$SRC_DIR/sound/soc/codecs/cs35l41.c" ||
      die "cs35l41.c does not derive the ASP width from params_physical_width (patch 0020)"
  fi
  if [ -f "$SRC_DIR/sound/soc/qcom/qdsp6/q6asm-dai.c" ]; then
    grep -q 'SNDRV_PCM_FORMAT_S32_LE' "$SRC_DIR/sound/soc/qcom/qdsp6/q6asm-dai.c" ||
      die "q6asm-dai.c is missing the S32_LE FE format exposure (patch 0021, speaker PCM path)"
  fi
  if [ -f "$SRC_DIR/sound/soc/qcom/sm8250.c" ]; then
    grep -q 'snd_mask_set_format(fmt, SNDRV_PCM_FORMAT_S24_LE)' "$SRC_DIR/sound/soc/qcom/sm8250.c" ||
      die "sm8250.c is missing the S32_LE -> S24_LE BE fixup (patch 0021, CS35L41 TDM)"
  fi
  if [ -f "$SRC_DIR/drivers/tee/qseecom/core.c" ]; then
    local qsee_file
    for qsee_file in drivers/tee/qseecom/core.c drivers/misc/fpc_qsee_hw.c \
                     drivers/input/misc/goodix_fp_spi.c; do
      [ -f "$SRC_DIR/$qsee_file" ] ||
        die "missing fingerprint kernel file: $qsee_file (patches 0022-0025)"
    done
    grep -q 'compatible = "goodix,gf3626"' \
      "$SRC_DIR/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi" ||
      die "elish DTSI is missing the Goodix GF3626 fingerprint node (patch 0023)"
    grep -q 'sm8250-xiaomi-elish-csot-fpc.dtb' \
      "$SRC_DIR/arch/arm64/boot/dts/qcom/Makefile" ||
      die "qcom DTS Makefile is missing the FPC panel DTBs (patch 0025)"
    grep -q 'interrupts = <23 IRQ_TYPE_EDGE_BOTH>;' \
      "$SRC_DIR/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-fpc.dtsi" ||
      die "FPC DTS must use IRQ_TYPE_EDGE_BOTH so finger lift is not missed (B-212)"
  fi
  if [ -f "$SRC_DIR/drivers/misc/airoha_gps.c" ]; then
    grep -q 'airoha,ag3335-gps' "$SRC_DIR/drivers/misc/airoha_gps.c" ||
      die "airoha_gps.c is missing the airoha,ag3335-gps match (patch 0026)"
    grep -q 'uart5: serial@994000' \
      "$SRC_DIR/arch/arm64/boot/dts/qcom/sm8250.dtsi" ||
      die "sm8250.dtsi is missing the uart5 node at 0x994000 (patch 0027)"
    grep -q 'qup_uart5_default' \
      "$SRC_DIR/arch/arm64/boot/dts/qcom/sm8250.dtsi" ||
      die "sm8250.dtsi is missing qup_uart5_default pinctrl (patch 0027)"
    grep -q 'serial1 = &uart5;' \
      "$SRC_DIR/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi" ||
      die "elish DTSI is missing serial1 = &uart5 for ttyHS1 (patch 0027)"
    grep -q 'ldo-gpios = <&tlmm 46 GPIO_ACTIVE_HIGH>;' \
      "$SRC_DIR/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi" ||
      die "elish DTSI is missing the Airoha GPS LDO GPIO46 (patch 0027)"
    grep -q 'enable-gpios = <&tlmm 158 GPIO_ACTIVE_HIGH>;' \
      "$SRC_DIR/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi" ||
      die "elish DTSI is missing the Airoha GPS enable GPIO158 (patch 0027)"
    grep -q 'gps_clk_default: gps-clk-default-state' \
      "$SRC_DIR/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi" ||
      die "elish DTSI is missing the PM8150 GPIO3 GNSS clock pinctrl (patch 0027)"
    grep -q 'pinctrl-0 = <&gps_clk_default>;' \
      "$SRC_DIR/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi" ||
      die "elish airoha-gps node is missing pinctrl-0 gps_clk_default (patch 0027)"
  fi
}

# ------------------------------------------------------------------- 配置 ----
configure() {
  stage configure
  [ -f "$CFG_IN" ] || die "config not found: $CFG_IN"
  mkdir -p "$OBJ_DIR"
  local stamp="$OBJ_DIR/.config-stamp" frags=() newer=""
  if [ -d "$FRAG_DIR" ]; then
    shopt -s nullglob; frags=("$FRAG_DIR"/*.config); shopt -u nullglob
  fi
  if [ -f "$stamp" ] && [ -d "$FRAG_DIR" ]; then
    newer="$(find "$FRAG_DIR" -name '*.config' -newer "$stamp" -print -quit 2>/dev/null || true)"
  fi
  if [ "$REBUILD" = 0 ] && [ -f "$stamp" ] && [ -f "$OBJ_DIR/.config" ] \
     && [ "$stamp" -nt "$CFG_IN" ] && [ "$stamp" -nt "$SRC_DIR/Makefile" ] && [ -z "$newer" ]; then
    log "config cached ($(grep -c '=y$' "$OBJ_DIR/.config") =y symbols)"
    return 0
  fi
  # 基准 config + 片段合并：merge_config.sh -m 只合并不跑 make，随后统一 olddefconfig 解析依赖
  log "merge fragments: ${frags[*]:-<none>}"
  ( cd "$OBJ_DIR" && KCONFIG_CONFIG="$OBJ_DIR/.config" \
      "$SRC_DIR/scripts/kconfig/merge_config.sh" -m -O "$OBJ_DIR" \
      "$CFG_IN" "${frags[@]}" ) 2>&1 | tee "$BUILD_DIR/config-merge.log" | tail -20
  make -C "$SRC_DIR" O="$OBJ_DIR" ARCH="$ARCH" LLVM=1 olddefconfig \
    2>&1 | tee "$BUILD_DIR/config.log" | tail -5
  [ -f "$OBJ_DIR/.config" ] || die "olddefconfig produced no .config"
  # olddefconfig silently drops a fragment symbol whose dependency is unmet, so
  # assert every resolved requirement here (Landlock for the pacman sandbox,
  # DEVFREQ_THERMAL for the GPU cooling device, see configs/kernel/config-requirements).
  bash "$REPO_DIR/scripts/check-kernel-config.sh" --config "$OBJ_DIR/.config" \
    --requirements "$REPO_DIR/configs/kernel/config-requirements" \
    || die "kernel config requirements failed ($REPO_DIR/configs/kernel/config-requirements)"
  grep -qx 'CONFIG_SERIAL_QCOM_GENI_UART_PORTS=8' "$OBJ_DIR/.config" \
    || die "CONFIG_SERIAL_QCOM_GENI_UART_PORTS=8 missing (uart5/ttyHS1 needs GENI UART slots)"
  touch "$stamp"
  log "config ready: $(grep -c '=y$' "$OBJ_DIR/.config") =y symbols"
}

# ------------------------------------------------------------------- 构建 ----
BUILD_SECONDS=0
count_warnings() { grep -c 'warning:' "$LOG_FILE" 2>/dev/null || true; }

build_kernel() {
  stage build
  mkdir -p "$BUILD_DIR"
  # 保留上一轮日志：空跑（make 无实际工作）不应抹掉上一次全量编译的告警证据
  if [ -s "$LOG_FILE" ]; then mv -f "$LOG_FILE" "$LOG_FILE.prev"; fi
  : > "$LOG_FILE"
  local t0 t1 rc
  # KERNEL_W=1 turns on the kernel's wider warning coverage (W=1); the build log
  # is then checked by scripts/check-kernel-quality.sh --w1-log. It is opt-in:
  # W=1 rebuilds every object whose command line changes.
  local w_flags=()
  [ "${KERNEL_W:-0}" = 1 ] && w_flags=(W=1)
  t0="$(date +%s)"
  set +e
  make -C "$SRC_DIR" O="$OBJ_DIR" ARCH="$ARCH" LLVM=1 -j"$JOBS" "${w_flags[@]}" \
    KCFLAGS="$ELISH_KCFLAGS" \
    Image.gz dtbs modules 2>&1 | tee "$LOG_FILE"
  rc="${PIPESTATUS[0]}"
  set -e
  t1="$(date +%s)"
  BUILD_SECONDS=$(( t1 - t0 ))
  [ "$rc" -eq 0 ] || die "make failed (rc=$rc) after ${BUILD_SECONDS}s; see $LOG_FILE"
  log "build ok in ${BUILD_SECONDS}s, warnings=$(count_warnings)"
}

# ------------------------------------------------------------- 模块安装/打包 --
install_modules() {
  stage modules_install
  KREL="$(make -s -C "$SRC_DIR" O="$OBJ_DIR" ARCH="$ARCH" LLVM=1 kernelrelease)"
  [ -n "$KREL" ] || die "kernelrelease empty"
  log "kernelrelease=$KREL"
  rm -rf "$MODROOT"; mkdir -p "$MODROOT"
  make -C "$SRC_DIR" O="$OBJ_DIR" ARCH="$ARCH" LLVM=1 \
       INSTALL_MOD_PATH="$MODROOT" INSTALL_MOD_STRIP=1 modules_install \
       >>"$LOG_FILE" 2>&1 || die "modules_install failed"
  build_v4l2loopback_module
  find "$MODROOT/lib/modules" -maxdepth 2 \( -name build -o -name source \) -exec rm -f {} + 2>/dev/null || true
  mkdir -p "$OUT_DIR"
  tar -C "$MODROOT" --zstd --owner=0 --group=0 -cf "$OUT_DIR/modules.tar.zst" lib/modules \
    || die "modules tar failed"
  log "modules: $(find "$MODROOT/lib/modules" -name '*.ko*' | wc -l) module files ($(grep -qx 'CONFIG_MODULE_COMPRESS=y' "$OBJ_DIR/.config" && echo '.ko.zst' || echo '.ko')), tar=$(stat -c%s "$OUT_DIR/modules.tar.zst") bytes"
}

build_v4l2loopback_module() {
  local tb="$DL_DIR/v4l2loopback-${V4L2LOOPBACK_VER}.tar.gz"
  local work="$BUILD_DIR/v4l2loopback"
  local src="$work/v4l2loopback-${V4L2LOOPBACK_VER}"
  mkdir -p "$DL_DIR"
  if ! { [ -f "$tb" ] && [ "$(sha256sum "$tb" | cut -d' ' -f1)" = "$V4L2LOOPBACK_SHA256" ]; }; then
    log "download v4l2loopback ${V4L2LOOPBACK_VER}"
    curl -fL --retry 3 --retry-delay 5 -o "$tb" "$V4L2LOOPBACK_URL" || die "v4l2loopback download failed"
  fi
  [ "$(sha256sum "$tb" | cut -d' ' -f1)" = "$V4L2LOOPBACK_SHA256" ] || die "v4l2loopback sha256 mismatch"
  rm -rf -- "$work"
  mkdir -p "$work"
  tar -xzf "$tb" -C "$work" --no-same-owner || die "v4l2loopback extract failed"
  log "build external module: v4l2loopback ${V4L2LOOPBACK_VER}"
  make -C "$OBJ_DIR" M="$src" ARCH="$ARCH" LLVM=1 -j"$JOBS" modules >>"$LOG_FILE" 2>&1 \
    || die "v4l2loopback build failed (see $LOG_FILE)"
  make -C "$OBJ_DIR" M="$src" ARCH="$ARCH" LLVM=1 \
       INSTALL_MOD_PATH="$MODROOT" INSTALL_MOD_STRIP=1 modules_install >>"$LOG_FILE" 2>&1 \
    || die "v4l2loopback modules_install failed"
  depmod -b "$MODROOT" "$KREL" || die "depmod failed after installing v4l2loopback"
  local ko
  ko="$(find "$MODROOT/lib/modules/$KREL" -name 'v4l2loopback.ko*' | head -1)"
  [ -n "$ko" ] || die "v4l2loopback.ko missing after modules_install"
  log "v4l2loopback installed: ${ko#"$MODROOT"/}"
}

install_headers_tools() {
  local headers=$1
  local -a cc
  if [ -n "$HEADERS_GCC_DIR" ]; then
    cc=(clang --target=aarch64-linux-gnu --sysroot="$HEADERS_SYSROOT" --gcc-install-dir="$HEADERS_GCC_DIR"
        -fuse-ld=lld -static -O2 -I"$headers/scripts/include")
    "${cc[@]}" "$headers/scripts/basic/fixdep.c" -o "$headers/scripts/basic/fixdep"
    "${cc[@]}" "$headers/scripts/mod/"{modpost,file2alias,sumversion,symsearch}.c -o "$headers/scripts/mod/modpost"
    if [ -f "$headers/scripts/genksyms/genksyms" ]; then
      "${cc[@]}" -I"$OBJ_DIR/scripts/genksyms" -I"$headers/scripts/genksyms" \
        "$headers/scripts/genksyms/genksyms.c" "$OBJ_DIR/scripts/genksyms/"{parse.tab,lex.lex}.c \
        -o "$headers/scripts/genksyms/genksyms"
    fi
    log "aarch64 Kbuild helpers rebuilt with $HEADERS_GCC_DIR"
  else
    log "native aarch64 host: Kbuild helpers are target executables"
  fi
  # The helpers execute on the device, never on the build host: an x86_64 copy
  # installs happily and only the first `make modules` on the device fails.
  # Same gate as build-kernel-pkg.sh and the rootfs install stage.
  bash "$REPO_DIR/scripts/check-kernel-headers.sh" --root "$staging" --krel "$KREL" --quiet \
    || die "exported headers are not usable on the device (see the check above)"
}

export_headers() (
  stage headers_install
  local staging headers f name="linux-headers-$KREL"
  for f in .config Module.symvers include/config/kernel.release scripts/module.lds; do
    [ -s "$OBJ_DIR/$f" ] || die "missing prepared kernel artifact: $OBJ_DIR/$f"
  done
  mkdir -p "$OUT_DIR"
  staging=$(mktemp -d "$OUT_DIR/.headers.XXXXXX")
  trap 'rm -rf -- "$staging"' EXIT
  headers=$staging/usr/src/$name
  mkdir -p "$headers/arch/arm64" "$staging/usr/lib/modules/$KREL"
  log "make ARCH=arm64 LLVM=1 O=$OBJ_DIR headers_install"
  make -C "$SRC_DIR" O="$OBJ_DIR" ARCH=arm64 LLVM=1 \
    INSTALL_HDR_PATH="$(realpath "$staging")/usr" headers_install

  # Use the source Makefile: the generated object-tree Makefile points back to the build host.
  cp -a "$SRC_DIR/Makefile" "$SRC_DIR/include" "$SRC_DIR/scripts" "$headers/"
  cp -a "$SRC_DIR/arch/arm64/Makefile" "$SRC_DIR/arch/arm64/include" "$headers/arch/arm64/"
  cp -a "$OBJ_DIR/.config" "$OBJ_DIR/Module.symvers" "$headers/"
  cp -a "$OBJ_DIR/include/generated" "$OBJ_DIR/include/config" "$headers/include/"
  cp -a "$OBJ_DIR/arch/arm64/include/generated" "$headers/arch/arm64/include/"
  cp -a "$OBJ_DIR/scripts/module.lds" "$headers/scripts/"
  for f in basic/fixdep mod/modpost mod/elfconfig.h mod/devicetable-offsets.h genksyms/genksyms; do
    if [ -f "$OBJ_DIR/scripts/$f" ]; then
      cp -a "$OBJ_DIR/scripts/$f" "$headers/scripts/$f"
    fi
  done
  install -m0644 "$staging/usr/include/linux/version.h" "$headers/include/linux/version.h"
  install_headers_tools "$headers"

  ln -s "../../../src/$name" "$staging/usr/lib/modules/$KREL/build"
  ln -s "../../../src/$name" "$staging/usr/lib/modules/$KREL/source"
  tar -C "$staging" --zstd --owner=0 --group=0 -cf "$staging/$name.tar.zst" usr/src usr/lib
  if [ -d "$OUT_DIR/headers" ]; then
    rm -rf -- "$(realpath "$OUT_DIR")/headers"
  fi
  mkdir -p "$OUT_DIR/headers"
  mv -- "$staging/usr" "$OUT_DIR/headers/"
  mv -f -- "$staging/$name.tar.zst" "$OUT_DIR/"
  log "headers: $OUT_DIR/headers/usr/src/$name; $name.tar.zst ($(stat -c%s "$OUT_DIR/$name.tar.zst") bytes)"
)

# --------------------------------------------------------------- 产物收集 ----
collect() {
  stage collect
  local img="$OBJ_DIR/arch/arm64/boot/Image.gz"
  local raw="$OBJ_DIR/arch/arm64/boot/Image"
  local v f
  local -a dtbs=()
  for f in "$img" "$raw"; do [ -f "$f" ] || die "missing artifact: $f"; done
  for v in "${DTB_VARIANTS[@]}"; do
    f="$OBJ_DIR/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-$v.dtb"
    [ -f "$f" ] || die "missing artifact: $f"
    dtbs+=("$f")
  done
  mkdir -p "$OUT_DIR/dtbs/qcom"
  install -m0644 "$img"   "$OUT_DIR/Image.gz"
  # The uncompressed Image is the EFI-stub payload the linux-elish package ships
  # as /usr/lib/modules/<krel>/vmlinuz; it is not the same bytes as Image.gz.
  install -m0644 "$raw"   "$OUT_DIR/Image"
  for i in "${!DTB_VARIANTS[@]}"; do
    install -m0644 "${dtbs[$i]}" "$OUT_DIR/dtbs/qcom/sm8250-xiaomi-elish-${DTB_VARIANTS[$i]}.dtb"
  done
  install -m0644 "$OBJ_DIR/.config" "$OUT_DIR/config-$CFG_REL_NAME"
  # Provenance for the delivered binaries: the patch set that was really applied
  # to this build (check-kernel-patches.sh --record). build-release.sh and CI can
  # compare it with configs/kernel/patches before reusing cached artifacts.
  install -m0644 "$OBJ_DIR/elish-patchset" "$OUT_DIR/elish-patchset"
  write_checksums
}

write_checksums() {
  local files=(Image.gz Image dtbs/qcom/sm8250-xiaomi-elish-boe.dtb
               dtbs/qcom/sm8250-xiaomi-elish-csot.dtb
               dtbs/qcom/sm8250-xiaomi-elish-boe-fpc.dtb
               dtbs/qcom/sm8250-xiaomi-elish-csot-fpc.dtb modules.tar.zst
               "linux-headers-$KREL.tar.zst" "config-$CFG_REL_NAME")
  [ -f "$OUT_DIR/elish-patchset" ] && files+=(elish-patchset)
  ( cd "$OUT_DIR" && sha256sum "${files[@]}" > SHA256SUMS )
  log "SHA256SUMS written"
}

# --------------------------------------------------------------- MANIFEST ----
# 与其他模块共写同一 MANIFEST.kernel：仅替换 kernel/ 前缀行，保留其它模块行；flock 串行化。
write_manifest() {
  stage manifest
  local ts sha size tmp entry name part
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  tmp="$(mktemp "$OUT_DIR/.manifest.XXXXXX")"
  local entries=("Image.gz:embedded"
                 "Image:embedded"
                 "dtbs/qcom/sm8250-xiaomi-elish-boe.dtb:embedded"
                 "dtbs/qcom/sm8250-xiaomi-elish-csot.dtb:embedded"
                 "dtbs/qcom/sm8250-xiaomi-elish-boe-fpc.dtb:embedded"
                 "dtbs/qcom/sm8250-xiaomi-elish-csot-fpc.dtb:embedded"
                 "modules.tar.zst:embedded"
                 "linux-headers-$KREL.tar.zst:-"
                 "config-$CFG_REL_NAME:-")
  [ -f "$OUT_DIR/elish-patchset" ] && entries+=("elish-patchset:-")
  {
    printf '# MANIFEST.kernel — 可刷入产物清单 | 字段: 路径|目标分区|SHA256|构建时间(UTC)|大小(字节)\n'
    printf '# 生成: scripts/build-kernel.sh (module=kernel)  kernel=%s\n' "$CFG_REL_NAME"
    # SHA256SUMS is deliberately NOT listed: scripts/build-kernel-pkg.sh appends
    # the two pacman packages to that same file afterwards, so a digest recorded
    # here would be false by the time collect-manifest.sh cross-checks it. The
    # aggregate output/<date>/SHA256SUMS covers it instead.
    for entry in "${entries[@]}"; do
      name="${entry%:*}"
      part="${entry##*:}"
      sha="$(sha256sum "$OUT_DIR/$name" | cut -d' ' -f1)"
      size="$(stat -c%s "$OUT_DIR/$name")"
      printf 'kernel/%s|%s|%s|%s|%s\n' "$name" "$part" "$sha" "$ts" "$size"
    done
  } > "$tmp"

  mkdir -p "$(dirname "$MANIFEST")"
  ( flock 9
    local keep="$tmp.keep"
    if [ -f "$MANIFEST" ]; then grep -v -E '^(kernel/|#)' "$MANIFEST" > "$keep" || : ; else : > "$keep"; fi
    head -2 "$tmp" > "$MANIFEST.new"
    if [ -s "$keep" ]; then cat "$keep" >> "$MANIFEST.new"; fi
    tail -n +3 "$tmp" >> "$MANIFEST.new"
    mv -f "$MANIFEST.new" "$MANIFEST"
    rm -f "$keep"
  ) 9>"$MANIFEST.lock"
  rm -f "$tmp"
  log "MANIFEST: $MANIFEST ($(grep -c '^kernel/' "$MANIFEST" || true) kernel rows)"
}

# ------------------------------------------------------------------- 汇总 ----
summary() {
  stage summary
  log "Image.gz        $(stat -c%s "$OUT_DIR/Image.gz") bytes  $(sha256sum "$OUT_DIR/Image.gz" | cut -d' ' -f1)"
  log "Image           $(stat -c%s "$OUT_DIR/Image") bytes  $(sha256sum "$OUT_DIR/Image" | cut -d' ' -f1)"
  log "dtb boe         $(stat -c%s "$OUT_DIR/dtbs/qcom/sm8250-xiaomi-elish-boe.dtb") bytes"
  log "dtb csot        $(stat -c%s "$OUT_DIR/dtbs/qcom/sm8250-xiaomi-elish-csot.dtb") bytes"
  log "dtb boe-fpc     $(stat -c%s "$OUT_DIR/dtbs/qcom/sm8250-xiaomi-elish-boe-fpc.dtb") bytes"
  log "dtb csot-fpc    $(stat -c%s "$OUT_DIR/dtbs/qcom/sm8250-xiaomi-elish-csot-fpc.dtb") bytes"
  log "modules.tar.zst $(stat -c%s "$OUT_DIR/modules.tar.zst") bytes"
  log "patchset        $(sed -n 's/^patchset //p' "$OUT_DIR/elish-patchset" 2>/dev/null || echo '<not recorded>') ($(grep -c '  .*\.patch$' "$OUT_DIR/elish-patchset" 2>/dev/null || echo 0) patches)"
  log "kernelrelease   $KREL"
  log "build seconds   $BUILD_SECONDS"
  log "warnings        $(count_warnings)"
  log "OUT_DIR         $OUT_DIR"
}

main() {
  # Reject an incomplete input set before --rebuild cleans or any download starts.
  bash "$REPO_DIR/scripts/check-kernel-patches.sh" --patches "$PATCH_DIR" --quiet
  # Before --rebuild removes the object tree and before a long compile: the
  # headers package needs target-arch helpers on every run, cross host included.
  prepare_headers_tools
  if [ "$HEADERS_ONLY" = 1 ]; then
    [ "$REBUILD" = 0 ] && [ "$FORCE_FETCH" = 0 ] || die "--headers-only cannot be used with --rebuild or --fetch"
    [ -s "$OBJ_DIR/include/config/kernel.release" ] || die "missing kernel.release under $OBJ_DIR"
    KREL=$(cat "$OBJ_DIR/include/config/kernel.release")
    [[ "$KREL" =~ ^[0-9][A-Za-z0-9._+-]*$ ]] || die "invalid kernelrelease: $KREL"
    # Headers must come from a tree built with today's patch set, otherwise the
    # exported headers describe a kernel nobody ships.
    bash "$REPO_DIR/scripts/check-kernel-patches.sh" --patches "$PATCH_DIR" \
      --expect "$OBJ_DIR/elish-patchset" --quiet \
      || die "--headers-only: $OBJ_DIR was built from a different patch set; rebuild the kernel"
    export PATH="$TOOLS_DIR/usr/bin:$PATH"
    if [ -f "$OUT_DIR/Image.gz" ]; then
      cmp -s "$OBJ_DIR/arch/arm64/boot/Image.gz" "$OUT_DIR/Image.gz" || die "existing Image.gz does not match $OBJ_DIR"
    fi
    if [ -f "$OUT_DIR/Image" ]; then
      cmp -s "$OBJ_DIR/arch/arm64/boot/Image" "$OUT_DIR/Image" || die "existing Image does not match $OBJ_DIR"
    fi
    export_headers
    if [ -f "$OUT_DIR/Image.gz" ] && [ -f "$OUT_DIR/Image" ]; then
      write_checksums
      write_manifest
    else
      log "headers exported; full kernel MANIFEST requires existing kernel artifacts in OUT_DIR"
    fi
    stage done
    return
  fi
  if [ "$REBUILD" = 1 ]; then
    stage clean
    log "--rebuild: removing $OBJ_DIR $MODROOT $LOG_FILE"
    rm -rf "$OBJ_DIR" "$MODROOT"
    rm -f "$LOG_FILE" "$BUILD_DIR/config.log"
  fi
  prepare_tools
  fetch_source
  extract_source
  apply_patches
  configure
  build_kernel
  install_modules
  export_headers
  collect
  write_manifest
  summary
  stage done
}

main "$@"
