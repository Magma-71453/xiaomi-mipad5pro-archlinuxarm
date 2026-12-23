#!/usr/bin/env bash
# Offline regression test for the self-hosted [elish] pacman repository:
#   - publish-pacman-repo.sh --require-signed fails closed without --sign-key
#   - signed publishing creates and verifies package + database signatures
#   - pre-signed packages are reused only when their signature verifies
#   - a tampered package signature fails closed
#   - a passphrase-protected key signs non-interactively via --gpg-passphrase-file
#   - build-rootfs.sh [elish] pacman.conf patching inserts before [core],
#     removes only the local IgnorePkg line, and honours ELISH_ENABLE_REPO=0
#   - configs/makepkg/90-elish.conf passes bash -n when present
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"

PUB="$REPO/scripts/publish-pacman-repo.sh"
ROOTFS="$REPO/scripts/build-rootfs.sh"
STATIC_CONF="$REPO/configs/rootfs/etc/pacman.conf"
LOCAL_IGNORE_LINE="IgnorePkg = libssc iio-sensor-proxy libgtop libfprint pipewire-pulse wireplumber libpulse libcamera libcamera-ipa"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/elish-pacman-repo.XXXXXX")
export GNUPGHOME="$WORK/gnupg"
mkdir -p "$GNUPGHOME"
chmod 700 "$GNUPGHOME"
cleanup() {
    gpgconf --homedir "$GNUPGHOME" --kill all >/dev/null 2>&1 || true
    rm -rf -- "$WORK"
}
trap cleanup EXIT

for tool in gpg gpgconf repo-add bsdtar sha256sum; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        bad "missing required test tool: $tool"
        summary "test-pacman-repo"
        exit 1
    fi
done

emit "test-pacman-repo: ephemeral GPG key and package fixtures"
gpg --batch --pinentry-mode loopback --passphrase '' \
    --quick-generate-key 'Elish Repo Test <test@elish.invalid>' rsa2048 sign 0 \
    >/dev/null 2>&1
FPR=$(gpg --batch --with-colons --list-keys 'test@elish.invalid' |
    awk -F: '$1=="fpr"{print $10; exit}')
[ ${#FPR} -eq 40 ] && pass "generated test key $FPR" || bad "could not generate test key"
gpg --batch --yes --export "$FPR" > "$WORK/elish-test-key.asc" 2>/dev/null

make_pkg() { # <dir> <name> <version>
    local dir=$1 name=$2 ver=$3 stage="$WORK/stage-$2-$3"
    mkdir -p "$stage/usr/share/$name"
    printf 'fixture payload for %s %s\n' "$name" "$ver" > "$stage/usr/share/$name/hello.txt"
    cat > "$stage/.PKGINFO" <<EOF
pkgname = $name
pkgbase = $name
pkgver = $ver
pkgdesc = elish pacman repository test fixture
arch = aarch64
builddate = 1700000000
packager = elish-test <test@elish.invalid>
size = 64
license = MIT
EOF
    (cd "$stage" && bsdtar -c -a -f "$dir/$name-$ver-aarch64.pkg.tar.zst" .PKGINFO usr)
}

PKGS="$WORK/pkgs"
mkdir -p "$PKGS"
make_pkg "$PKGS" testpkg-a 1.0-1
make_pkg "$PKGS" testpkg-b 1.0-1
assert_eq "package fixture count" "2" "$(find "$PKGS" -name '*.pkg.tar.zst' | wc -l | tr -d ' ')"

# ---------------------------------------------------------------- 1) fail closed
emit "publish --require-signed without --sign-key fails closed"
if bash "$PUB" --pkgdir "$PKGS" --out "$WORK/out-unsigned" --require-signed \
    > "$WORK/t1.log" 2>&1; then
    bad "--require-signed without --sign-key unexpectedly succeeded"
else
    pass "--require-signed without --sign-key exited non-zero"
fi
assert_file_absent "no repository tree written on refusal" "$WORK/out-unsigned/aarch64/elish.db.tar.gz"

# ------------------------------------------------------------------- 2) signed
emit "publish --sign-key --require-signed creates verified signatures"
FLAT_SERVER="https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/releases/download/pacman-latest"
if ELISH_PKG_REPO_SERVER="$FLAT_SERVER" bash "$PUB" --pkgdir "$PKGS" \
    --out "$WORK/out-signed" --sign-key "$FPR" --require-signed \
    > "$WORK/t2.log" 2>&1; then
    pass "signed publish succeeded"
else
    bad "signed publish failed: $(tail -5 "$WORK/t2.log" | tr '\n' ' ')"
fi
R="$WORK/out-signed/aarch64"
for base in testpkg-a-1.0-1-aarch64.pkg.tar.zst testpkg-b-1.0-1-aarch64.pkg.tar.zst; do
    if [ -s "$R/$base" ] && [ -s "$R/$base.sig" ]; then
        pass "package and signature present: $base.sig"
    else
        bad "missing package or signature: $base"
    fi
    if gpg --batch --verify "$R/$base.sig" "$R/$base" >/dev/null 2>&1; then
        pass "gpg --verify package signature: $base.sig"
    else
        bad "gpg --verify failed for $base.sig"
    fi
done
for db in elish.db.tar.gz elish.files.tar.gz; do
    if [ -s "$R/$db.sig" ]; then
        pass "database signature present: $db.sig"
    else
        bad "missing database signature: $db.sig"
    fi
    if gpg --batch --verify "$R/$db.sig" "$R/$db" >/dev/null 2>&1; then
        pass "gpg --verify database signature: $db.sig"
    else
        bad "gpg --verify failed for $db.sig"
    fi
done
assert_eq "elish.db symlink" "elish.db.tar.gz" "$(readlink "$R/elish.db" 2>/dev/null || true)"
assert_eq "elish.files symlink" "elish.files.tar.gz" "$(readlink "$R/elish.files" 2>/dev/null || true)"
assert_eq "elish.db.sig symlink" "elish.db.tar.gz.sig" "$(readlink "$R/elish.db.sig" 2>/dev/null || true)"
assert_eq "elish.files.sig symlink" "elish.files.tar.gz.sig" "$(readlink "$R/elish.files.sig" 2>/dev/null || true)"

INFO="$R/REPO-INFO"
assert_contains "REPO-INFO signed=yes" "signed=yes" "$INFO"
assert_contains "REPO-INFO sign_key" "sign_key=$FPR" "$INFO"
assert_contains "REPO-INFO package hash a" "package=$(sha256sum "$R/testpkg-a-1.0-1-aarch64.pkg.tar.zst" | awk '{print $1}') testpkg-a-1.0-1-aarch64.pkg.tar.zst" "$INFO"
assert_contains "REPO-INFO package hash b" "package=$(sha256sum "$R/testpkg-b-1.0-1-aarch64.pkg.tar.zst" | awk '{print $1}') testpkg-b-1.0-1-aarch64.pkg.tar.zst" "$INFO"
assert_contains "REPO-INFO package_sig hash a" "package_sig=$(sha256sum "$R/testpkg-a-1.0-1-aarch64.pkg.tar.zst.sig" | awk '{print $1}') testpkg-a-1.0-1-aarch64.pkg.tar.zst.sig" "$INFO"
assert_eq "REPO-INFO package_sig line count" "2" "$(grep -c '^package_sig=' "$INFO")"
assert_contains "printed pacman.conf uses flat Server" "Server = $FLAT_SERVER" "$WORK/t2.log"
assert_not_contains "flat Server is not given /aarch64" "Server = $FLAT_SERVER/aarch64" "$WORK/t2.log"

# ------------------------------------------- epoch filename normalization
emit "epoch package filenames are normalized for GitHub assets"
EPOCH_PKGS="$WORK/pkgs-epoch"
mkdir -p "$EPOCH_PKGS"
make_pkg "$EPOCH_PKGS" testpkg-epoch 1:2.0-1
if bash "$PUB" --pkgdir "$EPOCH_PKGS" --out "$WORK/out-epoch" \
    --sign-key "$FPR" --require-signed > "$WORK/t2-epoch.log" 2>&1; then
    pass "epoch package publish succeeded"
else
    bad "epoch package publish failed: $(tail -5 "$WORK/t2-epoch.log" | tr '\n' ' ')"
fi
RE="$WORK/out-epoch/aarch64"
assert_file_absent "colon filename not published" \
    "$RE/testpkg-epoch-1:2.0-1-aarch64.pkg.tar.zst"
if [ -s "$RE/testpkg-epoch-1.2.0-1-aarch64.pkg.tar.zst" ] \
    && [ -s "$RE/testpkg-epoch-1.2.0-1-aarch64.pkg.tar.zst.sig" ]; then
    pass "normalized epoch package and signature published"
else
    bad "missing normalized epoch package or signature"
fi
if gpg --batch --verify "$RE/testpkg-epoch-1.2.0-1-aarch64.pkg.tar.zst.sig" \
    "$RE/testpkg-epoch-1.2.0-1-aarch64.pkg.tar.zst" >/dev/null 2>&1; then
    pass "normalized epoch package signature verifies"
else
    bad "normalized epoch package signature failed verification"
fi
assert_contains "REPO-INFO records normalized epoch package" \
    "testpkg-epoch-1.2.0-1-aarch64.pkg.tar.zst" "$RE/REPO-INFO"
bsdtar -xOf "$RE/elish.db.tar.gz" 'testpkg-epoch-1:2.0-1/desc' > "$WORK/epoch-desc"
assert_contains "epoch version preserved in repository database" "1:2.0-1" "$WORK/epoch-desc"
assert_contains "database FILENAME uses normalized filename" \
    "testpkg-epoch-1.2.0-1-aarch64.pkg.tar.zst" "$WORK/epoch-desc"

# ------------------------------------------- republishing cleans stale files
emit "republish into a reused output tree removes stale package files"
STALE_OUT="$WORK/out-stale"
mkdir -p "$STALE_OUT/aarch64"
printf 'stale package\n' > "$STALE_OUT/aarch64/stale-old-9.9-1-aarch64.pkg.tar.zst"
printf 'stale signature\n' > "$STALE_OUT/aarch64/stale-old-9.9-1-aarch64.pkg.tar.zst.sig"
if bash "$PUB" --pkgdir "$PKGS" --out "$STALE_OUT" --sign-key "$FPR" --require-signed \
    > "$WORK/t2b.log" 2>&1; then
    pass "republish into existing output directory succeeded"
else
    bad "republish into existing output directory failed: $(tail -5 "$WORK/t2b.log" | tr '\n' ' ')"
fi
assert_file_absent "stale package removed on republish" \
    "$STALE_OUT/aarch64/stale-old-9.9-1-aarch64.pkg.tar.zst"
assert_file_absent "stale package signature removed on republish" \
    "$STALE_OUT/aarch64/stale-old-9.9-1-aarch64.pkg.tar.zst.sig"
for base in testpkg-a-1.0-1-aarch64.pkg.tar.zst testpkg-b-1.0-1-aarch64.pkg.tar.zst; do
    if [ -s "$STALE_OUT/aarch64/$base" ] && [ -s "$STALE_OUT/aarch64/$base.sig" ]; then
        pass "fresh package and signature present after republish: $base"
    else
        bad "missing fresh package or signature after republish: $base"
    fi
done

# ---------------------------------------------------- 3) reuse and tampered sig
emit "reuse of a pre-signed package and fail-closed tampered signature"
REUSE_PKGS="$WORK/pkgs-presigned"
mkdir -p "$REUSE_PKGS"
cp "$R/testpkg-a-1.0-1-aarch64.pkg.tar.zst" "$R/testpkg-a-1.0-1-aarch64.pkg.tar.zst.sig" "$REUSE_PKGS/"
if ELISH_PKG_REPO_URL="https://example.invalid/elish-pacman" bash "$PUB" \
    --pkgdir "$REUSE_PKGS" --out "$WORK/out-reuse" --sign-key "$FPR" --require-signed \
    > "$WORK/t3.log" 2>&1; then
    pass "publish with reused pre-signed package succeeded"
else
    bad "publish with reused pre-signed package failed: $(tail -5 "$WORK/t3.log" | tr '\n' ' ')"
fi
assert_contains "legacy ELISH_PKG_REPO_URL appends /aarch64" \
    "Server = https://example.invalid/elish-pacman/aarch64" "$WORK/t3.log"
if gpg --batch --verify "$WORK/out-reuse/aarch64/testpkg-a-1.0-1-aarch64.pkg.tar.zst.sig" \
    "$WORK/out-reuse/aarch64/testpkg-a-1.0-1-aarch64.pkg.tar.zst" >/dev/null 2>&1; then
    pass "reused package signature verifies"
else
    bad "reused package signature failed verification"
fi

TAMPER_PKGS="$WORK/pkgs-tampered"
mkdir -p "$TAMPER_PKGS"
cp "$R/testpkg-b-1.0-1-aarch64.pkg.tar.zst" "$TAMPER_PKGS/"
cp "$R/testpkg-b-1.0-1-aarch64.pkg.tar.zst.sig" "$TAMPER_PKGS/testpkg-b-1.0-1-aarch64.pkg.tar.zst.sig"
printf 'tampered' >> "$TAMPER_PKGS/testpkg-b-1.0-1-aarch64.pkg.tar.zst.sig"
if bash "$PUB" --pkgdir "$TAMPER_PKGS" --out "$WORK/out-tampered" \
    --sign-key "$FPR" --require-signed > "$WORK/t4.log" 2>&1; then
    bad "tampered package signature was not rejected"
else
    pass "tampered package signature fails closed"
fi
assert_file_absent "no database published from a tampered signature" \
    "$WORK/out-tampered/aarch64/elish.db.tar.gz"

# Valid signature from a DIFFERENT key than --sign-key must be refused: clients
# trusting only --sign-key would reject the published package.
emit "valid package signature from another key fails closed when pinned to --sign-key"
gpg --batch --pinentry-mode loopback --passphrase '' \
    --quick-generate-key 'Other Signer <other@elish.invalid>' rsa2048 sign 0 \
    >/dev/null 2>&1
FPR_OTHER=$(gpg --batch --with-colons --list-keys 'other@elish.invalid' |
    awk -F: '$1=="fpr"{print $10; exit}')
[ ${#FPR_OTHER} -eq 40 ] && pass "generated second signer key $FPR_OTHER" \
    || bad "could not generate second signer key"
WRONG_KEY_PKGS="$WORK/pkgs-wrong-key"
mkdir -p "$WRONG_KEY_PKGS"
cp "$R/testpkg-b-1.0-1-aarch64.pkg.tar.zst" "$WRONG_KEY_PKGS/"
gpg --batch --yes --detach-sign --local-user "$FPR_OTHER" \
    --output "$WRONG_KEY_PKGS/testpkg-b-1.0-1-aarch64.pkg.tar.zst.sig" \
    "$WRONG_KEY_PKGS/testpkg-b-1.0-1-aarch64.pkg.tar.zst" 2>/dev/null
if bash "$PUB" --pkgdir "$WRONG_KEY_PKGS" --out "$WORK/out-wrong-key" \
    --sign-key "$FPR" --require-signed > "$WORK/t4b.log" 2>&1; then
    bad "valid signature from a different key was accepted for --sign-key $FPR"
else
    pass "signature from a different key fails closed under --sign-key"
fi
assert_file_absent "no database published from a foreign-key signature" \
    "$WORK/out-wrong-key/aarch64/elish.db.tar.gz"

# ------------------------------------------------------- 4) passphrase-protected
emit "passphrase-protected key signs non-interactively with --gpg-passphrase-file"
PASS_FILE="$WORK/gpg-passphrase"
printf 'elish-repo-test-passphrase\n' > "$PASS_FILE"
chmod 600 "$PASS_FILE"
gpg --batch --pinentry-mode loopback --passphrase-file "$PASS_FILE" \
    --quick-generate-key 'Elish Protected <protected@elish.invalid>' rsa2048 sign 0 \
    >/dev/null 2>&1
FPRP=$(gpg --batch --with-colons --list-keys 'protected@elish.invalid' |
    awk -F: '$1=="fpr"{print $10; exit}')
[ ${#FPRP} -eq 40 ] && pass "generated passphrase-protected key $FPRP" \
    || bad "could not generate passphrase-protected key"
gpgconf --homedir "$GNUPGHOME" --kill all >/dev/null 2>&1 || true
if bash "$PUB" --pkgdir "$PKGS" --out "$WORK/out-passphrase" \
    --sign-key "$FPRP" --require-signed --gpg-passphrase-file "$PASS_FILE" \
    > "$WORK/t5.log" 2>&1; then
    pass "passphrase-protected publish succeeded"
else
    bad "passphrase-protected publish failed: $(tail -5 "$WORK/t5.log" | tr '\n' ' ')"
fi
if gpg --batch --verify \
    "$WORK/out-passphrase/aarch64/elish.db.tar.gz.sig" \
    "$WORK/out-passphrase/aarch64/elish.db.tar.gz" >/dev/null 2>&1 &&
   gpg --batch --verify \
    "$WORK/out-passphrase/aarch64/testpkg-a-1.0-1-aarch64.pkg.tar.zst.sig" \
    "$WORK/out-passphrase/aarch64/testpkg-a-1.0-1-aarch64.pkg.tar.zst" >/dev/null 2>&1; then
    pass "passphrase-protected package and database signatures verify"
else
    bad "passphrase-protected signatures failed verification"
fi

# ---------------------------------------------- 5) build-rootfs pacman.conf logic
emit "build-rootfs [elish] pacman.conf transformation"
awk '
    /^apply_elish_pacman_repo\(\) \{/ { on = 1 }
    on { print }
    on && /^\}$/ { exit }
' "$ROOTFS" > "$WORK/apply-elish-repo.sh"
if [ -s "$WORK/apply-elish-repo.sh" ] && bash -n "$WORK/apply-elish-repo.sh"; then
    pass "extracted apply_elish_pacman_repo from build-rootfs.sh"
else
    bad "could not extract apply_elish_pacman_repo from build-rootfs.sh"
fi

run_apply_repo() { # <tree> [ENV=VAL ...]
    local tree=$1
    shift
    env -u ELISH_ENABLE_REPO -u ELISH_PKG_REPO_SERVER -u ELISH_PKG_REPO_URL \
        TREE="$tree" ELISH_REPO_FN="$WORK/apply-elish-repo.sh" "$@" \
        bash -c '
            set -euo pipefail
            log() { :; }
            warn() { printf "WARN: %s\n" "$*" >&2; }
            die() { printf "FATAL: %s\n" "$*" >&2; exit 1; }
            . "$ELISH_REPO_FN"
            apply_elish_pacman_repo
        '
}

new_tree() { # <name>
    local tree="$WORK/$1"
    mkdir -p "$tree/etc"
    cp "$STATIC_CONF" "$tree/etc/pacman.conf"
    printf '%s\n' "$tree"
}

# 5a) explicit flat server: inserted before [core], local IgnorePkg removed
TA=$(new_tree tree-a)
if run_apply_repo "$TA" ELISH_PKG_REPO_SERVER="$FLAT_SERVER" ELISH_ENABLE_REPO=auto \
    > "$WORK/t6.log" 2>&1; then
    pass "apply_elish_pacman_repo enabled with ELISH_PKG_REPO_SERVER"
else
    bad "apply_elish_pacman_repo failed: $(cat "$WORK/t6.log")"
fi
CONF_A="$TA/etc/pacman.conf"
elish_line=$(grep -n '^\[elish\]$' "$CONF_A" | head -1 | cut -d: -f1)
core_line=$(grep -n '^\[core\]$' "$CONF_A" | head -1 | cut -d: -f1)
if [ -n "$elish_line" ] && [ -n "$core_line" ] && [ "$elish_line" -lt "$core_line" ]; then
    pass "[elish] (line $elish_line) is before [core] (line $core_line)"
else
    bad "[elish] not before [core] (elish=${elish_line:-missing} core=${core_line:-missing})"
fi
awk '/^\[elish\]$/{f=1;next} /^\[/{f=0} f' "$CONF_A" > "$WORK/elish-section.txt"
assert_contains "elish section SigLevel" "SigLevel = Required DatabaseOptional" "$WORK/elish-section.txt"
assert_contains "elish section flat Server" "Server = $FLAT_SERVER" "$WORK/elish-section.txt"
assert_not_contains "local IgnorePkg removed" \
    "$LOCAL_IGNORE_LINE" "$CONF_A"
assert_not_contains "all local IgnorePkg names removed" \
    "IgnorePkg = libssc" "$CONF_A"
if grep -q '^IgnorePkg = .*pipewire-pulse' "$CONF_A"; then
    bad "audio IgnorePkg names were not removed when [elish] is enabled"
else
    pass "audio IgnorePkg names removed when [elish] is enabled"
fi
assert_contains "kernel IgnorePkg preserved" \
    "IgnorePkg = linux linux-headers linux-dtbs linux-docs" "$CONF_A"
assert_contains "linux-mainline IgnorePkg preserved" \
    "IgnorePkg = linux-mainline linux-mainline-headers linux-mainline-dtbs linux-mainline-docs" "$CONF_A"
assert_contains "UCM NoExtract preserved" \
    "NoExtract = usr/share/alsa/ucm2/Xiaomi/elish/*" "$CONF_A"
cp "$CONF_A" "$WORK/tree-a-first.conf"
if run_apply_repo "$TA" ELISH_PKG_REPO_SERVER="$FLAT_SERVER" ELISH_ENABLE_REPO=auto \
    >> "$WORK/t6.log" 2>&1; then
    pass "second apply_elish_pacman_repo run succeeded"
else
    bad "second apply_elish_pacman_repo run failed"
fi
assert_eq "idempotent [elish] count" "1" "$(grep -c '^\[elish\]$' "$CONF_A")"
if cmp -s "$WORK/tree-a-first.conf" "$CONF_A"; then
    pass "idempotent pacman.conf content unchanged"
else
    bad "second apply_elish_pacman_repo modified pacman.conf"
fi

# 5b) ELISH_ENABLE_REPO=0 leaves pacman.conf untouched
TB=$(new_tree tree-b)
run_apply_repo "$TB" ELISH_PKG_REPO_SERVER="$FLAT_SERVER" ELISH_ENABLE_REPO=0 \
    > "$WORK/t7.log" 2>&1
if cmp -s "$STATIC_CONF" "$TB/etc/pacman.conf"; then
    pass "ELISH_ENABLE_REPO=0 leaves pacman.conf untouched"
else
    bad "ELISH_ENABLE_REPO=0 modified pacman.conf"
fi
assert_contains "ELISH_ENABLE_REPO=0 keeps local IgnorePkg" \
    "$LOCAL_IGNORE_LINE" "$TB/etc/pacman.conf"

# 5c) auto without server and without key leaves pacman.conf untouched
TC=$(new_tree tree-c)
run_apply_repo "$TC" ELISH_ENABLE_REPO=auto > "$WORK/t8.log" 2>&1
if cmp -s "$STATIC_CONF" "$TC/etc/pacman.conf"; then
    pass "default auto without key or URL leaves pacman.conf untouched"
else
    bad "default auto without key or URL modified pacman.conf"
fi

# 5d) auto with public key present enables the default flat GitHub server
TD=$(new_tree tree-d)
mkdir -p "$TD/etc/pacman.d"
touch "$TD/etc/pacman.d/elish-repo.key"
run_apply_repo "$TD" ELISH_ENABLE_REPO=auto > "$WORK/t9.log" 2>&1
assert_contains "auto with key inserts default flat Server" \
    "Server = $FLAT_SERVER" "$TD/etc/pacman.conf"
elish_d=$(grep -n '^\[elish\]$' "$TD/etc/pacman.conf" | head -1 | cut -d: -f1)
core_d=$(grep -n '^\[core\]$' "$TD/etc/pacman.conf" | head -1 | cut -d: -f1)
if [ -n "$elish_d" ] && [ -n "$core_d" ] && [ "$elish_d" -lt "$core_d" ]; then
    pass "auto with key inserts [elish] before [core]"
else
    bad "auto with key did not insert [elish] before [core]"
fi
assert_not_contains "auto with key removes local IgnorePkg" \
    "$LOCAL_IGNORE_LINE" "$TD/etc/pacman.conf"
assert_not_contains "auto with key removes all local IgnorePkg names" \
    "IgnorePkg = libssc" "$TD/etc/pacman.conf"

# 5e) legacy ELISH_PKG_REPO_URL appends /aarch64
TE=$(new_tree tree-e)
run_apply_repo "$TE" ELISH_PKG_REPO_URL="https://example.invalid/elish-pacman" \
    ELISH_ENABLE_REPO=auto > "$WORK/t10.log" 2>&1
assert_contains "legacy URL resolves /aarch64 Server" \
    "Server = https://example.invalid/elish-pacman/aarch64" "$TE/etc/pacman.conf"
assert_contains "static pacman.conf keeps local IgnorePkg untouched" \
    "$LOCAL_IGNORE_LINE" "$STATIC_CONF"

# 5f) install_keyring_setup auto-detects elish-repo.key fingerprint even when
# HOME and GNUPGHOME are unwritable/nonexistent (e.g. sudo env FAKEROOTKEY=1 on CI)
awk '
    /^install_keyring_setup\(\) \{$/ { on = 1 }
    on {
        print
        if (heredoc) {
            if ($0 == "EOF") heredoc = 0
        } else if ($0 ~ /<<\x27EOF\x27/) {
            heredoc = 1
        } else if ($0 == "}") {
            exit
        }
    }
' "$ROOTFS" > "$WORK/install-keyring-setup.sh"
if [ -s "$WORK/install-keyring-setup.sh" ] && bash -n "$WORK/install-keyring-setup.sh"; then
    pass "extracted install_keyring_setup from build-rootfs.sh"
else
    bad "could not extract install_keyring_setup from build-rootfs.sh"
fi

TF=$(new_tree tree-f)
mkdir -p "$TF/etc/pacman.d" "$TF/usr/share/pacman/keyrings"
printf 'dummy-keyring\n' > "$TF/usr/share/pacman/keyrings/archlinux.gpg"
gpg --homedir "$GNUPGHOME" --batch --armor --export "$FPR" > "$TF/etc/pacman.d/elish-repo.key"
DRZEE_DUMMY="$WORK/drzee-dummy.key"
printf 'dummy-drzee\n' > "$DRZEE_DUMMY"
if env -u ELISH_REPO_KEY_FPR HOME=/nonexistent GNUPGHOME=/nonexistent \
    TREE="$TF" DRZEE_KEY="$DRZEE_DUMMY" KEYRING_FN="$WORK/install-keyring-setup.sh" \
    bash -c '
        set -euo pipefail
        log() { :; }
        warn() { printf "WARN: %s\n" "$*" >&2; }
        die() { printf "FATAL: %s\n" "$*" >&2; exit 1; }
        . "$KEYRING_FN"
        install_keyring_setup
    ' > "$WORK/t11.log" 2>&1; then
    pass "install_keyring_setup reads elish-repo.key with unwritable HOME/GNUPGHOME"
else
    bad "install_keyring_setup failed with unwritable HOME/GNUPGHOME: $(cat "$WORK/t11.log")"
fi
assert_contains "install_keyring_setup embeds auto-detected fingerprint" \
    "elish_repo_fpr=\${ELISH_REPO_KEY_FPR:-$FPR}" \
    "$TF/usr/local/libexec/elish-init-pacman-keyring"

# ------------------------------------------------ 6) makepkg config syntax gate
emit "makepkg 90-elish.conf syntax check"
MAKEPKG_CONF="$REPO/configs/makepkg/90-elish.conf"
if [ -f "$MAKEPKG_CONF" ]; then
    if bash -n "$MAKEPKG_CONF"; then
        pass "bash -n configs/makepkg/90-elish.conf"
    else
        bad "bash -n configs/makepkg/90-elish.conf failed"
    fi
else
    pass "configs/makepkg/90-elish.conf not present yet (skipped)"
fi

summary "test-pacman-repo"
