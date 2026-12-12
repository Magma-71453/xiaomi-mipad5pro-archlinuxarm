#!/usr/bin/env bash
# =============================================================================
# scripts/lib/privileged-modes.sh — set-user-ID / set-group-ID handling for the
# assembled root filesystem.
#
# chown(2) clears the set-user-ID and set-group-ID bits even when the owner does
# not change, so the tree-wide ownership normalisation in build-rootfs.sh
# silently strips them from sudo, su, passwd, pkexec, unix_chkpwd and
# dbus-daemon-launch-helper. On the device every elevation path then fails with
# "must be owned by uid 0". The bits are therefore re-applied from the package
# archives (the only trustworthy source of the shipped modes) and verified twice:
# once in the tree, and once again in the tar stream that is about to be
# published, because a tar filter is the other place where they get lost.
#
# Two ways to use it:
#   * sourced by build-rootfs.sh, which calls the functions below;
#   * as a CLI, which is how tests/test-privileged-modes.sh drives every branch:
#       privileged-modes.sh restore      --tree DIR --archive FILE [--archive FILE ...]
#       privileged-modes.sh verify-tree  --tree DIR [--strict]
#       privileged-modes.sh verify-archive FILE [FILE ...]
#       privileged-modes.sh expected
#     Exit status: 0 success, 1 a privileged bit is missing, 2 usage error.
# =============================================================================

# shellcheck shell=bash

_PRIV_LIBDIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PRIV_AWK=${PRIV_AWK:-$_PRIV_LIBDIR/privileged-modes.awk}

# Binaries that must keep the bit that lets them elevate. Paths are relative to
# the rootfs/tree root, without a leading slash.
PRIV_SETUID_PATHS=(
  usr/bin/sudo
  usr/bin/passwd
  usr/bin/su
  usr/bin/pkexec
  usr/bin/chsh
  usr/bin/newgrp
)
PRIV_SETGID_PATHS=(
  usr/bin/unix_chkpwd
  usr/lib/dbus-1.0/dbus-daemon-launch-helper
)

PRIV_RESTORED=${PRIV_RESTORED:-0}
PRIV_SKIPPED=${PRIV_SKIPPED:-0}

# ------------------------------------------------------------------- logging
# Reuse the caller's log/warn/die when sourced by build-rootfs.sh (same wording
# as the rest of the build), and fall back to stderr when run as a CLI.
priv_log() {
  if declare -F log >/dev/null 2>&1; then log "$*"; else printf 'privileged-modes: %s\n' "$*"; fi
}

priv_warn() {
  if declare -F warn >/dev/null 2>&1; then warn "$*"; else printf 'privileged-modes: WARN: %s\n' "$*" >&2; fi
}

priv_die() {
  if declare -F die >/dev/null 2>&1; then
    die "$*"
  else
    printf 'privileged-modes: FATAL: %s\n' "$*" >&2
    exit 1
  fi
}

# ------------------------------------------------------- restore from archive
# Apply every setuid/setgid mode recorded in one package archive (or the drzee
# bootstrap tarball) to the matching path in the tree.
#   $1 tree, $2 archive
priv_restore_from_archive() {
  local tree=$1 archive=$2 spec path target mode

  [ -n "$tree" ] || priv_die "restore: no tree given"
  [ -f "$archive" ] || priv_die "archive missing while restoring modes: $archive"

  while IFS=$(printf '\t') read -r spec path; do
    [ -n "$path" ] || continue
    target=$tree/$path
    if [ -L "$target" ] || [ ! -e "$target" ]; then
      PRIV_SKIPPED=$((PRIV_SKIPPED + 1))
      continue
    fi
    chmod "$spec" -- "$target" || priv_die "cannot apply $spec to /$path"
    mode=$(stat -c %a -- "$target") || priv_die "cannot read the mode back from /$path"
    PRIV_RESTORED=$((PRIV_RESTORED + 1))
    if [ "$PRIV_RESTORED" -le 20 ]; then
      priv_log "restored $spec on /$path (mode now $mode)"
    fi
  done < <(LC_ALL=C bsdtar -tvf "$archive" | LC_ALL=C awk -f "$PRIV_AWK")
}

# Restore from a list of archives; sets PRIV_RESTORED / PRIV_SKIPPED.
#   $1 tree, $2..N archives
priv_restore_archives() {
  local tree=$1
  shift
  [ $# -gt 0 ] || priv_die "restore: no package archive given"

  PRIV_RESTORED=0
  PRIV_SKIPPED=0
  if [ -e "$tree/usr/bin/sudo" ]; then
    priv_log "before restore: /usr/bin/sudo mode $(stat -c %a -- "$tree/usr/bin/sudo")"
  fi
  while [ $# -gt 0 ]; do
    priv_restore_from_archive "$tree" "$1"
    shift
  done
  return 0
}

# build-rootfs.sh entry point: banner + summary around priv_restore_archives.
#   $1 tree, $2..N archives
restore_privileged_modes() {
  priv_log "=== stage: restore setuid/setgid bits from the package archives ==="
  priv_restore_archives "$@"
  priv_log "privileged modes: restored $PRIV_RESTORED entr(ies), skipped $PRIV_SKIPPED absent from the tree"
}

# ------------------------------------------------------------- verify a tree
#   $1 tree, $2 path, $3 octal bit mask (04000 or 02000)
priv_mode_ok() {
  local tree=$1 path=$2 bit=$3 mode

  [ -n "$tree" ] || priv_die "verify: no tree given"
  [ -e "$tree/$path" ] || return 0
  mode=$(stat -c %a -- "$tree/$path") || priv_die "cannot read mode of /$path"
  if (( (8#$mode & bit) )); then
    priv_log "privileged mode ok: /$path ($mode)"
    return 0
  fi
  priv_warn "privileged mode missing: /$path (mode $mode)"
  return 1
}

# Returns 1 when any expected bit is missing; never exits.
#   $1 tree
priv_verify_tree() {
  local tree=$1 path missing=0

  for path in "${PRIV_SETUID_PATHS[@]}"; do
    priv_mode_ok "$tree" "$path" 04000 || missing=1
  done
  for path in "${PRIV_SETGID_PATHS[@]}"; do
    priv_mode_ok "$tree" "$path" 02000 || missing=1
  done
  return "$missing"
}

# build-rootfs.sh entry point: dies when the tree lost a bit.
verify_privileged_modes() {
  priv_log "=== stage: verify setuid/setgid bits in the tree ==="
  priv_verify_tree "$1" ||
    priv_die "privileged binaries lost their setuid/setgid bit; the image would ship a broken sudo and broken PAM helpers"
}

# --------------------------------------------------------- verify a listing
# Check the archive's OWN modes (not the tree's) for the expected binaries.
# Prints one line per problem and returns 1 when something is missing; a path the
# archive does not ship is not a problem. The caller passes a
# `bsdtar -tv`/`tar -tv` listing so a tar filter bug is caught on the exact
# stream that is published.
#   $1 listing file
priv_verify_listing() {
  local listing=$1 problems line

  [ -f "$listing" ] || priv_die "verify-listing: no such listing: $listing"
  problems=$(LC_ALL=C awk \
    -v u="${PRIV_SETUID_PATHS[*]}" \
    -v g="${PRIV_SETGID_PATHS[*]}" '
      BEGIN { nu = split(u, U, "[ \t]+"); ng = split(g, G, "[ \t]+") }
      length($1) == 10 && substr($1, 1, 1) == "-" {
        path = $NF
        sub(/^\.\//, "", path)
        mode = $1
        for (i = 1; i <= nu; i++)
          if (path == U[i] && substr(mode, 4, 1) !~ /[sS]/)
            print path ": set-user-ID bit missing (mode " mode ")"
        for (i = 1; i <= ng; i++)
          if (path == G[i] && substr(mode, 7, 1) !~ /[sS]/)
            print path ": set-group-ID bit missing (mode " mode ")"
      }' "$listing")
  [ -z "$problems" ] && return 0
  printf '%s\n' "$problems" | while IFS= read -r line; do priv_warn "archive: $line"; done
  return 1
}

# Verify one or more archives; returns 1 when any of them lost a bit.
#   $1..N archives
priv_verify_archive() {
  local archive listing rc=0

  [ $# -gt 0 ] || priv_die "verify-archive: no archive given"
  for archive in "$@"; do
    [ -f "$archive" ] || priv_die "verify-archive: no such archive: $archive"
    listing=$(mktemp) || priv_die "verify-archive: cannot create a temporary file"
    if ! LC_ALL=C bsdtar -tvf "$archive" >"$listing" 2>/dev/null; then
      rm -f -- "$listing"
      priv_die "verify-archive: cannot read archive: $archive"
    fi
    priv_verify_listing "$listing" || rc=1
    rm -f -- "$listing"
  done
  return "$rc"
}

# ----------------------------------------------------------------------- CLI
_priv_usage() {
  cat >&2 <<'USAGE'
usage: privileged-modes.sh <command> [options]

  restore      --tree DIR --archive FILE [--archive FILE ...]
                 re-apply every setuid/setgid mode recorded in the archives
  verify-tree  --tree DIR
                 fail when a setuid/setgid binary in the tree lost its bit
  verify-archive FILE [FILE ...]
                 fail when an archive lost a setuid/setgid bit
  expected
                 print the expected setuid and setgid paths
USAGE
}

_priv_cli() {
  local cmd=${1:-}
  [ $# -gt 0 ] && shift

  case $cmd in
    restore)
      local tree='' archives=()
      while [ $# -gt 0 ]; do
        case $1 in
          --tree) tree=${2:-}; shift 2 || shift ;;
          --archive) archives+=("${2:-}"); shift 2 || shift ;;
          -h|--help) _priv_usage; return 0 ;;
          *) _priv_usage; return 2 ;;
        esac
      done
      [ -n "$tree" ] && [ ${#archives[@]} -gt 0 ] || { _priv_usage; return 2; }
      [ -d "$tree" ] || { printf 'privileged-modes: no such tree: %s\n' "$tree" >&2; return 2; }
      restore_privileged_modes "$tree" "${archives[@]}" || return 1
      ;;
    verify-tree)
      local tree='' strict=0
      while [ $# -gt 0 ]; do
        case $1 in
          --tree) tree=${2:-}; shift 2 || shift ;;
          --strict) strict=1; shift ;;
          -h|--help) _priv_usage; return 0 ;;
          *) _priv_usage; return 2 ;;
        esac
      done
      [ -n "$tree" ] || { _priv_usage; return 2; }
      [ -d "$tree" ] || { printf 'privileged-modes: no such tree: %s\n' "$tree" >&2; return 2; }
      if [ "$strict" -eq 1 ]; then
        verify_privileged_modes "$tree" || return 1
      else
        priv_verify_tree "$tree" || return 1
      fi
      ;;
    verify-archive)
      local archives=()
      while [ $# -gt 0 ]; do
        case $1 in
          -h|--help) _priv_usage; return 0 ;;
          --archive) archives+=("${2:-}"); shift 2 || shift ;;
          *) archives+=("$1"); shift ;;
        esac
      done
      [ ${#archives[@]} -gt 0 ] || { _priv_usage; return 2; }
      priv_verify_archive "${archives[@]}" || return 1
      ;;
    expected)
      printf 'setuid: %s\n' "${PRIV_SETUID_PATHS[*]}"
      printf 'setgid: %s\n' "${PRIV_SETGID_PATHS[*]}"
      ;;
    ''|-h|--help) _priv_usage; [ -n "$cmd" ] || return 2 ;;
    *) _priv_usage; return 2 ;;
  esac
  return 0
}

# Only run the CLI when executed, never when sourced.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  _priv_cli "$@"
  exit $?
fi
