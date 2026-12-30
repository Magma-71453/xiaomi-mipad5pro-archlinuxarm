#!/usr/bin/env bash
# Charging-control service and UI wiring.
#
# The backend is exercised twice: once through its CLI with a fake debugfs
# tree, and once as a real D-Bus service on a private bus.  The app is a GTK4
# window; its static wiring is checked here and the real window is verified on
# the device.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"

PKG_DIR="$REPO/packages/local/elish-charge-control"
PKGBUILD="$PKG_DIR/PKGBUILD"
BACKEND="$PKG_DIR/elish-charge-control"
APP="$PKG_DIR/elish-charge-control-app"
UNIT="$PKG_DIR/elish-charge-control.service"
POLICY="$PKG_DIR/org.elish.ChargeControl.conf"
DESKTOP="$PKG_DIR/org.elish.ChargingControl.desktop"
CONFIG="$PKG_DIR/elish-charge-control.conf"
WORK=$(mktemp -d)
BUS_PID=""
SERVICE_PID=""
cleanup() {
    if [ -n "$SERVICE_PID" ]; then kill "$SERVICE_PID" 2>/dev/null || true; fi
    if [ -n "$BUS_PID" ]; then kill "$BUS_PID" 2>/dev/null || true; fi
    rm -rf "$WORK"
}
trap cleanup EXIT

emit "test-charge-control: files, modes and service wiring"
for path in "$BACKEND" "$APP" "$UNIT" "$POLICY" "$DESKTOP" "$CONFIG"; do
    if [ -f "$path" ]; then pass "present: $path"; else bad "missing: $path"; fi
done
assert_eq "backend is executable" "755" "$(stat -c %a "$BACKEND")"
assert_eq "app is executable" "755" "$(stat -c %a "$APP")"
assert_eq "service unit is 0644" "644" "$(stat -c %a "$UNIT")"
assert_eq "D-Bus policy is 0644" "644" "$(stat -c %a "$POLICY")"
assert_eq "desktop entry is 0644" "644" "$(stat -c %a "$DESKTOP")"
assert_eq "shipped config is 0644" "644" "$(stat -c %a "$CONFIG")"

emit "test-charge-control: standalone [elish] package and build wiring"
assert_contains "package name is elish-charge-control" "pkgname=elish-charge-control" "$PKGBUILD"
assert_contains "package targets aarch64" "arch=('aarch64')" "$PKGBUILD"
assert_contains "package depends on python" "'python'" "$PKGBUILD"
assert_contains "package depends on python-gobject" "'python-gobject'" "$PKGBUILD"
assert_contains "package depends on glib2" "'glib2'" "$PKGBUILD"
assert_contains "package depends on GTK4" "'gtk4'" "$PKGBUILD"
assert_contains "package depends on libadwaita" "'libadwaita'" "$PKGBUILD"
assert_contains "backend uses portable GLib signal sources" "GLib.unix_signal_add(" "$BACKEND"
assert_not_contains "backend avoids version-specific GLibUnix signals" "GLibUnix" "$BACKEND"
assert_contains "package keeps the config as a backup file" "backup=('etc/elish-charge-control.conf')" "$PKGBUILD"
if (cd "$PKG_DIR" && bash -c 'set -e; . ./PKGBUILD; [ "${#source[@]}" -eq "${#sha256sums[@]}" ]; for i in "${!source[@]}"; do printf "%s  %s\n" "${sha256sums[$i]}" "${source[$i]}" | sha256sum -c --status -; done'); then
    pass "PKGBUILD source list matches the checked-in payload checksums"
else
    bad "PKGBUILD source/sha256sums do not match the checked-in payload"
fi
for install_line in \
    'install -Dm755 "$srcdir/elish-charge-control" "$pkgdir/usr/local/bin/elish-charge-control"' \
    'install -Dm755 "$srcdir/elish-charge-control-app" "$pkgdir/usr/local/bin/elish-charge-control-app"' \
    'install -Dm644 "$srcdir/elish-charge-control.service" "$pkgdir/etc/systemd/system/elish-charge-control.service"' \
    'install -Dm644 "$srcdir/org.elish.ChargeControl.conf" "$pkgdir/etc/dbus-1/system.d/org.elish.ChargeControl.conf"' \
    'install -Dm644 "$srcdir/org.elish.ChargingControl.desktop" "$pkgdir/usr/share/applications/org.elish.ChargingControl.desktop"' \
    'install -Dm644 "$srcdir/elish-charge-control.conf" "$pkgdir/etc/elish-charge-control.conf"'; do
    assert_contains "package installs $install_line" "$install_line" "$PKGBUILD"
done
[ ! -e "$PKG_DIR/.opt-in" ] && pass "package is built by default (no .opt-in)" \
    || bad "elish-charge-control carries .opt-in but must be in the default repository"
[ ! -e "$REPO/configs/rootfs/usr/local/bin/elish-charge-control" ] \
    && pass "charge-control is no longer a rootfs overlay script" \
    || bad "charge-control is still duplicated in the rootfs overlay"
assert_contains "default local package build includes elish-charge-control" \
    "pkgs=(libssc iio-sensor-proxy libgtop elish-charge-control" "$REPO/scripts/build-local-pkgs.sh"
assert_contains "rootfs verifies the elish-charge-control package inventory" \
    "for pkg in libssc iio-sensor-proxy libgtop elish-charge-control" "$REPO/scripts/build-rootfs.sh"
assert_contains "publish workflow builds elish-charge-control" \
    "bash scripts/build-local-pkgs.sh libssc iio-sensor-proxy libgtop elish-charge-control" "$REPO/.github/workflows/publish-pacman.yml"
assert_contains "publish workflow reuses elish-charge-control" \
    "verify_and_reuse local-pkgs libssc iio-sensor-proxy libgtop elish-charge-control" "$REPO/.github/workflows/publish-pacman.yml"
assert_contains "publish workflow expects twenty-three repository packages" \
    '${#repo_pkgs[@]}" -eq 23' "$REPO/.github/workflows/publish-pacman.yml"
assert_contains "full-image workflow builds elish-charge-control" \
    "bash scripts/build-local-pkgs.sh libssc iio-sensor-proxy libgtop elish-charge-control" "$REPO/.github/workflows/build-full-image.yml"

assert_contains "service is a D-Bus system service" "Type=dbus" "$UNIT"
assert_contains "service owns the charge-control bus name" "BusName=org.elish.ChargeControl" "$UNIT"
assert_contains "service starts the backend" "ExecStart=/usr/local/bin/elish-charge-control" "$UNIT"
assert_contains "service reload sends SIGHUP" "ExecReload=/usr/bin/kill -HUP \$MAINPID" "$UNIT"
assert_contains "service waits for debugfs" "sys-kernel-debug.mount" "$UNIT"
assert_contains "service is enabled by the rootfs build" "elish-charge-control.service" "$REPO/scripts/build-rootfs.sh"
assert_contains "D-Bus policy lets root own the name" '<allow own="org.elish.ChargeControl"/>' "$POLICY"
assert_contains "D-Bus policy lets local clients call the service" '<allow send_destination="org.elish.ChargeControl"/>' "$POLICY"
assert_contains "desktop entry launches the app" "Exec=/usr/local/bin/elish-charge-control-app" "$DESKTOP"
assert_contains "desktop entry names the app" "Name=Charging Control" "$DESKTOP"
assert_contains "desktop entry has a Chinese name" "Name[zh_CN]=充电控制" "$DESKTOP"
assert_contains "desktop entry has a Chinese comment" "Comment[zh_CN]=" "$DESKTOP"
assert_contains "desktop entry has an icon" "Icon=battery-good-charging-symbolic" "$DESKTOP"

emit "test-charge-control: UI feature wiring"
assert_contains "UI offers exactly 50/80/90 limits" "LIMITS = (50, 80, 90)" "$APP"
assert_contains "UI has a localized Apply button" 'Gtk.Button(label=tr("Apply"))' "$APP"
assert_contains "Apply button sits top-right in the header" "pack_end(self.apply_button)" "$APP"
assert_contains "UI has the enable switch" "Enable charging control" "$APP"
assert_contains "UI has the pause switch" "Pause charging" "$APP"
assert_contains "UI has the charge limit row" "Charge limit" "$APP"
assert_contains "UI has Chinese translations" '"Apply": "应用"' "$APP"
assert_contains "UI follows the Chinese locale" 'startswith("zh")' "$APP"
assert_contains "UI accepts an explicit language override" 'ELISH_CHARGE_CONTROL_LANG' "$APP"
assert_contains "UI calls the system service Apply method" 'GLib.Variant("(bbu)"' "$APP"
assert_contains "UI reads status through the system service" '"GetStatus"' "$APP"
assert_contains "UI maps the D-Bus KernelAvailable key" '"KernelAvailable"' "$APP"
assert_contains "UI maps the D-Bus BatteryStatus key" '"BatteryStatus"' "$APP"
assert_contains "UI maps the D-Bus bypass keys" '"BypassIcl"' "$APP"
assert_contains "backend accepts only 50/80/90 limits" "ALLOWED_LIMITS = (50, 80, 90)" "$BACKEND"
assert_contains "backend drives the kernel limit control" '"charge_limit"' "$BACKEND"
assert_contains "backend drives the kernel pause control" '"charge_paused"' "$BACKEND"
assert_contains "backend reports the kernel hold state" '"charge_hold"' "$BACKEND"
assert_contains "backend reports the simulated bypass state" '"charge_bypass"' "$BACKEND"

emit "test-charge-control: CLI applies limits and pause to a fake debugfs"
DBG="$WORK/debugfs"
PS="$WORK/power_supply"
mkdir -p "$DBG" "$PS/battery"
printf '0\n' > "$DBG/charge_limit"
printf '0\n' > "$DBG/charge_paused"
printf '2\n' > "$DBG/charge_hold"
printf '1\n' > "$DBG/charge_bypass"
printf '900000\n' > "$DBG/bypass_icl"
printf '67\n' > "$PS/battery/capacity"
printf 'Charging\n' > "$PS/battery/status"
CFG="$WORK/charge.conf"
printf 'enabled=true\npaused=true\nlimit=80\n' > "$CFG"
if "$BACKEND" --config "$CFG" --debugfs "$DBG" --power-supply "$PS" --apply \
    >"$WORK/apply.out" 2>&1; then
    pass "backend --apply succeeds on a valid config"
else
    bad "backend --apply failed: $(cat "$WORK/apply.out")"
fi
assert_eq "limit is written to debugfs" "80" "$(cat "$DBG/charge_limit")"
assert_eq "pause is written to debugfs" "1" "$(cat "$DBG/charge_paused")"
if "$BACKEND" --config "$CFG" --debugfs "$DBG" --power-supply "$PS" --status \
    >"$WORK/status.json" 2>"$WORK/status.err"; then
    pass "backend --status succeeds"
else
    bad "backend --status failed: $(cat "$WORK/status.err")"
fi
if python3 - "$WORK/status.json" <<'PY'
import json, sys
status = json.load(open(sys.argv[1]))
assert status["enabled"] is True, status
assert status["paused"] is True, status
assert status["limit"] == 80, status
assert status["kernel_available"] is True, status
assert status["held"] is True, status
assert status["hold_reason"] == "limit", status
assert status["bypass"] is True, status
assert status["bypass_icl"] == 900000, status
assert status["capacity"] == 67, status
assert status["battery_status"] == "Charging", status
PY
then
    pass "status JSON reports applied config, hold state and battery"
else
    bad "status JSON did not match the fake debugfs"
fi

printf 'enabled=true\npaused=false\nlimit=60\n' > "$CFG"
if "$BACKEND" --config "$CFG" --debugfs "$DBG" --power-supply "$PS" --apply \
    >"$WORK/bad.out" 2>&1; then
    bad "backend accepted the forbidden limit 60"
else
    pass "backend rejects a limit other than 50/80/90"
fi
assert_eq "invalid config leaves the kernel limit alone" "80" "$(cat "$DBG/charge_limit")"
assert_eq "invalid config leaves the kernel pause alone" "1" "$(cat "$DBG/charge_paused")"

printf 'enabled=false\npaused=true\nlimit=90\n' > "$CFG"
"$BACKEND" --config "$CFG" --debugfs "$DBG" --power-supply "$PS" --apply >/dev/null 2>&1
assert_eq "disabled feature clears the kernel limit" "0" "$(cat "$DBG/charge_limit")"
assert_eq "disabled feature clears the kernel pause" "0" "$(cat "$DBG/charge_paused")"

emit "test-charge-control: D-Bus service methods and reload"
if command -v dbus-daemon >/dev/null 2>&1 && command -v gdbus >/dev/null 2>&1; then
    ADDR="unix:path=$WORK/bus"
    XDG_RUNTIME_DIR="$WORK" dbus-daemon --session --address="$ADDR" --fork \
        --print-pid=3 3>"$WORK/bus.pid"
    BUS_PID=$(cat "$WORK/bus.pid")
    printf 'enabled=false\npaused=false\nlimit=80\n' > "$CFG"
    DBUS_SYSTEM_BUS_ADDRESS="$ADDR" "$BACKEND" \
        --config "$CFG" --debugfs "$DBG" --power-supply "$PS" \
        >"$WORK/service.log" 2>&1 &
    SERVICE_PID=$!
    READY=0
    for _ in $(seq 1 30); do
        if grep -q "owning org.elish.ChargeControl" "$WORK/service.log" 2>/dev/null; then
            READY=1
            break
        fi
        sleep 0.1
    done
    if [ "$READY" -eq 1 ]; then
        pass "service acquires org.elish.ChargeControl on the private bus"
    else
        bad "service did not acquire the bus name: $(cat "$WORK/service.log")"
    fi
    if gdbus call --address "$ADDR" --dest org.elish.ChargeControl \
        --object-path /org/elish/ChargeControl \
        --method org.elish.ChargeControl1.Apply true true 90 >/dev/null 2>&1; then
        pass "D-Bus Apply(true, true, 90) succeeds"
    else
        bad "D-Bus Apply(true, true, 90) failed"
    fi
    assert_eq "D-Bus Apply writes charge_limit" "90" "$(cat "$DBG/charge_limit")"
    assert_eq "D-Bus Apply writes charge_paused" "1" "$(cat "$DBG/charge_paused")"
    assert_contains "D-Bus Apply persists limit=90" "limit=90" "$CFG"
    if gdbus call --address "$ADDR" --dest org.elish.ChargeControl \
        --object-path /org/elish/ChargeControl \
        --method org.elish.ChargeControl1.Apply true false 60 >/dev/null 2>&1; then
        bad "D-Bus Apply accepted limit 60"
    else
        pass "D-Bus Apply rejects an unsupported limit"
    fi
    assert_eq "rejected D-Bus Apply leaves charge_limit" "90" "$(cat "$DBG/charge_limit")"

    printf 'enabled=true\npaused=true\nlimit=50\n' > "$CFG"
    kill -HUP "$SERVICE_PID"
    for _ in $(seq 1 20); do
        [ "$(cat "$DBG/charge_limit")" = "50" ] \
            && [ "$(cat "$DBG/charge_paused")" = "1" ] && break
        sleep 0.1
    done
    assert_eq "SIGHUP reloads limit=50" "50" "$(cat "$DBG/charge_limit")"
    assert_eq "SIGHUP reloads paused=true" "1" "$(cat "$DBG/charge_paused")"

    STATUS_OUT=$(gdbus call --address "$ADDR" --dest org.elish.ChargeControl \
        --object-path /org/elish/ChargeControl \
        --method org.elish.ChargeControl1.GetStatus 2>&1)
    if printf '%s' "$STATUS_OUT" | grep -q "'Enabled': <true>" \
        && printf '%s' "$STATUS_OUT" | grep -q "'Paused': <true>" \
        && printf '%s' "$STATUS_OUT" | grep -q "'Limit': <uint32 50>" \
        && printf '%s' "$STATUS_OUT" | grep -q "'Bypass': <true>" \
        && printf '%s' "$STATUS_OUT" | grep -q "'BypassIcl': <uint32 900000>"; then
        pass "GetStatus reports the reloaded config"
    else
        bad "GetStatus did not report the reloaded config: $STATUS_OUT"
    fi

    if python3 -c 'import gi; gi.require_version("Gtk", "4.0"); gi.require_version("Adw", "1"); from gi.repository import Gtk, Adw' >/dev/null 2>&1; then
        if PYTHONDONTWRITEBYTECODE=1 DBUS_SYSTEM_BUS_ADDRESS="$ADDR" python3 - "$APP" <<'PY'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("charge_app", sys.argv[1])
spec = importlib.util.spec_from_loader(loader.name, loader)
module = importlib.util.module_from_spec(spec)
loader.exec_module(module)
status, error = module.Backend().get_status()
assert error is None, error
assert status["kernel_available"] is True, status
assert status["held"] is True, status
assert status["hold_reason"] == "limit", status
assert status["bypass"] is True, status
assert status["bypass_icl"] == 900000, status
assert status["enabled"] is True, status
assert status["paused"] is True, status
assert status["limit"] == 50, status
assert status["capacity"] == 67, status
assert status["battery_status"] == "Charging", status
PY
        then
            pass "app Backend maps D-Bus status keys and values"
        else
            bad "app Backend did not map the D-Bus status"
        fi
        for lang in en zh; do
            if env -u ELISH_CHARGE_CONTROL_LANG -u LC_ALL -u LC_MESSAGES -u LANGUAGE \
                LANG="$([ "$lang" = zh ] && printf zh_CN.UTF-8 || printf en_US.UTF-8)" \
                PYTHONDONTWRITEBYTECODE=1 python3 - "$APP" "$lang" <<'PY'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("charge_app", sys.argv[1])
spec = importlib.util.spec_from_loader(loader.name, loader)
module = importlib.util.module_from_spec(spec)
loader.exec_module(module)
lang = sys.argv[2]
if lang == "zh":
    assert module.LANGUAGE == "zh", module.LANGUAGE
    assert module.tr("Apply") == "应用", module.tr("Apply")
    assert module.tr("Pause charging") == "暂停充电", module.tr("Pause charging")
    assert module.tr("Charge limit reached") == "已达充电上限"
    assert module.tr("Bypass") == "旁路供电"
else:
    assert module.LANGUAGE == "en", module.LANGUAGE
    assert module.tr("Apply") == "Apply", module.tr("Apply")
    assert module.tr("Pause charging") == "Pause charging"
    assert module.tr("Charge limit reached") == "Charge limit reached"
    assert module.tr("Bypass") == "Bypass"
PY
            then
                pass "app UI translations follow LANG=$lang"
            else
                bad "app UI translation check failed for $lang"
            fi
        done
    else
        pass "GTK/Adw GI unavailable; app Backend live check skipped"
    fi

    kill -TERM "$SERVICE_PID"
    for _ in $(seq 1 20); do
        kill -0 "$SERVICE_PID" 2>/dev/null || break
        sleep 0.1
    done
    SERVICE_PID=""
    assert_eq "clean service stop restores default limit" "0" "$(cat "$DBG/charge_limit")"
    assert_eq "clean service stop restores default pause" "0" "$(cat "$DBG/charge_paused")"
    kill "$BUS_PID" 2>/dev/null || true
    BUS_PID=""
else
    pass "dbus-daemon/gdbus unavailable; D-Bus integration check skipped"
fi

summary "test-charge-control"
