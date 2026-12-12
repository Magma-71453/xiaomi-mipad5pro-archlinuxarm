#!/usr/bin/env bash
# =============================================================================
# check-kernel-patches.sh — one gate for "every local patch is really applied".
#
# The kernel tree is a cache: it is extracted once and reused, so a tree can
# survive a patch-set change, an interrupted run or a manual edit. A stamp file
# alone cannot prove the tree still contains the hunks it claims, and `patch`
# applies a hunk with up to two lines of fuzz by default, which is how B-168
# silently moved the TDM channel map into the wrong branch. This script is the
# single place that decides whether a patch set is completely applied:
#
#   static      the series is contiguous from 0001, every file has a unified
#               diff header and at least one hunk
#   --tree      every patch reverses cleanly with fuzz 0, no *.rej exists, and
#               the digest of the applied set is printed. --force, never --batch:
#               `patch -R --batch` prints "Unreversed patch detected! Ignoring -R"
#               and applies the hunk FORWARD, so a pristine file would pass the
#               check. --force makes a hunk that is not there fail.
#   --record    write the digest and the per-patch SHA256 next to a build so a
#               later stage can prove which patches were compiled (requires
#               --tree: a record must come from a verified tree)
#   --expect    compare a recorded file against the current patch set (a kernel
#               artifact that predates a patch change must not be reused)
#
# Usage:
#   check-kernel-patches.sh --patches DIR [--tree DIR] [--record FILE]
#                           [--expect FILE] [--help]
#
# Exit 0 only when all requested checks pass; every failure prints the patch
# names involved, because "one patch failed" is not actionable on its own.
# =============================================================================
set -euo pipefail

PATCH_DIR=${PATCH_DIR:-}
TREE=""
RECORD=""
EXPECT=""
QUIET=0

usage() {
  cat <<'EOF'
usage: check-kernel-patches.sh --patches DIR [--tree DIR] [--record FILE]
                               [--expect FILE] [--quiet]

  --patches DIR   directory with series (one required basename per line) and matching *.patch files
  --tree DIR      kernel source tree that must contain every patch
  --record FILE   write "patchset <digest>" and one "<sha256>  <name>" per patch
                  (only together with --tree: a record must be backed by a
                  verified tree, not by the files on disk)
  --expect FILE   fail when the recorded patch set is not the current one
  --quiet         only print failures and the final summary line

Products: exit status only; --record writes the digest file.
env: PATCH_DIR (same as --patches)
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --patches) PATCH_DIR=${2:?}; shift 2 ;;
    --tree)    TREE=${2:?}; shift 2 ;;
    --record)  RECORD=${2:?}; shift 2 ;;
    --expect)  EXPECT=${2:?}; shift 2 ;;
    --quiet)   QUIET=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "[check-kernel-patches] unknown arg: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log()  { [ "$QUIET" = 1 ] || printf '[check-kernel-patches] %s\n' "$*"; }
warn() { printf '[check-kernel-patches] WARNING: %s\n' "$*" >&2; }
die()  { printf '[check-kernel-patches] ERROR: %s\n' "$*" >&2; exit 1; }

[ -n "$PATCH_DIR" ] || { usage >&2; die "--patches is required"; }
[ -d "$PATCH_DIR" ] || die "no such patch directory: $PATCH_DIR"

shopt -s nullglob
files=("$PATCH_DIR"/*.patch)
shopt -u nullglob
[ "${#files[@]}" -gt 0 ] || die "no *.patch files in $PATCH_DIR"

# The build applies the directory in filename order, so the numbering is the
# contract: a gap means a patch was dropped or renamed without review.
expected=1
for p in "${files[@]}"; do
  base=$(basename "$p")
  [[ "$base" =~ ^([0-9]{4})-.+\.patch$ ]] \
    || die "patch name is not NNNN-description.patch: $base"
  n=$((10#${BASH_REMATCH[1]}))
  [ "$n" -eq "$expected" ] \
    || die "patch numbering is not contiguous: expected $(printf '%04d' "$expected"), got $base"
  [ -s "$p" ] || die "patch is empty: $base"
  grep -q '^--- ' "$p" || die "no '---' file header: $base"
  grep -q '^+++ ' "$p" || die "no '+++' file header: $base"
  grep -q '^@@ ' "$p" || die "no hunk: $base"
  expected=$((expected + 1))
done
# Contiguous numbering alone cannot detect a missing final patch.
[ -s "$PATCH_DIR/series" ] || die "missing or empty required patch list: $PATCH_DIR/series"
diff -u -- "$PATCH_DIR/series" <(printf '%s\n' "${files[@]##*/}") >&2 \
  || die "patch files do not match the required series in $PATCH_DIR/series"
log "static checks ok: ${#files[@]} patches, 0001..$(printf '%04d' $((expected - 1)))"

# Digest formula is shared with build-kernel.sh's .elish-patchset stamp.
digest() {
  local p
  for p in "${files[@]}"; do
    printf '%s %s\n' "$(basename "$p")" "$(sha256sum <"$p" | cut -d' ' -f1)"
  done | sha256sum | cut -d' ' -f1
}
WANT=$(digest)

if [ -n "$TREE" ]; then
  [ -d "$TREE" ] || die "no such source tree: $TREE"
  # Verify the *whole series at once*, in reverse order, on a scratch copy of the
  # files it touches. Checking one patch at a time does not work: a later patch in
  # the same file changes the context an earlier patch would need to reverse
  # (0001 and 0002 both edit sm8250.c and the elish dtsi). Reversing the series
  # must reproduce the pristine tree, and only a copy of the touched files is
  # needed — the kernel tree is gigabytes, its patched files are kilobytes.
  scratch=$(mktemp -d "${TMPDIR:-/var/tmp}/elish-patchset.XXXXXX")
  trap 'rm -rf -- "$scratch"' EXIT
  paths=()
  for p in "${files[@]}"; do
    while IFS= read -r f; do
      [ -n "$f" ] && [ "$f" != "/dev/null" ] || continue
      paths+=("$f")
    done < <(sed -n 's|^+++ b/||p' "$p")
  done
  mapfile -t paths < <(printf '%s\n' "${paths[@]}" | sort -u)
  [ "${#paths[@]}" -gt 0 ] || die "no '+++ b/<path>' targets in $PATCH_DIR"
  absent=()
  for f in "${paths[@]}"; do
    if [ ! -f "$TREE/$f" ]; then
      absent+=("$f")
      continue
    fi
    mkdir -p "$scratch/$(dirname "$f")"
    cp -a "$TREE/$f" "$scratch/$f"
  done
  if [ "${#absent[@]}" -gt 0 ]; then
    printf '  %s\n' "${absent[@]}" >&2
    die "the tree is missing files the patch set modifies (above)"
  fi
  failed=()
  for ((i = ${#files[@]} - 1; i >= 0; i--)); do
    p=${files[i]}
    # Fuzz 0: a hunk that needs fuzz is misplaced content, not a match (B-168).
    # --force, not --batch: with -R, --batch accepts a pristine file (see the
    # header). --force asks nothing and fails a hunk that is not there.
    if patch -p1 -d "$scratch" --reverse --force --fuzz=0 --silent \
         --no-backup-if-mismatch <"$p" >/dev/null 2>&1; then
      log "applied: $(basename "$p")"
    else
      failed+=("$(basename "$p")")
    fi
  done
  rejected=$(find "$TREE" -name '*.rej' -print 2>/dev/null | head -20 || true)
  if [ -n "$rejected" ]; then
    printf '%s\n' "$rejected" >&2
    die "rejected hunks are still in the tree (see the .rej files above)"
  fi
  backups=$(find "$TREE" -name '*.orig' -print 2>/dev/null | wc -l)
  [ "$backups" -eq 0 ] || \
    warn "$backups *.orig backup(s) in the tree: an earlier patch run modified those files without completing"
  if [ "${#failed[@]}" -gt 0 ]; then
    die "the tree does not contain the complete patch set; reversing the series failed at: ${failed[*]}"
  fi
  log "tree is exactly pristine + the ${#files[@]}-patch series (reverse, fuzz 0, ${#paths[@]} files): $TREE"
fi

if [ -n "$RECORD" ]; then
  [ -n "$TREE" ] || die "--record needs --tree: a recorded patch set must come from a verified tree, not from the patch files alone"
  mkdir -p "$(dirname "$RECORD")"
  tmp="$RECORD.tmp.$$"
  {
    printf '# elish kernel patch set applied to the source tree\n'
    printf 'patchset %s\n' "$WANT"
    for p in "${files[@]}"; do
      printf '%s  %s\n' "$(sha256sum <"$p" | cut -d' ' -f1)" "$(basename "$p")"
    done
  } >"$tmp"
  mv -f -- "$tmp" "$RECORD"
  log "recorded patch set: $RECORD"
fi

if [ -n "$EXPECT" ]; then
  [ -f "$EXPECT" ] || die "no recorded patch set at $EXPECT; the artifact predates this gate or was built without it"
  have=$(sed -n 's/^patchset //p' "$EXPECT" | head -1)
  [ -n "$have" ] || die "$EXPECT carries no 'patchset <digest>' line"
  if [ "$have" != "$WANT" ]; then
    printf '%s\n' \
      "  recorded: $have ($EXPECT)" \
      "  current:  $WANT ($PATCH_DIR)" >&2
    die "the artifact was built from a different patch set; rebuild it (a reused cached kernel is not proof the patches are in the image)"
  fi
  log "recorded patch set matches the current one: $WANT"
fi

log "patchset=$WANT patches=${#files[@]} tree=${TREE:-<not checked>}"
