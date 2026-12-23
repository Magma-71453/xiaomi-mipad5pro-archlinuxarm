#!/usr/bin/env bash
# tests/test-local-pkgs-cache.sh — stale local packages must never reach a rootfs.
#
# build-rootfs.sh installs whatever package file sits in .build/local-pkgs, and
# that cache outlives PKGBUILD and patch edits. The fixtures prove the cache check
# demands three things per package: a recorded source digest that matches today's
# package sources (PKGBUILD, patches and payload files), the recorded package
# filename, and the recorded SHA256 of the bytes actually in the cache. A patch
# the PKGBUILD never applies is rejected too, because that builds a package that
# silently lacks the fix.
#
# Run from tests/run.sh or directly: bash tests/test-local-pkgs-cache.sh
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
CHECK=$REPO/scripts/check-local-pkgs-cache.sh
. "$HERE/lib.sh"
. "$REPO/scripts/lib/local-pkg-digest.sh"

WORK=$(mktemp -d "${TMPDIR:-/var/tmp}/elish-pkgcache.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT
PKG=$WORK/packages/local
OUT=$WORK/cache
PKGNAME=demo-1.0-1-aarch64.pkg.tar.zst
mkdir -p "$PKG/demo" "$OUT"

write_pkgbuild() { # $1=body of prepare(), $2=pkgrel (default 1)
    cat >"$PKG/demo/PKGBUILD" <<EOF
pkgname=demo
pkgver=1.0
pkgrel=${2:-1}
source=('demo-1.0.tar.gz' 'fix.patch')
sha256sums=('SKIP' 'SKIP')
prepare() {
  cd "\$pkgname-\$pkgver"
  $1
}
EOF
}

write_patch() { # $1=value the patched line gets (default 1)
    cat >"$PKG/demo/fix.patch" <<EOF
--- a/demo.c
+++ b/demo.c
@@ -1,1 +1,1 @@
-int demo = 0;
+int demo = ${1:-1};
EOF
}

record_provenance() { # $1=package basename already present in $OUT
    {
        printf 'source %s\n' "$(local_pkg_source_digest "$PKG/demo")"
        printf 'file %s\n' "$1"
        printf 'package %s\n' "$(sha256sum <"$OUT/$1" | cut -d' ' -f1)"
    } >"$OUT/.source-demo"
}

publish_fake_pkg() { # $1=basename, $2=bytes, $3=norecord to skip provenance
    printf '%s\n' "$2" >"$OUT/$1"
    [ "${3:-record}" = record ] && record_provenance "$1"
    return 0
}

expect_pass() { # $1=what
    if bash "$CHECK" --dir "$PKG" --out "$OUT" >"$WORK/out.txt" 2>&1; then
        pass "$1"
    else
        bad "$1: checker rejected a fresh cache"
        sed 's/^/      /' "$WORK/out.txt"
    fi
}

expect_stale() { # $1=what $2=reason substring
    if bash "$CHECK" --dir "$PKG" --out "$OUT" --print-stale >"$WORK/out.txt" 2>"$WORK/err.txt"; then
        bad "$1: checker accepted a stale cache"
    elif grep -qF -- "$2" "$WORK/err.txt"; then
        pass "$1 (stale: $2)"
    else
        bad "$1: rejected without '$2'"
        sed 's/^/      /' "$WORK/err.txt"
    fi
    # --print-stale must name the package so the caller knows what to rebuild.
    if grep -qx 'demo' "$WORK/out.txt"; then
        pass "$1 (names demo on stdout)"
    else
        bad "$1: --print-stale did not print 'demo'"
        sed 's/^/      /' "$WORK/out.txt"
    fi
}

# ---------------------------------------------------------------- fresh cache --
emit "a package built from the current PKGBUILD + patch is fresh"
write_pkgbuild 'patch -Np1 -i "$srcdir/fix.patch"'
write_patch
publish_fake_pkg "$PKGNAME" "package bytes v1"
expect_pass "fresh cache passes"
d1=$(local_pkg_source_digest "$PKG/demo")
write_patch 2
d2=$(local_pkg_source_digest "$PKG/demo")
[ "$d1" != "$d2" ] && pass "patch content is part of the digest" \
    || bad "patch content is not part of the digest ($d1)"
write_patch

# ------------------------------------------------------------- pkgrel bumps ---
emit "a pkgrel bump invalidates the record"
publish_fake_pkg "$PKGNAME" "package bytes v1"
write_pkgbuild 'patch -Np1 -i "$srcdir/fix.patch"' 2
expect_stale "pkgrel bump is stale" "different sources"
write_pkgbuild 'patch -Np1 -i "$srcdir/fix.patch"'

# ---------------------------------------------------------------- patch edits --
emit "an edited patch invalidates the record"
publish_fake_pkg "$PKGNAME" "package bytes v1"
sed -i 's/^+int demo = 1;$/+int demo = 3;/' "$PKG/demo/fix.patch"
expect_stale "edited patch is stale" "different sources"
write_patch

# ------------------------------------------------------------- payload edits --
emit "an edited local payload file invalidates the record"
write_pkgbuild 'patch -Np1 -i "$srcdir/fix.patch"'
write_patch
printf 'payload v1\n' >"$PKG/demo/payload.conf"
publish_fake_pkg "$PKGNAME" "package bytes v1"
expect_pass "cache with recorded local payload passes"
printf 'payload v2\n' >"$PKG/demo/payload.conf"
expect_stale "local payload edit is stale" "different sources"
rm -f "$PKG/demo/payload.conf"
publish_fake_pkg "$PKGNAME" "package bytes v1"

# ------------------------------------------------------------ bytes vs record --
emit "the bytes must match the record, not just the filename"
publish_fake_pkg "$PKGNAME" "package bytes v1"
printf 'rebuilt without the patch\n' >"$OUT/$PKGNAME"
expect_stale "replaced package file is stale" "does not match the recorded SHA256"
publish_fake_pkg "$PKGNAME" "package bytes v1"
expect_pass "recorded bytes pass again"

# ------------------------------------------------------- damaged record file ---
# The check and build-rootfs.sh read the record through one helper, so a record it
# cannot trust is stale for both. A repeated "file" line used to mean "the last one
# wins" here and "the first one wins" in the rootfs stage — two different packages.
emit "a record with a repeated or foreign file line is unusable"
publish_fake_pkg "$PKGNAME" "package bytes v1"
printf 'file demo-1.0-2-aarch64.pkg.tar.zst\n' >>"$OUT/.source-demo"
expect_stale "two file lines are unusable" "is unusable"
if local_pkg_record "$OUT" demo >"$WORK/rec.txt" 2>&1; then
    bad "record reader accepted two file lines"
else
    [ -s "$WORK/rec.txt" ] && bad "record reader printed a value for an unusable record" \
        || pass "record reader refuses to name a file for a repeated line"
fi
record_provenance "$PKGNAME"
sed -i 's|^file .*|file ../../etc/passwd|' "$OUT/.source-demo"
expect_stale "a path in the file line is unusable" "is unusable"
record_provenance "$PKGNAME"
sed -i "s|^file .*|file $PKGNAME.sig|" "$OUT/.source-demo"
expect_stale "a sidecar in the file line is unusable" "is unusable"
record_provenance "$PKGNAME"
expect_pass "a restored record passes again"

# ------------------------------------------------------- filename vs record ---
emit "a differently named package is not the recorded build"
mv "$OUT/$PKGNAME" "$OUT/demo-1.0-2-aarch64.pkg.tar.zst"
expect_stale "renamed package file is stale" "is not the package the provenance record names"
rm -f "$OUT/demo-1.0-2-aarch64.pkg.tar.zst"

# --------------------------------------------- sidecars and sibling packages ---
# The check verifies one file and build-rootfs.sh installs one file. A sidecar
# (*.sig, *.sha256) or a sibling package that only shares the name prefix must be
# invisible to both, or the check can pass on A while the rootfs installs B.
emit "a sidecar or a name-prefix sibling is never taken for the package"
publish_fake_pkg "$PKGNAME" "package bytes v1"
printf 'signature\n' >"$OUT/$PKGNAME.sig"
printf '%s  %s\n' "$(sha256sum <"$OUT/$PKGNAME" | cut -d' ' -f1)" "$PKGNAME" >"$OUT/$PKGNAME.sha256"
printf 'sibling bytes\n' >"$OUT/demo-extra-1.0-1-aarch64.pkg.tar.zst"
printf 'sibling bytes\n' >"$OUT/demo-doc-1.0-1-aarch64.pkg.tar.zst"
expect_pass "sidecar and prefix sibling are ignored"
selected=$(local_pkg_file "$OUT" demo | sort -V | tail -1)
[ "$selected" = "$OUT/$PKGNAME" ] \
    && pass "selector returns only $PKGNAME (not a sidecar, not demo-extra/demo-doc)" \
    || bad "selector returned '${selected##*/}', expected $PKGNAME"
[ "$(local_pkg_file "$OUT" demo | wc -l)" = 1 ] \
    && pass "selector returns exactly one file for demo" \
    || bad "selector returned $(local_pkg_file "$OUT" demo | wc -l) files for demo"
rm -f "$OUT/$PKGNAME.sig" "$OUT/$PKGNAME.sha256"
# The verified file disappears while a sibling with the same prefix remains: the
# record still names the file that was verified, so this cannot pass by quietly
# switching to the sibling.
rm -f "$OUT/$PKGNAME"
expect_stale "recorded file gone, prefix siblings left" "no package in"
# A real package of the same name but a different version is a candidate, yet the
# record still pins the file that was verified — no silent switch to another build.
printf 'other version bytes\n' >"$OUT/demo-1.0-2-aarch64.pkg.tar.zst"
expect_stale "recorded file gone, other version left" "is not the package the provenance record names"
rm -f "$OUT/demo-1.0-2-aarch64.pkg.tar.zst"
rm -f "$OUT/demo-extra-1.0-1-aarch64.pkg.tar.zst" "$OUT/demo-doc-1.0-1-aarch64.pkg.tar.zst"
publish_fake_pkg "$PKGNAME" "package bytes v1"
expect_pass "cache is fresh again after removing the decoys"
rm -f "$OUT/$PKGNAME"   # the next section starts from an empty cache again

# ------------------------------------------------------------------ missing ---
emit "a missing package or missing record is stale"
expect_stale "no package file is stale" "no package in"
rm -f "$OUT/.source-demo"
publish_fake_pkg "$PKGNAME" "package bytes v1" norecord
expect_stale "package without provenance is stale" "predates source tracking"

# ------------------------------------------------------- unapplied patch file --
emit "a patch the PKGBUILD never applies is rejected"
write_pkgbuild 'true'      # fix.patch is in source=() but never passed to patch(1)
publish_fake_pkg "$PKGNAME" "package bytes v1"
expect_stale "unapplied patch is rejected" "never applies"
# A PKGBUILD that loops over patches/*.patch counts as applying all of them.
write_pkgbuild 'for p in "$startdir"/patches/*.patch; do patch -Np1 -i "$p"; done'
publish_fake_pkg "$PKGNAME" "package bytes v1"
expect_pass "patch loop is accepted"
write_pkgbuild 'patch -Np1 -i "$srcdir/fix.patch"'
publish_fake_pkg "$PKGNAME" "package bytes v1"

# ------------------------------------------------------------ linux-elish -----
emit "linux-elish is skipped (built from the kernel tree)"
mkdir -p "$PKG/linux-elish"
printf 'pkgname=linux-elish\npkgver=1.0\npkgrel=1\n' >"$PKG/linux-elish/PKGBUILD"
expect_pass "linux-elish needs no cache entry"
rm -rf "$PKG/linux-elish"

# ------------------------------------------------------ compile profile -------
emit "editing the elish compile profile invalidates the record"
mkdir -p "$WORK/configs/makepkg"
printf 'CFLAGS="-O2"\n' >"$WORK/configs/makepkg/90-elish.conf"
write_pkgbuild 'patch -Np1 -i "$srcdir/fix.patch"'
publish_fake_pkg "$PKGNAME" "package bytes v1"
expect_pass "cache with compile profile recorded passes"
printf 'CFLAGS="-O3"\n' >"$WORK/configs/makepkg/90-elish.conf"
expect_stale "compile profile edit is stale" "different sources"
rm -rf "$WORK/configs"

# ------------------------------------------------------- split packages -------
emit "split packages require provenance for every pkgname in PKGBUILD"
mkdir -p "$PKG/splitpkg"
cat >"$PKG/splitpkg/PKGBUILD" <<'EOF'
pkgbase=splitpkg
pkgname=('splitpkg' 'splitpkg-sub')
pkgver=1.0
pkgrel=1
EOF
write_pkgbuild 'patch -Np1 -i "$srcdir/fix.patch"'
publish_fake_pkg "$PKGNAME" "package bytes v1"
printf 'main bytes\n' >"$OUT/splitpkg-1.0-1-aarch64.pkg.tar.zst"
{
    printf 'source %s\n' "$(local_pkg_source_digest "$PKG/splitpkg")"
    printf 'file %s\n' "splitpkg-1.0-1-aarch64.pkg.tar.zst"
    printf 'package %s\n' "$(sha256sum <"$OUT/splitpkg-1.0-1-aarch64.pkg.tar.zst" | cut -d' ' -f1)"
} >"$OUT/.source-splitpkg"
if bash "$CHECK" --dir "$PKG" --out "$OUT" --print-stale >"$WORK/out.txt" 2>"$WORK/err.txt"; then
    bad "split package passed without splitpkg-sub"
elif grep -qx 'splitpkg' "$WORK/out.txt" && grep -qF 'splitpkg-sub: no package' "$WORK/err.txt"; then
    pass "missing split sibling marks splitpkg stale"
else
    bad "split package missing sibling gave unexpected output"
    sed 's/^/      /' "$WORK/err.txt"
fi
printf 'sub bytes\n' >"$OUT/splitpkg-sub-1.0-1-aarch64.pkg.tar.zst"
{
    printf 'source %s\n' "$(local_pkg_source_digest "$PKG/splitpkg")"
    printf 'file %s\n' "splitpkg-sub-1.0-1-aarch64.pkg.tar.zst"
    printf 'package %s\n' "$(sha256sum <"$OUT/splitpkg-sub-1.0-1-aarch64.pkg.tar.zst" | cut -d' ' -f1)"
} >"$OUT/.source-splitpkg-sub"
expect_pass "split package with both provenance records passes"
rm -rf "$PKG/splitpkg" "$OUT/splitpkg"*.pkg.tar.zst "$OUT/.source-splitpkg"*

summary "local package cache"
