#!/usr/bin/env bash
# collect-manifest.sh - one aggregate inventory for every artifact of one build date.
#
# WHY THIS EXISTS:
#   Each stage writes its own MANIFEST.<module> fragment; before flashing there has
#   to be a single authoritative list, and it has to match the bytes actually on
#   disk (a stale self-reported digest was shipped once, so every fragment entry is
#   cross-checked here).
#
# Usage: scripts/collect-manifest.sh [--date YYYYMMDD] [--check-only]
#   Writes output/<date>/MANIFEST and SHA256SUMS by default; --check-only verifies
#   the fragments against the disk without writing anything.
#
# Target column values (what the operator flashes the file to):
#   boot_b    Android boot slot b - the mainline U-Boot image and nothing else
#   esp       EFI system partition image (systemd-boot + kernel + initramfs)
#   linux     root filesystem (f2fs image or the rootfs tarball)
#   embedded  packaged inside another artifact / consumed by the rootfs build
#   -         source or metadata files, never flashed
#
# Only boot/u-boot.img may be flashed to boot_b. The kernel Image, Image.gz and
# the panel DTBs travel inside the ESP images; flashing them to boot_b would
# replace U-Boot with a kernel and leave the tablet unbootable. They are listed
# as 'embedded' so the manifest never suggests otherwise (verify-boot-payload.sh
# enforces the same rule at every release entry point).
set -euo pipefail
REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DATE=$(date -u +%Y%m%d); CHECK_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --date) DATE=$2; shift 2 ;;
    --check-only) CHECK_ONLY=1; shift ;;
    -h|--help) sed -n '2,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
OUT="$REPO_ROOT/output/$DATE"
[ -d "$OUT" ] || { echo "no output dir: $OUT" >&2; exit 1; }

# artifact path relative to output/<date> -> flash target
ENTRIES="
boot/u-boot.img|boot_b
boot/esp-csot.img|esp
boot/esp-boe.img|esp
kernel/Image|embedded
kernel/Image.gz|embedded
kernel/dtbs/qcom/sm8250-xiaomi-elish-csot.dtb|embedded
kernel/dtbs/qcom/sm8250-xiaomi-elish-boe.dtb|embedded
kernel/dtbs/qcom/sm8250-xiaomi-elish-csot-fpc.dtb|embedded
kernel/dtbs/qcom/sm8250-xiaomi-elish-boe-fpc.dtb|embedded
kernel/modules.tar.zst|embedded
gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst|linux
"

# The kernel config file name carries the kernel release (config-7.2.0), so it can
# never be hardcoded. Missing it is normal (rootfs-only date, or a --skip-kernel
# reuse that carried only Image/Image.gz + dtbs); under `set -e` + `pipefail` a
# bare `ls kernel/config-*` would abort the whole run with no message, so the glob
# is expanded defensively and an empty result simply means "no config entry".
shopt -s nullglob
_kconfigs=("$OUT"/kernel/config-*)
shopt -u nullglob
if [ "${#_kconfigs[@]}" -gt 0 ]; then
  ENTRIES="$ENTRIES${_kconfigs[0]#"$OUT/"}|-"$'\n'
fi

# The kernel patch-set record is what build-release.sh --skip-kernel and CI's
# reuse_boot_run_id compare against, so the aggregate list must name it too;
# otherwise the single artifact list silently omits a file the release ships.
# Optional: a rootfs-only date has no kernel stage.
if [ -f "$OUT/kernel/elish-patchset" ]; then
  ENTRIES="$ENTRIES"$'kernel/elish-patchset|-\n'
fi

# linux-elish and linux-elish-headers are pacman packages built by build-kernel-pkg.sh.
# One glob covers both (and any future split); the file name is optional so a
# kernel-only date and a headers-free date both work.
for _pkg in "$OUT"/kernel/linux-elish-*.pkg.tar.zst; do
  [ -f "$_pkg" ] && ENTRIES="$ENTRIES${_pkg#"$OUT/"}|embedded"$'\n'
done

# The f2fs image may be delivered raw or compressed: build-full-image compresses it
# and deletes the raw file to stay under the 2 GiB release-asset limit. Listing only
# the raw name would print a bogus "not built" row for an image that exists.
if [ -f "$OUT/gnome-rootfs/linux-rootfs-f2fs.img" ]; then
  ENTRIES="$ENTRIES"$'gnome-rootfs/linux-rootfs-f2fs.img|linux\n'
elif [ -f "$OUT/gnome-rootfs/linux-rootfs-f2fs.img.zst" ]; then
  ENTRIES="$ENTRIES"$'gnome-rootfs/linux-rootfs-f2fs.img.zst|linux\n'
else
  ENTRIES="$ENTRIES"$'gnome-rootfs/linux-rootfs-f2fs.img|linux\n'
fi

fail=0; rows=""; sums=""; missing=""; skipped_sidecars=0

# Rewrite the <artefact>.sha256 sidecar next to one artefact. It is a convenience
# for scripts/flash-elish.sh (which otherwise reads this MANIFEST): the build
# stages that write it run as root, so output/<date> can be root-owned while this
# collector runs unprivileged. A read-only artefact must not abort the run -
# MANIFEST and SHA256SUMS are the authoritative pair.
write_sidecar() { # $1=path  $2=sha
  local f=$1 sha=$2
  if [ -e "$f.sha256" ] && [ ! -w "$f.sha256" ]; then
    skipped_sidecars=$((skipped_sidecars + 1))
    return 0
  fi
  if ! printf '%s  %s\n' "$sha" "${f##*/}" 2>/dev/null > "$f.sha256"; then
    skipped_sidecars=$((skipped_sidecars + 1))
  fi
}
while IFS='|' read -r rel target; do
  [ -z "${rel:-}" ] && continue
  f="$OUT/$rel"
  if [ ! -f "$f" ]; then missing="$missing $rel"; continue; fi
  sha=$(sha256sum "$f" | cut -d' ' -f1)
  size=$(stat -c%s "$f")
  rows="$rows$rel | $target | $sha | $size | $(date -r "$f" -u +%Y-%m-%dT%H:%M:%SZ)"$'\n'
  sums="$sums$sha  $rel"$'\n'
  write_sidecar "$f" "$sha"
done <<< "$ENTRIES"

# Cross-check every module's self-reported fragment, so the aggregate list can
# never claim a digest that is not the byte sequence on disk.
while IFS= read -r frag; do
  [ -z "$frag" ] && continue
  while IFS= read -r line; do
    case "$line" in \#*|"") continue ;; esac
    claimed=$(printf '%s' "$line" | grep -oE '[0-9a-f]{64}' | head -1)
    file=$(printf '%s' "$line" | tr '|' ' ' | awk '{print $1}')
    [ -z "$claimed" ] && continue
    [ -z "$file" ] && continue
    base=$(basename "$file")
    # Resolve as a path relative to the output root first: that is the meaning of
    # a path inside MANIFEST.<module>. A global `find -name basename` must not run
    # first, because output/<date>/ holds several same-named files (kernel/SHA256SUMS,
    # the aggregate SHA256SUMS, gnome-rootfs/SHA256SUMS) and the first hit would turn
    # a good fragment into a false MISMATCH.
    real=""
    if [ -f "$OUT/$file" ]; then
      real="$OUT/$file"
    elif [ -f "$file" ]; then
      real="$file"
    else
      real=$(find "$OUT" -type f -name "$base" -print -quit 2>/dev/null || true)
      [ -n "$real" ] || real=$(find "$REPO_ROOT" -type f -name "$base" -print -quit 2>/dev/null || true)
    fi
    if [ -n "$real" ]; then
      actual=$(sha256sum "$real" | cut -d' ' -f1)
      if [ "$claimed" != "$actual" ]; then
        echo "MISMATCH $frag: $file claimed ${claimed:0:12}... actual ${actual:0:12}..." >&2
        fail=$((fail+1))
      fi
    else
      echo "MISSING  $frag: $file (listed but absent on disk)" >&2
      fail=$((fail+1))
    fi
  done < "$frag"
done < <(find "$OUT" -maxdepth 1 -name 'MANIFEST.*' -type f | sort)

if [ -n "$missing" ]; then echo "NOT-YET-BUILT:$missing" >&2; fi
if [ "$fail" -gt 0 ]; then echo "fragment cross-check: $fail problem(s)" >&2; exit 1; fi
if [ "$CHECK_ONLY" -eq 1 ]; then echo "check-only: fragments consistent with disk"; exit 0; fi

# Write through a temporary file in the same directory and rename it into place:
# MANIFEST and SHA256SUMS are usually created by the root-owned rootfs stage, and
# the documented sequence runs this collector as the unprivileged user. Truncating
# those files needs write permission on the file; renaming needs it on the
# directory, which is world-writable. The rename also makes the pair atomic.
write_atomically() { # $1=target  (content on stdin)
  local target=$1 tmp
  tmp=$(mktemp "$OUT/.$(basename "$target").XXXXXX") ||
    { echo "cannot create a temporary file in $OUT" >&2; return 1; }
  if ! cat > "$tmp"; then rm -f -- "$tmp"; return 1; fi
  if ! chmod 0644 "$tmp" 2>/dev/null; then :; fi
  if ! mv -f -- "$tmp" "$target"; then
    rm -f -- "$tmp"
    echo "cannot replace $target (permissions)" >&2
    return 1
  fi
}

{
  echo "# MANIFEST - $DATE (generated by scripts/collect-manifest.sh; the single artifact list)"
  echo "# Flash targets: boot_b = mainline U-Boot, esp = EFI system partition image,"
  echo "# linux = root filesystem; embedded/- are never flashed on their own."
  echo "# file | target | SHA256 | size(bytes) | mtime(UTC)"
  printf '%s' "$rows"
  echo "# verify: cd output/$DATE && sha256sum -c SHA256SUMS"
  # `[ ... ] && echo` as the last command of the group returns 1 when nothing is
  # missing, and `set -o pipefail` would turn that into a failed pipeline.
  if [ -n "$missing" ]; then echo "# not built:$missing"; fi
} | write_atomically "$OUT/MANIFEST" || exit 1
printf '%s' "$sums" | write_atomically "$OUT/SHA256SUMS" || exit 1
[ "$skipped_sidecars" -eq 0 ] ||
  echo "note: $skipped_sidecars .sha256 sidecar(s) left untouched (root-owned artefact directory); MANIFEST and SHA256SUMS are authoritative" >&2
echo "wrote $OUT/MANIFEST and SHA256SUMS ($(printf '%s' "$rows" | grep -c . ) entries)"
cd "$OUT" && sha256sum -c SHA256SUMS | tail -3
