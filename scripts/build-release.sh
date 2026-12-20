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
#   --gate-image IMG  run only the first-boot f2fs gate on IMG (raw or .img.zst),
#                     print the unpacked image digest and exit
#   -h, --help        this text
#
# Environment:
#   KERNEL_BUILD=DIR  kernel build tree (default <build-dir>/kbuild); required with
#                     --skip-kernel because kernel packages are built from it
#   MODROOT=DIR       modules_install root (default $KERNEL_BUILD/modinstall)
#   PROBE_DIR=DIR     same as --probe-dir
#
# Kernel artifacts (checked by both paths - built or reused - and one error per
# class before anything is packaged):
#   kernel/Image, kernel/Image.gz, kernel/modules.tar.zst,
#   kernel/dtbs/qcom/sm8250-xiaomi-elish-{csot,boe,csot-fpc,boe-fpc}.dtb  (each must exist)
#   kernel/config-<name> (exactly one, .sha256 sidecars excluded),
#   kernel/linux-headers-<krel>.tar.zst (exactly one, and its <krel> must match)
#   <MODROOT>/lib/modules/<krel>/modules.dep (exactly one release, modules.dep present)
#   kernel/elish-patchset (must match configs/kernel/patches; see
#   scripts/check-kernel-patches.sh - a kernel built before a patch edit is refused)
# A second config, headers archive or lib/modules release is refused instead of
# picking one: it means stale output from another kernel is mixed in.
#
# Dependencies: python3 curl bsdtar zstd gzip sha256sum git tar (plus clang, lld,
#   llvm-*, bc, dtc, flex, bison, make, perl, pahole when the kernel is compiled).
#   The f2fs gate needs fsck.f2fs (f2fs-tools); a host without it is refused.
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
GATE_IMAGE=${GATE_IMAGE:-}

OUT=$REPO/output/$DATE
KOUT=$OUT/kernel
BOUT=$OUT/boot
RDIR=$OUT/gnome-rootfs

usage() { sed -n '2,61p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
die()   { printf 'error: %s\n' "$*" >&2; exit 1; }
log()   { printf '[build-release] %s\n' "$*"; }
stage() { printf '\n[build-release] ===== %s =====\n' "$*"; }

# Gate the bytes that actually get published. A .zst is decompressed first: a
# digest of the compressed file cannot prove the unpacked image, which is the
# B-173 failure. Sets GATED_SHA to the digest of those unpacked bytes.
gate_rootfs_image() {
    local src=$1 img=$1 tmp="" want
    case $src in
        *.zst)
            command -v zstd >/dev/null 2>&1 || die "zstd is required to gate $src"
            tmp=$(mktemp "$PROBE_DIR/elish-f2fs-gate.XXXXXX.img") \
                || die "cannot create a probe copy in $PROBE_DIR (pass --probe-dir with space)"
            trap 'rm -f -- "$tmp"' EXIT
            log "decompressing $src for the gate (the .zst digest cannot prove the unpacked bytes)"
            zstd -q -dc -- "$src" > "$tmp" || die "zstd -d failed on $src; refusing to publish it"
            img=$tmp
            ;;
    esac
    command -v fsck.f2fs >/dev/null 2>&1 \
        || die "fsck.f2fs is required to gate $src (install f2fs-tools); refusing to publish an image this host cannot check"
    bash "$REPO/scripts/check-f2fs-image.sh" --expect-label linux \
        --require-sectorsize 4096 --probe --probe-dir "$PROBE_DIR" "$img" \
        || die "$src failed the first-boot gate (label, 4096-byte sectors or fsck); refusing to publish it"
    GATED_SHA=$(sha256sum < "$img" | cut -d' ' -f1)
    if [ -n "$tmp" ]; then
        # The sidecar covers the unpacked .img, never the .zst (B-173).
        want=$(cut -d' ' -f1 -- "${src%.zst}.sha256" 2>/dev/null | head -1)
        [ -z "$want" ] || [ "$want" = "$GATED_SHA" ] \
            || die "${src%.zst}.sha256 does not match the bytes inside $src; refusing to publish it"
        rm -f -- "$tmp"
        trap - EXIT
    fi
}

while [ $# -gt 0 ]; do
    case "$1" in
        --tag)         TAG=${2:-}; shift 2 ;;
        --date)        DATE=${2:-}; OUT=$REPO/output/$DATE; KOUT=$OUT/kernel; BOUT=$OUT/boot; RDIR=$OUT/gnome-rootfs; shift 2 ;;
        --jobs)        JOBS=${2:-}; shift 2 ;;
        --repo)        SLUG=${2:-}; shift 2 ;;
        --build-dir)   BUILD=${2:-}; shift 2 ;;
        --probe-dir)   PROBE_DIR=${2:-}; shift 2 ;;
        --gate-image)  GATE_IMAGE=${2:-}; shift 2 ;;
        --no-publish)  PUBLISH=0; shift ;;
        --skip-kernel) SKIP_KERNEL=1; shift ;;
        -h|--help)     usage; exit 0 ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

if [ -n "$GATE_IMAGE" ]; then
    [ -f "$GATE_IMAGE" ] || die "no such image: $GATE_IMAGE"
    GATED_SHA=""
    gate_rootfs_image "$GATE_IMAGE"
    log "gated: $GATE_IMAGE (unpacked sha256 $GATED_SHA)"
    printf '%s\n' "$GATED_SHA"
    exit 0
fi

printf '%s' "$TAG" | grep -Eq '^[0-9]{2}/[0-9]{2}/[0-9]{2}$' \
    || die "release tag must be yy/mm/dd, got: $TAG"
[ -n "$JOBS" ] || JOBS=$(( $(nproc) < 8 ? $(nproc) : 8 ))
# The default paths are computed after --build-dir/--date/--probe-dir are parsed.
KERNEL_BUILD=${KERNEL_BUILD:-$BUILD/kbuild}
MODROOT=${MODROOT:-$KERNEL_BUILD/modinstall}
# Filled in by discover_kernel_artifacts(); "unknown" only if a date ships
# without a kernel config at all.
KCONFIG_NAME=unknown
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
# Locate and validate the kernel artifacts the packaging, manifest and release
# note stages consume. Existence is per literal path with -f: an array filled
# from a glob-less word always has one element, which is how a missing DTB used
# to pass. Every glob must match exactly one file or release directory: a second
# config, a second linux-headers archive or a stale release under
# lib/modules means mixed artifacts, and picking [0] would silently ship the
# wrong kernel (the workflows require exactly one headers archive for the same
# reason). Sets KREL and HEADERS_TAR.
discover_kernel_artifacts() {
    local -a cfgs=() hdrs=() mods=() missing=() ambiguous=()
    local f
    for f in Image Image.gz modules.tar.zst \
             dtbs/qcom/sm8250-xiaomi-elish-csot.dtb \
             dtbs/qcom/sm8250-xiaomi-elish-boe.dtb \
             dtbs/qcom/sm8250-xiaomi-elish-csot-fpc.dtb \
             dtbs/qcom/sm8250-xiaomi-elish-boe-fpc.dtb; do
        [ -f "$KOUT/$f" ] || missing+=("$KOUT/$f")
    done
    shopt -s nullglob
    cfgs=("$KOUT"/config-*)
    hdrs=("$KOUT"/linux-headers-*.tar.zst)
    mods=("$MODROOT"/lib/modules/*)
    shopt -u nullglob
    # config-<name>.sha256 is a sidecar, not a config file.
    local -a real_cfgs=()
    for f in "${cfgs[@]}"; do case $f in *.sha256) continue ;; esac; real_cfgs+=("$f"); done
    [ "${#real_cfgs[@]}" -ge 1 ] || missing+=("$KOUT/config-<kernelrelease>")
    [ "${#hdrs[@]}" -ge 1 ]      || missing+=("$KOUT/linux-headers-<kernelrelease>.tar.zst")
    [ "${#mods[@]}" -ge 1 ]      || missing+=("$MODROOT/lib/modules/<kernelrelease>")
    [ "${#real_cfgs[@]}" -le 1 ] || ambiguous+=("${real_cfgs[*]}")
    [ "${#hdrs[@]}" -le 1 ]      || ambiguous+=("${hdrs[*]}")
    [ "${#mods[@]}" -le 1 ]      || ambiguous+=("${mods[*]}")
    if [ "${#missing[@]}" -gt 0 ] || [ "${#ambiguous[@]}" -gt 0 ]; then
        [ "${#missing[@]}" -eq 0 ] || {
            printf 'error: the kernel artifacts the release needs are not there:\n' >&2
            printf '  missing: %s\n' "${missing[@]}" >&2
        }
        [ "${#ambiguous[@]}" -eq 0 ] || {
            printf 'error: more than one kernel artifact of a kind that must be unique (mixed or stale output):\n' >&2
            printf '  found: %s\n' "${ambiguous[@]}" >&2
        }
        printf '  rebuild the kernel, or point KERNEL_BUILD/MODROOT at one complete tree.\n' >&2
        exit 1
    fi
    KREL=$(basename "${mods[0]}")
    HEADERS_TAR=${hdrs[0]}
    KCONFIG_NAME=${real_cfgs[0]##*/config-}
    [ "${HEADERS_TAR##*/}" = "linux-headers-$KREL.tar.zst" ] \
        || die "$HEADERS_TAR does not belong to the modules root release $KREL (mixed artifacts)"
    [ -f "$MODROOT/lib/modules/$KREL/modules.dep" ] \
        || die "$MODROOT/lib/modules/$KREL/modules.dep is missing; the module tree was never installed"
    # Same gate, same script and same point as both workflows: the release notes
    # claim every configs/kernel/patches patch is compiled in, so an artifact that
    # predates a patch edit (or carries no record at all) must not be packaged.
    # This runs for a freshly compiled kernel and for --skip-kernel alike.
    bash "$REPO/scripts/check-kernel-patches.sh" \
        --patches "$REPO/configs/kernel/patches" \
        --expect "$KOUT/elish-patchset" --quiet \
        || die "$KOUT/elish-patchset does not match configs/kernel/patches: rebuild the kernel instead of reusing $KOUT"
    log "kernel release: $KREL   config: ${real_cfgs[0]##*/}   headers: ${HEADERS_TAR##*/}"
}

if [ "$SKIP_KERNEL" -eq 1 ]; then
    stage "reuse the existing kernel (--skip-kernel)"
    discover_kernel_artifacts
    log "kernel tree: $KERNEL_BUILD   modules root: $MODROOT"
else
    stage "build the kernel (LLVM=1, out-of-tree)"
    ROOT_DIR=$REPO REPO_DIR=$REPO BUILD_DIR=$KERNEL_BUILD DL_DIR=$BUILD/dl \
    OUT_DIR=$KOUT MANIFEST=$OUT/MANIFEST.kernel JOBS=$JOBS \
        bash "$REPO/scripts/build-kernel.sh"
    discover_kernel_artifacts
fi

# --------------------------------------------- 2) linux-elish pacman packages --
stage "build the linux-elish packages"
[ -f "$REPO/scripts/build-kernel-pkg.sh" ] \
    || die "scripts/build-kernel-pkg.sh is missing; the release ships pacman packages, not a bare module tree"
PKG_ARGS=(--kernel-out "$KOUT" --modroot "$MODROOT" --out "$BUILD/local-pkgs" --copy-to "$KOUT")
PKG_ARGS+=(--headers-tar "$HEADERS_TAR")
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
have_image=0
ROOTFS_IMG_SHA=""

# Gate the exact bytes that get compressed and published. A first boot whose fsck
# gate rejects the image cannot be recovered from the device side (bug.md B-173),
# so a release must never ship such an image. A compressed-only tree is gated by
# decompressing it (gate_rootfs_image), not by trusting the .zst digest.
for _img in "$ROOTFS_IMG" "$ROOTFS_IMG.zst"; do
    [ -f "$_img" ] || continue
    log "image gate: $(command -v fsck.f2fs >/dev/null 2>&1 && fsck.f2fs -V 2>&1 | head -1 || echo 'fsck.f2fs not installed')"
    gate_rootfs_image "$_img"
    ROOTFS_IMG_SHA=$GATED_SHA
    have_image=1
    break
done

if [ "$have_rootfs" -eq 1 ] && [ ! -f "$ESP_CSOT" ] && [ ! -f "$ESP_BOE" ]; then
    die "the rootfs exists but no esp-{csot,boe}.img was built; run scripts/build-rootfs.sh (it calls make-esp-image.sh) before publishing"
fi
if [ "$have_rootfs" -eq 1 ] && [ "$have_image" -eq 0 ]; then
    die "the rootfs archive exists but no linux-rootfs-f2fs.img(.zst): run scripts/make-f2fs-image-root.sh, which gates the image, before publishing"
fi
if [ "$have_rootfs" -eq 0 ]; then
    log "WARNING: no rootfs in $RDIR; this release ships the boot side only"
fi

# The same fail-closed verifier the workflows run. A 4K FAT32 ESP is not enough:
# the loader entries, the AArch64 systemd-boot EFI, both initramfs images and a
# kernel/DTB payload that is byte-identical to kernel/ must all agree, and
# boot/u-boot.img must be the only boot_b artifact. A boot-only date (no rootfs,
# no ESP) stays possible, but only explicitly.
verify_args=(--release-dir "$OUT")
if [ ! -f "$ESP_CSOT" ] && [ ! -f "$ESP_BOE" ]; then
    verify_args+=(--allow-missing-esp)
fi
bash "$REPO/scripts/verify-boot-payload.sh" "${verify_args[@]}" \
    || die "boot payload verification failed (ESP, initramfs, kernel/DTB or U-Boot); refusing to publish"

# ------------------------------------- 5) manifest + release asset staging ----
stage "collect MANIFEST / SHA256SUMS and stage release assets"
bash "$REPO/scripts/collect-manifest.sh" --date "$DATE" | tail -5
# The aggregate MANIFEST is what the operator flashes from: nothing but
# boot/u-boot.img may target boot_b, and the kernel payload must stay
# 'embedded' inside the ESP. Same check as both workflows.
bash "$REPO/scripts/verify-boot-payload.sh" --release-dir "$OUT" \
    --manifest "$OUT/MANIFEST" --manifest-only \
    || die "MANIFEST maps something other than u-boot.img to boot_b; refusing to publish"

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
if [ -n "$ROOTFS_IMG_SHA" ]; then
    # The sidecar names the unpacked image and carries the digest of the bytes
    # this run gated, so a stale or foreign .sha256 is never published (B-173).
    printf '%s  linux-rootfs-f2fs.img\n' "$ROOTFS_IMG_SHA" > "$DIST/linux-rootfs-f2fs.img.sha256"
    ASSETS+=(linux-rootfs-f2fs.img.sha256)
    if [ -f "$ROOTFS_IMG" ]; then
        log "compressing the f2fs image (GitHub caps a single release asset at 2 GiB): $ROOTFS_IMG -> $DIST/linux-rootfs-f2fs.img.zst"
        zstd -q -T0 -3 -f -o "$DIST/linux-rootfs-f2fs.img.zst" "$ROOTFS_IMG"
        ASSETS+=(linux-rootfs-f2fs.img.zst)
    else
        stage_asset "$ROOTFS_IMG.zst" linux-rootfs-f2fs.img.zst
        [ -f "$DIST/linux-rootfs-f2fs.img.zst" ] || die "cannot stage $ROOTFS_IMG.zst"
    fi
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
# Safe config discovery: KCONFIG_NAME is set by discover_kernel_artifacts() when a
# kernel is present and defaults to "unknown" for a date without one (the old
# `ls | head` here could SIGPIPE under pipefail, audit #5).
KERNEL_TAG=$KCONFIG_NAME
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
