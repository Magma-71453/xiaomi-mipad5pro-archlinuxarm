#!/usr/bin/env bash
# (g) auto-rotate switch: the quick settings extension and the service behind it
#
# The switch is gnome-shell's own key (org.gnome.settings-daemon.peripherals.
# touchscreen orientation-lock), so the checks are: the extension is wired to
# that key, the key enables the extension, and elish-autorotate really stops and
# resumes applying transforms when the key flips.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"

EXT_DIR="$REPO/configs/rootfs/usr/share/gnome-shell/extensions/elish-autorotate@elish"
SCRIPT="$REPO/packages/local/elish-system-tweaks/elish-autorotate"
STATUS="$REPO/configs/rootfs/usr/local/bin/elish-accel-status"
DCONF_DIR="$REPO/configs/rootfs/etc/dconf/db/local.d"
PROFILE="$REPO/configs/rootfs/etc/dconf/profile/user"
UUID="elish-autorotate@elish"
SCHEMA="org.gnome.settings-daemon.peripherals.touchscreen"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

emit "test-autorotate-toggle: extension metadata and wiring"

assert_eq "extension directory is named after its uuid" "$UUID" "$(basename "$EXT_DIR")"

if [ -f "$EXT_DIR/metadata.json" ] && python3 - "$EXT_DIR/metadata.json" "$UUID" <<'PY'
import json, sys
path, uuid = sys.argv[1], sys.argv[2]
meta = json.load(open(path))
assert meta['uuid'] == uuid, meta
assert meta['name'], meta
assert meta['description'], meta
versions = meta['shell-version']
assert isinstance(versions, list) and versions, meta
assert any(v.split('.')[0] == '51' for v in versions), versions
PY
then
    pass "metadata.json is valid and targets shell 51"
else
    bad "metadata.json invalid or shell-version missing 51"
fi

if [ -f "$EXT_DIR/extension.js" ]; then
    pass "extension.js present"
else
    bad "extension.js missing"
fi
assert_contains "extension uses GNOME's orientation-lock schema" "$SCHEMA" "$EXT_DIR/extension.js"
assert_contains "extension uses GNOME's orientation-lock key" "'orientation-lock'" "$EXT_DIR/extension.js"
assert_contains "extension reuses gnome-shell's own translation" "dgettext('gnome-shell'" "$EXT_DIR/extension.js"
assert_contains "extension yields to the built-in toggle when mutter manages the panel" \
    "can-lock-orientation" "$EXT_DIR/extension.js"
assert_contains "extension adds an external quick settings indicator" "addExternalIndicator" "$EXT_DIR/extension.js"
assert_contains "extension pushes its toggle into quick settings" "quickSettingsItems" "$EXT_DIR/extension.js"

emit "test-autorotate-toggle: the schema default enables the switch for elish"

OVERRIDE="$REPO/packages/local/elish-system-tweaks/99-elish-shell.gschema.override"
assert_contains "schema override enables the extension" "'$UUID'" "$OVERRIDE"
assert_contains "user profile still layers system-db:local" "system-db:local" "$PROFILE"
assert_contains "accel status reports the GNOME switch" "$SCHEMA" "$STATUS"

# enabled-extensions must be a schema default, not a system dconf value: dconf
# system values shadow the user's and list keys are not merged, which would stop
# the user from enabling any other extension from the Extensions app.
if grep -rqs 'enabled-extensions' "$REPO/configs/rootfs/etc/dconf/db/local.d/"; then
    bad "enabled-extensions must not be pinned in the system dconf db"
else
    pass "enabled-extensions is not pinned in the system dconf db"
fi

if command -v glib-compile-schemas >/dev/null 2>&1 \
    && [ -f /usr/share/glib-2.0/schemas/org.gnome.shell.gschema.xml ]; then
    SD="$WORK/schemas"
    mkdir -p "$SD"
    cp -a /usr/share/glib-2.0/schemas/. "$SD"/
    rm -f "$SD/gschemas.compiled"
    cp "$OVERRIDE" "$SD"/
    if glib-compile-schemas --strict "$SD" >"$WORK/schema.err" 2>&1; then
        pass "schema override compiles with glib-compile-schemas --strict"
        compiled_ext=$(GSETTINGS_SCHEMA_DIR="$SD" gsettings get org.gnome.shell enabled-extensions 2>/dev/null)
        if python3 -c 'import ast, sys; l = ast.literal_eval(sys.argv[1]); u = sys.argv[2]; assert u in l and len(l) >= 1' "$compiled_ext" "$UUID" 2>/dev/null; then
            pass "compiled default enabled-extensions includes $UUID ($compiled_ext)"
        else
            bad "compiled default enabled-extensions missing $UUID: $compiled_ext"
        fi
    else
        bad "schema override does not compile: $(tail -2 "$WORK/schema.err" | tr '\n' ' ')"
    fi
else
    pass "glib-compile-schemas unavailable; override compile check skipped"
fi

emit "test-autorotate-toggle: elish-autorotate follows the switch"

PYTHONPYCACHEPREFIX="$WORK/pycache" python3 -m py_compile "$SCRIPT" && pass "elish-autorotate compiles"
if python3 "$SCRIPT" --help >"$WORK/help.out" 2>&1 && grep -q -- '--dry-run' "$WORK/help.out"; then
    pass "elish-autorotate --help works"
else
    bad "elish-autorotate --help failed"
fi

# Fakes: a steady landscape sample, a transform writer that logs what it was
# asked for, and a lock monitor that re-reads a file so the test can flip it.
SSC="$WORK/ssc"
ROTATE="$WORK/rotate"
LOCK="$WORK/lock-monitor"
cat >"$SSC" <<'SH'
#!/bin/sh
trap 'note_exit ssc' TERM INT
note_exit() {
    [ -n "$ELISH_TEST_EXIT_LOG" ] && echo "$1" >>"$ELISH_TEST_EXIT_LOG"
    exit 0
}
while kill -0 "$PPID" 2>/dev/null; do
    echo "X=9.00 Y=0.00 Z=0.00"
    sleep 0.05
done
SH
cat >"$ROTATE" <<'SH'
#!/bin/sh
echo "$1" >>"$ELISH_TEST_ROTATE_LOG"
SH
cat >"$LOCK" <<'SH'
#!/bin/sh
note_exit() {
    [ -n "$ELISH_TEST_EXIT_LOG" ] && echo "$1" >>"$ELISH_TEST_EXIT_LOG"
    exit 0
}
trap 'note_exit lock' TERM INT
file=${ELISH_TEST_LOCK_FILE:?}
if [ "$1" = get ]; then
    cat "$file" 2>/dev/null || echo false
    exit 0
fi
last=""
if [ -n "$ELISH_TEST_BURST" ]; then
    # Two events in a single write: a line-buffered reader would keep only the
    # first one and then sit on the second for ever.
    printf 'orientation-lock: true\norientation-lock: false\n'
    last=false
fi
while kill -0 "$PPID" 2>/dev/null; do
    cur=$(cat "$file" 2>/dev/null)
    if [ "$cur" != "$last" ]; then
        printf 'orientation-lock: %s\n' "$cur"
        last=$cur
    fi
    sleep 0.1
done
SH
chmod 0755 "$SSC" "$ROTATE" "$LOCK"
printf 'On\n' >"$WORK/dpms"
: >"$WORK/rotations"

run_case() {
    local initial=$1 seconds=$2
    printf '%s\n' "$initial" >"$WORK/lock"
    : >"$WORK/rotations"
    ELISH_AUTOROTATE_SSC="$SSC" \
    ELISH_AUTOROTATE_ROTATE="$ROTATE" \
    ELISH_AUTOROTATE_LOCK_MONITOR="$LOCK" \
    ELISH_AUTOROTATE_DPMS="$WORK/dpms" \
    ELISH_TEST_LOCK_FILE="$WORK/lock" \
    ELISH_TEST_ROTATE_LOG="$WORK/rotations" \
    timeout -k 1 "$seconds" python3 "$SCRIPT" --settle 0.1 --stall 5 \
        >"$WORK/run.out" 2>&1
}

# 1: unlocked -> the service applies the landscape transform.
run_case false 2
if grep -qx 'normal' "$WORK/rotations"; then
    pass "unlocked: transform applied (normal)"
else
    bad "unlocked: expected a 'normal' transform, log: $(tr '\n' ' ' <"$WORK/rotations")"
fi
assert_not_contains "unlocked: no lock message" "orientation lock on" "$WORK/run.out"

# 2: locked -> it keeps sampling but never touches the transform.
run_case true 2
if [ -s "$WORK/rotations" ]; then
    bad "locked: unexpected transform(s): $(tr '\n' ' ' <"$WORK/rotations")"
else
    pass "locked: no transform written"
fi
assert_contains "locked: service reports the lock" "orientation lock on" "$WORK/run.out"

# 3: locking then unlocking -> resumes without a restart.
printf 'true\n' >"$WORK/lock"
: >"$WORK/rotations"
(
    sleep 1
    printf 'false\n' >"$WORK/lock"
) &
FLIP=$!
ELISH_AUTOROTATE_SSC="$SSC" \
ELISH_AUTOROTATE_ROTATE="$ROTATE" \
ELISH_AUTOROTATE_LOCK_MONITOR="$LOCK" \
ELISH_AUTOROTATE_DPMS="$WORK/dpms" \
ELISH_TEST_LOCK_FILE="$WORK/lock" \
ELISH_TEST_ROTATE_LOG="$WORK/rotations" \
timeout -k 1 2.5 python3 "$SCRIPT" --settle 0.1 --stall 5 >"$WORK/flip.out" 2>&1
wait "$FLIP" 2>/dev/null
if grep -qx 'normal' "$WORK/rotations"; then
    pass "unlock in place: transform resumed"
else
    bad "unlock in place: no transform after unlocking"
fi
assert_contains "unlock in place: service reports the unlock" "orientation lock off" "$WORK/flip.out"

# 3b: two events delivered in one write must both be applied. A line-buffered
# reader keeps the first line and then blocks on select() with the second one
# still inside the buffer, which would freeze the switch at "locked".
printf 'false\n' >"$WORK/lock"
: >"$WORK/rotations"
ELISH_AUTOROTATE_SSC="$SSC" \
ELISH_AUTOROTATE_ROTATE="$ROTATE" \
ELISH_AUTOROTATE_LOCK_MONITOR="$LOCK" \
ELISH_AUTOROTATE_DPMS="$WORK/dpms" \
ELISH_TEST_LOCK_FILE="$WORK/lock" \
ELISH_TEST_ROTATE_LOG="$WORK/rotations" \
ELISH_TEST_BURST=1 \
timeout -k 1 2.5 python3 "$SCRIPT" --settle 0.1 --stall 5 >"$WORK/burst.out" 2>&1
if grep -qx 'normal' "$WORK/rotations"; then
    pass "two lock events in one write are both applied (ends unlocked)"
else
    bad "a burst of lock events left the service stuck: $(tr '\n' ' ' <"$WORK/burst.out")"
fi

# 4: SIGTERM (systemd stop) must take the sample and lock children with it.
printf 'false\n' >"$WORK/lock"
: >"$WORK/exit.log"
ELISH_AUTOROTATE_SSC="$SSC" \
ELISH_AUTOROTATE_ROTATE="$ROTATE" \
ELISH_AUTOROTATE_LOCK_MONITOR="$LOCK" \
ELISH_AUTOROTATE_DPMS="$WORK/dpms" \
ELISH_TEST_LOCK_FILE="$WORK/lock" \
ELISH_TEST_ROTATE_LOG="$WORK/rotations" \
ELISH_TEST_EXIT_LOG="$WORK/exit.log" \
python3 "$SCRIPT" --settle 0.1 --stall 5 >"$WORK/term.out" 2>&1 &
SERVICE=$!
sleep 1.5
kill -TERM "$SERVICE" 2>/dev/null
wait "$SERVICE" 2>/dev/null
if grep -qx ssc "$WORK/exit.log" && grep -qx lock "$WORK/exit.log"; then
    pass "SIGTERM stops the sample and lock children"
else
    bad "SIGTERM left children running: [$(tr '\n' ' ' <"$WORK/exit.log")]"
fi

# 5: locked at startup must NOT spawn ssccli until unlocked.
printf 'true\n' >"$WORK/lock"
: >"$WORK/exit.log"
: >"$WORK/spawn.log"
SSC_LOG="$WORK/ssc-log"
cat >"$SSC_LOG" <<'SH'
#!/bin/sh
echo "spawned" >>"$ELISH_TEST_SPAWN_LOG"
trap 'echo ssc >>"$ELISH_TEST_EXIT_LOG"; exit 0' TERM INT
while kill -0 "$PPID" 2>/dev/null; do
    echo "X=9.00 Y=0.00 Z=0.00"
    sleep 0.05
done
SH
chmod 0755 "$SSC_LOG"
ELISH_AUTOROTATE_SSC="$SSC_LOG" \
ELISH_AUTOROTATE_ROTATE="$ROTATE" \
ELISH_AUTOROTATE_LOCK_MONITOR="$LOCK" \
ELISH_AUTOROTATE_DPMS="$WORK/dpms" \
ELISH_TEST_LOCK_FILE="$WORK/lock" \
ELISH_TEST_ROTATE_LOG="$WORK/rotations" \
ELISH_TEST_EXIT_LOG="$WORK/exit.log" \
ELISH_TEST_SPAWN_LOG="$WORK/spawn.log" \
python3 "$SCRIPT" --settle 0.1 --stall 5 >"$WORK/lockstop.out" 2>&1 &
SERVICE=$!
sleep 0.6
if [ -s "$WORK/spawn.log" ]; then
    bad "locked at startup unexpectedly spawned ssccli"
else
    pass "locked at startup does not spawn ssccli"
fi
printf 'false\n' >"$WORK/lock"
sleep 0.6
if [ -s "$WORK/spawn.log" ]; then
    pass "unlocking spawns ssccli immediately"
else
    bad "unlocking did not spawn ssccli"
fi
printf 'Off\n' >"$WORK/dpms"
sleep 0.6
if grep -qx ssc "$WORK/exit.log"; then
    pass "panel off stops ssccli"
else
    bad "panel off did not stop ssccli: $(tr '\n' ' ' <"$WORK/lockstop.out")"
fi
kill -TERM "$SERVICE" 2>/dev/null
wait "$SERVICE" 2>/dev/null
printf 'On\n' >"$WORK/dpms"

assert_contains "elish-autorotate globs card*-DSI-1/dpms dynamically" "card*-DSI-1/dpms" "$SCRIPT"

emit "test-autorotate-toggle: elish-system-tweaks package checks"
TWEAKS_DIR="$REPO/packages/local/elish-system-tweaks"
assert_contains "elish-system-tweaks PKGBUILD name" "pkgname=elish-system-tweaks" "$TWEAKS_DIR/PKGBUILD"
assert_contains "elish-autorotate.service runs /usr/local/bin/elish-autorotate" \
    "ExecStart=/usr/local/bin/elish-autorotate" "$TWEAKS_DIR/elish-autorotate.service"
assert_contains "elish-pcie-aspm.conf sets powersupersave" \
    "powersupersave" "$TWEAKS_DIR/elish-pcie-aspm.conf"
assert_contains "10-elish-ble-latency.conf orders bluetooth after elish-bt-le-latency.service" \
    "After=elish-bt-le-latency.service" "$TWEAKS_DIR/10-elish-ble-latency.conf"
assert_contains "elish-bt-le-latency.service runs /usr/lib/elish/elish-bt-le-latency" \
    "ExecStart=/usr/lib/elish/elish-bt-le-latency" "$TWEAKS_DIR/elish-bt-le-latency.service"
for dup in \
    "$REPO/configs/rootfs/usr/local/bin/elish-autorotate" \
    "$REPO/configs/rootfs/usr/lib/systemd/user/elish-autorotate.service" \
    "$REPO/configs/rootfs/usr/lib/tmpfiles.d/elish-pcie-aspm.conf"; do
    assert_file_absent "no duplicate in configs/rootfs: ${dup#$REPO/}" "$dup"
done
if python3 - "$TWEAKS_DIR" <<'PY'
import hashlib, os, re, sys
d = sys.argv[1]
txt = open(os.path.join(d, "PKGBUILD")).read()
sources = re.findall(r"'([^']+)'", txt.split("source=(")[1].split(")")[0])
sums = re.findall(r"'([0-9a-f]{64})'", txt.split("sha256sums=(")[1].split(")")[0])
assert len(sources) == len(sums) and len(sources) >= 8, (sources, len(sums))
for name, expected in zip(sources, sums):
    actual = hashlib.sha256(open(os.path.join(d, name), "rb").read()).hexdigest()
    assert actual == expected, f"{name}: {actual} != {expected}"
PY
then
    pass "elish-system-tweaks PKGBUILD sha256sums match every package source file"
else
    bad "elish-system-tweaks PKGBUILD sha256sums mismatch"
fi

if python3 - "$TWEAKS_DIR/elish-bt-le-latency" "$WORK" <<'PY'
import pathlib, subprocess, sys
script, work = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
p = work / "bt-main.conf"
p.write_text("[General]\n\n[LE]\n#MinConnectionInterval=\n#MaxConnectionInterval=\nConnectionLatency=2\n#ConnectionSupervisionTimeout=\n\n[GATT]\n")
subprocess.run(["python3", str(script), str(p)], check=True)
out = p.read_text()
assert "MinConnectionInterval=6\n" in out
assert "MaxConnectionInterval=9\n" in out
assert "ConnectionLatency=2\n" in out
assert "ConnectionSupervisionTimeout=300\n" in out
subprocess.run(["python3", str(script), str(p)], check=True)
assert p.read_text() == out

p2 = work / "bt-no-le.conf"
p2.write_text("[General]\nName=elish\n")
subprocess.run(["python3", str(script), str(p2)], check=True)
assert "[LE]\nMinConnectionInterval=6\nMaxConnectionInterval=9\nConnectionLatency=0\nConnectionSupervisionTimeout=300\n" in p2.read_text()
PY
then
    pass "elish-bt-le-latency applies [LE] low-latency defaults idempotently and preserves overrides"
else
    bad "elish-bt-le-latency behavior check failed"
fi

emit "test-autorotate-toggle: extension logic against stub shell modules"

if command -v gjs >/dev/null 2>&1 && gsettings list-keys "$SCHEMA" >/dev/null 2>&1; then
    STUB="$WORK/stub"
    mkdir -p "$STUB" "$WORK/ghome/.config"
    cp "$HERE/fixtures/gnome-shell-stubs/quickSettings.js" "$STUB/stub-quickSettings.js"
    cp "$HERE/fixtures/gnome-shell-stubs/extension.js" "$STUB/stub-extension.js"
    cp "$HERE/fixtures/gnome-shell-stubs/main.js" "$STUB/stub-main.js"
    cp "$HERE/fixtures/gnome-shell-stubs/systemActions.js" "$STUB/stub-systemActions.js"
    cp "$HERE/fixtures/gnome-shell-stubs/run-extension.js" "$STUB/run-extension.js"
    sed -e 's#resource:///org/gnome/shell/ui/main.js#./stub-main.js#' \
        -e 's#resource:///org/gnome/shell/extensions/extension.js#./stub-extension.js#' \
        -e 's#resource:///org/gnome/shell/misc/systemActions.js#./stub-systemActions.js#' \
        -e 's#resource:///org/gnome/shell/ui/quickSettings.js#./stub-quickSettings.js#' \
        "$EXT_DIR/extension.js" >"$STUB/extension.js"
    if HOME="$WORK/ghome" \
        XDG_CONFIG_HOME="$WORK/ghome/.config" \
        XDG_CACHE_HOME="$WORK/ghome/.cache" \
        GSETTINGS_BACKEND=keyfile \
        gjs -m "$STUB/run-extension.js" >"$WORK/gjs.out" 2>&1; then
        pass "extension loads, toggles the key and follows external changes"
    else
        bad "extension stub run failed: $(tail -5 "$WORK/gjs.out" | tr '\n' ' ')"
    fi
else
    pass "gjs or the touchscreen schema is unavailable; extension stub run skipped"
fi

summary "test-autorotate-toggle"
