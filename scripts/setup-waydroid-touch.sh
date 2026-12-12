#!/usr/bin/env bash
# Optional helper for users who install Waydroid themselves on xiaomi-elish.
# Installs (or checks/reverts) two pure-config Waydroid overlay files so Android
# InputReader does not fuse SOURCE_STYLUS onto wayland_touch (which breaks
# Unity InputSystem multi-touch) and advertises jazzhand multi-touch support.
#
# Does NOT touch /dev/input/wl_keyboard_events (kept at Waydroid default).
# Does NOT install Waydroid or modify the base OS image.
set -euo pipefail

MODE="dry-run"
OVERLAY_DIR="/var/lib/waydroid/overlay"

usage() {
    cat <<'EOF'
Usage: setup-waydroid-touch.sh [--dry-run | --apply | --status | --revert] [--overlay-dir DIR]

Manage the optional Waydroid multi-touch overlay fix for xiaomi-elish:
  1. <overlay>/system/etc/init/elish-waydroid-touch.rc
     Removes /dev/input/wl_tablet_events after sys.boot_completed=1 so Android
     InputReader stops setting ExternalStylusConnected=true / SOURCE_STYLUS on
     wayland_touch (fixing Unity InputSystem multi-touch conflicts).
  2. <overlay>/vendor/etc/permissions/android.hardware.touchscreen.multitouch.jazzhand.xml
     Declares android.hardware.touchscreen.multitouch.jazzhand feature support.

Options:
  --dry-run          Print target paths and file contents without writing (default).
  --apply            Install both overlay files (0644; requires root for /var/lib/waydroid).
  --status           Verify both overlay files exist and match expected content.
  --revert           Remove only the two overlay files managed by this script.
  --overlay-dir DIR  Override Waydroid overlay root (default: /var/lib/waydroid/overlay).
  -h, --help         Show this help and exit.

Note: /dev/input/wl_keyboard_events is intentionally left untouched.
After --apply or --revert, restart Waydroid for overlay changes to take effect:
  waydroid session stop && sudo systemctl restart waydroid-container
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --dry-run) MODE="dry-run"; shift ;;
        --apply)   MODE="apply"; shift ;;
        --status)  MODE="status"; shift ;;
        --revert)  MODE="revert"; shift ;;
        --overlay-dir)
            [ "$#" -ge 2 ] || { echo "ERROR: --overlay-dir requires an argument" >&2; exit 2; }
            OVERLAY_DIR="$2"
            shift 2
            ;;
        -h|--help) usage; exit 0 ;;
        *)
            echo "ERROR: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

[ -n "$OVERLAY_DIR" ] || { echo "ERROR: --overlay-dir cannot be empty" >&2; exit 2; }

INIT_RC="$OVERLAY_DIR/system/etc/init/elish-waydroid-touch.rc"
PERM_XML="$OVERLAY_DIR/vendor/etc/permissions/android.hardware.touchscreen.multitouch.jazzhand.xml"

emit_init_rc() {
    cat <<'EOF'
# Remove Waydroid's virtual external stylus FIFO after boot so InputReader
# does not fuse SOURCE_STYLUS onto wayland_touch (breaks Unity InputSystem multitouch).
# Keep /dev/input/wl_keyboard_events intact (default keyboard behavior).
on property:sys.boot_completed=1
    rm /dev/input/wl_tablet_events
EOF
}

emit_perm_xml() {
    cat <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<permissions>
    <feature name="android.hardware.touchscreen" />
    <feature name="android.hardware.touchscreen.multitouch" />
    <feature name="android.hardware.touchscreen.multitouch.distinct" />
    <feature name="android.hardware.touchscreen.multitouch.jazzhand" />
</permissions>
EOF
}

check_writable_parent() {
    local target=$1 dir
    dir=$(dirname "$target")
    while [ ! -e "$dir" ] && [ "$dir" != "/" ] && [ "$dir" != "." ]; do
        dir=$(dirname "$dir")
    done
    if [ ! -w "$dir" ]; then
        echo "ERROR: no write permission for $target (nearest existing dir: $dir)." >&2
        echo "Hint: run with sudo on the device, e.g.:" >&2
        echo "  sudo bash $0 --$MODE" >&2
        exit 1
    fi
}

install_managed_file() {
    local dest=$1 emitter=$2 tmp
    check_writable_parent "$dest"
    mkdir -p "$(dirname "$dest")"
    tmp=$(mktemp)
    "$emitter" > "$tmp"
    install -m 0644 "$tmp" "$dest"
    rm -f "$tmp"
    if [ "$(id -u)" -eq 0 ]; then
        chown 0:0 "$dest"
    fi
    printf '  installed %s (0644)\n' "$dest"
}

check_managed_file() {
    local dest=$1 emitter=$2 tmp rc=0
    if [ ! -f "$dest" ]; then
        printf '  MISSING  %s\n' "$dest"
        return 1
    fi
    tmp=$(mktemp)
    "$emitter" > "$tmp"
    if cmp -s "$tmp" "$dest"; then
        printf '  OK       %s (mode %s)\n' "$dest" "$(stat -c %a "$dest")"
    else
        printf '  DRIFTED  %s (content differs from expected)\n' "$dest"
        rc=1
    fi
    rm -f "$tmp"
    return "$rc"
}

case "$MODE" in
    dry-run)
        printf '[dry-run] Waydroid overlay dir: %s\n\n' "$OVERLAY_DIR"
        printf -- '--- %s (0644) ---\n' "$INIT_RC"
        emit_init_rc
        printf -- '\n--- %s (0644) ---\n' "$PERM_XML"
        emit_perm_xml
        printf '\n[dry-run] No files written. Re-run with --apply (and sudo if targeting /var/lib/waydroid) to install.\n'
        ;;
    apply)
        printf '[apply] Installing Waydroid multi-touch overlay into %s\n' "$OVERLAY_DIR"
        install_managed_file "$INIT_RC" emit_init_rc
        install_managed_file "$PERM_XML" emit_perm_xml
        cat <<'EOF'

Next steps on the device:
  1. Restart Waydroid so the overlay is mounted:
       waydroid session stop
       sudo systemctl restart waydroid-container
  2. Start Waydroid, then verify inside the running container:
       sudo waydroid shell -- dumpsys input | grep -E 'wayland_touch|Sources:|ExternalStylusConnected'
       sudo waydroid shell -- pm list features | grep -i touch
     Expected: wayland_touch has Sources=TOUCHSCREEN (no STYLUS), ExternalStylusConnected: false,
     and feature:android.hardware.touchscreen.multitouch.jazzhand is listed.
EOF
        ;;
    status)
        printf '[status] Checking Waydroid multi-touch overlay in %s\n' "$OVERLAY_DIR"
        rc=0
        check_managed_file "$INIT_RC" emit_init_rc || rc=1
        check_managed_file "$PERM_XML" emit_perm_xml || rc=1
        exit "$rc"
        ;;
    revert)
        printf '[revert] Removing managed Waydroid multi-touch overlay files from %s\n' "$OVERLAY_DIR"
        for f in "$INIT_RC" "$PERM_XML"; do
            if [ -e "$f" ]; then
                check_writable_parent "$f"
                rm -f "$f"
                printf '  removed  %s\n' "$f"
            else
                printf '  absent   %s\n' "$f"
            fi
        done
        printf '\nRestart Waydroid for removal to take effect:\n  waydroid session stop && sudo systemctl restart waydroid-container\n'
        ;;
esac
