#!/usr/bin/env bash
# =============================================================================
# build-kernel-pkg.sh — turn a scripts/build-kernel.sh output tree into the
#                        linux-elish / linux-elish-headers Arch packages.
#
# The kernel itself is NOT rebuilt here: build() is skipped and packages/local/
# linux-elish/PKGBUILD runs in its ELISH_PREBUILT_DIR mode, copying Image,
# dtbs/, modinstall/ and headers/ into the package.
#
# Usage:
#   build-kernel-pkg.sh --kernel-out <dir> --modroot <dir> [--headers-tar <file>]
#                       [--out <dir>] [--copy-to <dir>] [--help]
#
#   --kernel-out   directory written by scripts/build-kernel.sh (Image, dtbs/,
#                  SHA256SUMS, headers/usr/src/linux-headers-<krel>)
#   --modroot      modules_install root (modroot/lib/modules/<krel>/...)
#   --headers-tar  linux-headers-<krel>.tar.zst instead of <kernel-out>/headers
#   --out          where the .pkg.tar.zst files are written
#                  (default: <repo>/.build/local-pkgs)
#   --copy-to      second directory the packages are copied to, with .sha256
#                  sidecars (default: --kernel-out)
#
# makepkg: used from the host when present (works unprivileged, CARCH=aarch64).
# When the host has no makepkg (e.g. the Ubuntu 24.04 arm64 CI runner), the
# script falls back to the aarch64 chroot at .build/aarch64-chroot through
# `unshare --map-root-user`; nothing else on the host has to be Arch.
# =============================================================================
set -euo pipefail

STAGE="init"
trap 'rc=$?; echo "[build-kernel-pkg] FAILED stage=${STAGE} rc=${rc}" >&2' ERR

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_DIR="${ROOT_DIR:-$REPO_DIR}"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/.build}"
CHROOT="${CHROOT:-$BUILD_DIR/aarch64-chroot}"

KERNEL_OUT=""
MODROOT=""
HEADERS_TAR=""
OUT_DIR=""
COPY_TO=""

usage() { cat <<'EOF'
usage: build-kernel-pkg.sh --kernel-out <dir> --modroot <dir> [--headers-tar <file>]
                           [--out <dir>] [--copy-to <dir>] [--help]

  --kernel-out   scripts/build-kernel.sh OUT_DIR (Image, dtbs/qcom/*.dtb, headers/)
  --modroot      modules_install MODROOT (modroot/lib/modules/<krel>)
  --headers-tar  linux-headers-<krel>.tar.zst (default: <kernel-out>/headers/)
  --out          package output directory (default: <repo>/.build/local-pkgs)
  --copy-to      copy the packages here as well, with .sha256 files
                 (default: --kernel-out)
  --help         show this help

environment: ROOT_DIR BUILD_DIR CHROOT
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --kernel-out)  KERNEL_OUT="${2:?}"; shift 2 ;;
    --modroot)     MODROOT="${2:?}"; shift 2 ;;
    --headers-tar) HEADERS_TAR="${2:?}"; shift 2 ;;
    --out)         OUT_DIR="${2:?}"; shift 2 ;;
    --copy-to)     COPY_TO="${2:?}"; shift 2 ;;
    -h|--help)     usage; exit 0 ;;
    *) echo "[build-kernel-pkg] unknown arg: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log()   { printf '[build-kernel-pkg] %s\n' "$*"; }
die()   { printf '[build-kernel-pkg] ERROR: %s\n' "$*" >&2; exit 1; }
stage() { STAGE="$1"; log "==== stage: $1 ===="; }

[ -n "$KERNEL_OUT" ] || { usage >&2; die "--kernel-out is required"; }
[ -n "$MODROOT" ]    || { usage >&2; die "--modroot is required"; }
KERNEL_OUT="$(cd "$KERNEL_OUT" && pwd)" || die "no such --kernel-out"
MODROOT="$(cd "$MODROOT" && pwd)" || die "no such --modroot"
[ -n "$OUT_DIR" ] || OUT_DIR="$BUILD_DIR/local-pkgs"
[ -n "$COPY_TO" ] || COPY_TO="$KERNEL_OUT"
# Resolve both output directories now. makepkg runs from the staging directory,
# so a relative --out/--copy-to would otherwise be created inside $STAGE_DIR and
# the collect stage would then report "0 packages" for a build that succeeded.
mkdir -p "$OUT_DIR" "$COPY_TO"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
COPY_TO="$(cd "$COPY_TO" && pwd)"

# --------------------------------------------------------------- preflight ---
stage preflight
[ -f "$REPO_DIR/packages/local/linux-elish/PKGBUILD" ] || die "PKGBUILD not found"
[ -f "$REPO_DIR/configs/kernel/config-postmarketos-qcom-sm8250.aarch64" ] ||
  die "base kernel config not found"

IMG="$KERNEL_OUT/Image"
[ -f "$IMG" ] || die "missing $IMG — rebuild with scripts/build-kernel.sh (it exports Image next to Image.gz)"
for d in csot boe; do
  [ -f "$KERNEL_OUT/dtbs/qcom/sm8250-xiaomi-elish-$d.dtb" ] ||
    die "missing dtb: $KERNEL_OUT/dtbs/qcom/sm8250-xiaomi-elish-$d.dtb"
done
[ -d "$MODROOT/lib/modules" ] || die "missing modules tree: $MODROOT/lib/modules"

# The kernelrelease decides every path inside the package; take it from the
# modules tree so it always matches the .ko files being shipped.
mapfile -t _moddirs < <(find "$MODROOT/lib/modules" -mindepth 1 -maxdepth 1 -type d)
[ "${#_moddirs[@]}" -eq 1 ] || die "expected exactly one kernelrelease under $MODROOT/lib/modules, found ${#_moddirs[@]}"
KREL="$(basename "${_moddirs[0]}")"
case "$KREL" in
  *[!A-Za-z0-9._+-]*|'') die "suspicious kernelrelease: $KREL" ;;
esac
log "kernelrelease=$KREL"

# ------------------------------------------------------- prebuilt staging ----
stage staging
PREBUILT="$BUILD_DIR/linux-elish-prebuilt"
STAGE_DIR="$BUILD_DIR/linux-elish-pkgbuild"
rm -rf -- "$PREBUILT" "$STAGE_DIR"
mkdir -p "$PREBUILT/dtbs/qcom" "$PREBUILT/modinstall/lib/modules" "$STAGE_DIR"

# Symlinks keep the staging tree cheap: the package() code only reads through.
ln -sfn "$IMG" "$PREBUILT/Image"
for d in csot boe; do
  ln -sfn "$KERNEL_OUT/dtbs/qcom/sm8250-xiaomi-elish-$d.dtb" \
          "$PREBUILT/dtbs/qcom/sm8250-xiaomi-elish-$d.dtb"
done
ln -sfn "$MODROOT/lib/modules/$KREL" "$PREBUILT/modinstall/lib/modules/$KREL"

if [ -n "$HEADERS_TAR" ]; then
  [ -f "$HEADERS_TAR" ] || die "no such --headers-tar: $HEADERS_TAR"
  log "extract headers: $HEADERS_TAR"
  mkdir -p "$PREBUILT/headers"
  tar -C "$PREBUILT/headers" --zstd -xf "$HEADERS_TAR" --no-same-owner
elif [ -d "$KERNEL_OUT/headers/usr/src/linux-headers-$KREL" ]; then
  mkdir -p "$PREBUILT/headers"
  ln -sfn "$KERNEL_OUT/headers/usr" "$PREBUILT/headers/usr"
else
  die "no headers: pass --headers-tar or provide $KERNEL_OUT/headers/ (built by build-kernel.sh)"
fi
[ -d "$PREBUILT/headers/usr/src/linux-headers-$KREL" ] ||
  die "headers tree $PREBUILT/headers/usr/src/linux-headers-$KREL missing after staging"

# The PKGBUILD reads patches/, fragments/ and the base config next to itself.
cp -a "$REPO_DIR/packages/local/linux-elish/PKGBUILD" "$STAGE_DIR/"
cp -a "$REPO_DIR/configs/kernel/patches" "$STAGE_DIR/"
cp -a "$REPO_DIR/configs/kernel/fragments" "$STAGE_DIR/"
cp -a "$REPO_DIR/configs/kernel/config-postmarketos-qcom-sm8250.aarch64" "$STAGE_DIR/"

mkdir -p "$OUT_DIR" "$COPY_TO" "$BUILD_DIR/local-pkgs-work"

# --------------------------------------------------------------- makepkg -----
# One command, two hosts: makepkg from the host when it exists, otherwise the
# same binary inside the aarch64 chroot. Both run unprivileged (makepkg refuses
# to run as root) and both get CARCH=aarch64 so `arch=('aarch64')` is satisfied.
makepkg_args=(--force --nodeps --noconfirm --noprogressbar)

run_makepkg() {
  if command -v makepkg >/dev/null 2>&1; then
    stage makepkg
    log "host makepkg: $(command -v makepkg)"
    ( cd "$STAGE_DIR" &&
      CARCH=aarch64 PKGDEST="$OUT_DIR" BUILDDIR="$BUILD_DIR/local-pkgs-work/build" \
      SRCDEST="$BUILD_DIR/dl" SRCPKGDEST="$OUT_DIR" LOGDEST="$BUILD_DIR/local-pkgs-work/log" \
      ELISH_PREBUILT_DIR="$PREBUILT" \
      makepkg "${makepkg_args[@]}" )
    return
  fi

  # No makepkg on the host: package inside the aarch64 chroot. unshare maps us
  # to uid 0 and bind-mounts only the staging tree, the output and the resolved
  # prebuilt directory, so the chroot itself is left alone.
  stage makepkg-chroot
  [ -x "$CHROOT/usr/bin/makepkg" ] ||
    die "no host makepkg and no $CHROOT/usr/bin/makepkg — install makepkg or build the chroot first"
  command -v unshare >/dev/null 2>&1 || die "no makepkg and no unshare(1)"
  log "chroot makepkg: $CHROOT"
  mkdir -p "$CHROOT/mnt/elish-stage" "$CHROOT/mnt/elish-prebuilt" "$CHROOT/mnt/elish-out"
  unshare --map-root-user --mount --propagation private --fork --pid --mount-proc \
    bash -euo pipefail -c "
      set -euo pipefail
      mount --bind '$STAGE_DIR'   '$CHROOT/mnt/elish-stage'
      mount --bind '$PREBUILT'    '$CHROOT/mnt/elish-prebuilt'
      mount --bind '$OUT_DIR'     '$CHROOT/mnt/elish-out'
      chroot '$CHROOT' /usr/bin/env -i \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/bin:/usr/sbin:/sbin \
        HOME=/tmp CARCH=aarch64 PKGDEST=/mnt/elish-out \
        BUILDDIR=/tmp/pkgbuild SRCDEST=/tmp/srcdest \
        ELISH_PREBUILT_DIR=/mnt/elish-prebuilt \
        bash -c 'cd /mnt/elish-stage && makepkg ${makepkg_args[*]}'
    "
}

run_makepkg

# --------------------------------------------------------------- collect -----
stage collect
shopt -s nullglob
pkgs=("$OUT_DIR"/linux-elish-[0-9]*.pkg.tar.zst "$OUT_DIR"/linux-elish-headers-[0-9]*.pkg.tar.zst)
shopt -u nullglob
[ "${#pkgs[@]}" -ge 2 ] || die "makepkg produced ${#pkgs[@]} package(s) in $OUT_DIR, expected 2"

for p in "${pkgs[@]}"; do
  log "package $(basename "$p") $(stat -c%s "$p") bytes"
  ( cd "$OUT_DIR" && sha256sum "$(basename "$p")" > "$(basename "$p").sha256" )
  if [ "$(cd "$OUT_DIR" && pwd -P)" != "$(cd "$COPY_TO" && pwd -P)" ]; then
    install -m0644 "$p" "$COPY_TO/"
    install -m0644 "$p.sha256" "$COPY_TO/"
  fi
done

# Keep any existing aggregate SHA256SUMS in sync instead of leaving it stale.
if [ -f "$COPY_TO/SHA256SUMS" ]; then
  ( cd "$COPY_TO" &&
    for p in "${pkgs[@]}"; do
      n="$(basename "$p")"
      sha256sum "$n"
    done
  ) | cat - "$COPY_TO/SHA256SUMS" | sort -k2 -u > "$COPY_TO/SHA256SUMS.new"
  mv -f "$COPY_TO/SHA256SUMS.new" "$COPY_TO/SHA256SUMS"
  log "updated $COPY_TO/SHA256SUMS"
fi

log "OUT_DIR $OUT_DIR"
log "COPY_TO $COPY_TO"
stage done
