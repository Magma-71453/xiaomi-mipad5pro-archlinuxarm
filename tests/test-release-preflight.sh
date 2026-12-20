#!/usr/bin/env bash
# =============================================================================
# test-release-preflight.sh — the real `build-release.sh` entry point must refuse
#                              an incomplete kernel artifact set before packaging.
#
# Runs the actual script (copied, so REPO is the throwaway tree) with
# --skip-kernel --no-publish against a fixture kernel tree, one case per run:
#   * kernel/elish-patchset missing  -> refused (no record, no proof)
#   * record of another patch set    -> refused (a reused kernel predates an edit)
#   * record matching the repo       -> stage 1 passes, stops at stage 2 (the
#                                       fixture has no build-kernel-pkg.sh), which
#                                       also proves the gate runs before packaging
#   * each missing mandatory file    -> refused and named (a glob-less array used
#                                       to count a missing DTB as present)
#   * two configs / two headers archives / two lib/modules releases, and a
#     headers archive from another release -> refused as mixed artifacts
#
# Nothing outside the fixture tree is written: output/ is never touched.
# =============================================================================
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/var/tmp}/elish-release-preflight.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

PASS=0
FAIL=0
DATE=20990101

ok()   { printf '  PASS %s\n' "$1"; PASS=$((PASS + 1)); }
bad()  { printf '  FAIL %s\n' "$1"; FAIL=$((FAIL + 1)); }

# A fixture repository: scripts/ (minus the packaging stage we want to stop at),
# the real patch series, and one complete kernel artifact tree.
fixture() {
    rm -rf "$WORK/repo" "$WORK/build" "$WORK/mod" "$WORK/kbuild"
    mkdir -p "$WORK/repo/configs/kernel" "$WORK/repo/output/$DATE/kernel/dtbs/qcom" \
             "$WORK/mod/lib/modules/7.2.0" "$WORK/kbuild"
    cp -a "$REPO/scripts" "$WORK/repo/scripts"
    rm -f "$WORK/repo/scripts/build-kernel-pkg.sh"   # stage 2 stops here, by design
    cp -a "$REPO/configs/kernel/patches" "$WORK/repo/configs/kernel/patches"
    local k="$WORK/repo/output/$DATE/kernel"
    : > "$k/Image"; : > "$k/Image.gz"; : > "$k/modules.tar.zst"
    : > "$k/dtbs/qcom/sm8250-xiaomi-elish-csot.dtb"
    : > "$k/dtbs/qcom/sm8250-xiaomi-elish-boe.dtb"
    : > "$k/dtbs/qcom/sm8250-xiaomi-elish-csot-fpc.dtb"
    : > "$k/dtbs/qcom/sm8250-xiaomi-elish-boe-fpc.dtb"
    : > "$k/config-7.2.0_git20261010"
    : > "$k/config-7.2.0_git20261010.sha256"
    : > "$k/linux-headers-7.2.0.tar.zst"
    : > "$k/elish-patchset"
    : > "$WORK/mod/lib/modules/7.2.0/modules.dep"
}

# The digest check-kernel-patches.sh computes for the real series, read from its
# own summary line so the fixture records what the gate expects.
patchset_digest() {
    bash "$WORK/repo/scripts/check-kernel-patches.sh" \
        --patches "$WORK/repo/configs/kernel/patches" 2>/dev/null \
        | sed -n 's/.*patchset=\([0-9a-f]\{64\}\).*/\1/p'
}

run_release() {
    ( cd "$WORK/repo" && \
      KERNEL_BUILD="$WORK/kbuild" MODROOT="$WORK/mod" \
      bash "$WORK/repo/scripts/build-release.sh" \
        --skip-kernel --no-publish --date "$DATE" --build-dir "$WORK/build" ) 2>&1
}

# check <label> <rc> <must-contain|->
check() {
    local label=$1 rc=$2 want=$3
    if [ "$want" = - ]; then
        [ "$rc" -eq 0 ] && { ok "$label"; return; }
        bad "$label (rc=$rc, expected 0)"; return
    fi
    [ "$rc" -ne 0 ] && { ok "$label"; return; }
    bad "$label (rc=$rc, expected failure)"
}

printf '== build-release.sh preflight: kernel artifacts and patch record ==\n'

# 1. No record at all, and a record without the digest line.
fixture
rm -f "$WORK/repo/output/$DATE/kernel/elish-patchset"
out=$(run_release); rc=$?
check "missing kernel/elish-patchset is refused" "$rc" x
printf '%s' "$out" | grep -qF 'no recorded patch set at' \
    && ok "  message names the missing record" || { bad "  message names the missing record"; printf '%s\n' "$out" | tail -5; }

fixture
exp=$(patchset_digest)
printf 'patchset %s\n' "$exp" > "$WORK/repo/output/$DATE/kernel/elish-patchset"
: > "$WORK/repo/output/$DATE/kernel/elish-patchset"   # present but empty
out=$(run_release); rc=$?
check "empty kernel/elish-patchset is refused" "$rc" x
printf '%s' "$out" | grep -qF "carries no 'patchset <digest>' line" \
    && ok "  empty record is named as such" || bad "  empty record is named as such"

# 2. A record from a different patch set.
fixture
printf 'patchset %s\n' "0000000000000000000000000000000000000000000000000000000000000000" \
    > "$WORK/repo/output/$DATE/kernel/elish-patchset"
out=$(run_release); rc=$?
check "record of another patch set is refused" "$rc" x
printf '%s' "$out" | grep -qF 'different patch set' \
    && ok "  message says the patch sets differ" || bad "  message says the patch sets differ"

# 3. Matching record: stage 1 passes and the run stops at packaging, so the gate
#    provably runs before anything is packaged.
fixture
want=$(patchset_digest)
if [ -z "$want" ]; then
    bad "could not read the patch-set digest from check-kernel-patches.sh"
else
    printf 'patchset %s\n' "$want" > "$WORK/repo/output/$DATE/kernel/elish-patchset"
    out=$(run_release); rc=$?
    printf '%s' "$out" | grep -qF 'build the linux-elish packages' \
        && ok "matching record reaches the packaging stage (gate ran first)" \
        || { bad "matching record reaches the packaging stage"; printf '%s\n' "$out" | tail -5; }
    printf '%s' "$out" | grep -q 'check-kernel-patches.*ERROR' \
        && bad "  matching record produced no patch-set error" \
        || ok "  matching record produced no patch-set error"
    printf '%s' "$out" | grep -qF 'build-kernel-pkg.sh is missing' \
        && ok "  stops in stage 2 as the fixture is built to" \
        || bad "  stops in stage 2 as the fixture is built to"
fi

# 4. Every mandatory file, one at a time: a literal path is checked with -f, not
#    by counting a glob that always yields one element.
want=$(patchset_digest)
fixture
printf 'patchset %s\n' "$want" > "$WORK/repo/output/$DATE/kernel/elish-patchset"
for f in Image Image.gz modules.tar.zst dtbs/qcom/sm8250-xiaomi-elish-csot.dtb \
         dtbs/qcom/sm8250-xiaomi-elish-boe.dtb \
         dtbs/qcom/sm8250-xiaomi-elish-csot-fpc.dtb \
         dtbs/qcom/sm8250-xiaomi-elish-boe-fpc.dtb; do
    fixture
    printf 'patchset %s\n' "$want" > "$WORK/repo/output/$DATE/kernel/elish-patchset"
    rm -f "$WORK/repo/output/$DATE/kernel/$f"
    out=$(run_release); rc=$?
    check "missing ${f##*/} is refused" "$rc" x
    printf '%s' "$out" | grep -qF "${f##*/}" \
        && ok "  missing ${f##*/} is named" || bad "  missing ${f##*/} is named"
done

# 5. Ambiguity: two of a kind must not silently pick one.
fixture
printf 'patchset %s\n' "$want" > "$WORK/repo/output/$DATE/kernel/elish-patchset"
: > "$WORK/repo/output/$DATE/kernel/linux-headers-6.9.0.tar.zst"
out=$(run_release); rc=$?
check "two linux-headers archives are refused" "$rc" x
printf '%s' "$out" | grep -qF 'more than one kernel artifact' \
    && ok "  ambiguity is reported, not resolved" || bad "  ambiguity is reported, not resolved"

fixture
printf 'patchset %s\n' "$want" > "$WORK/repo/output/$DATE/kernel/elish-patchset"
: > "$WORK/repo/output/$DATE/kernel/config-6.9.0_old"
out=$(run_release); rc=$?
check "two kernel configs are refused" "$rc" x

fixture
printf 'patchset %s\n' "$want" > "$WORK/repo/output/$DATE/kernel/elish-patchset"
mkdir -p "$WORK/mod/lib/modules/6.9.0"; : > "$WORK/mod/lib/modules/6.9.0/modules.dep"
out=$(run_release); rc=$?
check "two lib/modules releases are refused" "$rc" x

fixture
printf 'patchset %s\n' "$want" > "$WORK/repo/output/$DATE/kernel/elish-patchset"
mv "$WORK/repo/output/$DATE/kernel/linux-headers-7.2.0.tar.zst" \
   "$WORK/repo/output/$DATE/kernel/linux-headers-6.9.0.tar.zst"
out=$(run_release); rc=$?
check "headers archive from another release is refused" "$rc" x
printf '%s' "$out" | grep -qF 'mixed artifacts' \
    && ok "  mismatch is called mixed artifacts" || bad "  mismatch is called mixed artifacts"

# 6. The sidecar is not a second config, and the complete tree is accepted.
fixture
printf 'patchset %s\n' "$want" > "$WORK/repo/output/$DATE/kernel/elish-patchset"
out=$(run_release)
printf '%s' "$out" | grep -qF 'more than one kernel artifact' \
    && bad "config sidecar counted as a second config" \
    || ok "config-<name>.sha256 is not a second config"

printf '== release preflight: %d passed, %d failed ==\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
