#!/usr/bin/env bash
# =============================================================================
# check-local-pkgs-cache.sh — is .build/local-pkgs built from packages/local?
#
# build-rootfs.sh installs whatever package file it finds in the local-package
# cache, and .build survives for weeks. A cached package can therefore predate
# the PKGBUILD or the patch next to it, which ships a rootfs without the fix while
# every step reports success. This script answers one question per package:
# does a package exist whose recorded source digest equals the current one?
#
# Usage:
#   check-local-pkgs-cache.sh [--dir DIR] [--out DIR] [--print-stale] [--help]
#
#   --dir DIR      packages/local root (default <repo>/packages/local)
#   --out DIR      package cache    (default <repo>/.build/local-pkgs)
#   --print-stale  only the names that must be rebuilt, one per line
#
# Exit 0 when every package is fresh; 1 when at least one is missing or stale.
# Reasons go to stderr, so a caller can log them separately from the names.
# The provenance file written by build-local-pkgs.sh is
#   source <sha256 of every package source file>
#   file <package basename>
#   package <sha256 of the package file>
# so the *bytes* are bound to the sources, not just a copied filename.
# linux-elish is skipped: scripts/build-kernel-pkg.sh builds it from the kernel
# tree and records its own provenance.
# =============================================================================
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
. "$REPO_DIR/scripts/lib/local-pkg-digest.sh"

DIR=$REPO_DIR/packages/local
OUT=$REPO_DIR/.build/local-pkgs
PRINT_STALE=0

usage() {
  sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dir)         DIR=${2:?}; shift 2 ;;
    --out)         OUT=${2:?}; shift 2 ;;
    --print-stale) PRINT_STALE=1; shift ;;
    -h|--help)     usage; exit 0 ;;
    *) printf 'error: unknown argument: %s (try --help)\n' "$1" >&2; exit 2 ;;
  esac
done

[ -d "$DIR" ] || { printf 'error: no such directory: %s\n' "$DIR" >&2; exit 2; }

checked=0
stale=0
for dir in "$DIR"/*/; do
  [ -d "$dir" ] || continue
  name=$(basename "$dir")
  case "$name" in linux-elish) continue ;; esac
  # Opt-in packages carry a .opt-in marker: they are built only when named
  # explicitly and are never installed into the default rootfs.
  if [ -f "$dir/.opt-in" ]; then
    continue
  fi
  checked=$((checked + 1))

  # A patch that the PKGBUILD never applies builds a package without the fix.
  unapplied=$(local_pkg_unapplied_patches "$dir")
  if [ -n "$unapplied" ]; then
    printf '%s: PKGBUILD ships patch(es) it never applies: %s\n' "$name" "$(echo "$unapplied")" >&2
    stale=$((stale + 1))
    [ "$PRINT_STALE" -eq 1 ] && printf '%s\n' "$name"
    continue
  fi

  want=$(local_pkg_source_digest "$dir")
  dir_stale=0
  while IFS= read -r pkg_name; do
    [ -n "$pkg_name" ] || continue
    have_src=""; have_pkg=""; have_file=""
    # One reader for the check and for build-rootfs.sh: a record with a repeated or
    # foreign "file" line is unusable, not "whatever line came last".
    if rec=$(local_pkg_record "$OUT" "$pkg_name"); then
      read -r have_src have_file have_pkg <<<"$rec"
    fi
    # The provenance record names the file build-rootfs.sh installs, so it also
    # decides which file is verified here. Falling back to a selector only when
    # there is no usable record keeps one answer for "which package": a glob could
    # otherwise verify a sidecar (*.pkg.tar.zst.sig sorts last) or a sibling package
    # that merely shares the name prefix, and the rootfs would install something
    # this check never looked at.
    pkg=""
    if [ -n "$have_file" ] && [ -f "$OUT/$have_file" ]; then
      pkg=$OUT/$have_file
    fi
    [ -n "$pkg" ] || pkg=$(local_pkg_file "$OUT" "$pkg_name" | sort -V | tail -1)
    if [ -z "$pkg" ]; then
      printf '%s: no package in %s\n' "$pkg_name" "$OUT" >&2
    elif [ -z "$have_src" ]; then
      if [ -f "$OUT/.source-$pkg_name" ]; then
        printf '%s: %s is unusable (repeated, unknown or foreign "file" line); rebuild once\n' \
          "$pkg_name" ".source-$pkg_name" >&2
      else
        printf '%s: %s predates source tracking (no .source-%s); rebuild once\n' \
          "$pkg_name" "$(basename "$pkg")" "$pkg_name" >&2
      fi
    elif [ "$have_src" != "$want" ]; then
      printf '%s: cache was built from different sources (%s -> %s)\n' \
        "$pkg_name" "${have_src:0:12}" "${want:0:12}" >&2
    elif [ "$have_file" != "$(basename "$pkg")" ]; then
      printf '%s: %s is not the package the provenance record names (%s)\n' \
        "$pkg_name" "$(basename "$pkg")" "${have_file:-<none>}" >&2
    elif [ "$(sha256sum <"$pkg" | cut -d' ' -f1)" != "$have_pkg" ]; then
      # The bytes, not a filename, decide: a copied or edited package file next to a
      # valid record must not pass as "built from these sources".
      printf '%s: %s does not match the recorded SHA256\n' "$pkg_name" "$(basename "$pkg")" >&2
    else
      [ "$PRINT_STALE" -eq 0 ] && printf 'fresh %s %s %s %s\n' \
        "$pkg_name" "${want:0:12}" "$(basename "$pkg")" "${have_pkg:0:12}"
      continue
    fi
    dir_stale=1
  done < <(local_pkg_names "$dir")
  if [ "$dir_stale" -ne 0 ]; then
    stale=$((stale + 1))
    [ "$PRINT_STALE" -eq 1 ] && printf '%s\n' "$name"
  fi
done

[ "$checked" -gt 0 ] || { printf 'error: no local packages under %s\n' "$DIR" >&2; exit 2; }
printf 'local-pkgs: %d checked, %d need a rebuild (%s)\n' "$checked" "$stale" "$OUT" >&2
[ "$stale" -eq 0 ]
