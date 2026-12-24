#!/usr/bin/env bash
# Offline regression test for repository-root update.sh:
#   - --help exits 0
#   - overwrite=yes (--overwrite & interactive y): inserts [elish] before [core],
#     removes local IgnorePkg line while preserving kernel guards, removes
#     obsolete ov13b10.yaml/ov8856.yaml NoExtract entries while keeping UCM/fw
#     NoExtract, passes targeted --overwrite flags to pacman -Syu --needed, and
#     excludes opt-in mesa-turnip-git / elish-speaker-dsp
#   - overwrite=no (--no-overwrite & interactive n): leaves pacman.conf untouched
#     and passes zero --overwrite flags while still running pacman -Syu
#   - opt-in elish-speaker-dsp already installed: excludes elish-speaker-compressor
#   - unmounted /boot fails closed when boot check is enabled
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"

UPDATE_SH="$REPO/update.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/elish-update-test.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

emit "test-update-script: syntax and --help"
assert_eq "update.sh is executable" "755" "$(stat -c %a "$UPDATE_SH")"
if bash -n "$UPDATE_SH"; then
    pass "bash -n update.sh"
else
    bad "bash -n update.sh failed"
fi
if bash "$UPDATE_SH" --help >"$WORK/help.out" 2>&1 && grep -q 'curl -fsSL' "$WORK/help.out"; then
    pass "update.sh --help exits 0 and prints curl command"
else
    bad "update.sh --help failed"
fi

# Create mock pacman and pacman-key
MOCKBIN="$WORK/bin"
mkdir -p "$MOCKBIN"
LOG="$WORK/pacman.log"

cat >"$MOCKBIN/pacman" <<'EOF'
#!/usr/bin/env bash
printf 'pacman %s\n' "$*" >> "$ELISH_MOCK_LOG"
for arg in "$@"; do
    case "$arg" in
        -Slq)
            cat <<'PKGS'
linux-elish
linux-elish-headers
libssc
libcamera
libcamera-ipa
elish-camera-bridge
elish-display-color
elish-speaker-compressor
elish-speaker-dsp
elish-system-tweaks
mesa-turnip-git
PKGS
            exit 0
            ;;
        -Q)
            if [ "${ELISH_MOCK_DSP_INSTALLED:-0}" -eq 1 ]; then
                echo "elish-speaker-dsp 0.1.0-1"
                exit 0
            fi
            exit 1
            ;;
    esac
done
exit 0
EOF

cat >"$MOCKBIN/pacman-key" <<'EOF'
#!/usr/bin/env bash
printf 'pacman-key %s\n' "$*" >> "$ELISH_MOCK_LOG"
exit 0
EOF
chmod 0755 "$MOCKBIN/pacman" "$MOCKBIN/pacman-key"

make_legacy_pacman_conf() { # $1=dest
    cat >"$1" <<'EOF'
[options]
HoldPkg = pacman glibc
IgnorePkg = libssc iio-sensor-proxy libgtop libfprint pipewire-pulse wireplumber libpulse libcamera libcamera-ipa
IgnorePkg = linux linux-headers linux-dtbs linux-docs
IgnorePkg = linux-mainline linux-mainline-headers linux-mainline-dtbs linux-mainline-docs
NoExtract = usr/share/alsa/ucm2/Xiaomi/elish/*
NoExtract = usr/lib/firmware/qcom/sm8250/xiaomi/elish/*
NoExtract = usr/share/libcamera/ipa/simple/ov13b10.yaml usr/share/libcamera/ipa/simple/ov8856.yaml
Architecture = aarch64

[core]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64
EOF
}

BASE_ENV=(
    "ELISH_UPDATE_PACMAN=$MOCKBIN/pacman"
    "ELISH_UPDATE_PACMAN_KEY=$MOCKBIN/pacman-key"
    "ELISH_UPDATE_SUDO="
    "ELISH_UPDATE_SKIP_BOOT_CHECK=1"
    "ELISH_UPDATE_SKIP_KEY_CHECK=1"
    "ELISH_UPDATE_SKIP_ARCH_CHECK=1"
    "ELISH_MOCK_LOG=$LOG"
)

# --- 1) --overwrite flag ---
emit "test-update-script: --overwrite updates pacman.conf and passes targeted --overwrite"
CONF1="$WORK/pacman1.conf"
make_legacy_pacman_conf "$CONF1"
: > "$LOG"
if env "${BASE_ENV[@]}" "ELISH_UPDATE_PACMAN_CONF=$CONF1" "ELISH_UPDATE_TTY=/nonexistent" \
    bash "$UPDATE_SH" --overwrite --yes >"$WORK/t1.out" 2>&1; then
    pass "--overwrite --yes exits 0"
else
    bad "--overwrite --yes failed: $(cat "$WORK/t1.out")"
fi
[ -s "${CONF1}.elish.bak" ] && pass "pacman.conf backup created" || bad "pacman.conf backup missing"
elish_line=$(grep -n '^\[elish\]$' "$CONF1" | head -1 | cut -d: -f1)
core_line=$(grep -n '^\[core\]$' "$CONF1" | head -1 | cut -d: -f1)
if [ -n "$elish_line" ] && [ -n "$core_line" ] && [ "$elish_line" -lt "$core_line" ]; then
    pass "[elish] inserted before [core]"
else
    bad "[elish] not inserted before [core] (elish=${elish_line:-none} core=${core_line:-none})"
fi
assert_not_contains "local IgnorePkg removed" "IgnorePkg = libssc" "$CONF1"
assert_contains "kernel IgnorePkg preserved" "IgnorePkg = linux linux-headers" "$CONF1"
assert_contains "linux-mainline IgnorePkg preserved" "IgnorePkg = linux-mainline linux-mainline-headers" "$CONF1"
assert_contains "UCM NoExtract preserved" "NoExtract = usr/share/alsa/ucm2/Xiaomi/elish/*" "$CONF1"
assert_not_contains "obsolete ov13b10.yaml NoExtract removed" "ov13b10.yaml" "$CONF1"
assert_not_contains "obsolete ov8856.yaml NoExtract removed" "ov8856.yaml" "$CONF1"
assert_contains "pacman -Sy ran" "-Sy --noconfirm" "$LOG"
assert_contains "pacman -Syu --needed ran" "-Syu --needed --noconfirm" "$LOG"
assert_contains "targeted --overwrite passed for libcamera yaml" "--overwrite usr/share/libcamera/ipa/simple/ov13b10.yaml" "$LOG"
assert_contains "targeted --overwrite passed for elish-autorotate" "--overwrite usr/local/bin/elish-autorotate" "$LOG"
assert_contains "targeted --overwrite passed for elish-bt-le-latency" "--overwrite usr/lib/elish/elish-bt-le-latency" "$LOG"
assert_contains "targeted --overwrite passed for elish-hdr" "--overwrite usr/local/bin/elish-hdr" "$LOG"
assert_not_contains "never passes wildcard --overwrite '*'" "--overwrite *" "$LOG"
syu_line=$(grep ' -Syu ' "$LOG" | tail -1)
if printf '%s\n' "$syu_line" | grep -q 'elish-system-tweaks' \
    && printf '%s\n' "$syu_line" | grep -q 'elish-speaker-compressor' \
    && ! printf '%s\n' "$syu_line" | grep -q 'elish-speaker-dsp' \
    && ! printf '%s\n' "$syu_line" | grep -q 'mesa-turnip-git'; then
    pass "pacman -Syu includes default [elish] packages and excludes opt-in packages"
else
    bad "unexpected pacman -Syu package list: $syu_line"
fi

# --- 2) interactive y via ELISH_UPDATE_TTY (simulating curl | bash) ---
emit "test-update-script: interactive prompt 'y' via tty file (curl | bash)"
CONF2="$WORK/pacman2.conf"
make_legacy_pacman_conf "$CONF2"
TTY_Y="$WORK/tty_y"
printf 'y\n' > "$TTY_Y"
: > "$LOG"
if env "${BASE_ENV[@]}" "ELISH_UPDATE_PACMAN_CONF=$CONF2" "ELISH_UPDATE_TTY=$TTY_Y" \
    bash "$UPDATE_SH" </dev/null >"$WORK/t2.out" 2>&1; then
    pass "interactive 'y' via tty succeeds even with stdin=/dev/null"
else
    bad "interactive 'y' failed: $(cat "$WORK/t2.out")"
fi
assert_contains "interactive 'y' inserted [elish]" "[elish]" "$CONF2"
assert_contains "interactive 'y' passed --overwrite" "--overwrite etc/libcamera/configuration.yaml" "$LOG"

# --- 3) interactive n & --no-overwrite ---
emit "test-update-script: --no-overwrite and interactive 'n' leave pacman.conf untouched"
CONF3="$WORK/pacman3.conf"
make_legacy_pacman_conf "$CONF3"
cp "$CONF3" "$WORK/pacman3.orig"
TTY_N="$WORK/tty_n"
printf 'n\n' > "$TTY_N"
: > "$LOG"
if env "${BASE_ENV[@]}" "ELISH_UPDATE_PACMAN_CONF=$CONF3" "ELISH_UPDATE_TTY=$TTY_N" \
    bash "$UPDATE_SH" </dev/null >"$WORK/t3.out" 2>&1; then
    pass "interactive 'n' exits 0"
else
    bad "interactive 'n' failed: $(cat "$WORK/t3.out")"
fi
if cmp -s "$WORK/pacman3.orig" "$CONF3"; then
    pass "interactive 'n' left pacman.conf byte-for-byte untouched"
else
    bad "interactive 'n' modified pacman.conf"
fi
assert_not_contains "interactive 'n' passed no --overwrite flags" "--overwrite" "$LOG"
assert_contains "interactive 'n' still ran pacman -Syu" "-Syu --needed" "$LOG"

: > "$LOG"
if env "${BASE_ENV[@]}" "ELISH_UPDATE_PACMAN_CONF=$CONF3" "ELISH_UPDATE_TTY=/nonexistent" \
    bash "$UPDATE_SH" --no-overwrite >"$WORK/t3b.out" 2>&1; then
    pass "--no-overwrite exits 0"
else
    bad "--no-overwrite failed: $(cat "$WORK/t3b.out")"
fi
if cmp -s "$WORK/pacman3.orig" "$CONF3"; then
    pass "--no-overwrite left pacman.conf untouched"
else
    bad "--no-overwrite modified pacman.conf"
fi
assert_not_contains "--no-overwrite passed no --overwrite flags" "--overwrite" "$LOG"

# --- 4) opt-in elish-speaker-dsp installed -> preserve it ---
emit "test-update-script: preserves opt-in elish-speaker-dsp"
CONF4="$WORK/pacman4.conf"
make_legacy_pacman_conf "$CONF4"
: > "$LOG"
if env "${BASE_ENV[@]}" "ELISH_MOCK_DSP_INSTALLED=1" "ELISH_UPDATE_PACMAN_CONF=$CONF4" "ELISH_UPDATE_TTY=/nonexistent" \
    bash "$UPDATE_SH" --overwrite --yes >"$WORK/t4.out" 2>&1; then
    pass "update with elish-speaker-dsp installed exits 0"
else
    bad "update with elish-speaker-dsp installed failed: $(cat "$WORK/t4.out")"
fi
syu_line=$(grep ' -Syu ' "$LOG" | tail -1)
if ! printf '%s\n' "$syu_line" | grep -q 'elish-speaker-compressor' \
    && ! printf '%s\n' "$syu_line" | grep -q 'elish-speaker-dsp'; then
    pass "excludes elish-speaker-compressor when elish-speaker-dsp is already installed"
else
    bad "did not preserve elish-speaker-dsp: $syu_line"
fi

# --- 5) unmounted /boot fails closed ---
emit "test-update-script: unmounted /boot fails closed"
cat >"$MOCKBIN/mountpoint" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod 0755 "$MOCKBIN/mountpoint"
if env "PATH=$MOCKBIN:$PATH" \
    "ELISH_UPDATE_PACMAN=$MOCKBIN/pacman" \
    "ELISH_UPDATE_PACMAN_KEY=$MOCKBIN/pacman-key" \
    "ELISH_UPDATE_SUDO=" \
    "ELISH_UPDATE_SKIP_BOOT_CHECK=0" \
    "ELISH_UPDATE_SKIP_KEY_CHECK=1" \
    "ELISH_UPDATE_SKIP_ARCH_CHECK=1" \
    "ELISH_UPDATE_PACMAN_CONF=$CONF4" \
    bash "$UPDATE_SH" --overwrite --yes >"$WORK/t5.out" 2>&1; then
    bad "unmounted /boot unexpectedly succeeded"
else
    pass "unmounted /boot exited non-zero"
fi
assert_contains "unmounted /boot error message mentions /boot" "/boot" "$WORK/t5.out"

summary "test-update-script"
