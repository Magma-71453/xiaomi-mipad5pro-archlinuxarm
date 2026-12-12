#!/usr/bin/env bash
# =============================================================================
# chroot-dev.sh — run a command inside a build chroot with a minimal private
#                 /dev, without any host device node being bound in (B-177).
#
# Usage: sudo bash scripts/chroot-dev.sh <chroot-dir> [--] <command> [args...]
#
# The chroot gets a fresh tmpfs /dev holding only the nodes a package build
# needs (mknod), a new devpts instance, an empty /dev/shm, a fresh /proc and an
# empty /sys. All of it is mounted inside an unshared private mount namespace,
# so the kernel reaps it when the command exits: no host .mount units, no
# "mount --rbind", no "umount -l" (B-177). The host's /dev is never visible
# inside the chroot, so nothing can write to a real disk device by mistake.
#
# Examples:
#   sudo bash scripts/chroot-dev.sh "$CHROOT" -- pacman -Sy --noconfirm base-devel
#   sudo bash scripts/chroot-dev.sh "$CHROOT" -- /bin/bash -c 'makepkg -f ...'
# =============================================================================
set -euo pipefail

SELF_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SELF="$SELF_DIR/$(basename "${BASH_SOURCE[0]}")"

die() { echo "chroot-dev: $*" >&2; exit 1; }
usage() { echo "usage: sudo bash scripts/chroot-dev.sh <chroot-dir> -- <command> [args...]"; }

case ${1:-} in
    -h|--help) usage; exit 0 ;;
esac

# ---------------------------------------------------------------- namespace ---
# Isolation is verified, never taken from a caller-controlled variable: compare
# our mount namespace with the parent's. `unshare` keeps the pid and installs
# the new namespace before exec, so the re-executed copy differs from its parent
# exactly when the unshare really happened.
in_private_namespace() {
    local parent_ns
    parent_ns=$(readlink "/proc/$PPID/ns/mnt" 2>/dev/null) || return 1
    [ "$parent_ns" != "$(readlink /proc/self/ns/mnt)" ]
}

if [ "${1:-}" = "--unshared" ]; then
    shift
    in_private_namespace ||
        die "still in the parent mount namespace after unshare; refusing to mount anything"
else
    [ "$(id -u)" -eq 0 ] || die "needs root: sudo bash scripts/chroot-dev.sh <chroot-dir> -- <command>"
    command -v unshare >/dev/null 2>&1 || die "unshare is required (util-linux)"
    if ! in_private_namespace; then
        exec env -u LD_PRELOAD unshare --mount --propagation private \
            bash "$SELF" --unshared "$@"
    fi
fi

# ---------------------------------------------------------------- arguments ---
[ $# -ge 2 ] || { usage >&2; exit 1; }
root=$1
shift
[ "${1:-}" = "--" ] && shift
[ $# -ge 1 ] || { usage >&2; exit 1; }

command -v chroot >/dev/null 2>&1 || die "chroot is required (coreutils)"
[ -d "$root" ] || die "no such chroot directory: $root"
# Physical path: a symlinked chroot would put the mounts somewhere else entirely.
root=$(cd -P "$root" && pwd) || die "cannot resolve chroot path: $root"
[ "$root" != "/" ] || die "refusing to use / as the chroot"
[ -x "$root/bin/bash" ] || [ -x "$root/usr/bin/bash" ] || die "chroot has no bash: $root"
for dir in dev proc sys; do
    [ -L "$root/$dir" ] && die "$root/$dir is a symlink; refusing to mount over it"
    [ -e "$root/$dir" ] || continue
    real=$(cd -P "$root/$dir" && pwd -P) || die "cannot resolve $root/$dir"
    case $real in
        "$root"/*) ;;
        *) die "$root/$dir resolves outside the chroot ($real)" ;;
    esac
done

# ---------------------------------------------------------------------- /dev ---
# Always a fresh tmpfs with nodes created by mknod. Nothing from the host /dev
# is bound, so the chroot cannot see (or write to) host disks, /dev/mem or
# /dev/kvm, and whatever the chroot's /dev held before is not used.
mkdir -p "$root/dev"
mount -t tmpfs -o mode=0755,nosuid tmpfs "$root/dev" || die "cannot mount tmpfs on $root/dev"
while read -r name type major minor; do
    mknod -m 0666 "$root/dev/$name" "$type" "$major" "$minor" ||
        die "cannot mknod /dev/$name in $root (needs CAP_MKNOD)"
done <<'NODES'
null   c 1 3
zero   c 1 5
full   c 1 7
random c 1 8
urandom c 1 9
tty    c 5 0
NODES

# A devpts instance of our own: without newinstance the chroot would share the
# caller's terminals, which defeats the isolation the rest of this script gives.
mkdir -p "$root/dev/pts" "$root/dev/shm"
mount -t devpts -o newinstance,ptmxmode=0666,mode=620,gid=5 devpts "$root/dev/pts" ||
    die "cannot mount a private devpts on $root/dev/pts"
ln -sfn /dev/pts/ptmx "$root/dev/ptmx"
mount -t tmpfs -o mode=1777,nosuid,nodev tmpfs "$root/dev/shm" || die "cannot mount $root/dev/shm"
ln -sfn /proc/self/fd "$root/dev/fd"
ln -sfn /proc/self/fd/0 "$root/dev/stdin"
ln -sfn /proc/self/fd/1 "$root/dev/stdout"
ln -sfn /proc/self/fd/2 "$root/dev/stderr"

# --------------------------------------------------------------- proc and sys ---
mkdir -p "$root/proc"
mount -t proc -o nosuid,nodev,noexec proc "$root/proc" || die "cannot mount /proc on $root/proc"
if [ -d "$root/sys" ] && [ -z "$(ls -A "$root/sys" 2>/dev/null)" ]; then
    mount -t tmpfs -o mode=0755,nosuid,nodev tmpfs "$root/sys" || die "cannot mount $root/sys"
fi

exec env -u LD_PRELOAD chroot "$root" "$@"
