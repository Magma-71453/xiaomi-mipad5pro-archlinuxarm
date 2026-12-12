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

STAGE="init"
trap 'rc=$?; echo "[build-kernel] FAILED stage=${STAGE} rc=${rc}" >&2; echo "[build-kernel] see logs under ${BUILD_DIR:-?}" >&2' ERR

# ---------------------------------------------------------------- 参数/路径 --
REPO_DIR="${REPO_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# The cache tree (.build/) belongs to the checkout, not to its parent: a bare run
# in a worktree used to write into a shared <worktrees>/.build. Every other
# script already defaults here, and CI passes ROOT_DIR=$GITHUB_WORKSPACE.
ROOT_DIR="${ROOT_DIR:-$REPO_DIR}"

KERNEL_TAG="${KERNEL_TAG:-sm8250-7.2.0_git20261010}"
KERNEL_SRC_NAME="${KERNEL_SRC_NAME:-linux-$KERNEL_TAG}"
CFG_REL_NAME="${CFG_REL_NAME:-${KERNEL_TAG#sm8250-}}"
SRC_URL="${SRC_URL:-https://gitlab.postmarketos.org/soc/qualcomm-sm8250/linux/-/archive/${KERNEL_TAG}/${KERNEL_SRC_NAME}.tar.gz}"
# sha512 来自 pmaports main device/testing/linux-postmarketos-qcom-sm8250/APKBUILD (sha512sums)
KERNEL_SHA512="${KERNEL_SHA512:-05df1589411d2817fecc403402f1dea2c405c5de102bf92e23089e430fc2c623702bd778fbea5b87f70ea02e9eff7f02a7de292f895d47ff40ae88dafdfbab58}"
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
PKG_DL_DIR="${PKG_DL_DIR:-$ROOT_DIR/.build/dl/pkg}"
OUT_DIR="${OUT_DIR:-$REPO_DIR/output/20261024/kernel}"
MANIFEST="${MANIFEST:-$REPO_DIR/output/20261024/MANIFEST.kernel}"
LOG_FILE="${LOG_FILE:-$BUILD_DIR/build.log}"
JOBS="${JOBS:-16}"
ARCH="${ARCH:-arm64}"
HEADERS_SYSROOT="${HEADERS_SYSROOT:-$ROOT_DIR/.build/aarch64-chroot}"
MIRROR="${MIRROR:-https://geo.mirror.pkgbuild.com}"

TARBALL="$DL_DIR/$KERNEL_SRC_NAME.tar.gz"
REBUILD=0
FORCE_FETCH=0
HEADERS_ONLY=0
KREL=""

usage() { cat <<'EOF'
用法: build-kernel.sh [--rebuild] [--fetch] [--headers-only] [--help]
  --headers-only  复用已编译的 $SRC_DIR / $OBJ_DIR，仅导出头文件并更新产物清单
  --rebuild  删除目标树 $OBJ_DIR / $MODROOT 与 build.log 后完整重编（源码保留）
  --fetch    强制重新下载源码归档
环境变量覆盖: ROOT_DIR REPO_DIR DL_DIR BUILD_DIR SRC_DIR OBJ_DIR MODROOT TOOLS_DIR
             OUT_DIR MANIFEST JOBS ARCH KERNEL_TAG SRC_URL KERNEL_SHA512 CFG_IN FRAG_DIR PATCH_DIR
  HEADERS_SYSROOT  aarch64 GCC sysroot for target-native Kbuild tools (default: .build/aarch64-chroot)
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
# 用户级安装缺失依赖（禁止系统级安装）：下载 Arch x86_64 包并解包到 $TOOLS_DIR
fetch_pkg() { # $1=包文件名  $2=URL 中的文件名（缺省同 $1）
  local fname="$1" urlfname="${2:-$1}"
  mkdir -p "$PKG_DL_DIR" "$TOOLS_DIR"
  if [ ! -f "$PKG_DL_DIR/$fname" ]; then
    log "fetch pkg $fname"
    curl -fL --retry 3 --retry-delay 3 -o "$PKG_DL_DIR/$fname" \
      "$MIRROR/extra/os/x86_64/$urlfname" || die "cannot download $fname"
  fi
  bsdtar -xf "$PKG_DL_DIR/$fname" -C "$TOOLS_DIR" --no-same-owner || die "cannot extract $fname"
}

prepare_tools() {
  stage tools
  export PATH="$TOOLS_DIR/usr/bin:$PATH"
  command -v bc >/dev/null 2>&1 || fetch_pkg bc-1.08.2-1-x86_64.pkg.tar.zst
  # dtc: 内核自带 scripts/dtc 构建；host 缺失时仅做补充安装（非硬依赖）
  command -v dtc >/dev/null 2>&1 || fetch_pkg dtc-1.8.1-1-x86_64.pkg.tar.zst 'dtc-1%3A1.8.1-1-x86_64.pkg.tar.zst'
  for t in bc clang ld.lld llvm-ar llvm-nm llvm-objcopy pahole flex bison make python3 perl; do
    command -v "$t" >/dev/null 2>&1 || die "missing build tool: $t"
  done
  log "bc=$(command -v bc) dtc=$(command -v dtc || echo none)"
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
    if patch -p1 -d "$SRC_DIR" --forward --dry-run --reverse --silent <"$p" >/dev/null 2>&1; then
      log "already applied: $(basename "$p")"
      skipped=$((skipped + 1))
      continue
    fi
    log "apply: $(basename "$p")"
    if ! patch -p1 -d "$SRC_DIR" --forward --batch --silent <"$p"; then
      log "patch failed: $p（被拒的 hunk 见 $SRC_DIR 下的 *.rej）"
      return 1
    fi
    applied=$((applied + 1))
  done
  log "patches: applied=$applied already-present=$skipped"
}

apply_patches() {
  stage patches
  [ -d "$PATCH_DIR" ] || { log "no patch dir: $PATCH_DIR"; return 0; }
  local files=() want stamp="$SRC_DIR/.elish-patchset"
  shopt -s nullglob; files=("$PATCH_DIR"/*.patch); shopt -u nullglob
  [ "${#files[@]}" -gt 0 ] || { log "no patches in $PATCH_DIR"; return 0; }
  want=$(patchset_digest "${files[@]}")
  if [ -f "$stamp" ] && [ "$(cat "$stamp")" != "$want" ]; then
    log "patch set changed since this tree was patched ($(cat "$stamp") -> $want)"
    refresh_pristine_source
  fi
  if [ -f "$stamp" ]; then
    log "patch set unchanged: $want"
  elif ! apply_patch_files "${files[@]}"; then
    [ -f "$SRC_DIR/.elish-pristine" ] && die "patches do not apply to a pristine tree"
    refresh_pristine_source
    apply_patch_files "${files[@]}" || die "patches do not apply to a pristine tree"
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
    # (B-034/B-059: left group = ASP RX channel 0, right group = channel 2);
    # configs/rootfs/etc/modprobe.d/50-snd-soc-sm8250.conf repeats them.
    grep -q '^static int right_slot = 2;$' "$SRC_DIR/sound/soc/qcom/sm8250.c" ||
      die "right_slot default is not 2 in sm8250.c (elish right-hand amplifiers)"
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
  # pacman 7 extracts downloaded packages inside a Landlock sandbox; a kernel
  # built without it forces DisableSandbox. The fragment only works because
  # CONFIG_LSM already lists landlock, so assert the resolved value here.
  grep -qx 'CONFIG_SECURITY_LANDLOCK=y' "$OBJ_DIR/.config" ||
    die "CONFIG_SECURITY_LANDLOCK=y missing from $OBJ_DIR/.config (pacman sandbox)"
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
  t0="$(date +%s)"
  set +e
  make -C "$SRC_DIR" O="$OBJ_DIR" ARCH="$ARCH" LLVM=1 -j"$JOBS" Image.gz dtbs modules \
    2>&1 | tee "$LOG_FILE"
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
  find "$MODROOT/lib/modules" -maxdepth 2 \( -name build -o -name source \) -exec rm -f {} + 2>/dev/null || true
  mkdir -p "$OUT_DIR"
  tar -C "$MODROOT" --zstd --owner=0 --group=0 -cf "$OUT_DIR/modules.tar.zst" lib/modules \
    || die "modules tar failed"
  log "modules: $(find "$MODROOT/lib/modules" -name '*.ko*' | wc -l) module files ($(grep -qx 'CONFIG_MODULE_COMPRESS=y' "$OBJ_DIR/.config" && echo '.ko.zst' || echo '.ko')), tar=$(stat -c%s "$OUT_DIR/modules.tar.zst") bytes"
}

install_headers_tools() {
  local headers=$1 gcc_dir
  local -a gcc_dirs cc
  case "$(uname -m)" in aarch64|arm64) return 0 ;; esac
  gcc_dirs=("$HEADERS_SYSROOT"/usr/lib/gcc/aarch64-*/*)
  gcc_dir=${gcc_dirs[0]}
  if [ ! -f "$gcc_dir/crtbeginT.o" ]; then
    printf '[build-kernel] WARN: no aarch64 GCC sysroot at %s; Kbuild helpers are build-host executables\n' "$HEADERS_SYSROOT" >&2
    return 0
  fi
  cc=(clang --target=aarch64-linux-gnu --sysroot="$HEADERS_SYSROOT" --gcc-install-dir="$gcc_dir"
      -fuse-ld=lld -static -O2 -I"$headers/scripts/include")
  "${cc[@]}" "$headers/scripts/basic/fixdep.c" -o "$headers/scripts/basic/fixdep"
  "${cc[@]}" "$headers/scripts/mod/"{modpost,file2alias,sumversion,symsearch}.c -o "$headers/scripts/mod/modpost"
  if [ -f "$headers/scripts/genksyms/genksyms" ]; then
    "${cc[@]}" -I"$OBJ_DIR/scripts/genksyms" -I"$headers/scripts/genksyms" \
      "$headers/scripts/genksyms/genksyms.c" "$OBJ_DIR/scripts/genksyms/"{parse.tab,lex.lex}.c \
      -o "$headers/scripts/genksyms/genksyms"
  fi
  log "aarch64 Kbuild helpers built using $HEADERS_SYSROOT"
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
  local dboe="$OBJ_DIR/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-boe.dtb"
  local dcsot="$OBJ_DIR/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-csot.dtb"
  for f in "$img" "$raw" "$dboe" "$dcsot"; do [ -f "$f" ] || die "missing artifact: $f"; done
  mkdir -p "$OUT_DIR/dtbs/qcom"
  install -m0644 "$img"   "$OUT_DIR/Image.gz"
  # The uncompressed Image is the EFI-stub payload the linux-elish package ships
  # as /usr/lib/modules/<krel>/vmlinuz; it is not the same bytes as Image.gz.
  install -m0644 "$raw"   "$OUT_DIR/Image"
  install -m0644 "$dboe"  "$OUT_DIR/dtbs/qcom/sm8250-xiaomi-elish-boe.dtb"
  install -m0644 "$dcsot" "$OUT_DIR/dtbs/qcom/sm8250-xiaomi-elish-csot.dtb"
  install -m0644 "$OBJ_DIR/.config" "$OUT_DIR/config-$CFG_REL_NAME"
  write_checksums
}

write_checksums() {
  ( cd "$OUT_DIR" && sha256sum Image.gz Image \
      dtbs/qcom/sm8250-xiaomi-elish-boe.dtb \
      dtbs/qcom/sm8250-xiaomi-elish-csot.dtb \
      modules.tar.zst "linux-headers-$KREL.tar.zst" "config-$CFG_REL_NAME" > SHA256SUMS )
  log "SHA256SUMS written"
}

# --------------------------------------------------------------- MANIFEST ----
# 与其他模块共写同一 MANIFEST.kernel：仅替换 kernel/ 前缀行，保留其它模块行；flock 串行化。
write_manifest() {
  stage manifest
  local ts sha size tmp entry name part
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  tmp="$(mktemp "$OUT_DIR/.manifest.XXXXXX")"
  {
    printf '# MANIFEST.kernel — 可刷入产物清单 | 字段: 路径|目标分区|SHA256|构建时间(UTC)|大小(字节)\n'
    printf '# 生成: scripts/build-kernel.sh (module=kernel)  kernel=%s\n' "$CFG_REL_NAME"
    # SHA256SUMS is deliberately NOT listed: scripts/build-kernel-pkg.sh appends
    # the two pacman packages to that same file afterwards, so a digest recorded
    # here would be false by the time collect-manifest.sh cross-checks it. The
    # aggregate output/<date>/SHA256SUMS covers it instead.
    for entry in "Image.gz:boot_b" \
                 "Image:-" \
                 "dtbs/qcom/sm8250-xiaomi-elish-boe.dtb:boot_b" \
                 "dtbs/qcom/sm8250-xiaomi-elish-csot.dtb:boot_b" \
                 "modules.tar.zst:linux" \
                 "linux-headers-$KREL.tar.zst:-" \
                 "config-$CFG_REL_NAME:-"; do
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
  log "modules.tar.zst $(stat -c%s "$OUT_DIR/modules.tar.zst") bytes"
  log "kernelrelease   $KREL"
  log "build seconds   $BUILD_SECONDS"
  log "warnings        $(count_warnings)"
  log "OUT_DIR         $OUT_DIR"
}

main() {
  if [ "$HEADERS_ONLY" = 1 ]; then
    [ "$REBUILD" = 0 ] && [ "$FORCE_FETCH" = 0 ] || die "--headers-only cannot be used with --rebuild or --fetch"
    [ -s "$OBJ_DIR/include/config/kernel.release" ] || die "missing kernel.release under $OBJ_DIR"
    KREL=$(cat "$OBJ_DIR/include/config/kernel.release")
    [[ "$KREL" =~ ^[0-9][A-Za-z0-9._+-]*$ ]] || die "invalid kernelrelease: $KREL"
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
