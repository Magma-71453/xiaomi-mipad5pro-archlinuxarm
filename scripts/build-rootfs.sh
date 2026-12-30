#!/usr/bin/env bash
# =============================================================================
# build-rootfs.sh — assemble a GNOME root filesystem from the drzee aarch64 port for the
# Xiaomi Mi Pad 5 Pro (xiaomi-elish, SM8250) and pack it into
#   (a) an archive: ArchLinux-aarch64-elish-gnome-rootfs.tar.zst
#   (b) a raw f2fs image (4096-byte blocks) for "fastboot flash linux"; only with
#       --with-sload. The default build leaves the image to
#       scripts/make-f2fs-image-root.sh, because sload.f2fs corrupted large files
#       (bug.md B-145 / docs/decisions.md D-010)
#   (c) the boot assets in <OUT_ROOT>/boot: vmlinuz-linux-elish,
#       initramfs-linux-elish{,-fallback}.img, dtbs/qcom/*.dtb and, when
#       scripts/make-esp-image.sh is available, the FAT32 ESP images
#       esp-csot.img / esp-boe.img
#
# Recommended: sudo env FAKEROOTKEY=1 bash scripts/build-rootfs.sh [options]
# Long fakeroot sessions can return stale file metadata and truncate a tar stream.
# Unprivileged builds still use fakeroot to preserve package ownership and modes.
# The flashable f2fs image is built by scripts/make-f2fs-image-root.sh
# (root + loop; the default build never runs sload, which corrupted large files).
# Guest utilities run through qemu-aarch64-static on x86_64.
#
# Nothing is written into the git repository except the artifacts:
#   <build-root>/dl        download cache (base tarball, repo DBs, packages)
#   <build-root>/pkg       downloaded drzee aarch64 packages
#   <build-root>/rootfs/tree   the assembled root filesystem
#   <build-root>/rootfs/.state metadata and logs
#
# Usage: scripts/build-rootfs.sh [options]
#   --modules DIR    install a kernel module tree: DIR/lib/modules/<kver> (or DIR
#                    itself when it already is a lib/modules tree) into the
#                    rootfs and refresh modules.dep with depmod -b
#   --modules also accepts a modules.tar.zst archive produced by the kernel build
#   --headers DIR_OR_TAR  install a linux-headers tree, export directory or tar.zst
#   --kernel-pkg DIR_OR_PKG
#                    install the linux-elish / linux-elish-headers packages built by
#                    scripts/build-kernel-pkg.sh as real pacman packages (kernel
#                    image, full module tree, dtbs, headers). DIR picks the newest
#                    linux-elish-*.pkg.tar.zst inside it; a file argument is used
#                    as is. Without it the packages are auto-detected in
#                    .build/local-pkgs (or --local-pkgs). --modules stays supported
#                    as the kernel-image-less path.
#   --local-pkgs DIR where packages/local builds are read from/into
#                    (default .build/local-pkgs)
#   --skip-esp       do not build the FAT32 ESP images even when
#                    scripts/make-esp-image.sh is available
#   --firmware DIR   install a qcom/... tree under /usr/lib/firmware, or a pmaports
#                    overlay with usr/lib/firmware/... (and e.g. usr/share/qcom)
#                    relative to the rootfs root
#   --overlay DIR    copy an extra tree DIR/ into the rootfs root (device-only
#                    runtime in addition to configs/rootfs, such as qbootctl)
#   --size SIZE      legacy sload image size, default 8G (auto-grown when the tree
#                    needs more; the partition is ~195 GiB, grow it later with
#                    resize.f2fs). Ignored unless --with-sload is given
#   --also-ext4      additionally build an ext4 image (secondary; needs --with-sload)
#   --with-sload     opt in to the legacy sload.f2fs image stage. Never use it for
#                    delivery: sload.f2fs writes corrupted data into large files
#                    (B-145). Build the image with scripts/make-f2fs-image-root.sh,
#                    which uses mkfs + loop mount + tar and gates the result
#   --f2fs-sector-size N  f2fs superblock sector size, default 4096 (use 512 or
#                    9/512 if a mount reports a sector size mismatch)
#   --jobs N         parallel package downloads (default 8)
#   --resolve-only   verify the bootstrap and resolve packages without building an image
#   --tar-only       accepted for compatibility only: the archive-only behaviour
#                    (no sload.f2fs, no raw image) is the default. The boot assets,
#                    the initramfs and the ESP images are still built; use
#                    --skip-esp to leave the ESP images out, and run
#                    scripts/make-f2fs-image-root.sh on a root+loop host for the
#                    flashable image.
#   --skip-local-pkgs  keep the drzee repo versions of packages/local entries: skip the
#                    .build/aarch64-chroot makepkg build (scripts/build-local-pkgs.sh)
#   --clean          remove the assembler work tree and rebuild from scratch
#   -h, --help       show this help
#
# Environment:
#   ELISH_PKG_REPO_SERVER  exact flat Server URL of the self-hosted [elish]
#                          pacman repository (e.g. the GitHub Release
#                          pacman-latest download URL, no /aarch64 appended)
#   ELISH_PKG_REPO_URL     legacy repository root URL; /aarch64 is appended
#   ELISH_REPO_KEY_FPR     40-hex fingerprint of /etc/pacman.d/elish-repo.key;
#                          auto-detected from that key when unset
#   ELISH_ENABLE_REPO      auto (default), 1 or 0: auto enables [elish] only
#                          when a repository URL is set or the public key
#                          /etc/pacman.d/elish-repo.key exists
#
# Exit status 0 means: every artifact was produced and verified.
# =============================================================================
set -euo pipefail

SCRIPT_PATH=$0
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
# Shared setuid/setgid helpers. They are also runnable as a CLI, which is how
# tests/test-privileged-modes.sh drives them. log/warn/die are looked up at call
# time, so sourcing before they are defined is fine.
# shellcheck source=lib/privileged-modes.sh
. "$SCRIPT_DIR/lib/privileged-modes.sh"
# shellcheck source=lib/elf-arch.sh
. "$REPO_ROOT/scripts/lib/elf-arch.sh"
CONFIG_DIR=$REPO_ROOT/configs/rootfs
PKG_LIST=$CONFIG_DIR/packages.list
OUT_DIR=${OUT_DIR:-$REPO_ROOT/output/$(date +%Y%m%d)/gnome-rootfs}
OUT_ROOT=${OUT_ROOT:-$(dirname "$OUT_DIR")}
MANIFEST=${MANIFEST:-$OUT_ROOT/MANIFEST.rootfs}

BUILD_ROOT=${BUILD_ROOT:-$REPO_ROOT/.build}
HEXAGONRPCD_DIR=${HEXAGONRPCD_DIR:-$REPO_ROOT/.build/hexagonrpcd}
WORK=$BUILD_ROOT/rootfs
TREE=$WORK/tree
STATE=$WORK/.state
DL=$BUILD_ROOT/dl
PKGCACHE=$BUILD_ROOT/pkg
QEMU_DIR=$BUILD_ROOT/tools/qemu
QEMU=$(command -v qemu-aarch64-static || printf '%s' "$QEMU_DIR/usr/bin/qemu-aarch64-static")

DRZEE_ROOT=${DRZEE_ROOT:-https://arch-linux-repo.drzee.net/arch}
DRZEE_BASE_URL=${DRZEE_BASE_URL:-$DRZEE_ROOT/tarballs/os/aarch64/archlinux-bootstrap-latest-aarch64.tar.zst}
DRZEE_KEY_URL=${DRZEE_KEY_URL:-$DRZEE_ROOT/extra/os/aarch64/public.key}
DRZEE_FINGERPRINT=9B2C213B21883BB65CE2FB900CF25682E6BA0751
ARCH_MIRROR=${ARCH_MIRROR:-https://geo.mirror.pkgbuild.com}
QEMU_PKG_FILE=${QEMU_PKG_FILE:-qemu-user-static-11.1.3-1-x86_64.pkg.tar.zst}
REPOS=(core extra forge)
REQUIRED_PKGS=(base filesystem glibc bash coreutils pacman archlinux-keyring gnupg
               systemd shadow sudo openssh gdm networkmanager bluez)

MODULES_DIR=""
HEADERS_PATH=""
KERNEL_PKG=""
LOCAL_PKGS_DIR=""
SKIP_ESP=0
KERNEL_PKG_INSTALLED=0
KERNEL_PKG_KREL=""
FIRMWARE_DIR=""
OVERLAY_DIR=""
# 用户名与口令（都可覆盖）：官方 Release 用默认值 elish/elish + root 1234
ELISH_USER=${ELISH_USER:-elish}
ELISH_DEFAULT_PASSWORD=${ELISH_DEFAULT_PASSWORD:-elish}
ROOT_PASSWORD=${ROOT_PASSWORD:-1234}
IMG_SIZE=""
[ -n "$IMG_SIZE" ] || IMG_SIZE=8G
ALSO_EXT4=0
F2FS_SECTOR_SIZE=""
[ -n "$F2FS_SECTOR_SIZE" ] || F2FS_SECTOR_SIZE=4096
F2FS_FEATURES=extra_attr,inode_checksum,flexible_inline_xattr
F2FS_VERSION=1.17.0-1
F2FS_PKG_FILE=f2fs-tools-$F2FS_VERSION-x86_64.pkg.tar.zst
F2FS_DIR=$BUILD_ROOT/tools/f2fs
F2FS_BIN=$F2FS_DIR/usr/bin
F2FS_LIB=$F2FS_DIR/usr/lib
F2FS_IMG=""
EXT4_IMG=""
TARBALL=""
F2FS_PATCH_DIFF=0
F2FS_FIX_LINES=0
F2FS_FAIL2=0
F2FS_COPY_OFFSETS=""
F2FS_FIX2=0
F2FS_COPY_DIFF=0
F2FS_VINODE=0
F2FS_VNODE=0
F2FS_VBLOCKS=0
F2FS_SRC_ENTRIES=0
F2FS_SRC_INODES=0
F2FS_SRC_BYTES=0
F2FS_LSS=""
JOBS=""
[ -n "$JOBS" ] || JOBS=8
DO_CLEAN=0
RESOLVE_ONLY=0
SLOAD_IMAGE=0
SKIP_LOCAL_PKGS=0

# ---------------------------------------------------------------- arg parsing
ORIG_ARGS=("$@")
while [ $# -gt 0 ]; do
  case "$1" in
    --modules)        MODULES_DIR=$2; shift 2 ;;
    --headers)        HEADERS_PATH=$2; shift 2 ;;
    --kernel-pkg)     KERNEL_PKG=$2; shift 2 ;;
    --local-pkgs)     LOCAL_PKGS_DIR=$2; shift 2 ;;
    --skip-esp)       SKIP_ESP=1; shift ;;
    --firmware)       FIRMWARE_DIR=$2; shift 2 ;;
    --overlay)        OVERLAY_DIR=$2; shift 2 ;;
    --size)           IMG_SIZE=$2; shift 2 ;;
    --jobs)           JOBS=$2; shift 2 ;;
    --also-ext4)      ALSO_EXT4=1; shift ;;
    --f2fs-sector-size) F2FS_SECTOR_SIZE=$2; shift 2 ;;
    --resolve-only)   RESOLVE_ONLY=1; shift ;;
    --tar-only)       SLOAD_IMAGE=0; shift ;;
    --with-sload)     SLOAD_IMAGE=1; shift ;;
    --skip-local-pkgs) SKIP_LOCAL_PKGS=1; shift ;;
    --clean)          DO_CLEAN=1; shift ;;
    -h|--help)        sed -n '2,/^# Exit status/p' "$SCRIPT_PATH"; exit 0 ;;
    *)                echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

# ------------------------------------------------------------ fakeroot re-exec
# Sandbox builds need fakeroot to record ownership without calling real chown.
export FAKEROOTDONTTRYCHOWN=1
if [ "$RESOLVE_ONLY" -eq 0 ] && [ -z "${FAKEROOTKEY:-}" ]; then
  command -v fakeroot >/dev/null 2>&1 || { echo "fakeroot is required" >&2; exit 2; }
  exec fakeroot -- env FAKEROOTDONTTRYCHOWN=1 ELISH_IN_FAKEROOT=1 bash "$SCRIPT_PATH" "${ORIG_ARGS[@]}"
fi

mkdir -p "$STATE"
LOG=$STATE/build.log
: > "$LOG"

log()    { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*" | tee -a "$LOG"; }
warn()   { printf '[%s] WARN: %s\n' "$(date -u +%H:%M:%S)" "$*" | tee -a "$LOG" >&2; }
die()    { printf '[%s] FATAL: %s\n' "$(date -u +%H:%M:%S)" "$*" | tee -a "$LOG" >&2; exit 1; }
banner() { log "=== $* ==="; }

need_cmd() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "required command not found: $c"
  done
}

parse_size() {
  python3 - "$1" <<'PYEOF'
import sys, re
s = sys.argv[1].strip()
m = re.match(r"^([0-9]+)([KkMmGgTt]?)$", s)
if not m:
    sys.exit("bad size: " + s)
print(int(m.group(1)) * {"": 1, "K": 1024, "M": 1024**2, "G": 1024**3, "T": 1024**4}[m.group(2).upper()])
PYEOF
}

# ================================================================ fetch stage
drzee_repo_url() {
  printf '%s/%s/os/aarch64' "$DRZEE_ROOT" "$1"
}

fetch_base() {
  banner "stage: verify drzee bootstrap"
  mkdir -p "$DL/drzee"
  local gpgdir
  BASE_TARBALL=${BASE_TARBALL:-$DL/drzee/archlinux-bootstrap-latest-aarch64.tar.zst}
  DRZEE_KEY=$DL/drzee/public.key
  if [ ! -s "$DRZEE_KEY" ]; then
    curl -fsSL --retry 3 -o "$DRZEE_KEY.part" "$DRZEE_KEY_URL"
    mv "$DRZEE_KEY.part" "$DRZEE_KEY"
  fi
  if [ ! -s "$BASE_TARBALL" ]; then
    curl -fsSL --retry 3 -C - -o "$BASE_TARBALL.part" "$DRZEE_BASE_URL"
    mv "$BASE_TARBALL.part" "$BASE_TARBALL"
  fi
  if [ ! -s "$BASE_TARBALL.sig" ]; then
    curl -fsSL --retry 3 -o "$BASE_TARBALL.sig.part" "$DRZEE_BASE_URL.sig"
    mv "$BASE_TARBALL.sig.part" "$BASE_TARBALL.sig"
  fi
  gpgdir=$(mktemp -d)
  if ! (
    trap 'gpgconf --homedir "$gpgdir" --kill all; rm -rf -- "$gpgdir"' EXIT
    gpg --batch --no-autostart --homedir "$gpgdir" --import "$DRZEE_KEY" &&
      gpg --batch --no-autostart --homedir "$gpgdir" --status-fd=1 --verify "$BASE_TARBALL.sig" "$BASE_TARBALL" |
      awk -v fpr="$DRZEE_FINGERPRINT" '$2=="VALIDSIG" && ($3==fpr || $NF==fpr){ok=1} END{exit !ok}' &&
      gpg --batch --no-options --no-autostart --no-default-keyring --homedir "$gpgdir" --show-keys --with-colons "$DRZEE_KEY" |
      awk -F: -v fpr="$DRZEE_FINGERPRINT" '$1=="pub"{n++; primary=1} $1=="fpr" && primary{found=($10==fpr);primary=0} END{exit !(n==1 && found)}'
  ) 2>>"$LOG"; then
    die "bootstrap signature or public key verification failed (see $LOG)"
  fi
  BASE_SHA=$(sha256sum < "$BASE_TARBALL" | cut -d' ' -f1)
  log "bootstrap signature verified: $DRZEE_FINGERPRINT; sha256=$BASE_SHA; bytes=$(stat -c %s "$BASE_TARBALL")"
}

fetch_dbs() {
  banner "stage: fetch drzee package databases"
  local repo file url stamp
  mkdir -p "$DL/drzee/db"
  # The repository rolls: package files are removed as soon as a new build of the
  # same package is published. A database that is only downloaded once therefore
  # keeps resolving to files that no longer exist, and the repository answers 403
  # (S3 "no such key" behind CloudFront). Refresh on every run and keep the old
  # copy only as an offline fallback. The query string defeats a stale CDN entry:
  # the origin ignores it, the cache key does not.
  stamp=$(date +%s)
  for repo in "${REPOS[@]}"; do
    file=$DL/drzee/db/$repo.db.tar.gz
    url=$(drzee_repo_url "$repo")/$repo.db
    if curl -fsSL --retry 3 -o "$file.part" "$url.tar.gz?ts=$stamp" ||
       curl -fsSL --retry 3 -o "$file.part" "$url.tar.gz"; then
      gzip -t "$file.part" || die "$repo.db: downloaded archive is not gzip"
      mv -f "$file.part" "$file"
      log "$repo.db: $(stat -c %s "$file") bytes (refreshed)"
    elif [ -s "$file" ]; then
      warn "$repo.db: refresh failed, using the cached copy from $(date -u -r "$file" +%Y-%m-%dT%H:%M:%SZ); packages it lists may already be gone from the repository"
      log "$repo.db: $(stat -c %s "$file") bytes (cached)"
    else
      die "$repo.db: cannot download $url.tar.gz and no cached copy at $file"
    fi
  done
}

is_native_arm64() {
  case "$(uname -m)" in
    aarch64|arm64) return 0 ;;
    *) return 1 ;;
  esac
}

fetch_qemu() {
  if is_native_arm64; then
    banner "stage: native aarch64 host (skip qemu-user-static)"
    log "host arch is $(uname -m); guest utilities will run natively"
    return 0
  fi
  banner "stage: fetch qemu-user-static (aarch64 user-mode emulation)"
  if [ -x "$QEMU" ]; then
    log "cached: $("$QEMU" --version | head -1)"
    return 0
  fi
  mkdir -p "$QEMU_DIR"
  local pkg=$DL/$QEMU_PKG_FILE
  if [ ! -s "$pkg" ]; then
    curl -fL --retry 3 -o "$pkg" "$ARCH_MIRROR/extra/os/x86_64/$QEMU_PKG_FILE" \
      -w 'qemu-user-static http=%{http_code} bytes=%{size_download}\n' | tee -a "$LOG"
  fi
  bsdtar -x -f "$pkg" -C "$QEMU_DIR" usr/bin/qemu-aarch64-static
  chmod 755 "$QEMU"
  log "installed: $("$QEMU" --version | head -1)"
}


# ============================================================ f2fs host tools
fetch_f2fs_tools() {
  banner "stage: fetch f2fs-tools (host x86_64, used to create the image)"
  if [ -x "$F2FS_BIN/mkfs.f2fs" ]; then
    log "cached: $(f2fs_run mkfs.f2fs -V 2>&1 | head -1)"
    return 0
  fi
  mkdir -p "$F2FS_DIR" "$DL"
  local pkg=$DL/$F2FS_PKG_FILE
  if [ ! -s "$pkg" ]; then
    curl -fL --retry 3 -o "$pkg" "$ARCH_MIRROR/extra/os/x86_64/$F2FS_PKG_FILE"       -w 'f2fs-tools http=%{http_code} bytes=%{size_download}
' | tee -a "$LOG"
  fi
  bsdtar -x -f "$pkg" -C "$F2FS_DIR"
  chmod 755 "$F2FS_BIN"/*
  log "installed: $(f2fs_run mkfs.f2fs -V 2>&1 | head -1) ($(ls "$F2FS_BIN" | wc -l) tools)"
}

# ============================================================== resolve stage
prepare_base_metadata() {
  local meta=$STATE/base-meta list=$STATE/bootstrap-files
  if [ "$(cat "$STATE/base-meta.stamp" 2>/dev/null || true)" != "$BASE_SHA" ]; then
    rm -rf "$meta"
    mkdir -p "$meta/var/lib/pacman/local"
    bsdtar -tf "$BASE_TARBALL" > "$list"
    awk '/(^|\/)var\/lib\/pacman\/local\/[^/]+\/desc$/ {print}' "$list" > "$list.desc"
    if [ -s "$list.desc" ]; then
      bsdtar -xf "$BASE_TARBALL" -C "$meta" --no-same-owner -T "$list.desc"
      local path
      while IFS= read -r path; do
        path=${path#./}
        case "$path" in
          var/lib/pacman/local/*) ;;
          *) install -D -m644 "$meta/$path" "$meta/var/lib/pacman/local/${path##*/local/}" ;;
        esac
      done < "$list.desc"
    fi
    printf '%s\n' "$BASE_SHA" > "$STATE/base-meta.stamp"
  fi
  local top
  top=$(sed -n 's@^\(\./\)\?\([^/]*\)/usr/bin/bash$@\2@p' "$list")
  BASE_STRIP=0
  if ! grep -qxE '(\./)?usr/bin/bash' "$list"; then
    [ -n "$top" ] || die "unrecognized bootstrap layout: usr/bin/bash missing"
    BASE_STRIP=1
  fi
  log "bootstrap package records: $(find "$meta/var/lib/pacman/local" -name desc | wc -l); prefix components: $BASE_STRIP"
}

resolve_packages() {
  banner "stage: resolve package closure"
  prepare_base_metadata
  local -a requested
  mapfile -t requested < <(awk '{sub(/#.*/, ""); for (i=1; i<=NF; i++) print $i}' "$PKG_LIST")
  if ! python3 "$SCRIPT_DIR/lib/alarm-resolve.py" "$DL/drzee/db" "$STATE/base-meta/var/lib/pacman/local" \
      "${REQUIRED_PKGS[@]}" "${requested[@]}" > "$STATE/pkgs.tsv" 2> "$STATE/resolve.log"; then
    tee -a "$LOG" < "$STATE/resolve.log" >&2
    die "package resolution failed"
  fi
  tee -a "$LOG" < "$STATE/resolve.log"
}

# ============================================================= download stage
download_packages() {
  banner "stage: download drzee aarch64 packages"
  mkdir -p "$PKGCACHE"
  local helper=$STATE/dlone.sh wl=$STATE/download.list repo file name ver cs sha t0 t1
  cat > "$helper" <<'SHEOF'
#!/usr/bin/env bash
set -euo pipefail
url=$1; out=$2; sha=$3
if [ -s "$out" ]; then
  if [ -z "$sha" ]; then exit 0; fi
  if echo "$sha  $out" | sha256sum -c --status -; then exit 0; fi
  rm -f "$out"
fi
curl -fsSL --retry 3 -o "$out.part" "$url"
if [ -n "$sha" ]; then
  echo "$sha  $out.part" | sha256sum -c --status - || {
    rm -f "$out.part"; echo "SHA256 MISMATCH: $url" >&2; exit 1; }
fi
mv "$out.part" "$out"
SHEOF
  chmod 755 "$helper"
  : > "$wl"
  while IFS=$(printf '\t') read -r repo file name ver cs sha; do
    [ -n "$file" ] || continue
    printf '%s\t%s\t%s\n' "$(drzee_repo_url "$repo")/$file" "$PKGCACHE/$file" "$sha" >> "$wl"
  done < "$STATE/pkgs.tsv"
  t0=$(date +%s)
  # 空清单时不要调用 xargs：GNU xargs 在输入为空时仍会执行一次命令（不带参数），
  # 会让 helper 撞上 "unbound variable"。0 个待下载包是合法状态。
  local dl_rc=0
  if [ -s "$wl" ]; then
    xargs -P "$JOBS" -L 1 "$helper" < "$wl" || dl_rc=$?
  else
    log "nothing to download: every requested package is already in the base rootfs"
  fi
  t1=$(date +%s)
  # xargs only reports a status: name the files that are still missing instead of
  # dying with rc=123 and no clue. In practice these are 403s for package files the
  # rolling repository has already removed, i.e. a stale database.
  local missing=() one_u one_p one_sha
  while IFS=$(printf '\t') read -r one_u one_p one_sha; do
    [ -n "$one_p" ] || continue
    [ -s "$one_p" ] || missing+=("$(basename "$one_p")")
  done < "$wl"
  if [ "${#missing[@]}" -gt 0 ]; then
    die "${#missing[@]} package(s) could not be downloaded: ${missing[*]} — the repository database still lists files the repository no longer serves (stale DB); the databases are refreshed on every run, so re-run and check the repository if it repeats"
  fi
  [ "$dl_rc" -eq 0 ] || die "package download failed (xargs rc=$dl_rc); see $LOG"
  log "downloaded $(wc -l < "$wl") packages in $((t1 - t0))s, cache $(du -sb "$PKGCACHE" | cut -f1) bytes"
}

# ================================================================ tree stage
write_db_entry_writer() {
  cat > "$STATE/mkdbentry.py" <<'PYEOF'
"""Create /var/lib/pacman/local/<name>-<ver>/{desc,files,mtree} for one package.

build-rootfs.sh unpacks packages with bsdtar (no root), which leaves pacman's
local database unaware of them: 'pacman -Q' does not list the package and any
later install that touches the same paths aborts with
'<pkg>: /path exists in filesystem'.  This writer derives the database entry
from the package's own metadata (.PKGINFO / .FILES / .MTREE), which is exactly
what pacman would have written.
"""
import os
import shutil
import sys
from package_archive import open_package_archive

# .PKGINFO key -> %SECTION% in the local database entry
SECTION = {
    "pkgname": "NAME",
    "pkgver": "VERSION",
    "pkgbase": "BASE",
    "pkgdesc": "DESC",
    "url": "URL",
    "arch": "ARCH",
    "builddate": "BUILDDATE",
    "packager": "PACKAGER",
    "size": "SIZE",
    "license": "LICENSE",
    "depend": "DEPENDS",
    "optdepend": "OPTDEPENDS",
    "provides": "PROVIDES",
    "conflict": "CONFLICTS",
    "replaces": "REPLACES",
    "group": "GROUPS",
}
# pacman writes these sections in this order
ORDER = ["NAME", "VERSION", "BASE", "DESC", "URL", "ARCH", "BUILDDATE",
         "PACKAGER", "SIZE", "REASON", "LICENSE", "VALIDATION", "DEPENDS",
         "OPTDEPENDS", "PROVIDES", "CONFLICTS", "REPLACES", "GROUPS"]


def main():
    pkg, tree = sys.argv[1], sys.argv[2]
    pkginfo = mtree = files_raw = b""
    names = []
    with open_package_archive(pkg) as archive:
        for member in archive:
            if member.name == ".PKGINFO":
                pkginfo = archive.extractfile(member).read()
            elif member.name == ".FILES":
                files_raw = archive.extractfile(member).read()
            elif member.name == ".MTREE":
                mtree = archive.extractfile(member).read()
            else:
                names.append(member.name)
    if not pkginfo:
        sys.exit("no .PKGINFO in " + pkg)

    values = {}
    for line in pkginfo.decode("utf-8", "replace").splitlines():
        if not line or line.startswith("#") or " = " not in line:
            continue
        key, val = line.split(" = ", 1)
        values.setdefault(SECTION.get(key, key), []).append(val)

    if "NAME" not in values or "VERSION" not in values:
        print("WARN incomplete .PKGINFO in %s" % pkg, file=sys.stderr)
        return 0
    name = values["NAME"][0]
    version = values["VERSION"][0]
    dbdir = os.path.join(tree, "var/lib/pacman/local", "%s-%s" % (name, version))
    os.makedirs(dbdir, exist_ok=True)

    values.setdefault("REASON", ["0"])
    lines = []
    for section in ORDER:
        if section not in values:
            continue
        lines.append("%%%s%%" % section)
        lines.extend(values[section])
        lines.append("")
    with open(os.path.join(dbdir, "desc"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines).rstrip("\n") + "\n")

    if not files_raw:
        # derive the file list from the archive itself (dot-files are metadata)
        files_raw = "\n".join(
            n for n in names if not n.startswith(".")).encode()
    with open(os.path.join(dbdir, "files"), "wb") as fh:
        fh.write(b"%FILES%\n")
        fh.write(files_raw if files_raw.endswith(b"\n") else files_raw + b"\n")

    if mtree:
        with open(os.path.join(dbdir, "mtree"), "wb") as fh:
            fh.write(mtree)

    for entry in ("desc", "files", "mtree"):
        path = os.path.join(dbdir, entry)
        if os.path.exists(path):
            os.chmod(path, 0o644)
    # An ABI provider can now upgrade a base package. Keep a single local DB
    # entry for that exact name (openssl-3 is a separate compatibility package).
    for old in os.scandir(os.path.dirname(dbdir)):
        if (old.path != dbdir and old.is_dir(follow_symlinks=False)
                and old.name.rsplit("-", 2)[0] == name):
            shutil.rmtree(old.path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
PYEOF
}

extract_base() {
  banner "stage: extract the drzee bootstrap"
  chmod -R u+rwX "$TREE" 2>/dev/null || true
  rm -rf "$TREE"
  mkdir -p "$TREE"
  local t0 t1
  t0=$(date +%s)
  bsdtar -x -p -f "$BASE_TARBALL" -C "$TREE" --numeric-owner --same-owner --no-xattrs --no-acls --strip-components "$BASE_STRIP"
  t1=$(date +%s)
  log "extracted in $((t1 - t0))s: $(find "$TREE" | wc -l) entries, $(du -sh "$TREE" | cut -f1) on disk"
}

extract_packages() {
  banner "stage: unpack drzee packages into the tree"
  write_db_entry_writer
  : > "$STATE/install-scripts.txt"
  local repo file name ver cs sha pkg t0 t1 n=0
  t0=$(date +%s)
  while IFS=$(printf '\t') read -r repo file name ver cs sha; do
    [ -n "$file" ] || continue
    pkg=$PKGCACHE/$file
    if bsdtar -tf "$pkg" | grep -qx '.INSTALL'; then
      printf '%s %s (%s)\n' "$name" "$ver" "$repo" >> "$STATE/install-scripts.txt"
    fi
    bsdtar -x -p -f "$pkg" -C "$TREE" --numeric-owner --same-owner \
      --no-xattrs --no-acls \
      --exclude='.PKGINFO' --exclude='.BUILDINFO' --exclude='.MTREE' --exclude='.INSTALL'
    PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$SCRIPT_DIR/lib" python3 "$STATE/mkdbentry.py" "$pkg" "$TREE" || die "could not register $name in the pacman db"
    n=$((n + 1))
  done < "$STATE/pkgs.tsv"
  rm -f "$TREE/.PKGINFO" "$TREE/.BUILDINFO" "$TREE/.MTREE" "$TREE/.INSTALL"
  t1=$(date +%s)
  log "unpacked $n packages in $((t1 - t0))s"
  if [ -s "$STATE/install-scripts.txt" ]; then
    warn "$(wc -l < "$STATE/install-scripts.txt") added packages ship a .INSTALL script which is NOT executed"
  fi
}

# chown(2) clears set-user-ID/set-group-ID even when the owner does not change, so
# the tree-wide ownership fix in normalize_rootfs_top_level() silently strips them
# from sudo, su, passwd, pkexec and the setgid helpers (unix_chkpwd,
# dbus-daemon-launch-helper). On the device every elevation path then fails with
# "must be owned by uid 0". The bits are re-applied from the package archives by
# scripts/lib/privileged-modes.sh (restore_privileged_modes /
# verify_privileged_modes); the helper below only collects the archive list: the
# drzee bootstrap plus every package that was unpacked into the tree.
PRIV_ARCHIVE_LIST=()

priv_archives() {
  local repo file name ver cs sha
  PRIV_ARCHIVE_LIST=("$BASE_TARBALL")
  while IFS=$(printf '\t') read -r repo file name ver cs sha; do
    [ -n "$file" ] || continue
    PRIV_ARCHIVE_LIST+=("$PKGCACHE/$file")
  done < "$STATE/pkgs.tsv"
}

# ======================================================== aarch64 exec helper
qemu_guest() {
  if is_native_arm64; then
    if [ "$(id -u)" -eq 0 ] && [ "${ELISH_IN_FAKEROOT:-0}" -eq 0 ]; then
      local -a chroot_args=()
      local arg
      for arg in "$@"; do
        if [ "$arg" = "$TREE" ]; then
          chroot_args+=("/")
        elif [[ "$arg" == "$TREE"/* ]]; then
          chroot_args+=("${arg#"$TREE"}")
        elif [[ "$arg" == *"=$TREE" ]]; then
          chroot_args+=("${arg%"$TREE"}/")
        elif [[ "$arg" == *"=$TREE"/* ]]; then
          chroot_args+=("${arg/="$TREE"\//=/}")
        else
          chroot_args+=("$arg")
        fi
      done
      env -u LD_PRELOAD chroot "$TREE" "${chroot_args[@]}"
      return $?
    fi
    if readelf -l "$1" 2>/dev/null | grep -q INTERP; then
      env -u LD_PRELOAD I18NPATH="$TREE/usr/share/i18n" GCONV_PATH="$TREE/usr/lib/gconv" \
        "$TREE/usr/lib/ld-linux-aarch64.so.1" --library-path "$TREE/usr/lib" "$@"
    else
      env -u LD_PRELOAD "$@"
    fi
    return $?
  fi
  "$QEMU" -U LD_PRELOAD -L "$TREE" "$@"
}

run_ldconfig() {
  banner "stage: rebuild the aarch64 ld.so.cache"
  rm -f "$TREE/etc/ld.so.cache"
  log "cmd: qemu-aarch64-static -L <rootfs> <rootfs>/usr/bin/ldconfig -r <rootfs>"
  qemu_guest "$TREE/usr/bin/ldconfig" -r "$TREE" 2>&1 | tee -a "$LOG" | tail -3
  [ -s "$TREE/etc/ld.so.cache" ] || die "ld.so.cache was not generated"
  log "ld.so.cache: $(stat -c %s "$TREE/etc/ld.so.cache") bytes"
}

run_locale_gen() {
  banner "stage: compile locales with the aarch64 localedef"
  local loc cs input t0 t1
  t0=$(date +%s)
  while read -r loc cs; do
    case "$loc" in ''|'#'*) continue ;; esac
    [ -n "$cs" ] || continue
    # "en_US.UTF-8 UTF-8" -> input "en_US", charset "UTF-8", name "en_US.UTF-8"
    input=$(echo "$loc" | cut -d. -f1)
    log "localedef --prefix=<rootfs> -i $input -f $cs $loc"
    qemu_guest "$TREE/usr/bin/localedef" --prefix="$TREE" -i "$input" -f "$cs" "$loc" \
      2>&1 | tee -a "$LOG" | tail -5
  done < "$CONFIG_DIR/etc/locale.gen.wanted"
  t1=$(date +%s)
  [ -s "$TREE/usr/lib/locale/locale-archive" ] || die "locale-archive missing"
  log "locale-archive: $(stat -c %s "$TREE/usr/lib/locale/locale-archive") bytes in $((t1 - t0))s"
  qemu_guest "$TREE/usr/bin/localedef" --prefix="$TREE" --list-archive | tail -4 | tee -a "$LOG"
}

# ============================================================ customise stage
CONFIG_MODE_REPORT_LINES=0
copy_rootfs_configs() {
  local source=$1 destination=$2 prefix=$3 path mode kind expected corrected=0
  local entries
  entries=$(mktemp "$STATE/config-modes.XXXXXX")
  find "$source" \( -type d -o -type f \) -printf '%y\0%m\0%P\0' > "$entries"
  cp -a --no-preserve=ownership --remove-destination "$source/." "$destination/"
  while IFS= read -r -d '' kind && IFS= read -r -d '' mode && IFS= read -r -d '' path; do
    expected=755
    if [ "$kind" = f ]; then
      case "$prefix/$path" in
        etc/sudoers|etc/sudoers.d/*) expected=440 ;;
        *) if (( !(8#$mode & 0111) )); then expected=644; fi ;;
      esac
    fi
    [ "$mode" != "$expected" ] || continue
    chmod "$expected" -- "$destination/$path"
    corrected=$((corrected + 1))
    if [ "$CONFIG_MODE_REPORT_LINES" -lt 20 ]; then
      log "configs/rootfs: /${prefix}/${path} mode $mode -> $expected"
      CONFIG_MODE_REPORT_LINES=$((CONFIG_MODE_REPORT_LINES + 1))
    fi
  done < "$entries"
  rm -f -- "$entries"
  if [ "$corrected" -eq 0 ]; then
    log "configs/rootfs ($prefix): mode normalization was a no-op (0 entries)"
  else
    log "configs/rootfs ($prefix): normalized $corrected mode(s)"
  fi
}

apply_static_configs() {
  banner "stage: install configs/rootfs"
  local dir
  for dir in etc usr; do
    if [ -d "$CONFIG_DIR/$dir" ]; then
      copy_rootfs_configs "$CONFIG_DIR/$dir" "$TREE/$dir" "$dir"
    fi
  done
  rm -f "$TREE/etc/locale.gen.wanted"
  if [ -n "${ELISH_DNS:-}" ]; then
    local ns
    for ns in $ELISH_DNS; do
      case "$ns" in *[!0-9.]*) die "ELISH_DNS must contain IPv4 addresses" ;; esac
    done
    sed -i "s/^DNS=.*/DNS=$ELISH_DNS/" "$TREE/etc/systemd/resolved.conf.d/10-fallback-dns.conf"
  fi
  [[ "$ELISH_USER" =~ ^[a-z_][a-z0-9_-]*$ ]] || die "invalid ELISH_USER: $ELISH_USER"
  [ -f "$TREE/etc/gdm/custom.conf" ] || die "missing GDM configuration in configs/rootfs"
  sed -i "s/^AutomaticLogin=.*/AutomaticLogin=$ELISH_USER/" "$TREE/etc/gdm/custom.conf"
}

apply_locales() {
  banner "stage: enable locales in /etc/locale.gen"
  python3 - "$TREE/etc/locale.gen" "$CONFIG_DIR/etc/locale.gen.wanted" <<'PYEOF'
import sys
gen_path, want_path = sys.argv[1], sys.argv[2]
wanted = []
for line in open(want_path):
    line = line.strip()
    if line and not line.startswith("#"):
        wanted.append(" ".join(line.split()))
lines = open(gen_path).read().splitlines()
out, seen = [], set()
for line in lines:
    stripped = line.strip()
    if stripped.startswith("#"):
        cand = " ".join(stripped.lstrip("#").split())
        for w in wanted:
            if cand == w:
                line = w
                seen.add(w)
                break
    out.append(line)
for w in wanted:
    if w not in seen:
        out.append(w)
open(gen_path, "w").write("\n".join(out) + "\n")
print("locale.gen activated:", wanted)
PYEOF
  { grep -v -e '^#' -e '^$' "$TREE/etc/locale.gen" || true; } | tee -a "$LOG"
}

apply_timezone() {
  banner "stage: set the timezone to Asia/Shanghai"
  [ -f "$TREE/usr/share/zoneinfo/Asia/Shanghai" ] || die "zoneinfo/Asia/Shanghai is missing"
  ln -sfn ../usr/share/zoneinfo/Asia/Shanghai "$TREE/etc/localtime"
  echo "Asia/Shanghai" > "$TREE/etc/timezone"
  log "/etc/localtime -> $(readlink "$TREE/etc/localtime")"
}

apply_users() {
  banner "stage: user $ELISH_USER, root password, wheel in sudoers"
  # 用户名与口令都可配置：
  #   ELISH_USER             默认 elish
  #   ELISH_DEFAULT_PASSWORD 默认 elish（官方 Release 用这个）
  #   ROOT_PASSWORD          默认 1234
  # salt 仍然每次随机，避免同一份 /etc/shadow 被跨镜像复现。
  local hash pass root_hash
  pass="${ELISH_DEFAULT_PASSWORD:-elish}"
  root_hash=$(openssl passwd -6 -salt "$(head -c 12 /dev/urandom | base64 | tr -d '/+=' | head -c 16)" "${ROOT_PASSWORD:-1234}")
  hash=$(openssl passwd -6 -salt "$(head -c 12 /dev/urandom | base64 | tr -d '/+=' | head -c 16)" "$pass")
  log "user: $ELISH_USER (uid 1000)"
  log "user password configured (not printed)"
  if [ "${ROOT_PASSWORD:-1234}" = "1234" ]; then
    warn "root password is the default 1234 -- change it on the device if this image is public"
  fi
  chmod 0600 "$TREE/etc/shadow" "$TREE/etc/gshadow" 2>/dev/null || true
  python3 - "$TREE" "$hash" "$root_hash" "$ELISH_USER" <<'PYEOF'
import sys, os, subprocess
tree, pw_hash, root_hash, USER = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
UID, GID = 1000, 1000
SUPP = ("wheel", "audio", "video", "input", "render")

def read(p):
    with open(os.path.join(tree, p)) as f:
        return [l.rstrip("\n") for l in f if l.strip()]


def write(p, lines, mode=None):
    path = os.path.join(tree, p)
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
    if mode:
        os.chmod(path, mode)


pw = [l for l in read("etc/passwd") if l.split(":")[2] != str(UID)]
pw.append(":".join([USER, "x", str(UID), str(GID), "", "/home/" + USER, "/bin/bash"]))
write("etc/passwd", pw, 0o644)

sh, out = read("etc/shadow"), []
for line in sh:
    f = line.split(":")
    if f[0] in (USER, "alarm"):
        continue
    if f[0] == "root":
        f[1] = root_hash
        line = ":".join(f)
    out.append(line)
out.append(":".join([USER, pw_hash, "19000", "0", "99999", "7", "", "", ""]))
write("etc/shadow", out, 0o600)

gr = [l for l in read("etc/group") if l.split(":")[2] != str(GID)]
names = [l.split(":")[0] for l in gr]
# the stock "alarm" user is removed above, so drop it from every member list
for _i, _line in enumerate(gr):
    _f = _line.split(":")
    if len(_f) == 4 and _f[3]:
        _f[3] = ",".join([m for m in _f[3].split(",") if m and m != "alarm"])
        gr[_i] = ":".join(_f)
for g in SUPP:
    if g not in names:
        continue
    for i, line in enumerate(gr):
        f = line.split(":")
        if f[0] != g:
            continue
        members = [m for m in f[3].split(",") if m]
        if USER not in members:
            members.append(USER)
        f[3] = ",".join(members)
        gr[i] = ":".join(f)
missing = set(SUPP) - set(names)
if missing:
    sys.exit("missing required groups: " + ", ".join(sorted(missing)))
gr.append(":".join([USER, "x", str(GID), ""]))
write("etc/group", gr, 0o644)

gs = dict((row.split(":", 1)[0], row.split(":")) for row in read("etc/gshadow"))
out = []
for line in gr:
    name, _, _, members = line.split(":")
    row = gs.get(name, [name, "!", "", ""])
    row[3] = members
    out.append(":".join(row))
write("etc/gshadow", out, 0o600)

home = os.path.join(tree, "home", USER)
subprocess.run(["rm", "-rf", os.path.join(tree, "home", "alarm")], check=False)
os.makedirs(home, exist_ok=True)
os.chown(home, UID, GID)
os.chmod(home, 0o755)
print("created user", USER, "uid", UID, "gid", GID)
PYEOF
  log "passwd entry: $(grep "^$ELISH_USER:" "$TREE/etc/passwd")"
  log "shadow: root=$(cut -d: -f2 "$TREE/etc/shadow" | head -1 | cut -c1-3)... elish_hash_method=$(cut -d'$' -f2 <<< "$hash")"
  log "group wheel: $(grep '^wheel:' "$TREE/etc/group")"
}

apply_sudoers() {
  banner "stage: activate the %wheel entry in /etc/sudoers"
  local f=$TREE/etc/sudoers
  if [ ! -f "$f" ]; then
    warn "/etc/sudoers is missing (sudo package not installed?)"
    return 0
  fi
  chmod 0640 "$f"
  python3 - "$f" <<'PYEOF'
import sys
path = sys.argv[1]
want = "%wheel ALL=(ALL:ALL) ALL"
key = want.replace(" ", "")
lines = open(path).read().splitlines()
done = False
for i, line in enumerate(lines):
    s = line.strip()
    if s.startswith("#") and s.lstrip("#").strip().replace(" ", "") == key:
        lines[i] = want
        done = True
if not done and want not in lines:
    lines.append(want)
open(path, "w").write("\n".join(lines) + "\n")
print("sudoers %wheel line active:", done)
PYEOF
  chmod 440 "$f"
  qemu_guest "$TREE/usr/bin/visudo" -c -f "$TREE/etc/sudoers" 2>&1 | tee -a "$LOG" || warn "visudo check returned non-zero"
  { grep -n '^%wheel' "$f" || true; } | tee -a "$LOG"
}

prune_boot() {
  banner "stage: prune kernel and initramfs from /boot (they belong on boot_b)"
  local before after
  before=$(du -sb "$TREE/boot" | cut -f1)
  find "$TREE/boot" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  mkdir -p "$TREE/boot"
  after=$(du -sb "$TREE/boot" | cut -f1)
  log "/boot pruned: $before -> $after bytes; no kernel/initramfs shipped in this rootfs"
  { ls -la "$TREE/boot" 2>/dev/null || true; } | tee -a "$LOG"
}

systemd_enable() {
  local unit=$1 dir src install target alias link
  src=""
  for dir in usr/lib/systemd/system etc/systemd/system; do
    if [ -f "$TREE/$dir/$unit" ]; then src=/$dir/$unit; break; fi
  done
  if [ -z "$src" ]; then
    warn "systemd unit not present in the rootfs: $unit (enable skipped)"
    return 0
  fi
  install=$(awk '/^[[]/{f=0} /^[[]Install[]]/{f=1} f' "$TREE$src")
  echo "$install" | sed -n 's/^WantedBy=//p' | tr ' ' '\n' | while read -r target; do
    [ -n "$target" ] || continue
    mkdir -p "$TREE/etc/systemd/system/$target.wants"
    ln -sfn "$(realpath -m --relative-to="$TREE/etc/systemd/system/$target.wants" "$TREE$src")" \
      "$TREE/etc/systemd/system/$target.wants/$unit"
  done
  echo "$install" | sed -n 's/^RequiredBy=//p' | tr ' ' '\n' | while read -r target; do
    [ -n "$target" ] || continue
    mkdir -p "$TREE/etc/systemd/system/$target.requires"
    ln -sfn "$(realpath -m --relative-to="$TREE/etc/systemd/system/$target.requires" "$TREE$src")" \
      "$TREE/etc/systemd/system/$target.requires/$unit"
  done
  echo "$install" | sed -n 's/^Alias=//p' | tr ' ' '\n' | while read -r alias; do
    [ -n "$alias" ] || continue
    mkdir -p "$TREE/etc/systemd/system"
    ln -sfn "$(realpath -m --relative-to="$TREE/etc/systemd/system" "$TREE$src")" \
      "$TREE/etc/systemd/system/$alias"
  done
  log "enabled $unit (from $src)"
}

enable_user_unit_link() {
  local unit=$1 link=$TREE/etc/systemd/user/$2 src
  src=$TREE/usr/lib/systemd/user/$unit
  if [ ! -f "$src" ]; then
    warn "user unit missing: $unit (skipping /etc/systemd/user/$2)"
    return 0
  fi
  mkdir -p "$(dirname "$link")"
  ln -sfnT "$(realpath --relative-to="$(dirname "$link")" "$src")" "$link"
  log "enabled user unit link /etc/systemd/user/$2 -> /usr/lib/systemd/user/$unit"
}

install_keyring_setup() {
  local unit_dir=$TREE/etc/systemd/system
  local repo_key_fpr=${ELISH_REPO_KEY_FPR:-}
  local gpgdir
  if [ -z "$repo_key_fpr" ] && [ -f "$TREE/etc/pacman.d/elish-repo.key" ]; then
    gpgdir=$(mktemp -d)
    chmod 700 "$gpgdir"
    repo_key_fpr=$(
      trap 'gpgconf --homedir "$gpgdir" --kill all >/dev/null 2>&1 || true; rm -rf -- "$gpgdir"' EXIT
      gpg --batch --no-options --no-autostart --no-default-keyring --homedir "$gpgdir" \
        --show-keys --with-colons "$TREE/etc/pacman.d/elish-repo.key" 2>/dev/null |
      awk -F: '$1=="pub"{want=1} $1=="fpr" && want{print $10; exit}'
    ) || true
    rm -rf -- "$gpgdir"
    if [ -z "$repo_key_fpr" ]; then
      die "could not read a fingerprint from /etc/pacman.d/elish-repo.key; set ELISH_REPO_KEY_FPR explicitly"
    fi
    log "auto-detected ELISH_REPO_KEY_FPR=$repo_key_fpr from /etc/pacman.d/elish-repo.key"
  fi
  if [ -n "$repo_key_fpr" ] && ! [[ "$repo_key_fpr" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    die "ELISH_REPO_KEY_FPR must be a 40-digit hex fingerprint"
  fi
  if [ -z "$repo_key_fpr" ]; then
    warn "ELISH_REPO_KEY_FPR not set: /etc/pacman.d/elish-repo.key (when present) is imported but not locally signed"
  fi
  [ -s "$TREE/usr/share/pacman/keyrings/archlinux.gpg" ] || die "archlinux-keyring payload missing"
  install -D -m 644 "$DRZEE_KEY" "$TREE/etc/pacman.d/drzee.key"
  install -d "$TREE/usr/local/libexec"
  cat > "$TREE/usr/local/libexec/elish-init-pacman-keyring" <<'EOF'
#!/usr/bin/bash
set -euo pipefail

run_step() {
    local step=$1 rc
    shift
    printf 'keyring: %s\n' "$step" >&2
    if "$@"; then
        return 0
    else
        rc=$?
        printf 'keyring: %s failed (rc=%d). To retry this step:' "$step" "$rc" >&2
        printf ' %q' sudo "$@" >&2
        printf '\n' >&2
        exit "$rc"
    fi
}

if [ ! -w /etc ] || [ ! -w /etc/pacman.d ]; then
    printf '%s\n' 'keyring: check writable /etc and /etc/pacman.d failed (rc=1). Try: findmnt -T /etc; sudo /usr/local/libexec/elish-init-pacman-keyring' >&2
    exit 1
fi
run_step 'initialize pacman keyring' /usr/bin/pacman-key --init
run_step 'populate Arch Linux keys' /usr/bin/pacman-key --populate archlinux
run_step 'import drzee key' /usr/bin/pacman-key --add /etc/pacman.d/drzee.key
run_step 'locally sign drzee key' /usr/bin/pacman-key --lsign-key 9B2C213B21883BB65CE2FB900CF25682E6BA0751
if [ -f /etc/pacman.d/elish-repo.key ]; then
    run_step 'import elish repo key' /usr/bin/pacman-key --add /etc/pacman.d/elish-repo.key
    elish_repo_fpr=${ELISH_REPO_KEY_FPR:-__ELISH_REPO_KEY_FPR__}
    if [ -n "$elish_repo_fpr" ]; then
        run_step 'locally sign elish repo key' /usr/bin/pacman-key --lsign-key "$elish_repo_fpr"
    else
        printf 'keyring: ELISH_REPO_KEY_FPR is not set; skipping local signing of the elish repo key\n' >&2
    fi
else
    printf 'keyring: /etc/pacman.d/elish-repo.key not present; skipping elish repo key\n' >&2
fi
run_step 'write completion marker' /usr/bin/touch /etc/pacman.d/gnupg/.elish-initialized
EOF
  if [ -n "$repo_key_fpr" ]; then
    sed -i "s/__ELISH_REPO_KEY_FPR__/$repo_key_fpr/" "$TREE/usr/local/libexec/elish-init-pacman-keyring"
  else
    sed -i "s/__ELISH_REPO_KEY_FPR__//" "$TREE/usr/local/libexec/elish-init-pacman-keyring"
  fi
  chmod 755 "$TREE/usr/local/libexec/elish-init-pacman-keyring"
  mkdir -p "$unit_dir"
  cat > "$unit_dir/elish-pacman-keyring.service" <<'EOF'
[Unit]
Description=Initialize the Arch Linux and drzee pacman keyring
ConditionPathExists=!/etc/pacman.d/gnupg/.elish-initialized
ConditionPathIsReadWrite=/etc
After=local-fs.target systemd-remount-fs.service systemd-sysusers.service
Before=NetworkManager.service gdm.service sshd.service

[Service]
Type=oneshot
TimeoutStartSec=300
ExecStart=/usr/local/libexec/elish-init-pacman-keyring
# Only runs when the step above succeeded, so a failed init keeps retrying and a
# successful one stops the retry timer for the rest of this boot.
ExecStartPost=/usr/bin/systemctl stop elish-pacman-keyring.timer

[Install]
WantedBy=multi-user.target
EOF
  cat > "$unit_dir/elish-pacman-keyring.timer" <<'EOF'
[Unit]
Description=Retry initialization of the pacman keyring
# Once the keyring is initialised the retry timer has nothing left to do; the
# condition keeps it from arming again on later boots.
ConditionPathExists=!/etc/pacman.d/gnupg/.elish-initialized

[Timer]
OnBootSec=60s
OnUnitInactiveSec=120s

[Install]
WantedBy=timers.target
EOF
}

apply_systemd() {
  banner "stage: enable systemd units"
  local u unit_dir=$TREE/etc/systemd/system first_vt=tty1
  install_keyring_setup
  install -d "$unit_dir/chronyd.service.d"
  printf '[Unit]\nAfter=network.target\n' > "$unit_dir/chronyd.service.d/10-network-order.conf"
  for u in NetworkManager.service chronyd.service systemd-resolved.service \
           bluetooth.service systemd-oomd.service sshd.service sshdgenkeys.service \
           gdm.service wlp-mac.service wlp-mac.timer \
           elish-bt-mac.timer elish-bt-autoconnect.timer \
           log2ram.service elish-pacman-keyring.service elish-pacman-keyring.timer \
           elish-powerprofiles.service upower.service \
           elish-abl-mark-success.service elish-debug.service \
           elish-charge-control.service elish-airoha-gnss.service; do
    systemd_enable "$u"
  done
  if [ -x "$TREE/usr/bin/hexagonrpcd" ]; then
    systemd_enable hexagonrpcd-sdsp.service
  elif [ -f "$TREE/usr/lib/systemd/system/hexagonrpcd-sdsp.service" ] ||
       [ -f "$TREE/usr/lib/systemd/system/elish-qcom-rootfs.service" ] ||
       [ -f "$unit_dir/hexagonrpcd-sdsp.service" ] || [ -f "$unit_dir/elish-qcom-rootfs.service" ]; then
    warn "hexagonrpcd missing from the rootfs (artifacts expected in $HEXAGONRPCD_DIR); run bash scripts/build-hexagonrpcd.sh"
  fi
  # iio-sensor-proxy is a static unit: no [Install] section and the package
  # ships no D-Bus activation file, so without this link nothing ever starts
  # it and the sensors stay invisible to GNOME.
  if [ -f "$TREE/usr/lib/systemd/system/iio-sensor-proxy.service" ]; then
    ln -sfn /usr/lib/systemd/system/iio-sensor-proxy.service \
      "$unit_dir/multi-user.target.wants/iio-sensor-proxy.service"
  fi
  enable_user_unit_link pipewire.socket sockets.target.wants/pipewire.socket
  enable_user_unit_link pipewire-pulse.socket sockets.target.wants/pipewire-pulse.socket
  enable_user_unit_link wireplumber.service pipewire.service.wants/wireplumber.service
  enable_user_unit_link wireplumber.service pipewire-session-manager.service
  # The accelerometer reaches userspace through libssc, not iio-sensor-proxy,
  # so orientation is driven by this session service (bug.md B-162).
  enable_user_unit_link elish-autorotate.service graphical-session.target.wants/elish-autorotate.service
  # Apply stock HyperOS 1 display color ICC profile on first session if unset.
  enable_user_unit_link elish-display-color.service graphical-session.target.wants/elish-display-color.service
  # On-demand PipeWire/libcamera -> v4l2loopback bridge for WeChat/WebRTC.
  enable_user_unit_link elish-camera-bridge.service graphical-session.target.wants/elish-camera-bridge.service
  [ -f "$TREE/usr/lib/systemd/system/gdm.service" ] || die "GDM unit missing"
  ln -sfn /usr/lib/systemd/system/gdm.service "$unit_dir/display-manager.service"
  ln -sfn /usr/lib/systemd/system/graphical.target "$unit_dir/default.target"
  ln -sfn /dev/null "$unit_dir/fstrim.timer"
  ln -sfn /dev/null "$unit_dir/systemd-time-wait-sync.service"
  ln -sfn /dev/null "$unit_dir/systemd-networkd-wait-online.service"
  # Thread placement daemon disabled by default (bug.md B-206): user-reported
  # compile freezes, hard resets and software corruption. The binary, config and
  # unit stay installed so manual opt-in is still possible after unmasking.
  ln -sfn /dev/null "$unit_dir/schedplace.service"
  local schedplace_link
  for schedplace_link in "$unit_dir"/*.wants/schedplace.service \
                         "$TREE/usr/lib/systemd/system"/*.wants/schedplace.service \
                         "$unit_dir"/*.requires/schedplace.service \
                         "$TREE/usr/lib/systemd/system"/*.requires/schedplace.service; do
    if [ -L "$schedplace_link" ]; then
      rm -- "$schedplace_link"
      log "removed schedplace enablement: $schedplace_link"
    fi
  done
  # Redundant here: NetworkManager manages the only link (networkd reports it
  # unmanaged), chronyd keeps the clock, and there is no systemd-boot, TPM, homed
  # user or sysext/confext. Masking also stops a package upgrade from re-enabling
  # them through a preset.
  #
  # Boot-time savers masked for the same reason:
  #   alsa-restore.service / alsa-state.service: alsactl restore of a 334 KB
  #     asound.state took 6.9 s and fails on read-only controls (HPHL/HPHR
  #     Impedance, HPH Type). Audio is configured by UCM2 through PipeWire at
  #     session start, so restoring a stale snapshot is not needed.
  #   archlinux-keyring-wkd-sync.timer/service: weekly persistent WKD refresh ran
  #     on the first boot after flash and took 1 min 46 s of network/CPU work in
  #     the background; keyring updates arrive with the archlinux-keyring package.
  for u in alsa-restore.service alsa-state.service \
           archlinux-keyring-wkd-sync.timer archlinux-keyring-wkd-sync.service; do
    ln -sfn /dev/null "$unit_dir/$u"
  done
  # Every networkd unit has to go, including the varlink metrics sockets: a socket
  # that is still armed keeps triggering the masked service on a real boot.
  for u in systemd-networkd.service systemd-networkd.socket \
           systemd-networkd-varlink.socket systemd-networkd-varlink-metrics.socket \
           systemd-networkd-persistent-storage.service systemd-networkd-wait-online@.service \
           systemd-networkd-resolve-hook.socket systemd-timesyncd.service \
           systemd-homed.service systemd-homed-activate.service \
           systemd-sysext.service systemd-confext.service \
           systemd-tpm2-clear.service systemd-boot-update.service \
           systemd-boot-clear-sysfail.service; do
    ln -sfn /dev/null "$unit_dir/$u"
  done
  rm -f "$unit_dir/network-online.target.wants/systemd-networkd-wait-online.service"
  log "systemd-networkd-wait-online masked (NetworkManager manages networking)"
  local timesync_link
  for timesync_link in {"$unit_dir","$TREE/usr/lib/systemd/system"}/*.{wants,requires}/systemd-timesyncd.service \
                       {"$unit_dir","$TREE/usr/lib/systemd/system"}/dbus-org.freedesktop.timesync1.service; do
    if [ -L "$timesync_link" ]; then
      rm -- "$timesync_link"
      log "removed systemd-timesyncd enablement: $timesync_link"
    fi
  done
  log "systemd-time-wait-sync masked"
  ln -sfn /dev/null "$unit_dir/systemd-firstboot.service"
  rm -f "$unit_dir/sysinit.target.wants/systemd-firstboot.service" \
        "$TREE/usr/lib/systemd/system/sysinit.target.wants/systemd-firstboot.service"
  log "systemd-firstboot masked"
  local cryptenroll_want
  for cryptenroll_want in "$unit_dir"/*.wants/systemd-cryptenroll-firstboot.service \
                         "$TREE/usr/lib/systemd/system"/*.wants/systemd-cryptenroll-firstboot.service; do
    if [ -e "$cryptenroll_want" ] || [ -L "$cryptenroll_want" ]; then
      ln -sfn /dev/null "$unit_dir/systemd-cryptenroll-firstboot.service"
      rm -f "$cryptenroll_want"
      log "systemd-cryptenroll-firstboot dependency removed: $cryptenroll_want"
    fi
  done
  # The bootstrap enables a console on the VT reserved for GDM.
  rm -f "$unit_dir/getty.target.wants/getty@$first_vt.service" \
        "$unit_dir/timers.target.wants/fstrim.timer" \
        "$unit_dir/multi-user.target.wants/systemd-networkd.service" \
        "$unit_dir/sockets.target.wants/systemd-networkd.socket"
  log "GDM enabled: $(readlink "$unit_dir/display-manager.service")"
  log "default target: $(readlink "$unit_dir/default.target")"
  log "fstrim.timer masked"
  log "schedplace.service masked (thread placement disabled by default)"
}

install_modules() {
  # Rootfs needs the full modules.tar.zst. build-release uses .build/modstage for initramfs only.
  banner "stage: kernel modules (from the kernel module build)"
  if [ "$KERNEL_PKG_INSTALLED" -eq 1 ]; then
    log "linux-elish package already installed the module tree; --modules is ignored"
    return 0
  fi
  if [ -z "$MODULES_DIR" ]; then
    warn "--modules not given; module installation SKIPPED"
    return 0
  fi
  local src kver ex d b libs subtree
  local -a missing=()
  local module_pattern=".*\.ko(\.(gz|xz|zst))?"
  if [ -f "$MODULES_DIR" ]; then
    ex=$WORK/modules-extract
    rm -rf "$ex"
    mkdir -p "$ex"
    bsdtar -x -f "$MODULES_DIR" -C "$ex" --no-same-owner
    src=$ex/lib/modules
    log "unpacked modules archive: $MODULES_DIR"
  elif [ -d "$MODULES_DIR/lib/modules" ]; then
    src=$MODULES_DIR/lib/modules
  elif [ -d "$MODULES_DIR" ]; then
    src=$MODULES_DIR
  else
    warn "modules source $MODULES_DIR does not exist; SKIPPED"
    return 0
  fi
  kver=$(ls "$src" 2>/dev/null | grep -E '^[0-9]' | head -1 || true)
  if [ -z "$kver" ]; then
    # 常见误用：把 --modules 指到 lib/modules/<kver> 而不是 lib/modules。
    # 静默跳过会导致镜像里没有面板/GPU 模块，首次开机黑屏，所以这里直接失败。
    warn "no <kernelrelease> directory under $src"
    die "--modules expects the directory that CONTAINS <kernelrelease> (e.g. .../lib/modules), got: $MODULES_DIR"
  fi
  log "modules in the tree BEFORE install: $(ls "$TREE/lib/modules" 2>/dev/null | tr '\n' ' ')"
  if [ -d "$TREE/lib/modules" ]; then
    for d in "$TREE"/lib/modules/*; do
      [ -d "$d" ] || continue
      b=$(basename "$d")
      if [ "$b" != "$kver" ]; then
        log "removing stale module tree lib/modules/$b (not the running kernel)"
        rm -rf "$d"
      fi
    done
  fi
  mkdir -p "$TREE/lib/modules"
  rm -rf "$TREE/lib/modules/$kver"
  cp -a "$src/$kver" "$TREE/lib/modules/"
  log "modules in the tree AFTER install: $(ls "$TREE/lib/modules" | tr '\n' ' ')"
  local installed=$TREE/lib/modules/$kver
  libs=$(find "$installed" -regextype posix-extended -type f -regex "$module_pattern" | wc -l)
  log "copied $libs module files into lib/modules/$kver"
  for subtree in kernel/sound kernel/drivers/bluetooth kernel/drivers/input; do
    if [ ! -d "$installed/$subtree" ] ||
       [ -z "$(find "$installed/$subtree" -regextype posix-extended -type f -regex "$module_pattern" -print -quit)" ]; then
      missing+=("$subtree")
    fi
  done
  if [ "$libs" -lt 50 ] || [ "${#missing[@]}" -gt 0 ]; then
    warn "--modules looks like a trimmed initramfs module set ($libs modules, missing module directories: ${missing[*]:-none}). The rootfs needs the complete modules.tar.zst."
  fi
  log "cmd: depmod -b <rootfs> $kver"
  depmod -b "$TREE" "$kver" 2>&1 | tee -a "$LOG"
  log "modules.dep lines: $(wc -l < "$TREE/lib/modules/$kver/modules.dep" 2>/dev/null) ; modules.dep.bin: $(stat -c %s "$TREE/lib/modules/$kver/modules.dep.bin" 2>/dev/null) bytes"
  log "modules.alias lines: $(wc -l < "$TREE/lib/modules/$kver/modules.alias" 2>/dev/null)"
  if [ -f "$TREE/lib/modules/$kver/kernel/drivers/gpu/drm/panel/panel-novatek-nt36523.ko.zst" ]; then
    log "panel module present: lib/modules/$kver/kernel/drivers/gpu/drm/panel/panel-novatek-nt36523.ko.zst ($(stat -c %s "$TREE/lib/modules/$kver/kernel/drivers/gpu/drm/panel/panel-novatek-nt36523.ko.zst") bytes)"
  else
    warn "panel-novatek-nt36523.ko.zst NOT found in lib/modules/$kver"
  fi
}

install_headers() (
  banner "stage: kernel headers"
  if [ -z "$HEADERS_PATH" ]; then
    warn "--headers not given; kernel headers installation SKIPPED"
    return 0
  fi
  local src=$HEADERS_PATH scratch krel name moddir
  local -a candidates=()
  if [ -f "$src" ]; then
    scratch=$(mktemp -d "$WORK/headers-extract.XXXXXX")
    trap 'rm -rf -- "$scratch"' EXIT
    bsdtar -x -f "$src" -C "$scratch" --no-same-owner
    src=$scratch
  fi
  if [ -d "$src/usr/src" ]; then
    for name in "$src"/usr/src/linux-headers-*; do
      [ ! -d "$name" ] || candidates+=("$name")
    done
    [ "${#candidates[@]}" -eq 1 ] || die "expected exactly one linux-headers tree under $src/usr/src"
    src=${candidates[0]}
  fi
  [ -f "$src/Makefile" ] && [ -s "$src/Module.symvers" ] || die "incomplete kernel headers: $src"
  if [ -s "$src/include/config/kernel.release" ]; then
    krel=$(cat "$src/include/config/kernel.release")
  else
    name=$(basename "$(realpath "$src")")
    krel=${name#linux-headers-}
  fi
  [[ "$krel" =~ ^[0-9][A-Za-z0-9._+-]*$ ]] || die "invalid kernelrelease in $src: $krel"
  name=linux-headers-$krel
  moddir=$TREE/usr/lib/modules/$krel
  mkdir -p "$TREE/usr/src/$name" "$moddir"
  cp -a --no-preserve=ownership "$src/." "$TREE/usr/src/$name/"
  ln -sfnT "../../../src/$name" "$moddir/build"
  ln -sfnT "../../../src/$name" "$moddir/source"
  log "installed kernel headers: usr/src/$name"
  bash "$SCRIPT_DIR/check-kernel-headers.sh" --headers "$TREE/usr/src/$name" --krel "$krel" \
    || die "the headers tree at $src cannot run on the device (build-host Kbuild helpers or wrong kernelrelease)"
)

# ===================================================== linux-elish + /boot/ESP
# The kernel is a real pacman package (packages/local/linux-elish, built by
# scripts/build-kernel-pkg.sh). It owns
#   /usr/lib/modules/<krel>/{vmlinuz,pkgbase,kernel/**,modules.*}
#   /boot/dtbs/qcom/sm8250-xiaomi-elish-{csot,boe,csot-fpc,boe-fpc}.dtb
# and linux-elish-headers owns /usr/lib/modules/<krel>/build. Installing it with
# mkdbentry.py keeps 'pacman -Q linux-elish' working on the device and makes a
# later 'pacman -U' replace it instead of colliding with an unowned file.

# Echo the real package archives matching <dir>/<glob>, one per line.
# The glob *.pkg.tar.* also matches the ".pkg.tar.zst.sha256" sidecar that
# build-kernel-pkg.sh writes next to each package; that sidecar sorts after the
# package itself, so "newest wins" picked it and bsdtar died with
# "Unrecognized archive format". Sidecars, signatures and -debug- packages are
# never installable.
_pkg_files() { # $1=dir  $2=glob
  local dir=$1 glob=$2 f
  for f in "$dir"/$glob; do
    [ -f "$f" ] || continue
    case $f in
      *.pkg.tar.zst|*.pkg.tar.xz|*.pkg.tar.gz|*.pkg.tar.bz2|*.pkg.tar.lz4) ;;
      *) continue ;;
    esac
    case ${f##*/} in *-debug-*) continue ;; esac
    printf '%s\n' "$f"
  done
}

# Echo the package files to install: linux-elish first, then linux-elish-headers
# when the build produced it. An explicit --kernel-pkg wins; a directory means the
# newest package of each name inside it. Nothing is echoed when no kernel package
# exists and --kernel-pkg was not given (the --modules path stays valid).
_kernel_pkg_candidates() {
  local src=$KERNEL_PKG dir='' pkg
  if [ -z "$src" ]; then
    dir=${LOCAL_PKGS_DIR:-$BUILD_ROOT/local-pkgs}
    [ -d "$dir" ] || return 0
  elif [ -f "$src" ]; then
    case ${src##*/} in
      linux-elish-headers-*) printf '%s\n' "$src"; return 0 ;;
      *) dir=$(dirname "$src") ;;
    esac
  elif [ -d "$src" ]; then
    dir=$src
  else
    die "--kernel-pkg $src does not exist"
  fi
  if [ -n "$KERNEL_PKG" ] && [ -f "$KERNEL_PKG" ]; then
    printf '%s\n' "$KERNEL_PKG"
  else
    pkg=$(_pkg_files "$dir" 'linux-elish-[0-9]*.pkg.tar.*' | sort -V | tail -1)
    [ -n "$pkg" ] || return 0
    printf '%s\n' "$pkg"
  fi
  pkg=$(_pkg_files "$dir" 'linux-elish-headers-[0-9]*.pkg.tar.*' | sort -V | tail -1)
  [ -z "$pkg" ] || printf '%s\n' "$pkg"
  return 0
}

install_kernel_packages() {
  banner "stage: linux-elish kernel package"
  local -a pkgs=()
  local pkg name ver krel d dtb
  KERNEL_PKG_INSTALLED=0
  KERNEL_PKG_KREL=""
  mapfile -t pkgs < <(_kernel_pkg_candidates)
  if [ ${#pkgs[@]} -eq 0 ]; then
    if [ -n "$KERNEL_PKG" ]; then
      die "--kernel-pkg $KERNEL_PKG does not contain a linux-elish-*.pkg.tar.*"
    fi
    warn "no linux-elish package found in ${LOCAL_PKGS_DIR:-$BUILD_ROOT/local-pkgs}; /boot stays empty (pass --kernel-pkg or --modules)"
    return 0
  fi
  for pkg in "${pkgs[@]}"; do
    name=$(bsdtar -xOf "$pkg" .PKGINFO | sed -n 's/^pkgname = //p')
    ver=$(bsdtar -xOf "$pkg" .PKGINFO | sed -n 's/^pkgver = //p')
    [ -n "$name" ] || die "no .PKGINFO in $pkg"
    for d in "$TREE"/var/lib/pacman/local/"$name"-*; do
      [ -d "$d" ] || continue
      rm -rf -- "$d"
    done
    bsdtar -x -p -f "$pkg" -C "$TREE" --numeric-owner --same-owner \
      --no-xattrs --no-acls \
      --exclude='.PKGINFO' --exclude='.BUILDINFO' --exclude='.MTREE' --exclude='.INSTALL'
    PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$SCRIPT_DIR/lib" python3 "$STATE/mkdbentry.py" "$pkg" "$TREE" \
      || die "could not register $name in the pacman db"
    printf '%s %s local\n' "$name" "$ver" >> "$STATE/local-pkgs.txt"
    log "installed kernel package $name $ver"
    if [ "$name" = linux-elish ]; then
      KERNEL_PKG_KREL=$(bsdtar -tf "$pkg" | sed -n 's|^usr/lib/modules/\([^/]*\)/pkgbase$|\1|p' | head -1 || true)
    fi
  done
  krel=$KERNEL_PKG_KREL
  if [ -z "$krel" ]; then
    krel=$(ls "$TREE/usr/lib/modules" 2>/dev/null | head -1 || true)
  fi
  [ -n "$krel" ] || die "the linux-elish package did not install any module tree"
  KERNEL_PKG_KREL=$krel
  # Only the running kernel's module tree may stay: a second tree in the image
  # makes depmod/mkinitcpio pick the wrong one and doubles the size.
  for d in "$TREE"/lib/modules/*; do
    [ -d "$d" ] || continue
    [ "$(basename "$d")" = "$krel" ] || {
      log "removing stale module tree lib/modules/$(basename "$d")"
      rm -rf -- "$d"
    }
  done
  need_cmd depmod
  log "cmd: depmod -b <rootfs> $krel"
  depmod -b "$TREE" "$krel" 2>&1 | tee -a "$LOG"
  log "modules.dep lines: $(wc -l < "$TREE/lib/modules/$krel/modules.dep" 2>/dev/null)"
  [ -s "$TREE/usr/lib/modules/$krel/vmlinuz" ] || die "the linux-elish package does not ship /usr/lib/modules/$krel/vmlinuz (the EFI-stub Image): /boot/vmlinuz-linux-elish cannot be created"
  for dtb in csot boe csot-fpc boe-fpc; do
    [ -s "$TREE/boot/dtbs/qcom/sm8250-xiaomi-elish-$dtb.dtb" ] || \
      die "linux-elish does not ship /boot/dtbs/qcom/sm8250-xiaomi-elish-$dtb.dtb"
  done
  log "kernel $krel: vmlinuz + all four elish dtbs present"
  # A linux-elish-headers tree with build-host Kbuild helpers installs cleanly and
  # only fails on the device's first out-of-tree module build (B-183). The package
  # may come from an older run (build-full-image.yml reuses the boot artifact), so
  # the tree that actually landed in the image is what gets checked.
  if [ -e "$TREE/usr/lib/modules/$krel/build" ]; then
    bash "$SCRIPT_DIR/check-kernel-headers.sh" --headers "$TREE/usr/lib/modules/$krel/build" \
      --krel "$krel" \
      || die "the installed linux-elish-headers tree cannot run on the device (build-host Kbuild helpers or wrong kernelrelease)"
  fi
  KERNEL_PKG_INSTALLED=1
}

# Run an aarch64 command with $TREE as its root inside a private mount
# namespace (unshare --mount --propagation private). mkinitcpio parses ELF
# files, writes scratch files into /tmp and reads /etc/mkinitcpio*: it cannot
# be run against a path prefix the way ldconfig -r can, so it needs a real
# chroot.
#
# Never use `mount --rbind /dev` or `umount -l` in the host mount namespace
# (bug.md B-177): /dev is a shared mount on systemd hosts, so lazy-unmounting
# a recursive bind propagates back and detaches the host's /dev/shm and
# /dev/pts. Instead, isolate the entire chroot in a private mount namespace
# with a private tmpfs /dev populated only with single-node bind mounts, a
# fresh proc, and an empty private tmpfs /sys (no host hardware visible).
# The kernel reaps all mounts atomically when the unshare subshell exits.
rootfs_run() {
  is_native_arm64 || [ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || \
    die "running mkinitcpio inside the rootfs needs aarch64 execution: build on an aarch64 host, or register binfmt_misc (qemu-user-static) on $(uname -m). --modules installs the kernel modules without an initramfs."
  [ "$(id -u)" -eq 0 ] || \
    die "running mkinitcpio inside the rootfs needs root: sudo env FAKEROOTKEY=1 bash scripts/build-rootfs.sh ..."
  need_cmd unshare
  unshare --mount --propagation private bash -eu -s -- "$TREE" "$@" <<'CHROOT_GUEST'
tree=$1
shift
if [ -d "$tree/dev" ] && [ ! -e "$tree/dev/null" ]; then
  mount -t tmpfs -o mode=0755,nosuid tmpfs "$tree/dev"
  for n in null zero full random urandom tty console ptmx; do
    [ -e "/dev/$n" ] || continue
    touch "$tree/dev/$n"
    mount --bind "/dev/$n" "$tree/dev/$n"
  done
  mkdir -p "$tree/dev/pts" "$tree/dev/shm"
  ln -s /proc/self/fd "$tree/dev/fd"
  ln -s /proc/self/fd/0 "$tree/dev/stdin"
  ln -s /proc/self/fd/1 "$tree/dev/stdout"
  ln -s /proc/self/fd/2 "$tree/dev/stderr"
  mount -t devpts -o gid=5,mode=620,ptmxmode=0666 devpts "$tree/dev/pts" 2>/dev/null || true
  mount -t tmpfs -o mode=1777,nosuid,nodev tmpfs "$tree/dev/shm"
fi
if [ -d "$tree/proc" ] && [ -z "$(ls -A "$tree/proc" 2>/dev/null)" ]; then
  mount -t proc proc "$tree/proc"
fi
if [ -d "$tree/sys" ] && [ -z "$(ls -A "$tree/sys" 2>/dev/null)" ]; then
  mount -t tmpfs -o mode=0755,nosuid,nodev tmpfs "$tree/sys"
fi
exec env -u LD_PRELOAD chroot "$tree" "$@"
CHROOT_GUEST
}

# Build /boot/vmlinuz-linux-elish + the two initramfs images inside the rootfs,
# stage everything the bootloader needs in $OUT_ROOT/boot, build the ESP images,
# then empty <rootfs>/boot again: the partition is mounted there at runtime
# (PARTLABEL=esp, see etc/fstab) and a copy in the rootfs would be shadowed by
# it, silently going stale.
build_boot_assets() {
  banner "stage: boot assets (vmlinuz, initramfs, ESP)"
  local krel=$KERNEL_PKG_KREL bootdst=$OUT_ROOT/boot dtb f
  if [ "$KERNEL_PKG_INSTALLED" -eq 0 ]; then
    warn "no linux-elish package installed: no initramfs and no ESP (the image would not boot without one from --modules)"
    return 0
  fi
  install -Dm644 "$TREE/usr/lib/modules/$krel/vmlinuz" "$TREE/boot/vmlinuz-linux-elish"
  [ -f "$TREE/etc/mkinitcpio.d/linux-elish.preset" ] || \
    die "missing /etc/mkinitcpio.d/linux-elish.preset (configs/rootfs overlay)"
  [ -f "$TREE/etc/mkinitcpio.conf.d/elish.conf" ] || \
    die "missing /etc/mkinitcpio.conf.d/elish.conf (configs/rootfs overlay)"
  log "cmd: mkinitcpio -p linux-elish (chroot into the rootfs)"
  if ! rootfs_run /usr/bin/mkinitcpio -p linux-elish 2>&1 | tee -a "$LOG"; then
    die "mkinitcpio -p linux-elish failed (see above)"
  fi
  mkdir -p "$bootdst/dtbs/qcom"
  install -m644 "$TREE/boot/vmlinuz-linux-elish" "$bootdst/vmlinuz-linux-elish"
  for f in initramfs-linux-elish.img initramfs-linux-elish-fallback.img; do
    [ -s "$TREE/boot/$f" ] || die "mkinitcpio did not produce /boot/$f"
    install -m644 "$TREE/boot/$f" "$bootdst/$f"
    log "staged $bootdst/$f ($(stat -c %s "$bootdst/$f") bytes)"
  done
  for dtb in csot boe csot-fpc boe-fpc; do
    install -m644 "$TREE/boot/dtbs/qcom/sm8250-xiaomi-elish-$dtb.dtb" "$bootdst/dtbs/qcom/"
  done
  log "staged $bootdst/vmlinuz-linux-elish and all four dtbs"
  if [ "$SKIP_ESP" -eq 1 ]; then
    log "ESP images skipped (--skip-esp)"
  elif [ -f "$SCRIPT_DIR/make-esp-image.sh" ]; then
    local efi=$TREE/usr/lib/systemd/boot/efi/systemd-bootaa64.efi
    [ -s "$efi" ] || die "missing $efi: the systemd package must ship systemd-boot"
    log "cmd: make-esp-image.sh --boot-dir $bootdst --panel both"
    bash "$SCRIPT_DIR/make-esp-image.sh" --boot-dir "$bootdst" --efi "$efi" \
      --out-dir "$bootdst" --panel both 2>&1 | tee -a "$LOG"
    for f in esp-csot.img esp-boe.img; do
      [ -s "$bootdst/$f" ] || die "make-esp-image.sh did not produce $bootdst/$f"
    done
  else
    warn "scripts/make-esp-image.sh not present; ESP images not built"
  fi
  find "$TREE/boot" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  log "<rootfs>/boot emptied: it stays an empty mountpoint for PARTLABEL=esp; the kernel and initramfs are staged in $bootdst"
}

install_overlay() {
  banner "stage: extra overlay tree"
  [ -n "$OVERLAY_DIR" ] || return 0
  [ -d "$OVERLAY_DIR" ] || die "--overlay $OVERLAY_DIR is not a directory"
  cp -a --no-preserve=ownership --remove-destination "$OVERLAY_DIR/." "$TREE/"
  local path corrected=0
  while IFS= read -r -d '' path; do
    chmod 0644 -- "$TREE/$path"
    corrected=$((corrected + 1))
  done < <(find "$OVERLAY_DIR" -type f ! -perm /111 ! -perm 0644 -printf '%P\0')
  if [ "$corrected" -gt 0 ]; then
    log "overlay: normalized $corrected non-executable file(s) to 0644"
  else
    log "overlay: file mode normalization was a no-op (0 files)"
  fi
  log "overlay: $(find "$OVERLAY_DIR" -type f | wc -l) files, $(du -sh "$OVERLAY_DIR" | cut -f1)"
}

install_hexagonrpcd() {
  local daemon=$HEXAGONRPCD_DIR/hexagonrpcd library=$HEXAGONRPCD_DIR/libhexagonrpc.so.0.5
  [ -f "$daemon" ] || return 0
  need_cmd readelf
  if ! LC_ALL=C readelf -h -- "$daemon" "$library" |
      awk '/Machine:/ { if ($2 == "AArch64") valid++; total++ } END { exit !(total == 2 && valid == 2) }'; then
    warn "hexagonrpcd skipped: expected AArch64 daemon and libhexagonrpc in $HEXAGONRPCD_DIR; run bash scripts/build-hexagonrpcd.sh"
    return 0
  fi
  install -D -m755 "$library" "$TREE/usr/lib/libhexagonrpc.so.0.5"
  install -D -m755 "$daemon" "$TREE/usr/bin/hexagonrpcd"
  log "installed hexagonrpcd and its runtime library from $HEXAGONRPCD_DIR"
}

# "Complete" is defined by the runtime consumers, not by a directory existing:
# elish-qcom-rootfs fails without socinfo/ (SNS_REG_INIT reads hw_platform and
# the other attributes) and sensors/config, hexagonrpcd -d sdsp serves
# dsp/sdsp/*, and the ADSP reads acdb/. An empty directory is the failure this
# catches. Prints one line per missing requirement.
hexagonfs_missing() { # $1=tree
  local t=$1
  [ -s "$t/socinfo/hw_platform" ] || printf 'socinfo/hw_platform\n'
  compgen -G "$t/sensors/config/*.json" >/dev/null || printf 'sensors/config/*.json\n'
  compgen -G "$t/dsp/sdsp/*.so" >/dev/null || printf 'dsp/sdsp/*.so\n'
  [ -s "$t/acdb/adsp_avs_config.acdb" ] || printf 'acdb/adsp_avs_config.acdb\n'
}

# The sensor DSP needs that complete hexagonfs tree; install it from exactly one
# source: the --firmware tree when it already carries one, otherwise the pinned
# fetch-hexagonfs.sh. Never merge the two, and never ship an incomplete tree.
install_hexagonfs() {
  local src=$BUILD_ROOT/firmware/hexagonfs target=$TREE/usr/share/qcom/sm8250/Xiaomi/elish missing
  [ -x "$TREE/usr/bin/hexagonrpcd" ] || return 0
  if [ -z "$(hexagonfs_missing "$target")" ]; then
    log "hexagonfs complete in the --firmware tree ($(find "$target" -type f | wc -l) files); not fetching it again"
    return 0
  fi
  if [ -n "$(hexagonfs_missing "$src")" ]; then
    log "cmd: fetch-hexagonfs.sh $src"
    bash "$REPO_ROOT/scripts/fetch-hexagonfs.sh" "$src" >/dev/null 2>&1 ||
      warn "fetch-hexagonfs.sh failed; checking $src for whatever it did write"
  fi
  missing=$(hexagonfs_missing "$src" | tr '\n' ' ')
  [ -z "$missing" ] ||
    die "hexagonfs is incomplete at $src (missing: ${missing% }); it is required by hexagonrpcd and elish-qcom-rootfs. Run scripts/fetch-hexagonfs.sh, or pass --firmware .build/firmware/elish-rootfs from fetch-gpu-firmware.sh --rootfs-out"
  rm -rf -- "$target"
  install -d "$target"
  cp -a "$src/." "$target/"
  log "installed hexagonfs from $src ($(find "$target" -type f | wc -l) files)"
}

install_firmware() {
  banner "stage: device firmware"
  if [ -z "$FIRMWARE_DIR" ]; then
    warn "--firmware not given; firmware installation SKIPPED (see docs/findings/rootfs.md)"
    return 0
  fi
  local dest
  if [ -d "$FIRMWARE_DIR/usr/lib/firmware" ] && [ ! -e "$FIRMWARE_DIR/qcom" ]; then
    dest=$TREE
  elif [ -d "$FIRMWARE_DIR/qcom" ] && [ ! -e "$FIRMWARE_DIR/usr" ]; then
    dest=$TREE/usr/lib/firmware
  else
    die "--firmware must contain either qcom/ or usr/lib/firmware/: $FIRMWARE_DIR"
  fi
  mkdir -p "$dest"
  cp -a "$FIRMWARE_DIR/." "$dest/"
  local zap=qcom/sm8250/xiaomi/elish/a650_zap.mbn
  [ -s "$TREE/usr/lib/firmware/$zap" ] || die "missing display firmware in /usr/lib/firmware/$zap"
  # Fail closed if someone passed the 3-file GPU-only tree (.build/firmware/elish-gpu)
  # instead of the full device firmware tree (--rootfs-out .build/firmware/elish-rootfs):
  # missing novatek/cirrus/remoteproc firmware silently breaks touch, audio, Wi-Fi and sensors.
  local req
  for req in \
    qcom/sm8250/xiaomi/elish/adsp.mbn \
    qcom/sm8250/xiaomi/elish/cdsp.mbn \
    qcom/sm8250/xiaomi/elish/slpi.mbn; do
    [ -s "$TREE/usr/lib/firmware/$req" ] ||
      die "missing device firmware /usr/lib/firmware/$req (pass --firmware .build/firmware/elish-rootfs from fetch-gpu-firmware.sh --rootfs-out, not the GPU-only tree)"
  done
  compgen -G "$TREE/usr/lib/firmware/novatek/*" >/dev/null ||
    die "missing touchscreen firmware under /usr/lib/firmware/novatek/ (pass --firmware .build/firmware/elish-rootfs)"
  compgen -G "$TREE/usr/lib/firmware/cirrus/*" >/dev/null ||
    die "missing speaker DSP firmware under /usr/lib/firmware/cirrus/ (pass --firmware .build/firmware/elish-rootfs)"
  if compgen -G "$TREE/usr/lib/firmware/airoha/*" >/dev/null; then
    log "Airoha GNSS firmware staged under /usr/lib/firmware/airoha"
  else
    warn "Airoha GNSS firmware missing under /usr/lib/firmware/airoha; GPS probing works but an unprogrammed AG3335 cannot output NMEA"
  fi
  log "installed firmware from $FIRMWARE_DIR into $dest (GPU + ADSP/CDSP/SLPI + Novatek touch + Cirrus audio verified)"
}

compile_desktop_caches() {
  local schemas=$TREE/usr/share/glib-2.0/schemas mime=$TREE/usr/share/mime
  local icc_gen=$TREE/usr/local/lib/elish-display-color/generate-icc.py
  local icc_out=$TREE/usr/share/color/icc/elish
  banner "stage: generate GSettings and MIME caches (offline packages skip pacman hooks)"
  qemu_guest "$TREE/usr/bin/dconf" update "$TREE/etc/dconf/db"
  [ -s "$TREE/etc/dconf/db/local" ] || die "dconf local database missing"
  qemu_guest "$TREE/usr/bin/glib-compile-schemas" --strict "$schemas"
  qemu_guest "$TREE/usr/bin/update-mime-database" "$mime"
  [ -s "$schemas/gschemas.compiled" ] && [ -s "$mime/mime.cache" ] || die "desktop cache missing"
  if [ -f "$icc_gen" ]; then
    local icc_count lut_count
    icc_count=$(find "$icc_out" -maxdepth 1 -name 'elish-*.icc' -size +0c 2>/dev/null | wc -l | tr -d ' ')
    lut_count=$(find "$icc_out" -maxdepth 1 -name 'elish-*.cube' -size +0c 2>/dev/null | wc -l | tr -d ' ')
    if [ "$icc_count" -ne 10 ] || [ "$lut_count" -ne 5 ]; then
      python3 "$icc_gen" --out "$icc_out" --with-luts --verify
      icc_count=$(find "$icc_out" -maxdepth 1 -name 'elish-*.icc' -size +0c | wc -l | tr -d ' ')
      lut_count=$(find "$icc_out" -maxdepth 1 -name 'elish-*.cube' -size +0c | wc -l | tr -d ' ')
    fi
    [ "$icc_count" -eq 10 ] || die "expected 10 stock ICC profiles in $icc_out, found $icc_count"
    [ "$lut_count" -eq 5 ] || die "expected 5 stock .cube LUTs in $icc_out, found $lut_count"
    log "verified $icc_count stock ICC profiles and $lut_count .cube LUTs in /usr/share/color/icc/elish"
  fi
}

install_home_defaults() {
  if [ -d "$CONFIG_DIR/home/elish" ]; then
    copy_rootfs_configs "$CONFIG_DIR/home/elish" "$TREE/home/$ELISH_USER" "home/$ELISH_USER"
    chown -hR 1000:1000 "$TREE/home/$ELISH_USER"
  fi
  local h g
  h=$(awk -F: -v u="$ELISH_USER" '$1==u{print $2}' "$TREE/etc/shadow")
  case "$h" in
    '$6$'*) log "$ELISH_USER shadow field: SHA-512 crypt hash present (prefix \$6\$)" ;;
    *) warn "$ELISH_USER shadow field is not a \$6\$ hash: '$(echo "$h" | cut -c1-4)'" ;;
  esac
  g=$(awk -F: -v u="$ELISH_USER" '$1==u{print $4}' "$TREE/etc/passwd")
  log "$ELISH_USER primary gid: $g ; supplementary: $(grep -E "^[a-z]+:[^:]*:[0-9]+:.*$ELISH_USER" "$TREE/etc/group" | cut -d: -f1 | tr '\n' ' ')"
  log "NetworkManager enabled: $([ -L "$TREE/etc/systemd/system/multi-user.target.wants/NetworkManager.service" ] && echo yes || echo NO)"
  log "nmcli present: $([ -x "$TREE/usr/bin/nmcli" ] && echo yes || echo NO)"
  log "sshd unit present: $([ -f "$TREE/usr/lib/systemd/system/sshd.service" ] && echo yes || echo NO)"
  log "host keys in image: $(ls "$TREE/etc/ssh"/ssh_host_* 2>/dev/null | wc -l) (expect 0: generated on first boot by sshdgenkeys.service)"
}

normalize_rootfs_top_level() {
  local entry path mode owner current_mode corrected=0 changed
  for entry in . usr etc var bin sbin lib lib64 opt srv boot dev proc sys run mnt media root home tmp; do
    path=$TREE/$entry
    [ -d "$path" ] || [ -L "$path" ] || continue
    read -r owner current_mode < <(stat -c '%u:%g %a' -- "$path") || die "cannot inspect rootfs path: $path"
    changed=0
    if [ "$owner" != 0:0 ]; then
      chown -h 0:0 -- "$path"
      changed=1
    fi
    mode=
    case "$entry" in
      .|home) mode=755 ;;
      tmp) mode=1777 ;;
      root) mode=700 ;;
    esac
    if [ -n "$mode" ]; then
      [ ! -L "$path" ] || die "expected a directory at rootfs path: $path"
      if [ "$current_mode" != "$mode" ]; then
        chmod "$mode" -- "$path"
        changed=1
      fi
    fi
    corrected=$((corrected + changed))
  done

  # Top-level directories were enough for the base image, but the overlay and the
  # hexagonfs copy add their own subtrees under /usr as the build user. Those uids
  # map to the device's first user (1000), so /usr/lib and /usr/share ended up
  # owned by the desktop account and pacman reported them as altered.
  # chown(2) drops the set-user-ID/set-group-ID bits even for root and even when
  # the ownership does not change, so only touch entries that are actually wrong.
  for entry in usr etc opt srv boot root var; do
    [ -d "$TREE/$entry" ] || continue
    find "$TREE/$entry" \( ! -uid 0 -o ! -gid 0 \) -exec chown -h 0:0 {} + ||
      die "could not normalize ownership under /$entry"
  done
  log "rootfs top-level ownership and modes: corrected $corrected entries"
}

install_local_packages() {
  local dir=$REPO_ROOT/packages/local out=${LOCAL_PKGS_DIR:-$BUILD_ROOT/local-pkgs} pkg name old
  [ -d "$dir" ] || return 0
  banner "stage: install locally patched packages"
  if [ "$SKIP_LOCAL_PKGS" -eq 1 ]; then
    # 干净的 CI runner 没有 .build/aarch64-chroot，makepkg 无法运行
    # （scripts/build-local-pkgs.sh:15 会直接退出），因此保留 drzee 源里的上游包。
    log "--skip-local-pkgs: keeping the drzee repo versions of packages/local ($(cd "$dir" && ls -d */ 2>/dev/null | tr -d / | tr '\n' ' '))"
    return 0
  fi
  # A cache hit needs more than "some .pkg.tar.* exists": each package must have
  # been built from the current PKGBUILD and patches. A cache that survives a
  # patch edit silently ships a rootfs without the fix, so the digest recorded by
  # build-local-pkgs.sh is compared here and the stale entries are rebuilt.
  mkdir -p "$out"
  local stale_list=""
  stale_list=$(bash "$SCRIPT_DIR/check-local-pkgs-cache.sh" --dir "$dir" --out "$out" \
                 --print-stale 2>>"$LOG") || {
    log "local package cache needs a rebuild: $(printf '%s ' $stale_list)"
    . "$SCRIPT_DIR/lib/local-pkg-digest.sh"
    for name in $stale_list; do
      while IFS= read -r pkg_name; do
        [ -n "$pkg_name" ] || continue
        rm -f "$out/$pkg_name"-[0-9]*.pkg.tar.* "$out/.source-$pkg_name"
      done < <(local_pkg_names "$dir/$name")
    done
    # Nested fakeroot is unsupported (makepkg's own fakeroot fails with
    # "nested operation not yet supported"), so never pass the outer
    # FAKEROOTKEY to the builder.
    env -u FAKEROOTKEY OUT="$out" bash "$SCRIPT_DIR/build-local-pkgs.sh" || die "could not build the local packages"
    bash "$SCRIPT_DIR/check-local-pkgs-cache.sh" --dir "$dir" --out "$out" >/dev/null \
      || die "the local package cache is still incomplete after a rebuild (see the log; a PKGBUILD may ship a patch it never applies)"
  }
  # One package per pkgname (including split packages like libcamera + libcamera-ipa):
  # stale builds stay in the cache dir after a pkgrel bump.
  . "$SCRIPT_DIR/lib/local-pkg-digest.sh"
  local name_list pkg rec pkg_name old_name
  name_list=$(cd "$dir" && ls -d */ 2>/dev/null | tr -d /)
  for name in $name_list; do
    if [ "$name" = "linux-elish" ]; then
      # Installed by install_kernel_packages(), after prune_boot(), so that
      # /boot/dtbs survives and the boot assets can be generated from it.
      log "linux-elish is handled by the --kernel-pkg stage"
      continue
    fi
    if [ -f "$dir/$name/.opt-in" ]; then
      log "skipping opt-in local package $name (not installed in the default rootfs)"
      continue
    fi
    while IFS= read -r pkg_name; do
      [ -n "$pkg_name" ] || continue
      # Install the file the provenance record names — the one
      # check-local-pkgs-cache.sh verified with the same reader — and never fall
      # back to a glob: an unrecorded package is not a package this stage checked.
      rec=$(local_pkg_record "$out" "$pkg_name") ||
        die "no usable provenance record for local package $pkg_name in $out; the cache must be rebuilt (scripts/check-local-pkgs-cache.sh says why)"
      read -r _rec_src rec _rec_pkg <<<"$rec"
      pkg=$out/$rec
      # Skipping a missing package is how a rootfs ends up with the unpatched repo
      # version and no error: fail instead.
      [ -n "$pkg" ] && [ -f "$pkg" ] \
        || die "no build of local package $pkg_name in $out (scripts/build-local-pkgs.sh produced nothing for it)"
      ver=$(bsdtar -xOf "$pkg" .PKGINFO | sed -n 's/^pkgver = //p')
      # The repo build of the same package is already unpacked. Remove the paths it
      # owned that this build no longer ships (3.9-1 installed the daemon under
      # /usr/lib, ours goes to /usr/libexec), then drop its record so pacman lists
      # one version. Match exact %NAME% in desc so libcamera-* never clobbers
      # libcamera-ipa-*.
      bsdtar -tf "$pkg" | sed 's#/$##' | LC_ALL=C sort -u > "$STATE/new-files.txt"
      for old in "$TREE"/var/lib/pacman/local/"$pkg_name"-*; do
        [ -d "$old" ] || continue
        [ -f "$old/desc" ] || continue
        old_name=$(awk '/^%NAME%$/{getline; print; exit}' "$old/desc")
        [ "$old_name" = "$pkg_name" ] || continue
        [ -f "$old/files" ] || continue
        awk 'f && /^%/{exit} /^%FILES%$/{f=1; next} f && NF' "$old/files" |
          while IFS= read -r stale; do
            [ -n "$stale" ] || continue
            [ -d "$TREE/$stale" ] && continue
            grep -qxF "$stale" "$STATE/new-files.txt" || rm -f "$TREE/$stale"
          done
        # Drop directories the replaced package owned that are absent from the
        # new package and not owned by any remaining package, deepest first;
        # rmdir leaves non-empty directories untouched. Without this, moving
        # libssc's test server from /usr/lib to /usr/libexec left an unowned
        # empty /usr/lib/installed-tests/libssc directory in the rootfs.
        local stale_dir other owned_elsewhere
        owned_elsewhere=$STATE/owned-elsewhere.txt
        : > "$owned_elsewhere"
        for other in "$TREE"/var/lib/pacman/local/*/files; do
          if [ "$other" = "$old/files" ]; then continue; fi
          awk 'f && /^%/{exit} /^%FILES%$/{f=1; next} f && NF' "$other" >> "$owned_elsewhere"
        done
        sed 's#/$##' "$owned_elsewhere" | LC_ALL=C sort -u > "$owned_elsewhere.sorted"
        awk 'f && /^%/{exit} /^%FILES%$/{f=1; next} f && NF' "$old/files" |
          sed 's#/$##' | LC_ALL=C sort -ru |
          while IFS= read -r stale_dir; do
            [ -n "$stale_dir" ] || continue
            [ -d "$TREE/$stale_dir" ] || continue
            if [ -L "$TREE/$stale_dir" ]; then continue; fi
            if grep -qxF "$stale_dir" "$STATE/new-files.txt"; then continue; fi
            if grep -qxF "$stale_dir" "$owned_elsewhere.sorted"; then continue; fi
            rmdir -- "$TREE/$stale_dir" 2>/dev/null || true
          done
        rm -rf "$old"
      done
      bsdtar -x -p -f "$pkg" -C "$TREE" --numeric-owner --same-owner \
        --no-xattrs --no-acls \
        --exclude='.PKGINFO' --exclude='.BUILDINFO' --exclude='.MTREE' --exclude='.INSTALL'
      PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$SCRIPT_DIR/lib" python3 "$STATE/mkdbentry.py" "$pkg" "$TREE" \
        || die "could not register $pkg_name in the pacman db"
      printf '%s %s local\n' "$pkg_name" "$ver" >> "$STATE/local-pkgs.txt"
      log "installed local $pkg_name $ver"
    done < <(local_pkg_names "$dir/$name")
  done
}

write_package_inventory() {
  local inventory=$TREE/etc/elish-packages.txt
  {
    echo "# Packages installed on top of the drzee bootstrap."
    echo "# name version source"
    {
      awk -F'\t' '{print $3, $4, $1}' "$STATE/pkgs.tsv"
      cat "$STATE/local-pkgs.txt"
    } | awk '{installed[$1] = $0} END {for (name in installed) print installed[name]}' | LC_ALL=C sort
  } > "$inventory"
  chmod 644 "$inventory"
}

# Configure the self-hosted [elish] repository in /etc/pacman.conf
# (docs/pacman-repo.md). ELISH_ENABLE_REPO=auto enables it only when
# ELISH_PKG_REPO_SERVER/ELISH_PKG_REPO_URL is set or the repository public key
# /etc/pacman.d/elish-repo.key exists; 0 leaves pacman.conf untouched and 1
# forces it. The section is inserted immediately before [core] (idempotently),
# and only the local-package IgnorePkg line is dropped when enabled.
apply_elish_pacman_repo() {
  local conf=$TREE/etc/pacman.conf
  local default_server=https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/releases/download/pacman-latest
  local server_raw=${ELISH_PKG_REPO_SERVER:-}
  local base_url=${ELISH_PKG_REPO_URL:-}
  local enabled=0 server
  case "${ELISH_ENABLE_REPO:-auto}" in
    0|no|false|off)
      return 0
      ;;
    1|yes|true|on)
      enabled=1
      ;;
    auto)
      if [ -n "$server_raw" ] || [ -n "$base_url" ] || [ -f "$TREE/etc/pacman.d/elish-repo.key" ]; then
        enabled=1
      fi
      ;;
    *)
      die "invalid ELISH_ENABLE_REPO: ${ELISH_ENABLE_REPO:-} (expected auto, 1 or 0)"
      ;;
  esac
  [ "$enabled" -eq 1 ] || return 0
  if [ -n "$server_raw" ]; then
    server=${server_raw%/}
  elif [ -n "$base_url" ]; then
    server="${base_url%/}/aarch64"
  else
    server=$default_server
  fi
  [ -n "$server" ] || die "the [elish] repository server URL is empty"
  [ -f "$conf" ] || die "missing $conf"
  python3 - "$conf" "$server" <<'PYEOF'
import re
import sys

conf, server = sys.argv[1], sys.argv[2]
with open(conf, "r", encoding="utf-8") as fh:
    lines = fh.readlines()

# Drop ONLY the locally built packages IgnorePkg line; keep the kernel guards.
local_pkg_names = (
    r"(?:libssc|iio-sensor-proxy|libgtop|libfprint|pipewire-pulse|wireplumber|libpulse|libcamera|libcamera-ipa|gnome-control-center|gnome-keybindings)"
)
ignore_re = re.compile(
    r"^\s*IgnorePkg\s*=\s*" + local_pkg_names +
    r"(?:\s+" + local_pkg_names + r")*\s*$"
)
lines = [line for line in lines if not ignore_re.match(line.rstrip("\n"))]

if not any(re.match(r"^\s*\[elish\]\s*$", line) for line in lines):
    try:
        idx = next(i for i, line in enumerate(lines) if re.match(r"^\s*\[core\]\s*$", line))
    except StopIteration:
        sys.exit("cannot insert [elish]: [core] section not found in " + conf)
    block = [
        "[elish]\n",
        "# Self-hosted update repository (docs/pacman-repo.md): the same entry\n",
        "# is used for local verification and for published releases.\n",
        "SigLevel = Required DatabaseOptional\n",
        "Server = %s\n" % server,
        "\n",
    ]
    lines[idx:idx] = block

with open(conf, "w", encoding="utf-8") as fh:
    fh.writelines(lines)
PYEOF
  grep -q '^\[elish\]' "$conf" || die "failed to configure [elish] in $conf"
  log "configured [elish] pacman repository: Server = $server"
}

# The full image and Actions use the same final-tree checks. Partial builds may
# omit the kernel, device overlay or local packages explicitly.
verify_rootfs_payload() {
  local inventory=$TREE/etc/elish-packages.txt pkg file stale
  if [ "$SKIP_LOCAL_PKGS" -eq 0 ]; then
    for pkg in libssc iio-sensor-proxy libgtop elish-charge-control \
               qsee-supplicant libfprint elish-speaker-compressor \
               pipewire-pulse wireplumber libpulse elish-airoha-gnss \
               elish-display-color libcamera libcamera-ipa \
               elish-camera-bridge elish-camera elish-system-tweaks \
               gnome-control-center gnome-keybindings; do
      grep -Eq "^$pkg [^ ]+ local$" "$inventory" || die "missing local package: $pkg"
    done
    if [ -d "$TREE/usr/lib/ladspa" ]; then
      while IFS= read -r -d '' file; do
        assert_aarch64_elf "$file" "/${file#"$TREE"/}" || die "/${file#"$TREE"/} is not a valid aarch64 ELF"
      done < <(find "$TREE/usr/lib/ladspa" -type f -name '*.so' -print0)
    fi
  fi
  if [ "$KERNEL_PKG_INSTALLED" -eq 1 ]; then
    grep -Eq '^linux-elish [^ ]+ local$' "$inventory" || die "missing kernel package record"
    for file in etc/mkinitcpio.conf.d/elish.conf etc/mkinitcpio.d/linux-elish.preset \
                usr/lib/initcpio/install/elish-firmware usr/lib/initcpio/install/elish-f2fs-resize \
                usr/lib/initcpio/hooks/elish-f2fs-resize; do
      [ -s "$TREE/$file" ] || die "missing /$file"
    done
  fi
  if [ -n "$OVERLAY_DIR" ] && [ -n "$FIRMWARE_DIR" ] && [ -n "$KERNEL_PKG" ]; then
    for file in usr/bin/hexagonrpcd usr/bin/schedplace usr/local/bin/qbootctl; do
      [ -x "$TREE/$file" ] || die "missing executable /$file"
      assert_aarch64_elf "$TREE/$file" "/$file" || die "/$file is not a valid aarch64 ELF"
    done
    if [ -e "$TREE/usr/lib/libhexagonrpc.so.0.5" ] || [ -L "$TREE/usr/lib/libhexagonrpc.so.0.5" ]; then
      assert_aarch64_elf "$TREE/usr/lib/libhexagonrpc.so.0.5" "/usr/lib/libhexagonrpc.so.0.5" \
        || die "/usr/lib/libhexagonrpc.so.0.5 is not a valid aarch64 ELF"
    fi
    [ -s "$TREE/usr/lib/systemd/system/schedplace.service" ] || die "missing schedplace.service"
  fi
  # Debug Mode overlay is cmdline-gated, but its files, modes, ownership and
  # systemd enablement must always be present in the assembled tree.
  for file in etc/elish-debug.conf etc/NetworkManager/conf.d/20-usb0-unmanaged.conf \
              etc/systemd/system/elish-debug.service; do
    [ -s "$TREE/$file" ] || die "missing /$file"
    [ "$(stat -c '%u:%g %a' -- "$TREE/$file")" = "0:0 644" ] \
      || die "/$file must be 0644 root:root (got $(stat -c '%u:%g %a' -- "$TREE/$file"))"
  done
  [ -x "$TREE/usr/local/bin/elish-debug-mode" ] || die "missing executable /usr/local/bin/elish-debug-mode"
  [ "$(stat -c '%u:%g %a' -- "$TREE/usr/local/bin/elish-debug-mode")" = "0:0 755" ] \
    || die "/usr/local/bin/elish-debug-mode must be 0755 root:root"
  [ -L "$TREE/etc/systemd/system/multi-user.target.wants/elish-debug.service" ] \
    || die "elish-debug.service is not enabled in multi-user.target.wants"
  # User-facing charging control: the config, unit, D-Bus policy, desktop entry
  # and both executables come from the local elish-charge-control package and
  # the service is enabled.
  for file in etc/elish-charge-control.conf \
              etc/systemd/system/elish-charge-control.service \
              etc/dbus-1/system.d/org.elish.ChargeControl.conf \
              usr/share/applications/org.elish.ChargingControl.desktop; do
    [ -s "$TREE/$file" ] || die "missing /$file"
    [ "$(stat -c '%u:%g %a' -- "$TREE/$file")" = "0:0 644" ] \
      || die "/$file must be 0644 root:root (got $(stat -c '%u:%g %a' -- "$TREE/$file"))"
  done
  for file in usr/local/bin/elish-charge-control \
              usr/local/bin/elish-charge-control-app; do
    [ -x "$TREE/$file" ] || die "missing executable /$file"
    [ "$(stat -c '%u:%g %a' -- "$TREE/$file")" = "0:0 755" ] \
      || die "/$file must be 0755 root:root"
  done
  [ -L "$TREE/etc/systemd/system/multi-user.target.wants/elish-charge-control.service" ] \
    || die "elish-charge-control.service is not enabled in multi-user.target.wants"
  # Airoha AG3335 GNSS service and its GeoClue NMEA socket drop-in.
  for file in usr/lib/systemd/system/elish-airoha-gnss.service \
              usr/lib/systemd/system-sleep/elish-airoha-gnss \
              etc/geoclue/conf.d/50-airoha-gps.conf; do
    [ -s "$TREE/$file" ] || die "missing /$file"
  done
  for file in usr/bin/elish-airoha-gnss \
              usr/lib/systemd/system-sleep/elish-airoha-gnss; do
    [ -x "$TREE/$file" ] || die "missing executable /$file"
    [ "$(stat -c '%u:%g %a' -- "$TREE/$file")" = "0:0 755" ] \
      || die "/$file must be 0755 root:root (got $(stat -c '%u:%g %a' -- "$TREE/$file"))"
  done
  for file in usr/lib/systemd/system/elish-airoha-gnss.service \
              etc/geoclue/conf.d/50-airoha-gps.conf; do
    [ "$(stat -c '%u:%g %a' -- "$TREE/$file")" = "0:0 644" ] \
      || die "/$file must be 0644 root:root (got $(stat -c '%u:%g %a' -- "$TREE/$file"))"
  done
  grep -qx 'nmea-socket=/run/elish-airoha-gnss/nmea.sock' "$TREE/etc/geoclue/conf.d/50-airoha-gps.conf" \
    || die "GeoClue NMEA socket drop-in is missing nmea-socket"
  for file in ag3335_bootloader.bin gnss_config.bin gnss_demo.bin \
              partition_table.bin slave_da_UART.bin; do
    [ -s "$TREE/usr/lib/firmware/airoha/$file" ] \
      || die "missing packaged Airoha GNSS firmware /usr/lib/firmware/airoha/$file"
  done
  [ -L "$TREE/etc/systemd/system/multi-user.target.wants/elish-airoha-gnss.service" ] \
    || die "elish-airoha-gnss.service is not enabled in multi-user.target.wants"
  # Stock display color calibration, ICC/LUT profiles, CLI and GTK4 GUI come
  # from the local elish-display-color package.
  if [ "$SKIP_LOCAL_PKGS" -eq 0 ]; then
    for file in usr/local/bin/elish-display-color \
                usr/local/bin/elish-display-color-app \
                usr/local/bin/elish-hdr \
                usr/local/lib/elish-display-color/generate-icc.py; do
      [ -x "$TREE/$file" ] || die "missing executable /$file"
      [ "$(stat -c '%u:%g %a' -- "$TREE/$file")" = "0:0 755" ] \
        || die "/$file must be 0755 root:root (got $(stat -c '%u:%g %a' -- "$TREE/$file"))"
    done
    for file in etc/polkit-1/rules.d/50-elish-colord.rules \
                usr/lib/udev/rules.d/82-elish-panel-cabc.rules \
                usr/lib/systemd/user/elish-display-color.service \
                usr/share/applications/org.elish.DisplayColor.desktop; do
      [ -s "$TREE/$file" ] || die "missing /$file"
      [ "$(stat -c '%u:%g %a' -- "$TREE/$file")" = "0:0 644" ] \
        || die "/$file must be 0644 root:root (got $(stat -c '%u:%g %a' -- "$TREE/$file"))"
    done
    [ "$(find "$TREE/usr/share/color/icc/elish" -maxdepth 1 -name 'elish-*.icc' -size +0c 2>/dev/null | wc -l | tr -d ' ')" -eq 10 ] \
      || die "expected 10 stock ICC profiles under /usr/share/color/icc/elish"
    [ "$(find "$TREE/usr/share/color/icc/elish" -maxdepth 1 -name 'elish-*.cube' -size +0c 2>/dev/null | wc -l | tr -d ' ')" -eq 5 ] \
      || die "expected 5 stock .cube LUTs under /usr/share/color/icc/elish"
  fi
  [ -s "$TREE/home/$ELISH_USER/.config/monitors.xml" ] \
    || die "missing default GNOME /home/$ELISH_USER/.config/monitors.xml"
  [ "$(readlink "$TREE/etc/systemd/system/schedplace.service" 2>/dev/null)" = /dev/null ] \
    || die "schedplace.service is not masked to /dev/null"
  stale=$(find "$TREE/etc/systemd/system" "$TREE/usr/lib/systemd/system" \
    -mindepth 2 -type l -name schedplace.service 2>/dev/null | head -n 1 || true)
  [ -z "$stale" ] || die "stale schedplace.service enablement link present: $stale"
  grep -q '^rtkit ' "$inventory" || die "missing rtkit package"
  # Optional self-hosted [elish] entry (docs/pacman-repo.md). Handled by
  # apply_elish_pacman_repo: auto-enabled only when a repository URL is set or
  # the repository public key is present, so an unreachable Server never
  # strands the default drzee-only image.
  apply_elish_pacman_repo
  grep -Eq '^IgnorePkg\s*=.*\blinux\b.*\blinux-headers\b' "$TREE/etc/pacman.conf" || die "missing kernel IgnorePkg guard"
  grep -Eq '^NoExtract\s*=.*usr/share/alsa/ucm2/Xiaomi/elish/\*' "$TREE/etc/pacman.conf" || die "missing UCM2 NoExtract guard"
  if [ "$SKIP_LOCAL_PKGS" -eq 0 ]; then
    for file in usr/share/libcamera/ipa/simple/ov13b10.yaml \
                usr/share/libcamera/ipa/simple/ov8856.yaml \
                usr/lib/udev/rules.d/82-elish-camera-hw.rules \
                etc/libcamera/configuration.yaml \
                etc/modules-load.d/elish-v4l2loopback.conf \
                etc/modprobe.d/60-elish-v4l2loopback.conf \
                etc/wireplumber/wireplumber.conf.d/62-elish-v4l2loopback-hide.conf; do
      [ -s "$TREE/$file" ] || die "missing /$file"
    done
    for file in usr/local/bin/elish-camera-bridge \
                usr/local/bin/elish-camera-engine \
                usr/local/bin/elish-camera; do
      [ -x "$TREE/$file" ] || die "missing executable /$file"
    done
    for file in usr/lib/systemd/user/elish-camera-bridge.service \
                usr/share/applications/org.elish.Camera.desktop; do
      [ -s "$TREE/$file" ] || die "missing /$file"
    done
    [ -x "$TREE/usr/local/bin/elish-autorotate" ] || die "missing executable /usr/local/bin/elish-autorotate"
    [ "$(stat -c '%u:%g %a' -- "$TREE/usr/local/bin/elish-autorotate")" = "0:0 755" ] \
      || die "/usr/local/bin/elish-autorotate must be 0755 root:root"
    for file in usr/lib/systemd/user/elish-autorotate.service \
                usr/lib/tmpfiles.d/elish-pcie-aspm.conf; do
      [ -s "$TREE/$file" ] || die "missing /$file"
      [ "$(stat -c '%u:%g %a' -- "$TREE/$file")" = "0:0 644" ] \
        || die "/$file must be 0644 root:root (got $(stat -c '%u:%g %a' -- "$TREE/$file"))"
    done
    [ -x "$TREE/usr/lib/elish/elish-glycin-jxl" ] || die "missing executable /usr/lib/elish/elish-glycin-jxl"
    [ "$(stat -c '%u:%g %a' -- "$TREE/usr/lib/elish/elish-glycin-jxl")" = "0:0 755" ] \
      || die "/usr/lib/elish/elish-glycin-jxl must be 0755 root:root"
    [ -s "$TREE/usr/local/share/glycin-loaders/2+/conf.d/glycin-jxl.conf" ] \
      || die "missing /usr/local/share/glycin-loaders/2+/conf.d/glycin-jxl.conf"
    [ "$(stat -c '%u:%g %a' -- "$TREE/usr/local/share/glycin-loaders/2+/conf.d/glycin-jxl.conf")" = "0:0 644" ] \
      || die "/usr/local/share/glycin-loaders/2+/conf.d/glycin-jxl.conf must be 0644 root:root"
    grep -qx 'Exec=/usr/lib/elish/elish-glycin-jxl' \
      "$TREE/usr/local/share/glycin-loaders/2+/conf.d/glycin-jxl.conf" \
      || die "glycin-jxl.conf missing Exec=/usr/lib/elish/elish-glycin-jxl"
    for file in usr/bin/taskset usr/bin/nice; do
      [ -x "$TREE/$file" ] || die "missing executable /$file (required by elish-glycin-jxl)"
    done
  fi
  if grep -Eq '^[[:space:]]*DisableSandbox' "$TREE/etc/pacman.conf"; then die "pacman sandbox disabled"; fi
}

customise() {
  install_overlay
  install_hexagonrpcd
  apply_static_configs
  : > "$STATE/local-pkgs.txt"
  install_local_packages
  apply_locales
  apply_timezone
  systemd-sysusers --root="$TREE"
  apply_users
  apply_sudoers
  prune_boot
  install_kernel_packages
  write_package_inventory
  apply_systemd
  install_home_defaults
  install_modules
  install_headers
  install_firmware
  install_hexagonfs
  run_ldconfig
  compile_desktop_caches
  run_locale_gen
  normalize_rootfs_top_level
  banner "stage: customised tree summary"
  log "tree apparent size: $(du -sb "$TREE" | cut -f1) bytes, on disk $(du -sh "$TREE" | cut -f1)"
  log "packages added on top of the base tarball: $(wc -l < "$STATE/pkgs.tsv")"
}


# ============================================================== artifact stage
make_tarball() {
  banner "stage: pack the root filesystem into tar.zst"
  local out=$OUT_DIR/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst
  local partial=$out.part archive_list=$STATE/archive.list tree_list=$STATE/tree.list
  local started expected actual ownership_errors unreadable_files
  local hint='Retry as root: sudo env FAKEROOTKEY=1 bash scripts/build-rootfs.sh [options]. Long fakeroot sessions can report stale file metadata.'
  rm -f -- "$out" "$partial"
  normalize_rootfs_top_level
  started=$(date +%s)
  if ! ( cd "$TREE" && bsdtar -c --numeric-owner -f - . ) |
      zstd -q -T0 -11 -f -o "$partial"; then
    rm -f -- "$partial"
    die "rootfs archive creation failed. $hint"
  fi
  if ! zstd -t -- "$partial" 2>&1 | tail -1 | tee -a "$LOG" ||
     ! LC_ALL=C tar --use-compress-program=unzstd --numeric-owner --quoting-style=escape -tvf "$partial" > "$archive_list"; then
    rm -f -- "$partial"
    die "rootfs archive integrity check failed. $hint"
  fi
  if ! ( cd "$TREE" && find . ) > "$tree_list"; then
    rm -f -- "$partial"
    die "could not enumerate the rootfs tree. $hint"
  fi
  expected=$(wc -l < "$tree_list")
  actual=$(wc -l < "$archive_list")
  if [ "$actual" -ne "$expected" ]; then
    log "archive path differences (first 12 lines; indented paths appear only in the archive):"
    LC_ALL=C comm -3 <(LC_ALL=C sort "$tree_list") \
        <(LC_ALL=C tar --use-compress-program=unzstd --quoting-style=escape -tf "$partial" |
            sed 's|/$||' | LC_ALL=C sort) | sed -n '1,12p' | tee -a "$LOG"
    rm -f -- "$partial"
    die "rootfs archive entry count mismatch: tree=$expected archive=$actual. $hint"
  fi
  ownership_errors=$(awk '
    BEGIN { required["./"]; required["./usr/"]; required["./etc/"]; required["./var/"] }
    $6 in required {
      seen[$6]++
      if ($2 != "0/0" || substr($1, 1, 1) != "d")
        print $6 ": expected directory owned by 0/0, found " $1 " " $2
    }
    END {
      for (path in required)
        if (seen[path] != 1) print path ": expected one entry, found " (seen[path] + 0)
    }' "$archive_list")
  if [ -n "$ownership_errors" ]; then
    rm -f -- "$partial"
    die "rootfs archive ownership check failed: $ownership_errors"
  fi
  # A tar stream that lost the set-user-ID bit ships an image where sudo, su and
  # pkexec cannot elevate. Fail here instead of flashing it; the same expected
  # set as the tree check is applied to the published stream.
  if ! priv_verify_listing "$archive_list"; then
    rm -f -- "$partial"
    die "rootfs archive lost a set-user-ID/set-group-ID bit (see the setuid/setgid restage above)"
  fi
  unreadable_files=$(awk '
    ($6 ~ /^\.\/usr\/share\/alsa\/ucm2\// ||
     $6 ~ /^\.\/usr\/share\/libcamera\// ||
     $6 ~ /^\.\/usr\/local\/bin\//) &&
    (($1 ~ /^[-h]/ && substr($1, 8, 1) != "r") ||
     ($1 ~ /^d/ && (substr($1, 8, 1) != "r" || substr($1, 10, 1) != "x"))) {
      sub(/^([^[:space:]]+[[:space:]]+){5}/, "")
      print
    }' "$archive_list")
  if [ -n "$unreadable_files" ]; then
    rm -f -- "$partial"
    die "rootfs archive contains files/directories without other-read/traverse permission: $unreadable_files"
  fi
  log "rootfs archive ownership verified: ./ ./usr/ ./etc/ ./var/ are 0/0"
  mv -- "$partial" "$out"
  log "tar.zst: $(stat -c %s "$out") bytes in $(($(date +%s) - started))s; tree=$expected archive=$actual"
  TARBALL=$out
}

f2fs_run() {
  local tool=$1
  shift
  ( export LD_LIBRARY_PATH=$F2FS_LIB; exec "$F2FS_BIN/$tool" "$@" )
}

write_sector_helper() {
  cat > "$STATE/f2fs_setsector.py" <<'PYEOF'
#!/usr/bin/env python3
"""Rewrite the f2fs sector-size fields in both redundant superblocks.

mkfs.f2fs 1.17.0 parses "-w <bytes>" but ignores it for file-backed images,
because the sector size can only be queried with BLKSSZGET on a block device.
Both fsck.f2fs and dump.f2fs then re-derive the field from the host device, so
this can only be applied as the very last step, after the tool based checks.
Only log_sectorsize and log_sectors_per_block change: every address in the
superblock is expressed in 4 KiB blocks, so nothing else needs to be touched.
"""
import sys, struct

MAGIC = 0xF2F52010
OFF = 1024
BLOCK = 4096


def main():
    path, sector_size = sys.argv[1], int(sys.argv[2])
    want_lss = sector_size.bit_length() - 1
    want_lspb = (BLOCK // sector_size).bit_length() - 1
    if sector_size < 512 or sector_size * (1 << want_lspb) != BLOCK:
        raise SystemExit("unsupported sector size: %d" % sector_size)
    with open(path, "r+b") as f:
        for sb in (OFF, BLOCK + OFF):
            f.seek(sb)
            magic, _maj, _min, lss, lspb = struct.unpack("<IHHII", f.read(16))
            if magic != MAGIC:
                raise SystemExit("no f2fs superblock at %d" % sb)
            print("sb@%d: log_sectorsize=%d log_sectors_per_block=%d" % (sb, lss, lspb))
            if (1 << lss) == sector_size and lss + lspb == 12:
                print("  already %d-byte sectors" % sector_size)
                continue
            f.seek(sb + 8)
            f.write(struct.pack("<II", want_lss, want_lspb))
            print("  -> log_sectorsize=%d log_sectors_per_block=%d" % (want_lss, want_lspb))


main()
PYEOF
}

image_size_for_tree() {
  local tree_bytes need want
  tree_bytes=$(du -sb "$TREE" | cut -f1)
  need=$(( tree_bytes + tree_bytes / 10 + 402653184 ))
  want=$(parse_size "$IMG_SIZE")
  if [ "$want" -lt "$need" ]; then want=$need; fi
  echo $(( (want + 1073741824 - 1) / 1073741824 * 1073741824 ))
}

make_image_f2fs() {
  banner "stage: build the f2fs raw image (primary artifact)"
  local out=$OUT_DIR/linux-rootfs-f2fs.img.part want t0 t1 rc
  rm -f "$out" "${out%.part}"
  want=$(image_size_for_tree)
  log "image apparent size: $want bytes ($((want / 1073741824)) GiB); tree $(du -sb "$TREE" | cut -f1) bytes"
  truncate -s "$want" "$out"
  # -b 4096 : mkfs.f2fs(8): "the kernel is only able to mount f2fs filesystems
  #           where the block size matches the page size" (page size is 4096).
  # -w N    : wanted sector size (see findings for the full discussion).
  # -R 0:0  : root dirent owner; mkfs.f2fs(8) defaults to getuid()/getgid().
  # -O ...  : only features this kernel can mount (no encrypt/verity/casefold/
  #           compression: those are absent from the kernel .config).
  log "mkfs.f2fs -f -l linux -b 4096 -w $F2FS_SECTOR_SIZE -R 0:0 -O $F2FS_FEATURES $out"
  f2fs_run mkfs.f2fs -f -l linux -b 4096 -w "$F2FS_SECTOR_SIZE" -R 0:0 \
    -O "$F2FS_FEATURES" "$out" 2>&1 | tee -a "$LOG" | tail -12
  t0=$(date +%s)
  log "sload.f2fs -f <tree> -P <image>"
  # sload 在本 rootfs（~4 GiB、含 171 MB 的 libLLVM）上会**写坏大文件的数据**：
  # 文件大小不变，但内容错了。实测 2026-12-03：/usr/bin/bash 的 .dynamic 段
  # 从 43 项变成 1 个 NULL 项（readelf 报 no .dynamic section）、libcrypto/
  # libgtk-4/libavcodec/libLLVM/libsystemd-shared 全部对不上 tar 里的哈希，
  # 而 < 2 MB 的文件全对。这个坑 scripts/make-f2fs-image-root.sh 的头部注释
  # 早就记过，但那条路需要 root（loop 挂载），所以这里还在用 sload。
  #
  # 关键：verify_f2fs() 的 fsck.f2fs -f **只查元数据一致性，不校验文件内容**，
  # 所以它"通过"不代表镜像能用。sload 非零退出就是那个坏镜像的信号，
  # 以前的版本把它当"内部自报"忽略掉，结果是刷进去的设备起不来（B-145）。
  rc=0
  f2fs_run sload.f2fs -f "$TREE" -P "$out" 2>&1 | tr '\r' '\n' \
    | grep -v 'Free segments' | tee -a "$LOG" | tail -8 || rc=$?
  t1=$(date +%s)
  if [ "$rc" -ne 0 ]; then
    rm -f "$out"
    die "sload.f2fs exited $rc. F2FS image not produced. $TARBALL can be used directly with scripts/make-f2fs-image-root.sh on a root-capable host (set OUT_DIR to the archive directory). $MANIFEST and SHA256SUMS were written without image entries."
  fi
  log "sload finished in $((t1 - t0))s; image $(du -h "$out" | cut -f1) on disk"
  F2FS_IMG=$out
}

make_image_ext4() {
  banner "stage: build the ext4 raw image (optional, --also-ext4)"
  local out=$OUT_DIR/linux-rootfs-ext4.img want
  rm -f "$out"
  want=$(image_size_for_tree)
  truncate -s "$want" "$out"
  mke2fs -q -t ext4 -b 4096 -O ^metadata_csum_seed -m 1 -L linux -d "$TREE" -F "$out" \
    || die "mke2fs failed"
  log "ext4 image: $(stat -c %s "$out") bytes apparent, $(du -h "$out" | cut -f1) on disk"
  EXT4_IMG=$out
}

verify_f2fs() {
  local img=$F2FS_IMG rc=0 vinode vnode vbc keep scratch
  banner "stage: verify the f2fs image"
  write_sector_helper
  # 1. first fix pass ON THE DELIVERED IMAGE: sload leaves the SIT bitmaps of
  #    freshly written segments in a state fsck has to normalise, and fsck only
  #    converges when its fix is written back to the very image we ship.
  f2fs_run fsck.f2fs -f "$img" > "$STATE/fsck.f2fs.out" 2>&1 || rc=$?
  log "fsck.f2fs -f (fix pass, persisted in the delivered image) exit=$rc"
  F2FS_FIX_LINES=$(grep -ci 'fixing' "$STATE/fsck.f2fs.out" || true)
  log "fixing lines in the first pass: $F2FS_FIX_LINES"
  vinode=$(grep 'valid_inode_count matched' "$STATE/fsck.f2fs.out" | sed -n 's/.*\[0x\([0-9a-f]*\)\].*/\1/p')
  vnode=$(grep 'valid_node_count matching with CP (nat lookup)' "$STATE/fsck.f2fs.out" | sed -n 's/.*\[0x\([0-9a-f]*\)\].*/\1/p')
  vbc=$(grep 'valid_block_count matching' "$STATE/fsck.f2fs.out" | sed -n 's/.*\[0x\([0-9a-f]*\)\].*/\1/p')
  F2FS_VINODE=$(( 16#$vinode ))
  F2FS_VNODE=$(( 16#$vnode ))
  F2FS_VBLOCKS=$(( 16#$vbc ))
  F2FS_SRC_ENTRIES=$(find "$TREE" | wc -l)
  F2FS_SRC_INODES=$(find "$TREE" -printf '%i\n' | sort -u | wc -l)
  F2FS_SRC_BYTES=$(du -sb "$TREE" | cut -f1)
  log "f2fs valid inodes=$F2FS_VINODE vs source entries=$F2FS_SRC_ENTRIES (distinct source inodes=$F2FS_SRC_INODES)"
  log "f2fs valid blocks=$F2FS_VBLOCKS ($((F2FS_VBLOCKS * 4096)) bytes) vs source apparent bytes=$F2FS_SRC_BYTES"
  # 2. superblock / feature evidence on a COPY (fsck -l and dump.f2fs both
  #    rewrite the superblock, so they must never touch the delivered image)
  scratch=$WORK/evidence.img
  cp --sparse=always "$img" "$scratch"
  f2fs_run fsck.f2fs -l "$scratch" > "$STATE/fsck-l.out" 2>&1
  F2FS_LSS=$(sed -n 's/^log_sectorsize: *//p' "$STATE/fsck-l.out" | tr -d ' ')
  f2fs_run dump.f2fs "$scratch" > "$STATE/dump.f2fs.out" 2>&1
  f2fs_run f2fslabel "$scratch" > "$STATE/f2fslabel.out" 2>&1 || true
  rm -f "$scratch"
  # 3. optional 4096-sector fixup as the very last write to the delivered image
  if [ "$F2FS_SECTOR_SIZE" != "512" ]; then
    keep=$WORK/pre-sector-patch.img
    cp --sparse=always "$img" "$keep"
    python3 "$STATE/f2fs_setsector.py" "$img" "$F2FS_SECTOR_SIZE" | tee -a "$LOG"
    { cmp -l "$keep" "$img" || true; } > "$STATE/sector-patch.diff"
    F2FS_PATCH_DIFF=$(wc -l < "$STATE/sector-patch.diff")
    log "sector-size patch changed $F2FS_PATCH_DIFF bytes (expected 4)"
    rm -f "$keep"
  fi
  # 4. independent cleanliness proof on a fresh copy of the DELIVERED image.
  #    NOTE: 'fsck.f2fs -f' prints '[FSCK] fixing SIT types' unconditionally (it
  #    also prints it on a file it has just written - measured twice in a row),
  #    so that line is NOT a corruption signal. The real signals are: the
  #    [FSCK] check table (no [Fail]), the exit code, and whether fsck changes
  #    any byte of the copy apart from the superblock sector-size words.
  scratch=$WORK/verify-copy.img
  cp --sparse=always "$img" "$scratch"
  f2fs_run fsck.f2fs -f "$scratch" > "$STATE/fsck-secondcopy.out" 2>&1 || true
  F2FS_FIX2=$(grep -ci 'fixing' "$STATE/fsck-secondcopy.out" || true)
  F2FS_FAIL2=$(grep -c '\[Fail\]' "$STATE/fsck-secondcopy.out" || true)
  log "copy-of-delivered fsck.f2fs -f: 'fixing SIT types' lines=$F2FS_FIX2 (informational, always 1), [Fail] lines=$F2FS_FAIL2 (must be 0)"
  { cmp -l "$img" "$scratch" || true; } > "$STATE/delivered-vs-fsck.diff"
  F2FS_COPY_DIFF=$(wc -l < "$STATE/delivered-vs-fsck.diff")
  F2FS_COPY_OFFSETS=$(awk '{printf "%s ", $1}' "$STATE/delivered-vs-fsck.diff" || true)
  log "bytes fsck changed in the copy: $F2FS_COPY_DIFF at octal offsets [$F2FS_COPY_OFFSETS] (expect 4 at 1033 1037 5129 5133 = the two superblock sector-size words)"
  rm -f "$scratch"
  if [ "$F2FS_FAIL2" != "0" ]; then
    warn "fsck reports $F2FS_FAIL2 [Fail] lines on a copy of the delivered image - investigate"
  fi
  if [ "$F2FS_COPY_DIFF" != "4" ]; then
    warn "fsck changed $F2FS_COPY_DIFF bytes in the copy, expected only the 4 superblock words"
  fi
  return 0
}
verify_ext4() {
  local rc=0
  banner "stage: verify the ext4 image"
  e2fsck -fn "$EXT4_IMG" > "$STATE/e2fsck.out" 2>&1 || rc=$?
  log "e2fsck -fn exit=$rc (0 = clean)"
  return 0
}

verify_artifacts() {
  local rep=$OUT_DIR/BUILD-REPORT.txt f files
  banner "stage: collect the verification report"
  files="$TARBALL $F2FS_IMG"
  if [ "$ALSO_EXT4" -eq 1 ]; then files="$files $EXT4_IMG"; fi
  {
    echo "# build-rootfs.sh verification report"
    echo "generated: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "host: $(uname -sr); $(f2fs_run mkfs.f2fs -V 2>&1 | head -1); $(depmod --version | head -1)"
    echo
    echo "## f2fs: fsck.f2fs -f"
    tail -20 "$STATE/fsck.f2fs.out"
    echo
    echo "## f2fs: counts"
    echo "source entries        : $F2FS_SRC_ENTRIES"
    echo "source distinct inodes: $F2FS_SRC_INODES"
    echo "source apparent bytes : $F2FS_SRC_BYTES"
    echo "image valid inodes    : $F2FS_VINODE"
    echo "image valid nodes     : $F2FS_VNODE"
    echo "image valid blocks    : $F2FS_VBLOCKS of 4096 bytes = $((F2FS_VBLOCKS * 4096)) bytes"
    echo "log_sectorsize as produced by mkfs.f2fs: $F2FS_LSS"
    echo "requested f2fs sector size: $F2FS_SECTOR_SIZE"
    echo "fixing lines in the persisted fsck pass: $F2FS_FIX_LINES"
    echo "fixing SIT lines when fsck runs on a copy of the delivered image: $F2FS_FIX2 (informational, always 1; the cleanliness criteria are the [Fail] count and the cmp offsets below)"
    echo "cmp -l delivered vs fsck-copy differing bytes: $F2FS_COPY_DIFF (must be 4)"
    echo "those bytes are at octal offsets: $F2FS_COPY_OFFSETS (1033 1037 5129 5133 = the two superblock sector-size words)"
    echo "[Fail] lines when fsck runs on a copy of the delivered image: $F2FS_FAIL2 (must be 0)"
    echo "sector-size patch bytes changed: $F2FS_PATCH_DIFF (4 = 2 superblocks x 2 words)"
    if [ -s "$STATE/sector-patch.diff" ]; then cat "$STATE/sector-patch.diff"; fi
    echo
    echo "## f2fs: fsck.f2fs -l (superblock, label)"
    grep -E 'magic|log_sector|log_block|block_count|Filesystem volume name|uuid' "$STATE/fsck-l.out"
    echo
    echo "## f2fs: dump.f2fs (features)"
    grep -E 'superblock features|total FS sectors|Segments per section|Sections per zone' "$STATE/dump.f2fs.out"
    echo
    echo "## f2fs: f2fslabel"
    tail -3 "$STATE/f2fslabel.out"
    echo
    if [ "$ALSO_EXT4" -eq 1 ]; then
      echo "## ext4: e2fsck -fn"
      tail -8 "$STATE/e2fsck.out"
      echo
      echo "## ext4: dumpe2fs -h"
      dumpe2fs -h "$EXT4_IMG" 2>/dev/null | grep -E 'Filesystem volume name|Block size|Block count|Filesystem features'
      echo
      echo "## ext4: debugfs read-back"
      for f in etc/fstab etc/hostname etc/hosts; do
        echo "--- /$f ---"
        debugfs -R "cat /$f" "$EXT4_IMG" 2>/dev/null | head -12
      done
      echo
    fi
    echo "## artifacts"
    sha256sum $files
    echo
    echo "## sizes"
    stat -c '%n apparent_bytes=%s' $files
    du -h $files
    echo
    echo "## login / autologin / session wiring"
    grep -E "elish shadow|elish primary gid|nmcli present|sshd unit present|host keys in image|GDM enabled|default target|fstrim.timer masked|NetworkManager enabled" "$LOG" | tail -14
    echo
    echo "## added packages shipping a .INSTALL script (NOT executed)"
    cat "$STATE/install-scripts.txt"
    echo
    echo "## packages added on top of the base tarball"
    cat "$TREE/etc/elish-packages.txt"
  } > "$rep" 2>&1
  log "verification report: $rep"
  { grep -E '## |valid inodes|valid blocks|superblock features|log_sectorsize|total FS sectors|patch changed' "$rep" || true; } | tee -a "$LOG"
}

write_manifest() {
  banner "stage: write MANIFEST.rootfs and SHA256SUMS"
  local now sums file digest rel out_rel
  local -a entries=() hashes=()
  out_rel=$(realpath -m --relative-to="$OUT_ROOT" "$OUT_DIR")
  sums=$OUT_ROOT/SHA256SUMS
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  for file in "$@"; do
    digest=$(sha256sum < "$file" | cut -d' ' -f1)
    rel=$out_rel/$(basename "$file")
    entries+=("$rel | linux | $digest | $now | $(stat -c %s "$file")")
    hashes+=("$digest  $rel")
  done
  {
    echo "# MANIFEST.rootfs — xiaomi-elish GNOME root filesystem (drzee aarch64 port)"
    echo "# 构建时间 (UTC): $now"
    echo "# 只允许写入 boot_b 与 linux 两个分区；下列产物目标均为 linux 分区"
    echo "# f2fs 为默认产物，tar.zst 为等价归档，ext4 仅在 --also-ext4 时生成"
    echo "# 机器可校验的伴生文件：同目录 SHA256SUMS（cd ${OUT_ROOT#$REPO_ROOT/} && sha256sum -c SHA256SUMS）"
    echo "# 文件名 | 目标分区 | SHA256 | 构建时间 | 大小(bytes)"
    printf '%s\n' "${entries[@]}"
  } > "$MANIFEST"
  chmod 644 "$MANIFEST"
  printf '%s\n' "${hashes[@]}" > "$sums"
  chmod 644 "$sums"
  tee -a "$LOG" < "$MANIFEST"
  log "SHA256SUMS:"
  tee -a "$LOG" < "$sums"
  ( cd "$OUT_ROOT" && sha256sum -c SHA256SUMS ) | tee -a "$LOG"
}
# ======================================================================= main
main() {
  need_cmd curl bsdtar gzip gpg gpgconf sha256sum python3
  mkdir -p "$STATE"
  if [ "$DO_CLEAN" -eq 1 ]; then
    case "$WORK" in /*/rootfs) ;; *) die "invalid absolute work directory: $WORK" ;; esac
    if [ -d "$TREE" ]; then chmod -R u+rwX "$TREE"; fi
    rm -rf "$WORK"
    mkdir -p "$STATE"
  fi
  fetch_base
  fetch_dbs
  resolve_packages
  if [ "$RESOLVE_ONLY" -eq 1 ]; then return; fi
  need_cmd systemd-sysusers tar zstd unzstd mke2fs e2fsck dumpe2fs debugfs openssl truncate realpath install cmp
  mkdir -p "$STATE" "$OUT_DIR"
  banner "build-rootfs.sh start"
  log "repo: $REPO_ROOT"
  log "build root: $BUILD_ROOT"
  log "output: $OUT_DIR"
  log "target image size: $IMG_SIZE ; f2fs sector size: $F2FS_SECTOR_SIZE ; also-ext4: $ALSO_EXT4"

  fetch_qemu
  if [ "$SLOAD_IMAGE" -eq 1 ]; then
    fetch_f2fs_tools
  else
    log "default: skipping the f2fs-tools fetch and the sload.f2fs image stage (build the image with scripts/make-f2fs-image-root.sh)"
    if [ "$ALSO_EXT4" -eq 1 ]; then warn "--also-ext4 needs --with-sload (no raw image stage is run by default)"; fi
  fi

  download_packages
  extract_base
  extract_packages

  customise
  # normalize_rootfs_top_level() ends customise() with "chown -hR 0:0", and a
  # chown clears set-user-ID/set-group-ID even when the owner does not change, so
  # the privileged bits have to be re-applied after customise, never before.
  # Both helpers live in scripts/lib/privileged-modes.sh.
  priv_archives
  restore_privileged_modes "$TREE" "${PRIV_ARCHIVE_LIST[@]}"
  verify_privileged_modes "$TREE"
  verify_rootfs_payload
  build_boot_assets
  make_tarball
  write_manifest "$TARBALL"
  if [ "$SLOAD_IMAGE" -eq 0 ]; then
    banner "build-rootfs.sh finished (no sload image; archive + boot + ESP only)"
    log "archive:    $TARBALL"
    log "manifest:   $MANIFEST"
    log "checksums:  $OUT_ROOT/SHA256SUMS"
    log "f2fs image: not built; run scripts/make-f2fs-image-root.sh on a root+loop host with OUT_DIR=$OUT_DIR"
    return
  fi
  make_image_f2fs
  verify_f2fs
  mv -- "$F2FS_IMG" "${F2FS_IMG%.part}"
  F2FS_IMG=${F2FS_IMG%.part}
  if [ "$ALSO_EXT4" -eq 1 ]; then
    make_image_ext4
    verify_ext4
  fi
  verify_artifacts
  local -a artifacts=("$F2FS_IMG" "$TARBALL")
  if [ "$ALSO_EXT4" -eq 1 ]; then artifacts+=("$EXT4_IMG"); fi
  write_manifest "${artifacts[@]}"

  banner "build-rootfs.sh finished"
  log "f2fs image: $F2FS_IMG"
  log "archive:    $TARBALL"
  if [ "$ALSO_EXT4" -eq 1 ]; then log "ext4 image: $EXT4_IMG"; fi
  log "manifest:   $MANIFEST"
}

main "$@"
