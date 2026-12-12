#!/usr/bin/env bash
# =============================================================================
# build-release.sh - build the boot side, verify the rootfs/ESP artifacts, collect
#                    the manifest and publish a GitHub release.
#
#   The script only orchestrates the same scripts the workflows call; it does not
#   reimplement any build step:
#
#     scripts/build-kernel.sh       -> kernel/{Image,Image.gz,dtbs,modules.tar.zst,config-*}
#     scripts/build-kernel-pkg.sh   -> kernel/linux-elish-*.pkg.tar.zst
#                                      kernel/linux-elish-headers-*.pkg.tar.zst
#     scripts/build-uboot.sh        -> boot/u-boot.img
#     scripts/check-f2fs-image.sh   -> first-boot fsck gate on the delivered image
#     scripts/collect-manifest.sh   -> output/<date>/MANIFEST + SHA256SUMS
#
#   The GNOME rootfs, its f2fs image and the two 4K-sector FAT32 ESP images are
#   built ahead of time by scripts/build-rootfs.sh (which calls
#   scripts/make-esp-image.sh); this script verifies them and packages them.
#
#   Artifacts live in output/<YYYYMMDD>/ with a MANIFEST (AGENTS.md hard rule);
#   intermediate trees stay in the git-ignored .build/.
#
# Usage:
#   scripts/build-release.sh                 # build + publish (tag = today, yy/mm/dd)
#   scripts/build-release.sh --no-publish    # build only, output/<date>/ + .build/dist/
#   scripts/build-release.sh --skip-kernel   # reuse output/<date>/kernel and the
#                                            # kernel build tree (no recompile)
#
# Options:
#   --tag TAG         release tag and title, yy/mm/dd (default: today, Asia/Shanghai)
#   --date YYYYMMDD   output/ directory name (default: today)
#   --jobs N          kernel build parallelism (default min(nproc,8))
#   --no-publish      do not create/refresh the GitHub release
#   --skip-kernel     reuse existing kernel artifacts (see --help notes)
#   --repo OWNER/REPO release target (default: git remote origin)
#   --build-dir DIR   intermediate tree (default <repo>/.build)
#   --probe-dir DIR   where check-f2fs-image.sh copies the image for --probe
#                     (default: /var/tmp - never /tmp, which is tmpfs on Arch)
#   -h, --help        this text
#
# Environment:
#   KERNEL_BUILD=DIR  kernel build tree (default <build-dir>/kbuild); required with
#                     --skip-kernel because kernel packages are built from it
#   MODROOT=DIR       modules_install root (default $KERNEL_BUILD/modinstall)
#   PROBE_DIR=DIR     same as --probe-dir
#
# --skip-kernel requires ALL of these to exist (checked up front, one error):
#   kernel/Image, kernel/Image.gz, kernel/dtbs/qcom/sm8250-xiaomi-elish-{csot,boe}.dtb,
#   kernel/modules.tar.zst, kernel/config-<krel>, kernel/linux-headers-*.tar.zst and
#   <MODROOT>/lib/modules/<krel>/modules.dep
#
# Dependencies: python3 curl bsdtar zstd gzip sha256sum git tar (plus clang, lld,
#   llvm-*, bc, dtc, flex, bison, make, perl, pahole when the kernel is compiled).
#   Publishing also needs gh with `gh auth login` done.
# =============================================================================
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BUILD=${BUILD:-$REPO/.build}
DATE=${DATE:-$(date +%Y%m%d)}
TAG=${TAG:-$(TZ=Asia/Shanghai date +%y/%m/%d)}
JOBS=${JOBS:-}
PUBLISH=1
SKIP_KERNEL=0
SLUG=${SLUG:-}
PROBE_DIR=${PROBE_DIR:-/var/tmp}

OUT=$REPO/output/$DATE
KOUT=$OUT/kernel
BOUT=$OUT/boot
RDIR=$OUT/gnome-rootfs

usage() { sed -n '2,54p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
die()   { printf 'error: %s\n' "$*" >&2; exit 1; }
log()   { printf '[build-release] %s\n' "$*"; }
stage() { printf '\n[build-release] ===== %s =====\n' "$*"; }

while [ $# -gt 0 ]; do
    case "$1" in
        --tag)         TAG=${2:-}; shift 2 ;;
        --date)        DATE=${2:-}; OUT=$REPO/output/$DATE; KOUT=$OUT/kernel; BOUT=$OUT/boot; RDIR=$OUT/gnome-rootfs; shift 2 ;;
        --jobs)        JOBS=${2:-}; shift 2 ;;
        --repo)        SLUG=${2:-}; shift 2 ;;
        --build-dir)   BUILD=${2:-}; shift 2 ;;
        --probe-dir)   PROBE_DIR=${2:-}; shift 2 ;;
        --no-publish)  PUBLISH=0; shift ;;
        --skip-kernel) SKIP_KERNEL=1; shift ;;
        -h|--help)     usage; exit 0 ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

printf '%s' "$TAG" | grep -Eq '^[0-9]{2}/[0-9]{2}/[0-9]{2}$' \
    || die "release tag must be yy/mm/dd, got: $TAG"
[ -n "$JOBS" ] || JOBS=$(( $(nproc) < 8 ? $(nproc) : 8 ))
# The default paths are computed after --build-dir/--date/--probe-dir are parsed.
KERNEL_BUILD=${KERNEL_BUILD:-$BUILD/kbuild}
MODROOT=${MODROOT:-$KERNEL_BUILD/modinstall}
DIST=$BUILD/dist
LOGS=$BUILD/logs
mkdir -p "$BUILD" "$LOGS" "$KOUT" "$BOUT"

# --------------------------------------------------------------- preflight ---
need_cmd() {
    local c missing=""
    for c in "$@"; do command -v "$c" >/dev/null 2>&1 || missing="$missing $c"; done
    [ -z "$missing" ] || die "missing command(s):$missing (Arch: pacman -S clang llvm bc dtc pahole cpio libarchive zstd)"
}

stage "preflight"
need_cmd python3 curl bsdtar cpio zstd gzip sha256sum git tar
if [ "$SKIP_KERNEL" -eq 0 ]; then
    need_cmd clang ld.lld llvm-ar llvm-nm llvm-objcopy bc dtc flex bison make perl pahole
fi
if [ "$PUBLISH" -eq 1 ]; then
    need_cmd gh
    gh auth status >/dev/null 2>&1 \
        || die "gh is not logged in: run 'gh auth login' (or export GH_TOKEN=<token>); use --no-publish to build only"
    if [ -z "$SLUG" ]; then
        SLUG=$(git -C "$REPO" config --get remote.origin.url \
               | sed -e 's#^git@[^:]*:##' -e 's#^https\?://[^/]*/##' -e 's#\.git$##')
    fi
    [ -n "$SLUG" ] || die "cannot determine the release repository; pass --repo OWNER/REPO"
    log "release target: $SLUG   tag: $TAG"
fi
log "jobs=$JOBS   output=$OUT"

# ------------------------------------------------- 1) kernel (unless reused) --
if [ "$SKIP_KERNEL" -eq 1 ]; then
    stage "reuse the existing kernel (--skip-kernel)"
    # Validate every input the later stages need, not just the three the old help
    # text mentioned: kernel packages are built from MODROOT, the manifest needs
    # modules.tar.zst and the release notes need the config file name.
    shopt -s nullglob
    _dtbs_csot=("$KOUT"/dtbs/qcom/sm8250-xiaomi-elish-csot.dtb)
    _dtbs_boe=("$KOUT"/dtbs/qcom/sm8250-xiaomi-elish-boe.dtb)
    _cfgs=("$KOUT"/config-*)
    _hdrs=("$KOUT"/linux-headers-*.tar.zst)
    shopt -u nullglob
    shopt -s nullglob
    _mods=("$MODROOT"/lib/modules/*)
    shopt -u nullglob
    _krel=""
    [ "${#_mods[@]}" -ge 1 ] && _krel=$(basename "${_mods[0]}")
    missing=()
    [ -f "$KOUT/Image" ]      || missing+=("$KOUT/Image")
    [ -f "$KOUT/Image.gz" ]   || missing+=("$KOUT/Image.gz")
    [ "${#_dtbs_csot[@]}" -eq 1 ] || missing+=("$KOUT/dtbs/qcom/sm8250-xiaomi-elish-csot.dtb")
    [ "${#_dtbs_boe[@]}" -eq 1 ]  || missing+=("$KOUT/dtbs/qcom/sm8250-xiaomi-elish-boe.dtb")
    [ -f "$KOUT/modules.tar.zst" ] || missing+=("$KOUT/modules.tar.zst")
    [ "${#_cfgs[@]}" -ge 1 ]  || missing+=("$KOUT/config-<kernelrelease>")
    [ "${#_hdrs[@]}" -ge 1 ]  || missing+=("$KOUT/linux-headers-<kernelrelease>.tar.zst")
    [ -n "$_krel" ] && [ -f "$MODROOT/lib/modules/$_krel/modules.dep" ] \
        || missing+=("$MODROOT/lib/modules/<kernelrelease>/modules.dep")
    if [ "${#missing[@]}" -gt 0 ]; then
        printf 'error: --skip-kernel needs artifacts that are not there:\n' >&2
        printf '  missing: %s\n' "${missing[@]}" >&2
        printf '  rebuild the kernel (drop --skip-kernel), or point KERNEL_BUILD/MODROOT at a complete tree.\n' >&2
        exit 1
    fi
    log "kernel tree: $KERNEL_BUILD   modules root: $MODROOT"
else
    stage "build the kernel (LLVM=1, out-of-tree)"
    ROOT_DIR=$REPO REPO_DIR=$REPO BUILD_DIR=$KERNEL_BUILD DL_DIR=$BUILD/dl \
    OUT_DIR=$KOUT MANIFEST=$OUT/MANIFEST.kernel JOBS=$JOBS \
        bash "$REPO/scripts/build-kernel.sh"
fi

shopt -s nullglob
_mods=("$MODROOT"/lib/modules/*)
shopt -u nullglob
KREL=""
[ "${#_mods[@]}" -ge 1 ] && KREL=$(basename "${_mods[0]}")

# --------------------------------------------- 2) linux-elish pacman packages --
stage "build the linux-elish packages"
[ -f "$REPO/scripts/build-kernel-pkg.sh" ] \
    || die "scripts/build-kernel-pkg.sh is missing; the release ships pacman packages, not a bare module tree"
HEADERS_TAR=""
shopt -s nullglob
_hdrs=("$KOUT"/linux-headers-*.tar.zst)
shopt -u nullglob
[ "${#_hdrs[@]}" -ge 1 ] && HEADERS_TAR=${_hdrs[0]}
PKG_ARGS=(--kernel-out "$KOUT" --modroot "$MODROOT" --out "$BUILD/local-pkgs" --copy-to "$KOUT")
[ -n "$HEADERS_TAR" ] && PKG_ARGS+=(--headers-tar "$HEADERS_TAR")
bash "$REPO/scripts/build-kernel-pkg.sh" "${PKG_ARGS[@]}"
shopt -s nullglob
_pkgs=("$KOUT"/linux-elish-*.pkg.tar.zst)
shopt -u nullglob
[ "${#_pkgs[@]}" -ge 1 ] || die "build-kernel-pkg.sh produced no linux-elish package in $KOUT"
log "kernel packages: $(printf '%s ' "${_pkgs[@]##*/}")"

# --------------------------------------------------------------- 3) U-Boot ---
stage "build mainline U-Boot"
[ -f "$REPO/scripts/build-uboot.sh" ] \
    || die "scripts/build-uboot.sh is missing; boot_b must carry the U-Boot image"
bash "$REPO/scripts/build-uboot.sh" --out-dir "$BOUT" --manifest "$OUT/MANIFEST.boot"
[ -f "$BOUT/u-boot.img" ] || die "build-uboot.sh did not produce $BOUT/u-boot.img"

# ------------------------------------- 4) verify the rootfs and ESP artifacts --
stage "verify the rootfs and ESP artifacts (built by build-rootfs.sh)"
ROOTFS_TAR=$RDIR/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst
ROOTFS_IMG=$RDIR/linux-rootfs-f2fs.img
ESP_CSOT=$BOUT/esp-csot.img
ESP_BOE=$BOUT/esp-boe.img
have_rootfs=0
[ -f "$ROOTFS_TAR" ] && have_rootfs=1

if [ -f "$ROOTFS_IMG" ]; then
    # Gate the exact bytes that get compressed and published. A first boot whose
    # fsck gate rejects the image cannot be recovered from the device side
    # (bug.md B-173), so a release must never ship such an image.
    # The host fsck here is the distro's (Ubuntu 24.04 ships f2fs-tools 1.16.0,
    # the initramfs ships 1.17.0). That is acceptable because this is a
    # pre-flight, not the authority: CI runs the packaged 1.17.0 on the same
    # bytes and the device runs it again before mounting. Log the version so a
    # mismatch is visible in the build log.
    log "image gate: $(command -v fsck.f2fs >/dev/null 2>&1 && fsck.f2fs -V 2>&1 | head -1 || echo 'fsck.f2fs not installed')"
    if command -v fsck.f2fs >/dev/null 2>&1; then
        bash "$REPO/scripts/check-f2fs-image.sh" --expect-label linux --probe \
            --probe-dir "$PROBE_DIR" "$ROOTFS_IMG" \
            || die "$ROOTFS_IMG failed the first-boot fsck gate; refusing to publish it"
    else
        bash "$REPO/scripts/check-f2fs-image.sh" --expect-label linux "$ROOTFS_IMG" \
            || die "$ROOTFS_IMG superblock and file size disagree; refusing to publish it"
        log "WARNING: no fsck.f2fs on this host, only the superblock check ran; CI (packaged 1.17.0) or a host with f2fs-tools must run the full gate before delivery"
    fi
elif [ -f "$ROOTFS_IMG.zst" ]; then
    log "WARNING: only the compressed image exists ($ROOTFS_IMG.zst); decompress it first to run the first-boot gate"
fi

for esp_img in "$ESP_CSOT" "$ESP_BOE"; do
    [ -f "$esp_img" ] || continue
    # The ESP image must be a FAT32 filesystem with 4 KiB logical sectors: the
    # UFS reports 4096-byte sectors, so a 512-byte BPB is not bootable here.
    bps=$(od -An -tu2 -j11 -N2 -- "$esp_img" 2>/dev/null | tr -d ' \n')
    [ "$bps" = "4096" ] \
        || die "$(basename "$esp_img"): bytes_per_sector=$bps, expected 4096 (make-esp-image.sh must use mkfs.fat -S 4096)"
    log "$(basename "$esp_img"): $(( $(stat -c %s "$esp_img") / 1048576 )) MiB, bytes_per_sector=$bps"
done

if [ "$have_rootfs" -eq 1 ] && [ ! -f "$ESP_CSOT" ] && [ ! -f "$ESP_BOE" ]; then
    die "the rootfs exists but no esp-{csot,boe}.img was built; run scripts/build-rootfs.sh (it calls make-esp-image.sh) before publishing"
fi
if [ "$have_rootfs" -eq 0 ]; then
    log "WARNING: no rootfs in $RDIR; this release ships the boot side only"
fi

# ------------------------------------- 5) manifest + release asset staging ----
stage "collect MANIFEST / SHA256SUMS and stage release assets"
bash "$REPO/scripts/collect-manifest.sh" --date "$DATE" | tail -5

rm -rf "$DIST"; mkdir -p "$DIST"
ASSETS=()
stage_asset() {   # $1=source file, $2=asset name; missing sources are skipped
    [ -f "$1" ] || return 0
    cp "$1" "$DIST/$2"
    ASSETS+=("$2")
}
stage_asset "$BOUT/u-boot.img" u-boot.img
stage_asset "$ESP_CSOT" esp-csot.img
stage_asset "$ESP_BOE" esp-boe.img
for pkg in "$KOUT"/linux-elish-*.pkg.tar.zst; do
    [ -f "$pkg" ] || continue
    stage_asset "$pkg" "$(basename "$pkg")"
done
stage_asset "$ROOTFS_TAR" ArchLinux-aarch64-elish-gnome-rootfs.tar.zst
if [ -f "$ROOTFS_IMG" ]; then
    # The decompressed image needs its own digest: the .zst checksum cannot prove
    # that `zstd -d` produced every byte (B-173).
    ( cd "$RDIR" && sha256sum "$(basename "$ROOTFS_IMG")" ) > "$DIST/linux-rootfs-f2fs.img.sha256"
    log "compressing the f2fs image (GitHub caps a single release asset at 2 GiB): $ROOTFS_IMG -> $DIST/linux-rootfs-f2fs.img.zst"
    zstd -q -T0 -3 -f -o "$DIST/linux-rootfs-f2fs.img.zst" "$ROOTFS_IMG"
    ASSETS+=(linux-rootfs-f2fs.img.zst linux-rootfs-f2fs.img.sha256)
elif [ -f "$ROOTFS_IMG.zst" ]; then
    stage_asset "$ROOTFS_IMG.zst" linux-rootfs-f2fs.img.zst
    [ -f "$ROOTFS_IMG.sha256" ] && stage_asset "$ROOTFS_IMG.sha256" linux-rootfs-f2fs.img.sha256
fi
[ -f "$OUT/MANIFEST" ] && stage_asset "$OUT/MANIFEST" MANIFEST
stage_asset "$REPO/English-README.md" README.md
[ "${#ASSETS[@]}" -gt 0 ] || die "nothing was staged into $DIST; the release would be empty"
( cd "$DIST" && sha256sum "${ASSETS[@]}" > SHA256SUMS.txt )

# The artifacts must be traceable to an exact source state: mark a dirty tree as
# +dirty so a note can never claim commit A while shipping uncommitted fixes
# (2026-11-04 lesson).
release_commit() {
    local commit
    commit=$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo unknown)
    if [ -n "$(git -C "$REPO" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
        commit="$commit+dirty"
    fi
    printf '%s' "$commit"
}
# Safe config discovery: with no kernel/config-* (rootfs-only date) `ls` fails and
# `pipefail` would abort the release with no message (audit #5).
shopt -s nullglob
_cfgs=("$KOUT"/config-*)
shopt -u nullglob
KERNEL_TAG=unknown
[ "${#_cfgs[@]}" -ge 1 ] && KERNEL_TAG=${_cfgs[0]##*/config-}
REL_USER=${ELISH_USER:-elish}
REL_PW=${ELISH_DEFAULT_PASSWORD:-elish}
REL_ROOT_PW=${ROOT_PASSWORD:-1234}
{
    printf '# elish images %s (U-Boot + ESP + rootfs)\n\n' "$TAG"
    printf -- '- kernel source: %s (LLVM=1 cross build; pmaports config + configs/kernel/fragments)\n' "$KERNEL_TAG"
    printf -- '- build commit: %s\n' "$(release_commit)"
    printf -- '- kernel patches: configs/kernel/patches/*.patch (all compiled into the image)\n'
    printf -- '- components: u-boot.img + esp-{csot,boe}.img + linux-elish package + GNOME rootfs'
    [ -f "$DIST/linux-rootfs-f2fs.img.zst" ] && printf ' + f2fs root image'
    printf '\n'
    printf -- '- build time: %s\n\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '| asset | purpose | size (B) |\n|---|---|---|\n'
    [ -f "$DIST/u-boot.img" ] && printf '| u-boot.img | mainline U-Boot for **boot_b** | %s |\n' "$(stat -c%s "$DIST/u-boot.img")"
    [ -f "$DIST/esp-csot.img" ] && printf '| esp-csot.img | EFI system partition for the **CSOT** panel (`fastboot flash esp`) | %s |\n' "$(stat -c%s "$DIST/esp-csot.img")"
    [ -f "$DIST/esp-boe.img" ] && printf '| esp-boe.img | EFI system partition for the **BOE** panel (`fastboot flash esp`) | %s |\n' "$(stat -c%s "$DIST/esp-boe.img")"
    for pkg in "$DIST"/linux-elish-*.pkg.tar.zst; do
        [ -f "$pkg" ] || continue
        case $(basename "$pkg") in
            linux-elish-headers-*) purpose="kernel headers package (out-of-tree module builds)" ;;
            *)                     purpose="kernel package (installed in the rootfs)" ;;
        esac
        printf '| %s | %s | %s |\n' "$(basename "$pkg")" "$purpose" "$(stat -c%s "$pkg")"
    done
    [ -f "$DIST/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst" ] && printf '| ArchLinux-aarch64-elish-gnome-rootfs.tar.zst | GNOME rootfs archive (chroot / rebuild use) | %s |\n' "$(stat -c%s "$DIST/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst")"
    [ -f "$DIST/linux-rootfs-f2fs.img.zst" ] && printf '| linux-rootfs-f2fs.img.zst | root filesystem for **linux** (decompress first) | %s |\n' "$(stat -c%s "$DIST/linux-rootfs-f2fs.img.zst")"
    printf '\n'
    printf '%s\n' '## Flashing'
    printf '%s\n' ''
    printf '%s\n' 'Confirm the panel first (`cat /proc/cmdline`: CSOT `42_02_0a`, BOE `35_02_0b`), then:'
    printf '%s\n' ''
    printf '%s\n' '```sh'
    printf '%s\n' 'zstd -d linux-rootfs-f2fs.img.zst'
    printf '%s\n' 'sha256sum -c linux-rootfs-f2fs.img.sha256     # must pass: this proves the decompressed bytes'
    printf '%s\n' 'fastboot erase dtbo_b                        # required once; without it slot _b boots to a black screen'
    printf '%s\n' 'fastboot flash boot_b u-boot.img'
    printf '%s\n' 'fastboot flash esp esp-csot.img              # or esp-boe.img for the BOE panel'
    printf '%s\n' 'fastboot flash linux linux-rootfs-f2fs.img   # wipes the linux partition'
    printf '%s\n' 'fastboot set_active b'
    printf '%s\n' 'fastboot reboot'
    printf '%s\n' '```'
    printf '%s\n' ''
    printf '%s\n' '`scripts/flash-elish.sh --release-dir <dir> --panel csot|boe --execute --allow-dtbo-erase --confirm-erase dtbo_b`'
    printf '%s\n' 'performs the same steps with a dry-run by default, a MANIFEST SHA256 check and a'
    printf '%s\n' 'partition-size gate for boot_b, esp and linux. Only boot_b, esp and linux are ever'
    printf '%s\n' 'written; dtbo_b is the single gated erase (docs/decisions.md D-009).'
    printf '%s\n' ''
    printf '%s\n' '## Login credentials'
    printf '%s\n' ''
    printf '%s\n' '| item | value |'
    printf '%s\n' '|---|---|'
    printf '| user | `%s` |\n' "$REL_USER"
    printf '| password | `%s` |\n' "$REL_PW"
    printf '| root password | `%s` (use `sudo` day to day) |\n' "$REL_ROOT_PW"
    printf '%s\n' ''
    printf '%s\n' 'GDM logs the user in automatically on first boot; `su` and SSH need the password.'
    printf '%s\n' 'Change it right after the first boot (the desktop has kitty and passwordless sudo):'
    printf '%s\n' ''
    printf '```sh\nsudo /usr/bin/passwd %s\nsudo /usr/bin/passwd root\n```\n' "$REL_USER"
    printf '%s\n' ''
    printf '%s\n' 'The default password is shared by everybody who downloads this image, so do not'
    printf '%s\n' 'expose the device to an untrusted network before changing it.'
    printf '%s\n' ''
    printf '%s\n' 'The initramfs grows the root filesystem to the end of the `linux` partition on'
    printf '%s\n' 'first boot; a failing fsck stops the boot before mounting instead of mounting a'
    printf '%s\n' 'damaged filesystem (bug.md B-173).'
    printf '%s\n' ''
    printf '%s\n' '## Checksums'
    printf '%s\n' ''
    printf '%s\n' '```'
    cat "$DIST/SHA256SUMS.txt"
    printf '%s\n' '```'
} > "$DIST/RELEASE-NOTES.md"
# Keep the notes in output/<date>/ too, so they do not live only in a cleanable
# intermediate tree (G-11).
cp "$DIST/RELEASE-NOTES.md" "$OUT/RELEASE-NOTES.md"

# ---------------------------------------------------------------- 6) publish --
if [ "$PUBLISH" -eq 0 ]; then
    stage "skip publishing (--no-publish)"
    log "artifacts: $DIST"
    ls -l "$DIST"
    exit 0
fi

stage "publish release $TAG"
ASSETS+=(SHA256SUMS.txt RELEASE-NOTES.md)
export GH_REPO=$SLUG
# --target only works once HEAD is on a remote branch: an unpushed commit makes
# GitHub answer "Release.target_commitish is invalid" and the whole publish step
# fails even though the artifacts are fine.
TARGET=()
if git -C "$REPO" branch -r --contains HEAD 2>/dev/null | grep -q .; then
    TARGET=(--target "$(git -C "$REPO" rev-parse HEAD)")
else
    log "WARNING: HEAD is not on any remote branch (unpushed commit); publishing without --target"
fi
if gh release view "$TAG" >/dev/null 2>&1; then
    log "release $TAG exists: replacing assets and notes"
    ( cd "$DIST" && gh release upload "$TAG" "${ASSETS[@]}" --clobber )
    gh release edit "$TAG" --title "$TAG" --notes-file "$DIST/RELEASE-NOTES.md"
else
    log "creating release $TAG"
    ( cd "$DIST" && gh release create "$TAG" "${ASSETS[@]}" \
        --title "$TAG" --notes-file RELEASE-NOTES.md "${TARGET[@]}" )
fi
gh release view "$TAG" --json tagName,name,url,assets \
    --jq '"release: \(.tagName) / \(.name) / \(.url)\nassets: \([.assets[].name] | join(", "))"'

stage "done"
log "repository artifacts: $OUT"
log "release assets: $DIST"
