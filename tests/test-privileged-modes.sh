#!/usr/bin/env bash
# (e) setuid/setgid handling: scripts/lib/privileged-modes.sh is driven through its
#     CLI on a fixture tree and on real package archives.
#
# chown(2) clears the set-user-ID and set-group-ID bits even when the owner does not
# change, so the tree-wide ownership normalisation in build-rootfs.sh strips them
# from sudo, su, passwd, pkexec, unix_chkpwd and dbus-daemon-launch-helper. The
# library re-applies them from the package archives and verifies them twice (tree
# and the tar stream that gets published). This test exercises all three verbs,
# including the fail-closed paths, with no root and no real packages (B-166).
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"
LIB="$REPO/scripts/lib/privileged-modes.sh"
AWK_FILTER="$REPO/scripts/lib/privileged-modes.awk"
BUILD_ROOTFS="$REPO/scripts/build-rootfs.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

emit "test-privileged-modes: setuid/setgid restore, tree verify and archive gate"

# --- 1: the awk filter still selects exactly the privileged entries ----------
{
    printf '%s\n' \
        '-rwsr-xr-x  0 root   root   269520 Nov 11 06:32 usr/bin/sudo' \
        '-rwxr-xr-x  0 root   root     1234 Nov 11 06:32 usr/bin/plain' \
        'drwxrwsr-x  0 root   root        0 Nov 11 06:32 var/lib/libuuid' \
        'lrwxrwxrwx  0 root   root        0 Nov 11 06:32 usr/lib/x -> y' \
        '-rwxr-sr-x  0 root   shadow   1234 Nov 11 06:32 usr/sbin/unix_chkpwd' \
        '-rwSr-xr-x  0 root   root     1234 Nov 11 06:32 usr/bin/odd'
} > "$WORK/listing.txt"

cat > "$WORK/expected.txt" <<'EXPECTED'
u+s	usr/bin/sudo
g+s	var/lib/libuuid
g+s	usr/sbin/unix_chkpwd
u+s	usr/bin/odd
EXPECTED

if LC_ALL=C awk -f "$AWK_FILTER" "$WORK/listing.txt" > "$WORK/actual.txt"; then
    if diff -u "$WORK/expected.txt" "$WORK/actual.txt"; then
        pass "awk filter selects setuid/setgid entries"
    else
        bad "awk filter output differs from the expected list"
    fi
else
    bad "awk filter exited non-zero"
fi

# --- 2: fixture tree and a real archive that carries the shipped modes ------
make_tree() {
    rm -rf "$WORK/tree"
    mkdir -p "$WORK/tree/usr/bin" "$WORK/tree/usr/lib/dbus-1.0" "$WORK/tree/var/lib/libuuid"
    for f in usr/bin/sudo usr/bin/passwd usr/bin/su usr/bin/pkexec usr/bin/chsh \
             usr/bin/newgrp usr/bin/unix_chkpwd usr/lib/dbus-1.0/dbus-daemon-launch-helper; do
        printf '#!/bin/sh\nexit 0\n' > "$WORK/tree/$f"
        chmod 0755 "$WORK/tree/$f"
    done
    chmod 0755 "$WORK/tree/usr/bin/plain" 2>/dev/null || true
}

make_archive() {   # $1=archive path  $2=yes|no (keep the privileged bits)
    rm -rf "$WORK/src"
    mkdir -p "$WORK/src/usr/bin" "$WORK/src/usr/lib/dbus-1.0"
    for f in usr/bin/sudo usr/bin/passwd usr/bin/su usr/bin/pkexec usr/bin/chsh \
             usr/bin/newgrp usr/bin/unix_chkpwd usr/lib/dbus-1.0/dbus-daemon-launch-helper; do
        printf '#!/bin/sh\nexit 0\n' > "$WORK/src/$f"
        chmod 0755 "$WORK/src/$f"
    done
    if [ "$2" = yes ]; then
        chmod 4755 "$WORK/src/usr/bin/sudo" "$WORK/src/usr/bin/passwd" "$WORK/src/usr/bin/su" \
                   "$WORK/src/usr/bin/pkexec" "$WORK/src/usr/bin/chsh" "$WORK/src/usr/bin/newgrp"
        chmod 2755 "$WORK/src/usr/bin/unix_chkpwd" \
                   "$WORK/src/usr/lib/dbus-1.0/dbus-daemon-launch-helper"
    fi
    rm -f "$1"
    bsdtar -cf "$1" -C "$WORK/src" usr
}

if [ ! -f "$LIB" ]; then
    bad "scripts/lib/privileged-modes.sh is missing"
else
    bash "$LIB" --help > "$WORK/help.out" 2>&1
    assert_eq "privileged-modes.sh --help exits 0" 0 "$?"
    assert_contains "the CLI documents all three verbs" "verify-archive" "$WORK/help.out"
    assert_contains "the CLI documents restore" "restore" "$WORK/help.out"

    # -- 2a: the expected list is the single source of truth -------------------
    bash "$LIB" expected > "$WORK/expected.out" 2>&1
    assert_eq "privileged-modes.sh expected exits 0" 0 "$?"
    for p in usr/bin/sudo usr/bin/passwd usr/bin/passwd usr/bin/pkexec; do
        assert_contains "expected lists $p" "$p" "$WORK/expected.out"
    done
    assert_contains "expected lists the setgid PAM helper" "unix_chkpwd" "$WORK/expected.out"

    # -- 2b: restore puts the bits back on a fixture tree ----------------------
    make_tree
    make_archive "$WORK/good.tar" yes
    assert_eq "fixture: tree starts without setuid on sudo" 755 "$(stat -c %a "$WORK/tree/usr/bin/sudo")"
    bash "$LIB" restore --tree "$WORK/tree" --archive "$WORK/good.tar" > "$WORK/restore.out" 2>&1
    assert_eq "restore exits 0" 0 "$?"
    assert_eq "restore sets set-user-ID on sudo" 4755 "$(stat -c %a "$WORK/tree/usr/bin/sudo")"
    assert_eq "restore sets set-user-ID on pkexec" 4755 "$(stat -c %a "$WORK/tree/usr/bin/pkexec")"
    assert_eq "restore sets set-group-ID on dbus-daemon-launch-helper" 2755 \
        "$(stat -c %a "$WORK/tree/usr/lib/dbus-1.0/dbus-daemon-launch-helper")"
    assert_contains "restore reports what it applied" "restored u+s on /usr/bin/sudo" "$WORK/restore.out"

    # A path the archive ships but the tree lacks is skipped, not fatal.
    rm -f "$WORK/tree/usr/bin/chsh"
    bash "$LIB" restore --tree "$WORK/tree" --archive "$WORK/good.tar" > "$WORK/restore-skip.out" 2>&1
    assert_eq "restore tolerates an archive path that is absent from the tree" 0 "$?"
    assert_contains "the summary counts the skipped entry" "skipped 1" "$WORK/restore-skip.out"

    # -- 2c: verify-tree passes after restore, fails after the bit is dropped --
    bash "$LIB" verify-tree --tree "$WORK/tree" > "$WORK/verify.ok" 2>&1
    assert_eq "verify-tree passes on the restored tree" 0 "$?"
    assert_contains "verify-tree reports a good mode" "privileged mode ok: /usr/bin/sudo" "$WORK/verify.ok"

    chmod u-s "$WORK/tree/usr/bin/sudo"
    bash "$LIB" verify-tree --tree "$WORK/tree" > "$WORK/verify.bad" 2>&1
    assert_eq "verify-tree fails after the setuid bit is dropped" 1 "$?"
    assert_contains "verify-tree names the broken binary" "privileged mode missing: /usr/bin/sudo" "$WORK/verify.bad"

    bash "$LIB" verify-tree --tree "$WORK/tree" --strict > "$WORK/verify.strict" 2>&1
    assert_eq "verify-tree --strict also fails" 1 "$?"
    assert_contains "the strict failure explains the consequence" "broken sudo" "$WORK/verify.strict"

    # -- 2d: verify-archive checks the published stream, not the tree ---------
    bash "$LIB" verify-archive "$WORK/good.tar" > "$WORK/archive.ok" 2>&1
    assert_eq "verify-archive passes on an archive that keeps the bits" 0 "$?"

    make_archive "$WORK/bad.tar" no
    bash "$LIB" verify-archive "$WORK/bad.tar" > "$WORK/archive.bad" 2>&1
    assert_eq "verify-archive fails when the archive lost the bits" 1 "$?"
    assert_contains "verify-archive names sudo" "usr/bin/sudo: set-user-ID bit missing" "$WORK/archive.bad"
    assert_contains "verify-archive names the setgid helper" \
        "unix_chkpwd: set-group-ID bit missing" "$WORK/archive.bad"

    # -- 2e: usage errors are exit 2, never a silent success ------------------
    bash "$LIB" restore --tree "$WORK/tree" > /dev/null 2>&1
    assert_eq "restore without --archive is a usage error (exit 2)" 2 "$?"
    bash "$LIB" verify-tree > /dev/null 2>&1
    assert_eq "verify-tree without --tree is a usage error (exit 2)" 2 "$?"
    bash "$LIB" verify-archive > /dev/null 2>&1
    assert_eq "verify-archive without an archive is a usage error (exit 2)" 2 "$?"
    bash "$LIB" verify-archive "$WORK/no-such.tar" > /dev/null 2>&1
    assert_eq "verify-archive with a missing file is refused (exit 1)" 1 "$?"
    bash "$LIB" bogus-verb > /dev/null 2>&1
    assert_eq "an unknown verb is a usage error (exit 2)" 2 "$?"
    bash "$LIB" restore --tree "$WORK/no-such-tree" --archive "$WORK/good.tar" > /dev/null 2>&1
    assert_eq "restore with a missing tree is refused (exit 2)" 2 "$?"
fi

# --- 3: build-rootfs.sh really calls the setuid handling and keeps the gate ---
if [ ! -f "$BUILD_ROOTFS" ]; then
    bad "scripts/build-rootfs.sh is missing"
else
    if grep -q 'privileged-modes.sh' "$BUILD_ROOTFS"; then
        pass "build-rootfs.sh sources scripts/lib/privileged-modes.sh"
    elif grep -q '^restore_privileged_modes()' "$BUILD_ROOTFS" \
        && grep -q '^verify_privileged_modes()' "$BUILD_ROOTFS"; then
        bad "build-rootfs.sh still carries its own copy of the privileged-mode helpers instead of sourcing scripts/lib/privileged-modes.sh"
    else
        bad "build-rootfs.sh neither sources the library nor defines the privileged-mode helpers"
    fi
    if grep -q 'restore_privileged_modes' "$BUILD_ROOTFS" \
        && grep -q 'verify_privileged_modes' "$BUILD_ROOTFS"; then
        pass "build-rootfs.sh calls restore+verify for the assembled tree"
    else
        bad "build-rootfs.sh does not call restore_privileged_modes/verify_privileged_modes"
    fi
    if grep -q 'rootfs archive lost a set-user-ID' "$BUILD_ROOTFS"; then
        pass "make_tarball refuses an archive without the set-user-ID bit"
    else
        bad "build-rootfs.sh lost the archive setuid gate (B-166)"
    fi
fi

summary "test-privileged-modes"
