#!/usr/bin/env bash
# =============================================================================
# make-aarch64-chroot.sh — create or top up the aarch64 build chroot that the
#                          local package and device binary builds run in.
#
# Usage: sudo bash scripts/make-aarch64-chroot.sh [--chroot DIR]
#             [--bootstrap TAR] [--packages "pkg ..."]
#
#   --chroot DIR       target directory (default .build/aarch64-chroot)
#   --bootstrap TAR    drzee bootstrap tarball
#                      (default .build/dl/drzee/archlinux-bootstrap-latest-aarch64.tar.zst)
#   --packages "..."   packages to install (default "base-devel")
#
# One command, the same for the host and for both GitHub workflows: unpack the
# bootstrap if the directory is not a chroot yet, point it at the drzee
# repositories, install the packages. The tarball is not downloaded here; `bash
# scripts/build-rootfs.sh --resolve-only` fetches it into .build/dl/drzee/.
#
# Nothing is ever deleted. An existing chroot is reused as it is and only gets
# the packages it is missing, so calling this twice is safe and cheap; to start
# over, remove the directory yourself. A non-empty directory that is not a
# chroot is refused instead of being overwritten.
# =============================================================================
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CHROOT=${CHROOT:-$REPO_ROOT/.build/aarch64-chroot}
BASE_TAR=${BASE_TAR:-$REPO_ROOT/.build/dl/drzee/archlinux-bootstrap-latest-aarch64.tar.zst}
PKGS="base-devel"

die() { echo "make-aarch64-chroot: $*" >&2; exit 1; }

usage() {
    sed -n '3,19p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
    case $1 in
        --chroot)    CHROOT=${2:?--chroot needs a directory}; shift 2 ;;
        --bootstrap) BASE_TAR=${2:?--bootstrap needs a tarball}; shift 2 ;;
        --packages)  PKGS=${2:?--packages needs a package list}; shift 2 ;;
        -h|--help)   usage; exit 0 ;;
        *)           die "unknown argument: $1 (try --help)" ;;
    esac
done

[ "$(id -u)" -eq 0 ] || die "needs root: sudo bash scripts/make-aarch64-chroot.sh ..."
[ -n "$PKGS" ] || die "--packages is empty"
[ "$CHROOT" != "/" ] || die "refusing to use / as the chroot"
case "$REPO_ROOT/" in
    "$CHROOT"/*) die "refusing to use $CHROOT: it contains the repository" ;;
esac
[ -e "$CHROOT" ] && [ ! -d "$CHROOT" ] && die "$CHROOT exists and is not a directory"
command -v bsdtar >/dev/null 2>&1 || die "bsdtar is required (libarchive)"

is_chroot() { [ -x "$1/usr/bin/bash" ] || [ -x "$1/bin/bash" ]; }

if is_chroot "$CHROOT"; then
    echo "==> reusing the existing chroot at $CHROOT (nothing is deleted)"
else
    [ -z "$(ls -A "$CHROOT" 2>/dev/null)" ] ||
        die "$CHROOT is not empty and is not a chroot; refusing to extract over it
remove it yourself if that is really what you want: rm -rf $CHROOT"
    [ -f "$BASE_TAR" ] || die "missing bootstrap tarball: $BASE_TAR
fetch it with: bash scripts/build-rootfs.sh --resolve-only"
    echo "==> unpacking $BASE_TAR"
    mkdir -p -- "$CHROOT"
    # The tarball root is either "./" or one top-level directory. awk reads the
    # whole listing; grep -q would close the pipe early, SIGPIPE bsdtar and,
    # under pipefail, report a false failure for a perfectly normal tarball.
    if bsdtar -tf "$BASE_TAR" | awk '$0 == "usr/bin/bash" || $0 == "./usr/bin/bash" {found = 1} END {exit !found}'; then
        bsdtar -xpf "$BASE_TAR" -C "$CHROOT" --numeric-owner
    else
        bsdtar -xpf "$BASE_TAR" -C "$CHROOT" --numeric-owner --strip-components=1
    fi
    is_chroot "$CHROOT" || die "the extracted bootstrap has no /usr/bin/bash: $CHROOT"
fi

echo "==> configuring the drzee repositories"
# rm -f first: a symlinked resolv.conf or pacman.conf would send the write to
# whatever the link points at on the host instead of into the chroot.
rm -f "$CHROOT/etc/resolv.conf" "$CHROOT/etc/pacman.conf"
cp /etc/resolv.conf "$CHROOT/etc/resolv.conf"
cat > "$CHROOT/etc/pacman.conf" <<'EOF'
[options]
Architecture = aarch64
ParallelDownloads = 5
SigLevel = Never
[core]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64
[extra]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64
[forge]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64
EOF

echo "==> installing: $PKGS"
# The drzee bootstrap pulls in base -> systemd-sysvcompat, which pins
# systemd=<exact version>.  When the rolling repository moves systemd to a
# newer release (e.g. 262.2 -> 262.3) before base is upgraded, listing only
# "systemd" makes pacman refuse the transaction:
#   installing systemd (262.3-1) breaks dependency 'systemd=262.2'
#   required by systemd-sysvcompat
# Ask for the matching sysvcompat whenever systemd is requested so an existing
# chroot upgrades both split packages together.  Do not add it unconditionally:
# a caller that does not touch systemd should not drag the systemd chain in.
CHROOT_PKGS=()
wants_systemd=0
for pkg in $PKGS; do
    CHROOT_PKGS+=("$pkg")
    [ "$pkg" = "systemd" ] && wants_systemd=1
done
if [ "$wants_systemd" -eq 1 ]; then
    CHROOT_PKGS+=(systemd-sysvcompat)
fi
bash "$REPO_ROOT/scripts/chroot-dev.sh" "$CHROOT" -- pacman -Sy --noconfirm --needed "${CHROOT_PKGS[@]}"

if [[ " $PKGS " == *" base-devel "* ]]; then
    [ -x "$CHROOT/usr/bin/makepkg" ] ||
        die "makepkg missing from $CHROOT: base-devel was requested but did not install"
fi
# Keep the chroot's makepkg flags identical to the repository's elish profile,
# for both freshly created and reused chroots.
install -d -m0755 "$CHROOT/etc/makepkg.conf.d"
install -m0644 "$REPO_ROOT/configs/makepkg/90-elish.conf" \
    "$CHROOT/etc/makepkg.conf.d/90-elish.conf"
printf 'chroot ready: %s\n' "$CHROOT"
[ -x "$CHROOT/usr/bin/makepkg" ] && printf '  makepkg:    %s\n' "$CHROOT/usr/bin/makepkg"
