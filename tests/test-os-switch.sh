#!/usr/bin/env bash
# Offline regression tests for elish-os-switch and related daily UX payload.
#
# Uses QBOOTCTL, ELISH_WDT_RESET and SYSTEMD_RUN pointing to temporary fake scripts.
# Never invokes real qbootctl, never writes slots and never reboots or triggers the
# watchdog. Safe to run unprivileged (root behaviour is simulated by overriding
# os.geteuid in a test-only Python launcher for non-dry-run unit cases).
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"

TWEAKS="$REPO/packages/local/elish-system-tweaks"
SWITCH_PY="$TWEAKS/elish-os-switch"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/elish-os-switch-test.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT
FAKE="$WORK/state"
mkdir -p "$FAKE"

emit "test-os-switch: script syntax and packaged payload consistency"
for f in elish-hotspot elish-usb-net elish-smb elish-torch elish-refresh-rate elish-turbo-charge; do
    if bash -n "$TWEAKS/$f"; then pass "bash -n $f"; else bad "bash -n $f failed"; fi
done
for f in elish-wifi-recovery elish-safe-airplane elish-charge-state-export elish-powerkey-screen \
         elish-powerprofiles elish-os-switch elish-os-switch-app elish-wdt-reset \
         elish-touch-ssd-drag elish-merge-extensions; do
    if PYTHONPYCACHEPREFIX="$WORK/pycache" python3 -m py_compile "$TWEAKS/$f"; then
        pass "py_compile $f"
    else
        bad "py_compile $f failed"
    fi
done

# quick-tiles.json UUIDs and schema override defaults must match packaged extensions
if python3 -B - "$TWEAKS" <<'PY'
import ast, json, pathlib, re, sys
d = pathlib.Path(sys.argv[1])
tiles = json.loads((d / "quick-tiles.json").read_text(encoding="utf-8"))
assert len(tiles) == 5, tiles
pk = (d / "PKGBUILD").read_text(encoding="utf-8")
uuids = {t["uuid"] for t in tiles}
for u in uuids:
    assert f"/usr/share/gnome-shell/extensions/{u}/extension.js" in pk, f"tile UUID not packaged: {u}"
ov = (d / "99-elish-shell.gschema.override").read_text(encoding="utf-8")
m = re.search(r"enabled-extensions=(\[.*\])", ov)
assert m, "enabled-extensions missing in override"
enabled = ast.literal_eval(m.group(1))
assert "elish-autorotate@elish" in enabled
for u in uuids:
    assert u in enabled, f"quick tile extension not enabled by default: {u}"
PY
then
    pass "quick-tiles.json UUIDs match packaged extensions and enabled defaults"
else
    bad "quick-tiles.json UUIDs do not match packaged/enabled extensions"
fi

for f in elish-wifi-recovery elish-safe-airplane; do
    assert_contains "$f supports dynamic ELISH_WIFI_CON override" "ELISH_WIFI_CON" "$TWEAKS/$f"
done
assert_contains "elish-hotspot uses generic default SSID Elish-Hotspot" 'SSID=${ELISH_HOTSPOT_SSID:-Elish-Hotspot}' "$TWEAKS/elish-hotspot"
assert_contains "elish-hotspot generates random PSK instead of hardcoded password" "tr -dc 'A-Za-z0-9'" "$TWEAKS/elish-hotspot"
assert_not_contains "elish-powerprofiles uses portable GLib.unix_signal_add (no GLibUnix)" "GLibUnix" "$TWEAKS/elish-powerprofiles"
assert_contains "elish-powerprofiles calls GLib.unix_signal_add" "GLib.unix_signal_add" "$TWEAKS/elish-powerprofiles"


emit "test-os-switch: PKGBUILD install completeness for desktop switcher"
if python3 -B - "$TWEAKS" <<'PY'
import pathlib, re, sys
d = pathlib.Path(sys.argv[1])
pb = (d / "PKGBUILD").read_text(encoding="utf-8")
desktop = (d / "org.elish.OsSwitcher.desktop").read_text(encoding="utf-8")
exec_line = next(l for l in desktop.splitlines() if l.startswith("Exec="))
exec_bin = exec_line.split("=", 1)[1].strip().split()[0]
assert exec_bin == "/usr/local/bin/elish-os-switch-app", exec_bin
for rel, dest in [
    ("elish-os-switch", "/usr/local/bin/elish-os-switch"),
    ("elish-os-switch-app", exec_bin),
    ("elish-wdt-reset", "/usr/local/bin/elish-wdt-reset"),
    ("elish-os-switch.svg", "/usr/share/icons/hicolor/scalable/apps/elish-os-switch.svg"),
    ("org.elish.OsSwitcher.desktop", "/usr/share/applications/org.elish.OsSwitcher.desktop"),
]:
    src_m = re.search(r"'%s'" % re.escape(rel), re.search(r"source=\(\n(.*?)\n\)", pb, re.S).group(1))
    assert src_m, f"{rel} missing from PKGBUILD source array"
    assert f'"$srcdir/{rel}" "$pkgdir{dest}"' in pb, f"{rel} missing package() install line"
assert not re.search(r"^Icon=.*-symbolic$", desktop, re.M), "launcher must use a visible non-symbolic icon"
PY
then
    pass "PKGBUILD source and package() install all OS switcher scripts, icon and desktop Exec target"
else
    bad "PKGBUILD missing OS switcher install lines (desktop Exec would be broken)"
fi

# --- fake qbootctl state machine (files under $FAKE) ---------------------------
reset_state() {
    rm -rf "$FAKE"
    mkdir -p "$FAKE"
    printf '_b\n' > "$FAKE/cur"
    printf '_b\n' > "$FAKE/active"
    printf '1\n' > "$FAKE/b0"; printf '1\n' > "$FAKE/b1"
    printf '1\n' > "$FAKE/s0"; printf '1\n' > "$FAKE/s1"
}

cat > "$WORK/qbootctl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
S=${FAKE_STATE:?}
case "${1:-}" in
    -c) echo "Current slot: $(cat "$S/cur")" ;;
    -a) echo "Active slot: $(cat "$S/active")" ;;
    -b) n=$2; if [ "$(cat "$S/b$n")" = 1 ]; then echo "Slot $n is marked bootable"; else echo "Slot $n is not marked bootable"; fi ;;
    -n) n=$2; if [ "$(cat "$S/s$n")" = 1 ]; then echo "Slot $n is marked successful"; else echo "Slot $n is not marked successful"; fi ;;
    -m) n=$2; echo 1 > "$S/s$n"; echo "-m $n" >> "$S/writes" ;;
    -s) n=$2; echo "-s $n" >> "$S/writes"
        if [ ! -f "$S/stuck" ]; then
            if [ "$n" = 0 ]; then echo '_a' > "$S/active"; else echo '_b' > "$S/active"; fi
        fi ;;
    *) echo "unexpected fake qbootctl args: $*" >&2; exit 1 ;;
esac
EOF

cat > "$WORK/systemd-run" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_STATE:?}/systemd-run.log"
# Deliberately NEVER execute the inner command: no sleep/reboot/mount/elish-wdt-reset runs.
exit 0
EOF

cat > "$WORK/elish-wdt-reset" <<'EOF'
#!/usr/bin/env bash
echo "WDT-RAN" >> "${FAKE_STATE:?}/wdt.log"
exit 0
EOF
chmod 0755 "$WORK/qbootctl" "$WORK/systemd-run" "$WORK/elish-wdt-reset"

export FAKE_STATE="$FAKE"
export QBOOTCTL="$WORK/qbootctl"
export ELISH_WDT_RESET="$WORK/elish-wdt-reset"
export SYSTEMD_RUN="$WORK/systemd-run"

# run_switch: run the real script with simulated root euid for offline unit tests
run_switch() {
    python3 -B -c '
import os, runpy, sys
os.geteuid = lambda: 0
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")
' "$SWITCH_PY" "$@"
}


# 1) status --json parsing
reset_state
status_json=$(python3 -B "$SWITCH_PY" status --json 2>"$WORK/err") && rc=0 || rc=$?
assert_eq "status --json exits 0 (unprivileged)" 0 "$rc"
if python3 -B -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["current"]=="_b" and d["active"]=="_b"; assert d["slots"]["android"]["bootable"] and d["slots"]["linux"]["successful"]' "$status_json" 2>/dev/null; then
    pass "status --json structure and slot flags parse correctly"
else
    bad "status --json malformed: $status_json"
fi

# 2) --dry-run performs zero slot writes and zero reboot calls
for target in linux android; do
    reset_state
    python3 -B "$SWITCH_PY" "$target" --dry-run >"$WORK/out" 2>&1 && rc=0 || rc=$?
    assert_eq "$target --dry-run exits 0" 0 "$rc"
    if [ ! -s "$FAKE/writes" ] && [ ! -s "$FAKE/systemd-run.log" ]; then
        pass "$target --dry-run touched neither qbootctl writes nor systemd-run"
    else
        bad "$target --dry-run performed side effects"
    fi
done

# 3) non-root non-dry-run refuses with rc=2 without writing
reset_state
python3 -B "$SWITCH_PY" android --no-reboot >"$WORK/out" 2>&1 && rc=0 || rc=$?
assert_eq "non-root switch refused with rc=2" 2 "$rc"
if [ ! -s "$FAKE/writes" ]; then pass "non-root refusal wrote nothing"; else bad "non-root refusal wrote slots"; fi

# 4) switch to Android keeps Linux success bit (already successful: no -m 1 needed)
reset_state
run_switch android --no-reboot >"$WORK/out" 2>&1 && rc=0 || rc=$?
assert_eq "android --no-reboot exits 0" 0 "$rc"
assert_eq "active slot readback is _a" "_a" "$(cat "$FAKE/active")"
assert_contains "active-slot set recorded" "-s 0" "$FAKE/writes"
assert_not_contains "Linux success already set -> no extra -m 1 needed" "-m 1" "$FAKE/writes"
if [ ! -s "$FAKE/systemd-run.log" ]; then pass "--no-reboot scheduled no reboot"; else bad "--no-reboot called systemd-run"; fi

# 4b) Linux success bit cleared: android switch sets it back to protect Linux fallback
reset_state
printf '0\n' > "$FAKE/s1"
run_switch android --no-reboot >"$WORK/out" 2>&1 && rc=0 || rc=$?
assert_eq "android switch with s1=0 exits 0" 0 "$rc"
assert_eq "Linux slot 1 marked successful again" "1" "$(cat "$FAKE/s1")"
assert_contains "-m 1 success-bit guard recorded" "-m 1" "$FAKE/writes"

# 5) unbootable target refused with rc=3, active slot untouched
reset_state
printf '0\n' > "$FAKE/b0"
run_switch android --no-reboot >"$WORK/out" 2>&1 && rc=0 || rc=$?
assert_eq "unbootable target refused with rc=3" 3 "$rc"
assert_eq "active slot unchanged on unbootable target" "_b" "$(cat "$FAKE/active")"
assert_not_contains "unbootable target refused before -s write" "-s" "$FAKE/writes"

# 6) active-slot readback mismatch refuses with rc=4 and never schedules reboot
reset_state
: > "$FAKE/stuck"
run_switch android >"$WORK/out" 2>&1 && rc=0 || rc=$?
assert_eq "active-slot readback mismatch returns rc=4" 4 "$rc"
if [ ! -s "$FAKE/systemd-run.log" ] && [ ! -s "$FAKE/wdt.log" ]; then
    pass "readback mismatch never scheduled reboot or watchdog reset"
else
    bad "readback mismatch still triggered reboot path"
fi

# 7) valid switch without --no-reboot schedules watchdog reset via fake systemd-run only
reset_state
run_switch android >"$WORK/out" 2>&1 && rc=0 || rc=$?
assert_eq "verified android switch exits 0" 0 "$rc"
assert_eq "active slot switched to _a" "_a" "$(cat "$FAKE/active")"
assert_contains "watchdog reset scheduled via SYSTEMD_RUN" "elish-wdt-reset" "$FAKE/systemd-run.log"
if [ ! -s "$FAKE/wdt.log" ]; then pass "fake watchdog binary itself never executed in test"; else bad "real/fake watchdog executed during test"; fi

summary "test-os-switch"
