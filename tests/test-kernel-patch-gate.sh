#!/usr/bin/env bash
# tests/test-kernel-patch-gate.sh — the patch-set gate must fail closed.
#
# scripts/check-kernel-patches.sh is the only thing between a cached kernel tree
# and a build that claims every configs/kernel/patches patch is compiled in. The
# fixtures prove it rejects a partial tree, a fuzzy apply, a rejected hunk, a
# numbering gap and a stale recorded set — and accepts a fully patched tree.
# Patches are produced with diff -u from real file pairs, so the fixtures have
# exactly the shape the kernel series has.
#
# Run from tests/run.sh (static checks) or directly: bash tests/test-kernel-patch-gate.sh
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
GATE=$REPO/scripts/check-kernel-patches.sh
. "$HERE/lib.sh"

WORK=$(mktemp -d "${TMPDIR:-/var/tmp}/elish-patchgate.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

# Enough surrounding lines that every hunk has real context on both sides:
# GNU patch 2.8.1 mis-applies a 4-line hunk that starts at line 1.
originals() { # $1=dir
    mkdir -p "$1/drivers/foo"
    printf '/* fixture */\nstatic int alpha_slot = 0;\nstatic int alpha_mode = 1;\nstatic int alpha_rate = 48000;\nstatic int alpha_loop;\n\nvoid alpha_done(void)\n{\n}\n' \
        >"$1/drivers/foo/alpha.c"
    printf '/* fixture */\nvoid beta_setup(void)\n{\n\tregister_alpha(1);\n\tregister_alpha(2);\n}\n\nvoid beta_teardown(void)\n{\n}\n' \
        >"$1/drivers/foo/beta.c"
    # gamma.c is touched by 0003 only: a wholly missing patch on a file no other
    # patch touches. `patch -R --batch` accepts such a file as "already applied"
    # (it ignores -R and applies forward), so this is the regression fixture.
    printf '/* fixture */\nint gamma_level = 0;\nint gamma_rate = 1;\n\nvoid gamma_done(void)\n{\n}\n' \
        >"$1/drivers/foo/gamma.c"
}

mkpatch() { # $1=old file $2=new file $3=patch path
    diff -u --label "a/${1#*/}" --label "b/${2#*/}" "$1" "$2" >"$3" || true
}

# The edited copies: 0001 touches alpha.c, 0002 touches beta.c and alpha.c again,
# 0003 touches gamma.c only.
build_series() { # $1=patch dir
    local dir=$1
    rm -rf "$WORK/orig" "$WORK/edit1" "$WORK/edit2" "$WORK/edit3"
    originals "$WORK/orig"
    cp -a "$WORK/orig" "$WORK/edit1"
    sed -i 's/^static int alpha_slot = 0;$/static int alpha_slot = 2;/' "$WORK/edit1/drivers/foo/alpha.c"
    cp -a "$WORK/edit1" "$WORK/edit2"
    sed -i 's/^\tregister_alpha(1);$/\tregister_alpha(10);/' "$WORK/edit2/drivers/foo/beta.c"
    sed -i 's/^static int alpha_mode = 1;$/static int alpha_mode = 0;/' "$WORK/edit2/drivers/foo/alpha.c"
    cp -a "$WORK/edit2" "$WORK/edit3"
    sed -i 's/^int gamma_level = 0;$/int gamma_level = 7;/' "$WORK/edit3/drivers/foo/gamma.c"
    mkdir -p "$dir"
    ( cd "$WORK" && mkpatch orig/drivers/foo/alpha.c edit1/drivers/foo/alpha.c "$dir/0001-alpha-slot.patch" )
    # Two files in one patch: beta.c (pristine -> edit2) and alpha.c (edit1 -> edit2).
    ( cd "$WORK" && mkpatch orig/drivers/foo/beta.c edit2/drivers/foo/beta.c "$WORK/section-beta.patch" )
    ( cd "$WORK" && mkpatch edit1/drivers/foo/alpha.c edit2/drivers/foo/alpha.c "$WORK/section-alpha.patch" )
    cat "$WORK/section-beta.patch" "$WORK/section-alpha.patch" >"$dir/0002-beta-and-mode.patch"
    ( cd "$WORK" && mkpatch edit2/drivers/foo/gamma.c edit3/drivers/foo/gamma.c "$dir/0003-gamma-level.patch" )
    cp "$WORK/section-beta.patch" "$WORK/half.patch"   # beta.c only: half-applied fixture
}

run_gate() { bash "$GATE" "$@" 2>&1; }

expect_ok() { # $1=what, rest=args
    local what=$1; shift
    if run_gate "$@" >"$WORK/out.txt"; then
        pass "$what"
    else
        bad "$what: gate rejected a valid input"
        sed 's/^/      /' "$WORK/out.txt"
    fi
}

expect_fail() { # $1=what $2=expected substring, rest=args
    local what=$1 needle=$2; shift 2
    if run_gate "$@" >"$WORK/out.txt"; then
        bad "$what: gate accepted it"
    elif grep -qF -- "$needle" "$WORK/out.txt"; then
        pass "$what (rejected: $needle)"
    else
        bad "$what: rejected, but not because of '$needle'"
        sed 's/^/      /' "$WORK/out.txt"
    fi
}

build_series "$WORK/patches"
printf '%s\n' 0001-alpha-slot.patch 0002-beta-and-mode.patch 0003-gamma-level.patch >"$WORK/patches/series"
cp -r "$WORK/patches" "$WORK/truncated"
rm "$WORK/truncated/0003-gamma-level.patch"
expect_fail "dropping the final patch (no numbering gap) fails" "0003-gamma-level.patch" --patches "$WORK/truncated"
cp "$WORK/patches/0003-gamma-level.patch" "$WORK/patches/0004-unlisted.patch"
expect_fail "an unlisted extra patch fails" "0004-unlisted.patch" --patches "$WORK/patches"
rm "$WORK/patches/0004-unlisted.patch" "$WORK/truncated/series"
expect_fail "missing series fails closed" "missing or empty required patch list" --patches "$WORK/truncated"

# ------------------------------------------------------------ real patch set --
emit "repository patch set: contiguous, complete, recordable"
RECORD=$WORK/real.patchset
expect_ok "repository patch set passes static checks" \
    --patches "$REPO/configs/kernel/patches"
# A record may only come from a verified tree, so the real set is recorded against
# the cached kernel tree when this checkout has one (a fresh CI runner has not).
shopt -s nullglob
KERNEL_TREES=("$REPO"/.build/kbuild/src/linux-*)
shopt -u nullglob
if [ "${#KERNEL_TREES[@]}" -gt 0 ]; then
    expect_ok "repository patch set is fully applied in ${KERNEL_TREES[0]#$REPO/}" \
        --patches "$REPO/configs/kernel/patches" --tree "${KERNEL_TREES[0]}" --record "$RECORD"
    assert_contains "record carries a patchset digest" "patchset " "$RECORD"
    expected_patch_count=$(grep -c '[^[:space:]]' "$REPO/configs/kernel/patches/series")
    assert_eq "record lists all $expected_patch_count patches" "$expected_patch_count" \
        "$(grep -c '  [0-9][0-9][0-9][0-9]-.*\.patch$' "$RECORD")"
    expect_ok "a freshly recorded set matches itself" \
        --patches "$REPO/configs/kernel/patches" --expect "$RECORD"
else
    pass "no kernel source tree in this checkout: the real-set record check runs on a tree that has one"
fi

# ---------------------------------------------------------- complete tree ----
emit "fully applied tree passes"
TREE=$WORK/tree
cp -a "$WORK/orig" "$TREE"
for p in "$WORK/patches"/*.patch; do
    patch -p1 -d "$TREE" --forward --batch --silent --fuzz=0 <"$p" >/dev/null ||
        bad "fixture setup: $(basename "$p") does not apply to the pristine tree"
done
assert_eq "fixture tree received the alpha change" "2" \
    "$(sed -n 's/^static int alpha_slot = \([0-9]*\);$/\1/p' "$TREE/drivers/foo/alpha.c")"
assert_eq "fixture tree received the beta change" "10" \
    "$(sed -n 's/^.*register_alpha(\([0-9]*\));$/\1/p' "$TREE/drivers/foo/beta.c" | head -1)"
expect_ok "complete tree passes" --patches "$WORK/patches" --tree "$TREE"
expect_ok "complete tree can be recorded" \
    --patches "$WORK/patches" --tree "$TREE" --record "$WORK/tree.patchset"
expect_fail "--record without --tree is refused" "needs --tree" \
    --patches "$WORK/patches" --record "$WORK/unverified.patchset"

# ------------------------------------------------------------- partial tree --
emit "a tree missing a patch fails and names it"
TREE2=$WORK/tree-partial
cp -a "$WORK/orig" "$TREE2"
patch -p1 -d "$TREE2" --forward --batch --silent --fuzz=0 \
    <"$WORK/patches/0001-alpha-slot.patch" >/dev/null
expect_fail "tree with 0001 only is rejected" "0002-beta-and-mode.patch" \
    --patches "$WORK/patches" --tree "$TREE2"

# ------------------------------------------------- independent missing patch --
emit "a wholly missing patch on an untouched file is rejected"
# The regression this guards: `patch -R --batch` prints "Unreversed patch detected!
# Ignoring -R" and applies the hunk FORWARD, so a pristine file passes a reverse
# check. gamma.c is modified by 0003 alone and is still pristine here.
TREE5=$WORK/tree-gamma
cp -a "$WORK/orig" "$TREE5"
for p in "$WORK/patches/0001-alpha-slot.patch" "$WORK/patches/0002-beta-and-mode.patch"; do
    patch -p1 -d "$TREE5" --forward --batch --silent --fuzz=0 <"$p" >/dev/null
done
assert_eq "gamma.c is still pristine in that tree" "0" \
    "$(sed -n 's/^int gamma_level = \([0-9]*\);$/\1/p' "$TREE5/drivers/foo/gamma.c")"
if patch -p1 -d "$TREE5" --dry-run --reverse --batch --fuzz=0 --silent \
     <"$WORK/patches/0003-gamma-level.patch" >/dev/null 2>&1; then
    pass "fixture is representative: patch -R --batch accepts the pristine file"
else
    bad "fixture is not representative: patch -R --batch already refuses a pristine file (the gate's --force is untested)"
fi
expect_fail "missing independent 0003 is rejected" "0003-gamma-level.patch" \
    --patches "$WORK/patches" --tree "$TREE5"

# --------------------------------------------------------- half-applied ------
emit "a half-applied patch (one file of two changed) fails"
TREE3=$WORK/tree-half
cp -a "$WORK/orig" "$TREE3"
patch -p1 -d "$TREE3" --forward --batch --silent --fuzz=0 \
    <"$WORK/patches/0001-alpha-slot.patch" >/dev/null
patch -p1 -d "$TREE3" --forward --batch --silent --fuzz=0 <"$WORK/half.patch" >/dev/null
expect_fail "tree with only the beta half of 0002 is rejected" "0002-beta-and-mode.patch" \
    --patches "$WORK/patches" --tree "$TREE3"

# ----------------------------------------------------------- rejected hunk ---
emit "a leftover .rej fails"
cp -a "$TREE" "$WORK/tree-rej"
: >"$WORK/tree-rej/drivers/foo/alpha.c.rej"
expect_fail "tree with a .rej file is rejected" "rejected hunks" \
    --patches "$WORK/patches" --tree "$WORK/tree-rej"

# -------------------------------------------------------------------- fuzz ---
emit "a hunk that only applies with fuzz does not count as applied"
# Change one *context* line of the target region: patch(1) then needs fuzz,
# which is exactly how B-168 moved the TDM code into the wrong branch.
TREE4=$WORK/tree-fuzz
cp -a "$WORK/orig" "$TREE4"
patch -p1 -d "$TREE4" --forward --batch --silent --fuzz=0 \
    <"$WORK/patches/0001-alpha-slot.patch" >/dev/null
sed -i 's/^void beta_setup(void)$/void beta_setup_v2(void)/' "$TREE4/drivers/foo/beta.c"
if patch -p1 -d "$TREE4" --forward --batch --silent --fuzz=2 <"$WORK/half.patch" >/dev/null 2>&1; then
    expect_fail "fuzzy-applied hunk is rejected" "failed at" \
        --patches "$WORK/patches" --tree "$TREE4"
else
    pass "patch(1) itself refused the fuzzy hunk"
fi

# --------------------------------------------------------------- numbering ---
emit "a gap, a bad name or a missing header is rejected"
mkdir -p "$WORK/gap"
cp "$WORK/patches/0001-alpha-slot.patch" "$WORK/gap/"
cp "$WORK/patches/0002-beta-and-mode.patch" "$WORK/gap/0003-beta-and-mode.patch"
expect_fail "series with a gap fails" "contiguous" --patches "$WORK/gap"

mkdir -p "$WORK/noname"
cp "$WORK/patches/0001-alpha-slot.patch" "$WORK/noname/alpha-slot.patch"
expect_fail "patch without a numeric prefix fails" "NNNN-description.patch" --patches "$WORK/noname"

mkdir -p "$WORK/noheader"
printf 'this is not a patch\n' >"$WORK/noheader/0001-broken.patch"
expect_fail "patch without a unified header fails" "file header" --patches "$WORK/noheader"

# ------------------------------------------------------------ stale record ----
emit "a recorded set from a different patch set is rejected"
mkdir -p "$WORK/patches2"
cp "$WORK/patches/"* "$WORK/patches2/"
printf '\n' >>"$WORK/patches2/0002-beta-and-mode.patch"
expect_fail "changed patch content invalidates the record" "different patch set" \
    --patches "$WORK/patches2" --expect "$WORK/tree.patchset"
expect_fail "missing record fails instead of passing" "no recorded patch set" \
    --patches "$WORK/patches" --expect "$WORK/absent.patchset"

summary "kernel patch gate"
