#!/usr/bin/env bash
# Host regression for elish-os-switch and its hardware watchdog reset helper.
# Uses a mock QBOOTCTL and SYSTEMD_RUN so no real block device or reboot occurs.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"

BIN_DIR="$REPO/configs/rootfs/usr/local/bin"
CLI="$BIN_DIR/elish-os-switch"
WDT="$BIN_DIR/elish-wdt-reset"
APP="$BIN_DIR/elish-os-switch-app"
DESKTOP="$REPO/configs/rootfs/usr/share/applications/org.elish.OsSwitcher.desktop"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

emit "test-os-switch: file modes and entry-point smoke tests"
for f in "$CLI" "$WDT" "$APP"; do
    if [ -f "$f" ]; then pass "present: $f"; else bad "missing: $f"; fi
    assert_eq "$(basename "$f") is executable 0755" "755" "$(stat -c %a "$f")"
done
assert_eq "desktop entry 0644" "644" "$(stat -c %a "$DESKTOP")"
assert_contains "desktop Exec points to GUI" "Exec=/usr/local/bin/elish-os-switch-app" "$DESKTOP"

for f in "$CLI" "$WDT" "$APP"; do
    if PYTHONPYCACHEPREFIX="$WORK/pycache" python3 -m py_compile "$f"; then pass "py_compile $(basename "$f")"; else bad "py_compile $(basename "$f")"; fi
    if python3 "$f" --help >/dev/null 2>&1; then pass "--help $(basename "$f")"; else bad "--help $(basename "$f")"; fi
done
assert_not_contains "GUI uses portable GLib signals (no GLibUnix)" "GLibUnix" "$APP"
assert_contains "GUI uses portable GLib signals" "GLib.unix_signal_add(" "$APP"

# Build a stateful mock qbootctl that records every call to calls.log and
# keeps active slot in state/active.
MOCK_Q="$WORK/qbootctl"
CALLS="$WORK/calls.log"
mkdir -p "$WORK/state"
printf '_b\n' > "$WORK/state/active"
cat > "$MOCK_Q" <<'MOCK'
#!/usr/bin/env bash
set -u
echo "$*" >> "$CALLS"
st="$STATE_DIR/active"
cur=$(cat "$STATE_DIR/current" 2>/dev/null || printf '_b\n')
active=$(cat "$st")
case "${1:-}" in
    -c) printf 'Current slot: %s\n' "$cur" ;;
    -a) printf 'Active slot: %s\n' "$active" ;;
    -b) n="$2"
        if [ "${UNBOOTABLE_SLOT:-none}" = "$n" ]; then
            printf 'SLOT _x: is not marked bootable\n'
        else
            printf 'SLOT _x: is marked bootable\n'
        fi ;;
    -n) printf 'SLOT _x: is marked successful\n' ;;
    -s) n="$2"
        [ "$n" = "0" ] && printf '_a\n' > "$st" || printf '_b\n' > "$st"
        printf 'SLOT %s: Set as active slot\n' "$n" ;;
    -m) printf 'marked successful\n' ;;
esac
# Simulate silent failure of slot write for readback-gate testing.
if [ "${1:-}" = "-s" ] && [ "${BROKEN_WRITE:-0}" = "1" ]; then
    printf '_b\n' > "$st"
fi
# Warnings like real qbootctl must not confuse parser.
echo "Couldn't find cmdline arg: 'slot_suffix'" >&2
MOCK
chmod +x "$MOCK_Q"
# Fix mock helper to reference CALLS/STATE_DIR passed via env.
sed -i 's|"\$CALLS"|"$MOCK_CALLS"|g; s|\$STATE_DIR|"$MOCK_STATE_DIR"|g' "$MOCK_Q"

MOCK_RUN="$WORK/systemd-run-mock"
cat > "$MOCK_RUN" <<'MOCKR'
#!/usr/bin/env bash
echo "$*" >> "$MOCK_RUN_CALLS"
exit 0
MOCKR
chmod +x "$MOCK_RUN"

export QBOOTCTL="$MOCK_Q" ELISH_WDT_RESET="/usr/local/bin/elish-wdt-reset"
export SYSTEMD_RUN="$MOCK_RUN" SYSTEMCTL="systemctl-should-not-be-called"
export MOCK_CALLS="$CALLS" MOCK_RUN_CALLS="$WORK/run.log" MOCK_STATE_DIR="$WORK/state"
export CALLS

emit "test-os-switch: status parsing and JSON"
out=$(python3 "$CLI" status --json 2>"$WORK/err.txt")
rc=$?
assert_eq "status --json rc" "0" "$rc"
printf '%s\n' "$out" > "$WORK/out.json"; assert_contains "status active slot _b" '"active": "_b"' "$WORK/out.json"
printf '%s\n' "$out" > "$WORK/out.json"; assert_contains "stderr slot_suffix warning tolerated" '"bootable": true' "$WORK/out.json"

emit "test-os-switch: --dry-run never writes or reboots"
printf '_b\n' > "$WORK/state/active"
: > "$CALLS"; : > "$MOCK_RUN_CALLS"
python3 "$CLI" android --dry-run --method watchdog >/dev/null 2>&1
assert_eq "dry-run rc" "0" "$?"
assert_eq "dry-run active unchanged" "_b" "$(cat "$WORK/state/active")"
assert_not_contains "dry-run did not call -s" "-s 0" "$CALLS"
if [ ! -s "$MOCK_RUN_CALLS" ]; then pass "dry-run did not schedule systemd-run"; else bad "dry-run scheduled systemd-run"; fi

emit "test-os-switch: --no-reboot switches slot and verifies readback"
printf '_b\n' > "$WORK/state/active"; : > "$CALLS"; : > "$MOCK_RUN_CALLS"
# Use root path when running on host with sudo or skip euid check via direct user helper?
# Non-root test environment: run euid gate check then test root path via python import override.
python3 - <<'PY' "$CLI"
import importlib.util, importlib.machinery, sys
loader = importlib.machinery.SourceFileLoader("os_switch", sys.argv[1])
spec = importlib.util.spec_from_loader("os_switch", loader)
m = importlib.util.module_from_spec(spec)
loader.exec_module(m)
m.os.geteuid = lambda: 0
rc = m.do_switch("android", no_reboot=True)
assert rc == 0, rc
assert m.parse_slot(m.run_qbootctl("-a"), "Active slot") == "_a"
PY
assert_eq "after android --no-reboot active is _a" "_a" "$(cat "$WORK/state/active")"
assert_not_contains "no reboot scheduled for --no-reboot" "elish-os-switch-reboot" "$MOCK_RUN_CALLS"

: > "$CALLS"; : > "$MOCK_RUN_CALLS"
python3 - <<'PY' "$CLI"
import importlib.util, importlib.machinery, sys
loader = importlib.machinery.SourceFileLoader("os_switch", sys.argv[1])
spec = importlib.util.spec_from_loader("os_switch", loader)
m = importlib.util.module_from_spec(spec)
loader.exec_module(m)
m.os.geteuid = lambda: 0
rc = m.do_switch("linux", no_reboot=True)
assert rc == 0, rc
PY
assert_eq "after linux --no-reboot active is _b" "_b" "$(cat "$WORK/state/active")"

emit "test-os-switch: full watchdog switch schedules hardware reset"
printf '_b\n' > "$WORK/state/active"; : > "$MOCK_RUN_CALLS"
python3 - <<'PY' "$CLI"
import importlib.util, importlib.machinery, sys
loader = importlib.machinery.SourceFileLoader("os_switch", sys.argv[1])
spec = importlib.util.spec_from_loader("os_switch", loader)
m = importlib.util.module_from_spec(spec)
loader.exec_module(m)
m.os.geteuid = lambda: 0
rc = m.do_switch("android", method="watchdog")
assert rc == 0, rc
PY
assert_contains "watchdog reset unit scheduled" "elish-os-switch-reboot" "$MOCK_RUN_CALLS"
assert_contains "watchdog helper invoked in unit command" "elish-wdt-reset" "$MOCK_RUN_CALLS"

emit "test-os-switch: safety gates refuse unbootable target and bad readback"
printf '_b\n' > "$WORK/state/active"; : > "$CALLS"; : > "$MOCK_RUN_CALLS"
UNBOOTABLE_SLOT=0 BROKEN_WRITE=0 python3 - <<'PY' "$CLI"
import importlib.util, importlib.machinery, sys, os
loader = importlib.machinery.SourceFileLoader("os_switch", sys.argv[1])
spec = importlib.util.spec_from_loader("os_switch", loader)
m = importlib.util.module_from_spec(spec)
loader.exec_module(m)
m.os.geteuid = lambda: 0
rc = m.do_switch("android", method="watchdog")
assert rc == 3, rc
PY
assert_eq "refused unbootable switch leaves active _b" "_b" "$(cat "$WORK/state/active")"
assert_eq "refused unbootable switch did not schedule reset" "0" "$(wc -l < "$MOCK_RUN_CALLS")"

BROKEN_WRITE=1 python3 - <<'PY' "$CLI"
import importlib.util, importlib.machinery, sys
loader = importlib.machinery.SourceFileLoader("os_switch", sys.argv[1])
spec = importlib.util.spec_from_loader("os_switch", loader)
m = importlib.util.module_from_spec(spec)
loader.exec_module(m)
m.os.geteuid = lambda: 0
rc = m.do_switch("android", method="watchdog")
assert rc == 4, rc
PY
assert_eq "readback mismatch did not schedule reset" "0" "$(wc -l < "$MOCK_RUN_CALLS")"

emit "test-os-switch: elish-wdt-reset dry-run register plan"
wout=$(python3 "$WDT" --dry-run --phys 0x17c10000 2>&1)
assert_eq "elish-wdt-reset dry-run rc" "0" "$?"
printf '%s\n' "$wout" > "$WORK/wout.assert"; assert_contains "MMIO base printed" "MMIO base=0x17c10000" "$WORK/wout.assert"
printf '%s\n' "$wout" > "$WORK/wout.assert"; assert_contains "WDT_EN register present" "WDT_EN" "$WORK/wout.assert"
printf '%s\n' "$wout" > "$WORK/wout.assert"; assert_contains "dry-run explicit" "dry-run, hardware untouched" "$WORK/wout.assert"

summary "test-os-switch"
