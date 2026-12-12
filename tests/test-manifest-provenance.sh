#!/usr/bin/env bash
# tests/test-manifest-provenance.sh — the aggregate MANIFEST must list the
# kernel patch-set record, and must notice when that record is edited.
#
# Two failures this guards, both silent:
#   1. `collect-manifest.sh` builds the aggregate from a fixed ENTRIES list, so a
#      fragment row it does not know is cross-checked but never listed — the
#      "single artifact list" would omit a file the release ships.
#   2. the record is what `build-release.sh --skip-kernel` and CI's
#      `reuse_boot_run_id` compare against, so an edited record must fail the
#      fragment cross-check rather than pass as provenance.
#
# The fixture is a throwaway repository skeleton (scripts/ + output/<date>) so the
# real output/ tree is never touched.
#
# Run from tests/run.sh or directly: bash tests/test-manifest-provenance.sh
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"

WORK=$(mktemp -d "${TMPDIR:-/var/tmp}/elish-manifest.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT
DATE=20990101

# repo skeleton: collect-manifest.sh resolves REPO_ROOT as its parent's parent
SKEL=$WORK/repo
OUT=$SKEL/output/$DATE
mkdir -p "$SKEL/scripts" "$OUT/kernel/dtbs/qcom" "$OUT/boot"
cp "$REPO/scripts/collect-manifest.sh" "$SKEL/scripts/"

# Minimal kernel/ tree: the files collect-manifest expects, plus the record.
printf 'kernel-image-bytes\n' >"$OUT/kernel/Image"
printf 'kernel-image-gz-bytes\n' >"$OUT/kernel/Image.gz"
printf 'boe-dtb\n' >"$OUT/kernel/dtbs/qcom/sm8250-xiaomi-elish-boe.dtb"
printf 'csot-dtb\n' >"$OUT/kernel/dtbs/qcom/sm8250-xiaomi-elish-csot.dtb"
printf 'modules\n' >"$OUT/kernel/modules.tar.zst"
printf 'config\n' >"$OUT/kernel/config-7.2.0"
printf 'u-boot\n' >"$OUT/boot/u-boot.img"
printf '# elish kernel patch set applied to the source tree\npatchset %s\n' \
    "$(printf 'a%.0s' {1..64})" >"$OUT/kernel/elish-patchset"

# The fragment a kernel build writes: one row per artifact, digests from disk.
fragment() {
    {
        printf '# MANIFEST.kernel — fixture\n'
        printf '# 生成: fixture\n'
        local f
        for f in elish-patchset; do
            printf 'kernel/%s|-|%s|2026-01-01T00:00:00Z|%s\n' "$f" \
                "$(sha256sum "$OUT/kernel/$f" | cut -d' ' -f1)" "$(stat -c%s "$OUT/kernel/$f")"
        done
    } >"$OUT/MANIFEST.kernel"
}
fragment

collect() { bash "$SKEL/scripts/collect-manifest.sh" --date "$DATE" 2>&1; }

emit "the aggregate MANIFEST lists kernel/elish-patchset"
collect >"$WORK/out.txt" || bad "collect-manifest.sh failed on the fixture"
if grep -q '^kernel/elish-patchset | - |' "$OUT/MANIFEST"; then
    pass "MANIFEST has the record row"
else
    bad "MANIFEST does not list kernel/elish-patchset"
    sed 's/^/      /' "$OUT/MANIFEST"
fi
if grep -q '  kernel/elish-patchset$' "$OUT/SHA256SUMS"; then
    pass "SHA256SUMS covers the record"
else
    bad "SHA256SUMS does not cover kernel/elish-patchset"
fi
if ( cd "$OUT" && sha256sum -c SHA256SUMS >/dev/null 2>&1 ); then
    pass "sha256sum -c SHA256SUMS passes for the whole list"
else
    bad "sha256sum -c SHA256SUMS fails"
fi
assert_eq "record row carries the real digest" \
    "$(sha256sum "$OUT/kernel/elish-patchset" | cut -d' ' -f1)" \
    "$(grep '^kernel/elish-patchset | - |' "$OUT/MANIFEST" | cut -d'|' -f3 | tr -d ' ')"

emit "an edited record fails the fragment cross-check"
if bash "$SKEL/scripts/collect-manifest.sh" --date "$DATE" --check-only >/dev/null 2>&1; then
    pass "unmodified fixture passes --check-only"
else
    bad "unmodified fixture fails --check-only"
fi
printf '# forged\n' >>"$OUT/kernel/elish-patchset"
if bash "$SKEL/scripts/collect-manifest.sh" --date "$DATE" --check-only >"$WORK/tamper.txt" 2>&1; then
    bad "an appended line to the record still passes --check-only"
else
    pass "tampered record is rejected"
fi
grep -q 'MISMATCH.*kernel/elish-patchset' "$WORK/tamper.txt" \
    && pass "the failure names kernel/elish-patchset" \
    || { bad "the failure does not name the record"; sed 's/^/      /' "$WORK/tamper.txt"; }

emit "a date without a kernel stage gains no row"
ROOTFS_ONLY=$WORK/rootfs-only
cp -a "$SKEL" "$ROOTFS_ONLY"
rm -rf "$ROOTFS_ONLY/output/$DATE/kernel" "$ROOTFS_ONLY/output/$DATE/MANIFEST.kernel" \
       "$ROOTFS_ONLY/output/$DATE/MANIFEST" "$ROOTFS_ONLY/output/$DATE/SHA256SUMS"
bash "$ROOTFS_ONLY/scripts/collect-manifest.sh" --date "$DATE" >/dev/null 2>&1
if grep -q 'elish-patchset' "$ROOTFS_ONLY/output/$DATE/MANIFEST" 2>/dev/null; then
    bad "a rootfs-only date lists a record that does not exist"
else
    pass "rootfs-only date lists no record"
fi

summary "manifest provenance"
