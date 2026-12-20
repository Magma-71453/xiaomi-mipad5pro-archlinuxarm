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
# When the host has no makepkg (e.g. the Ubuntu 24.04 arm64 CI runner), it runs
# inside the aarch64 chroot at .build/aarch64-chroot as an unprivileged builder
# account, the same way scripts/build-local-pkgs.sh does: bootstrap, useradd and
# makepkg all need real root, so that backend re-executes itself under sudo
# instead of pretending to be root in a user namespace (makepkg refuses to run as
# root, and mkdir below a root-owned chroot fails for an ordinary user).
# =============================================================================
set -euo pipefail

STAGE="init"
trap 'rc=$?; echo "[build-kernel-pkg] FAILED stage=${STAGE} rc=${rc}" >&2' ERR

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
ROOT_DIR="${ROOT_DIR:-$REPO_DIR}"
# sudo re-exec of the chroot backend replays the original command line.
ORIG_ARGS=("$@")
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

environment: ROOT_DIR BUILD_DIR CHROOT PKG_BACKEND
  PKG_BACKEND   auto (default: host makepkg when present, else the chroot),
                host, or chroot — the chroot backend re-executes under sudo
                and runs makepkg as an unprivileged builder account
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
for d in csot boe csot-fpc boe-fpc; do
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

# --------------------------------------------------------------- backend -----
# makepkg refuses to run as root, and the chroot backend needs real root (the
# bootstrap is root-owned, useradd inside it, bind mount). Decide once, before
# anything is written, so a run never leaves a tree half-owned by two users.
use_chroot_backend() {
  case "${PKG_BACKEND:-auto}" in
    host)   return 1 ;;
    chroot) return 0 ;;
    auto)   ;;
    *) die "PKG_BACKEND must be auto, host or chroot (got: $PKG_BACKEND)" ;;
  esac
  command -v makepkg >/dev/null 2>&1 || return 0
  [ "$(id -u)" -eq 0 ]      # a root shell cannot use the host backend
}

if use_chroot_backend && [ "$(id -u)" -ne 0 ]; then
  [ -z "${ELISH_KPKG_ROOT:-}" ] || die "chroot packaging still is not root after the sudo re-exec"
  command -v sudo >/dev/null 2>&1 ||
    die "chroot packaging needs root and sudo is not installed; install makepkg on the host instead"
  log "chroot packaging needs root: re-executing under sudo"
  exec sudo env ELISH_KPKG_ROOT=1 PKG_BACKEND=chroot \
    ROOT_DIR="$ROOT_DIR" BUILD_DIR="$BUILD_DIR" CHROOT="$CHROOT" \
    bash "$SELF" "${ORIG_ARGS[@]}"
fi

bash "$REPO_DIR/scripts/check-kernel-patches.sh" --patches "$REPO_DIR/configs/kernel/patches" \
  --expect "$KERNEL_OUT/elish-patchset" --quiet

# ------------------------------------------------------- prebuilt staging ----
stage staging
PREBUILT="$BUILD_DIR/linux-elish-prebuilt"
STAGE_DIR="$BUILD_DIR/linux-elish-pkgbuild"
rm -rf -- "$PREBUILT" "$STAGE_DIR"
mkdir -p "$PREBUILT/dtbs/qcom" "$PREBUILT/modinstall/lib/modules" "$STAGE_DIR"

# Symlinks keep the staging tree cheap: the package() code only reads through.
ln -sfn "$IMG" "$PREBUILT/Image"
for d in csot boe csot-fpc boe-fpc; do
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

# linux-elish-headers is an aarch64 package whose scripts/ helpers run on the
# device when an out-of-tree module is built. A build-host copy packages without
# complaint and only fails there, so gate it with the same check the header
# export and the rootfs install stage use.
bash "$REPO_DIR/scripts/check-kernel-headers.sh" --root "$PREBUILT/headers" --krel "$KREL" --quiet \
  || die "linux-elish-headers would not be usable on the device (see the check above)"

# The PKGBUILD reads patches/, fragments/, the base config and the two files of
# the boot-kernel hook next to itself.
cp -a "$REPO_DIR/packages/local/linux-elish/PKGBUILD" "$STAGE_DIR/"
cp -a "$REPO_DIR/packages/local/linux-elish/elish-boot-kernel.hook" "$STAGE_DIR/"
cp -a "$REPO_DIR/packages/local/linux-elish/elish-sync-boot-kernel" "$STAGE_DIR/"
cp -a "$REPO_DIR/scripts/check-kernel-patches.sh" "$STAGE_DIR/"
cp -a "$REPO_DIR/configs/kernel/patches" "$STAGE_DIR/"
cp -a "$REPO_DIR/configs/kernel/fragments" "$STAGE_DIR/"
cp -a "$REPO_DIR/configs/kernel/config-postmarketos-qcom-sm8250.aarch64" "$STAGE_DIR/"

mkdir -p "$OUT_DIR" "$COPY_TO" "$BUILD_DIR/local-pkgs-work"

# --------------------------------------------------------------- makepkg -----
# Two backends, one command: makepkg from the host when it exists, otherwise the
# same binary inside the aarch64 chroot. Both get CARCH=aarch64 so `arch=('aarch64')`
# is satisfied; makepkg refuses to run as root, so the chroot backend runs it as an
# unprivileged builder account.
makepkg_args=(--force --nodeps --noconfirm --noprogressbar)

run_makepkg() {
  if ! use_chroot_backend; then
    [ "$(id -u)" -ne 0 ] || die "makepkg refuses to run as root; run without sudo (or leave PKG_BACKEND=auto so the chroot backend handles it)"
    stage makepkg
    log "host makepkg: $(command -v makepkg)"
    ( cd "$STAGE_DIR" &&
      CARCH=aarch64 PKGDEST="$OUT_DIR" BUILDDIR="$BUILD_DIR/local-pkgs-work/build" \
      SRCDEST="$BUILD_DIR/dl" SRCPKGDEST="$OUT_DIR" LOGDEST="$BUILD_DIR/local-pkgs-work/log" \
      ELISH_PREBUILT_DIR="$PREBUILT" \
      makepkg "${makepkg_args[@]}" )
    return
  fi

  stage makepkg-chroot
  [ "$(id -u)" -eq 0 ] || die "chroot backend must run as root"
  [ -x "$CHROOT/usr/bin/makepkg" ] ||
    die "no $CHROOT/usr/bin/makepkg — build the chroot (scripts/make-aarch64-chroot.sh) or install makepkg on the host"
  command -v unshare >/dev/null 2>&1 || die "no unshare(1) (util-linux)"
  [ -f "$REPO_DIR/scripts/chroot-dev.sh" ] || die "missing scripts/chroot-dev.sh"
  log "chroot makepkg: $CHROOT (unprivileged builder account inside the chroot)"

  # Everything makepkg reads and writes lives inside the chroot: the staging tree
  # and a copy of the prebuilt artifacts (their host-side entries are absolute
  # symlinks, which would dangle inside the chroot). No bind mount at all, so
  # nothing can be left mounted and no host path is visible in the chroot.
  local work="$CHROOT/tmp/elish-kpkg"
  rm -rf -- "$work"
  mkdir -p "$work/stage" "$work/out" "$work/build" "$work/src" \
           "$work/prebuilt/dtbs/qcom" "$work/prebuilt/modinstall/lib/modules"
  cp -a "$STAGE_DIR/." "$work/stage/"
  # Image and the DTBs are symlinks in the prebuilt tree; inside the chroot the
  # target has to be real bytes.
  install -m0644 "$(realpath "$IMG")" "$work/prebuilt/Image"
  for d in csot boe csot-fpc boe-fpc; do
    install -m0644 "$(realpath "$KERNEL_OUT/dtbs/qcom/sm8250-xiaomi-elish-$d.dtb")" \
      "$work/prebuilt/dtbs/qcom/sm8250-xiaomi-elish-$d.dtb"
  done
  cp -a "$MODROOT/lib/modules/$KREL" "$work/prebuilt/modinstall/lib/modules/"
  # $PREBUILT/headers/usr is a symlink into --kernel-out when no headers tar was
  # given; inside the chroot it has to be a real tree. Broken symlinks inside the
  # kernel headers themselves are normal, so the copy stays -a, never -L.
  mkdir -p "$work/prebuilt/headers"
  if [ -L "$PREBUILT/headers/usr" ]; then
    cp -a "$(realpath "$PREBUILT/headers/usr")" "$work/prebuilt/headers/"
  else
    cp -a "$PREBUILT/headers/." "$work/prebuilt/headers/"
  fi
  # Runs inside the chroot (scripts/chroot-dev.sh gives it a private /dev).
  cat >"$work/run.sh" <<'GUEST'
#!/bin/bash
set -euo pipefail
id -u builder >/dev/null 2>&1 || useradd -m -s /bin/bash builder
chown -R builder:builder /tmp/elish-kpkg
export CARCH=aarch64 PKGDEST=/tmp/elish-kpkg/out BUILDDIR=/tmp/elish-kpkg/build \
       SRCDEST=/tmp/elish-kpkg/src ELISH_PREBUILT_DIR=/tmp/elish-kpkg/prebuilt
exec /usr/bin/su -s /bin/bash builder -c \
  'cd /tmp/elish-kpkg/stage && makepkg --force --nodeps --noconfirm --noprogressbar'
GUEST
  chmod 0755 "$work/run.sh"
  bash "$REPO_DIR/scripts/chroot-dev.sh" "$CHROOT" -- /bin/bash /tmp/elish-kpkg/run.sh

  shopt -s nullglob
  local built=("$work"/out/*.pkg.tar.zst)
  shopt -u nullglob
  [ "${#built[@]}" -ge 1 ] || die "chroot makepkg produced no package in $work/out"
  install -m0644 "${built[@]}" "$OUT_DIR/"
  rm -rf -- "$work"
  log "chroot makepkg: ${#built[@]} package(s) in $OUT_DIR"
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
  # The bootloader starts /vmlinuz-linux-elish from the ESP and nothing else in
  # the package writes it, so a package without the sync hook would upgrade the
  # modules while the tablet keeps booting the old kernel (bug.md B-195). Checked
  # here because both the local route and both workflows come through this script.
  case $(basename "$p") in
  linux-elish-[0-9]*)
    for want in usr/lib/elish/elish-sync-boot-kernel usr/share/libalpm/hooks/80-elish-boot-kernel.hook; do
      bsdtar -tf "$p" | grep -qx "$want" \
        || die "$(basename "$p") does not ship $want (boot-kernel hook, bug.md B-195)"
    done
    log "boot-kernel hook present in $(basename "$p")"
    ;;
  esac
  ( cd "$OUT_DIR" && sha256sum "$(basename "$p")" > "$(basename "$p").sha256" )
  if [ "$(cd "$OUT_DIR" && pwd -P)" != "$(cd "$COPY_TO" && pwd -P)" ]; then
    install -m0644 "$p" "$COPY_TO/"
    install -m0644 "$p.sha256" "$COPY_TO/"
  fi
  # The chroot backend runs this stage as root: hand the packages and their
  # sidecars back to the invoking account, so a later non-root run can replace
  # them.
  if [ -n "${SUDO_UID:-}" ] && [ -n "${SUDO_GID:-}" ]; then
    for f in "$OUT_DIR/$(basename "$p")" "$OUT_DIR/$(basename "$p").sha256" \
             "$COPY_TO/$(basename "$p")" "$COPY_TO/$(basename "$p").sha256"; do
      if [ -e "$f" ]; then chown "$SUDO_UID:$SUDO_GID" "$f" || true; fi
    done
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
