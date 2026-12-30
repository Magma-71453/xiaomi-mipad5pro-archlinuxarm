#!/usr/bin/env bash
# Build the locally patched packages under packages/local/ into .build/local-pkgs.
#
# These exist because a distro package needs a fix that has not been released
# upstream yet. Install them with pacman -U and pin the name in
# configs/rootfs/etc/pacman.conf (IgnorePkg) so a later -Syu keeps ours.
#
# Usage: sudo bash scripts/build-local-pkgs.sh [pkgname...]
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CHROOT=${CHROOT:-$REPO_ROOT/.build/aarch64-chroot}
OUT=${OUT:-$REPO_ROOT/.build/local-pkgs}
# The same digest formula the cache check uses; recorded next to the packages.
. "$REPO_ROOT/scripts/lib/local-pkg-digest.sh"
# shellcheck source=lib/elf-arch.sh
. "$REPO_ROOT/scripts/lib/elf-arch.sh"

[ -d "$CHROOT" ] || { echo "error: missing aarch64 chroot at $CHROOT" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || { echo "error: run as root: sudo bash scripts/build-local-pkgs.sh [pkgname...]" >&2; exit 1; }
mkdir -p "$OUT"
# Sync the repository's makepkg flags into the chroot so a reused chroot builds
# with exactly the same profile as a freshly created one.
install -d -m0755 "$CHROOT/etc/makepkg.conf.d"
install -m0644 "$REPO_ROOT/configs/makepkg/90-elish.conf" \
    "$CHROOT/etc/makepkg.conf.d/90-elish.conf"

pkgs=("$@")
[ ${#pkgs[@]} -gt 0 ] || pkgs=(libssc iio-sensor-proxy libgtop elish-charge-control \
    qsee-supplicant libfprint elish-speaker-compressor pipewire-pulse \
    wireplumber libpulse elish-airoha-gnss elish-display-color libcamera \
    elish-camera-bridge elish-camera elish-system-tweaks gnome-control-center)

# Stage the official Arch package that a local rebuild replaces (only the
# patched shared objects are replaced; metadata and file lists stay identical).
# Prefer the rootfs package cache and fall back to the drzee repository; the
# PKGBUILD sha256sums bind exactly these bytes.
stage_base_pkg() {
    local dest=$1 file=$2
    [ -f "$dest" ] && return 0
    if [ -f "$REPO_ROOT/.build/pkg/$file" ]; then
        cp -- "$REPO_ROOT/.build/pkg/$file" "$dest"
        return 0
    fi
    curl -fsSL --retry 3 --retry-delay 3 --connect-timeout 15 --max-time 180 \
        -o "$dest" "https://arch-linux-repo.drzee.net/arch/extra/os/aarch64/$file"
}

fetch_git_archive() {
    local repo=$1 ref=$2 want_commit=$3 prefix=$4 tarball=$5
    [ -f "$tarball" ] && return 0
    (
        set -euo pipefail
        local tmp part attempt fetched=0 got_commit
        tmp=$(mktemp -d "${TMPDIR:-/tmp}/elish-git-src.XXXXXX")
        part="$tarball.part"
        trap 'rm -rf "$tmp" "$part"' EXIT INT TERM

        git init -q "$tmp"
        git -C "$tmp" remote add origin "$repo"

        for attempt in 1 2 3; do
            if GIT_TERMINAL_PROMPT=0 git -c advice.detachedHead=false \
                -C "$tmp" fetch --quiet --depth 1 origin "$ref"; then
                fetched=1
                break
            fi
            if [ "$attempt" -lt 3 ]; then
                sleep 2
            fi
        done
        if [ "$fetched" -eq 0 ]; then
            echo "warning: shallow fetch failed for $repo ($ref); falling back to full fetch" >&2
            if ! GIT_TERMINAL_PROMPT=0 git -c advice.detachedHead=false \
                -C "$tmp" fetch --quiet origin "$ref"; then
                echo "error: git fetch failed for $repo ($ref)" >&2
                exit 1
            fi
        fi

        got_commit=$(git -C "$tmp" rev-parse 'FETCH_HEAD^{commit}')
        if [ "$got_commit" != "$want_commit" ]; then
            echo "error: $repo ref $ref resolved to $got_commit, expected $want_commit" >&2
            exit 1
        fi
        git -C "$tmp" archive --format=tar --prefix="$prefix" "$got_commit" -o "$part"
        mv -f -- "$part" "$tarball"
    )
}

fetch_source() {
    local name=$1 pkgver=$2 work=$3 commit=${4:-} tarball='' url=''
    case "$name" in
        libssc)
            tarball="$work/libssc-$pkgver.tar"
            fetch_git_archive \
                "https://codeberg.org/DylanVanAssche/libssc.git" \
                "v$pkgver" "0cf77b93b55752da34dca2dcecc06fca8665184b" \
                "libssc/" "$tarball"
            ;;
        iio-sensor-proxy)
            tarball="$work/iio-sensor-proxy-$pkgver.tar"
            fetch_git_archive \
                "https://gitlab.freedesktop.org/hadess/iio-sensor-proxy.git" \
                "$pkgver" "0085ddf8ecb173a1c5fcf2344aa40e561125354f" \
                "iio-sensor-proxy-$pkgver/" "$tarball"
            ;;
        libgtop)
            tarball="$work/libgtop-$pkgver.tar.xz"
            url="https://download.gnome.org/sources/libgtop/${pkgver%.*}/libgtop-$pkgver.tar.xz"
            ;;
        gnome-control-center)
            tarball="$work/gnome-control-center-$pkgver.tar.xz"
            url="https://download.gnome.org/sources/gnome-control-center/${pkgver%%.*}/gnome-control-center-$pkgver.tar.xz"
            ;;
        gnome-control-center)
            tarball="$work/gnome-control-center-$pkgver.tar.xz"
            url="https://download.gnome.org/sources/gnome-control-center/${pkgver%%.*}/gnome-control-center-$pkgver.tar.xz"
            ;;
        libcamera)
            tarball="$work/libcamera-v$pkgver.tar"
            if [ -f "$REPO_ROOT/.build/src/libcamera-v$pkgver.tar" ]; then
                cp -- "$REPO_ROOT/.build/src/libcamera-v$pkgver.tar" "$tarball"
                return 0
            fi
            fetch_git_archive \
                "https://gitlab.freedesktop.org/camera/libcamera.git" \
                "v$pkgver" "191e202178f02430b5942397c70d215cdd2056fa" \
                "libcamera-v$pkgver/" "$tarball"
            ;;
        mesa-turnip-git)
            # The Mesa commit is not pkgver: read the full SHA pinned in the PKGBUILD.
            [ -n "$commit" ] || { echo "error: mesa-turnip-git needs _commit in its PKGBUILD" >&2; return 1; }
            tarball="$work/mesa-$commit.tar"
            fetch_git_archive \
                "https://gitlab.freedesktop.org/mesa/mesa.git" \
                "$commit" "$commit" \
                "mesa-$commit/" "$tarball"
            ;;
        qsee-supplicant)
            tarball="$work/qsee-supplicant-$pkgver.tar"
            fetch_git_archive \
                "https://github.com/wrobelda/qsee-supplicant.git" \
                "v$pkgver" "5ea41d1b3c98edd03ad4e643b3bc72ff72cee074" \
                "qsee-supplicant-$pkgver/" "$tarball"
            ;;
        libfprint)
            [ -n "$commit" ] || { echo "error: libfprint needs _commit in its PKGBUILD" >&2; return 1; }
            tarball="$work/libfprint-$commit.tar"
            fetch_git_archive \
                "https://github.com/wrobelda/libfprint.git" \
                "$commit" "$commit" \
                "libfprint-$commit/" "$tarball"
            ;;
        elish-speaker-compressor|elish-speaker-dsp|elish-display-color|elish-camera-bridge|elish-camera|elish-system-tweaks)
            return 0
            ;;
        pipewire-pulse)
            tarball="$work/pipewire-$pkgver.tar"
            fetch_git_archive \
                "https://gitlab.freedesktop.org/pipewire/pipewire.git" \
                "$pkgver" "d3069f761fe7d6e54980d55d59de22ce8cdf6bb4" \
                "pipewire-$pkgver/" "$tarball"
            ;;
        wireplumber)
            tarball="$work/wireplumber-$pkgver.tar"
            fetch_git_archive \
                "https://gitlab.freedesktop.org/pipewire/wireplumber.git" \
                "$pkgver" "e1517228aba0b604bfdc410e4ae58a5faee1deba" \
                "wireplumber-$pkgver/" "$tarball"
            ;;
        libpulse)
            tarball="$work/pulseaudio-$pkgver.tar"
            fetch_git_archive \
                "https://gitlab.freedesktop.org/pulseaudio/pulseaudio.git" \
                "77d25a1e613095bdf87a1d13b65e7c330565077a" \
                "77d25a1e613095bdf87a1d13b65e7c330565077a" \
                "pulseaudio-77d25a1e613095bdf87a1d13b65e7c330565077a/" "$tarball"
            ;;
        elish-airoha-gnss)
            # Proprietary AG3335 vendor images; pinned in PKGBUILD via _commit and
            # verified by makepkg against the PKGBUILD sha256sums. Never tracked.
            [ -n "$commit" ] || { echo "error: elish-airoha-gnss needs _commit in its PKGBUILD" >&2; return 1; }
            local base="https://raw.githubusercontent.com/web1n/proprietary_vendor_xiaomi_elish/$commit/proprietary/vendor/etc/gnss"
            local f
            for f in ag3335_bootloader.bin gnss_config.bin gnss_demo.bin \
                     partition_table.bin slave_da_UART.bin; do
                if [ ! -s "$work/$f" ]; then
                    curl -fsSL --retry 3 --retry-delay 3 --connect-timeout 15 --max-time 120 \
                        -o "$work/$f" "$base/$f"
                fi
            done
            return 0
            ;;
        *)
            return 0
            ;;
    esac
    [ -f "$tarball" ] || curl -fsSL --retry 3 --retry-delay 3 --connect-timeout 15 --max-time 180 -o "$tarball" "$url"
    case "$name" in
        pipewire-pulse)
            stage_base_pkg "$work/pipewire-pulse-$pkgver-1-base.pkg" \
                "pipewire-pulse-1:$pkgver-1-aarch64.pkg.tar.zst" ;;
        wireplumber)
            stage_base_pkg "$work/wireplumber-$pkgver-1-base.pkg" \
                "wireplumber-$pkgver-1-aarch64.pkg.tar.zst" ;;
        libpulse)
            stage_base_pkg "$work/libpulse-$pkgver-2-base.pkg" \
                "libpulse-$pkgver-2-aarch64.pkg.tar.zst" ;;
    esac
}

for name in "${pkgs[@]}"; do
    src=$REPO_ROOT/packages/local/$name
    [ -d "$src" ] || { echo "error: no such local package: $name" >&2; exit 1; }
    work=$CHROOT/tmp/localpkg-$name
    rm -rf "$work"
    mkdir -p "$work"
    # Copy every file next to the PKGBUILD so the chroot sees both patches and
    # local payload sources listed in source=().
    for f in "$src"/*; do
        [ -f "$f" ] || continue
        [ "${f##*/}" = ".opt-in" ] && continue
        cp "$f" "$work/"
    done
    pkgver=$(sed -n "s/^pkgver=//p" "$src/PKGBUILD" | head -1)
    commit=$(sed -n "s/^_commit=//p" "$src/PKGBUILD" | head -1)
    fetch_source "$name" "$pkgver" "$work" "$commit"

    # Minimal private /dev + /proc in an unshared namespace: no host device node
    # is bound in and nothing is left mounted afterwards (scripts/chroot-dev.sh).
    bash "$REPO_ROOT/scripts/chroot-dev.sh" "$CHROOT" -- /bin/bash -eu -c '
name=$1
id -u builder >/dev/null 2>&1 || useradd -m -s /bin/bash builder
chown -R builder:builder "/tmp/localpkg-$name"
exec /usr/bin/su -s /bin/bash builder -c "cd /tmp/localpkg-$name && makepkg -f --nodeps --noconfirm"
' bash "$name"

    built=""
    built_files=()
    for f in "$work"/*.pkg.tar.*; do
        [ -f "$f" ] || continue
        case "$(basename "$f")" in
            *-debug-*.pkg.tar.*) continue ;;
        esac
        check_pkg_aarch64_elfs "$f" || {
            echo "error: ELF architecture check failed for $(basename "$f")" >&2
            exit 1
        }
        cp "$f" "$OUT/"
        built_files+=("$OUT/$(basename "$f")")
        if [ -z "$built" ]; then
            built="$OUT/$(basename "$f")"
        fi
    done
    # For split packages (e.g. libcamera + libcamera-ipa), bind primary $built
    # to the <name> artifact for chroot staging, and write a .source-<pkgname>
    # provenance record for every non-debug package produced by $src.
    primary=$(local_pkg_file "$OUT" "$name" | sort -V | tail -1 || true)
    [ -n "$primary" ] && built="$primary"
    [ -n "$built" ] || { echo "error: makepkg produced no package for $name" >&2; exit 1; }
    digest=$(local_pkg_source_digest "$src")
    for f in "${built_files[@]}"; do
        sub_name=$(bsdtar -xOf "$f" .PKGINFO 2>/dev/null | sed -n 's/^pkgname = //p' | head -1)
        [ -n "$sub_name" ] || sub_name=$name
        pkg_sha=$(sha256sum <"$f" | cut -d' ' -f1)
        {
            printf 'source %s\n' "$digest"
            printf 'file %s\n' "$(basename "$f")"
            printf 'package %s\n' "$pkg_sha"
        } >"$OUT/.source-$sub_name"
        echo "built: $(basename "$f")"
        echo "provenance: $sub_name source $digest, $(basename "$f") $pkg_sha"
    done

    # Install newly built libssc/libcamera into the build chroot so downstream packages link against them.
    if [ "$name" = "libssc" ] || [ "$name" = "libcamera" ]; then
        bsdtar -xpf "$built" -C "$CHROOT" --no-xattrs --no-acls --exclude=.PKGINFO --exclude=.BUILDINFO --exclude=.MTREE --exclude=.INSTALL
    fi
done

echo "packages in $OUT:"
ls -1 "$OUT"
