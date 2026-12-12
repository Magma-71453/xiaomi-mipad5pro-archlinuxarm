# Optional Waydroid setup and multi-touch fix

> [!NOTE]
> The released Arch Linux GNOME image does **not** ship Waydroid (see
> [AGENTS.md](../AGENTS.md)). This document is for users who install Waydroid
> themselves on the Xiaomi Mi Pad 5 Pro (`xiaomi-elish`); it records a
> device-verified multi-touch fix and the commands to check it. The helper is
> `scripts/setup-waydroid-touch.sh`, run manually — it is never part of the image.

## 1. Symptom and root cause

Running games built on engines such as Unity 2022.3 inside the Waydroid container
(observed with `com.miHoYo.Planet`) can produce:

- one-finger dragging works, but as soon as a second finger touches the screen
  (for example left stick plus camera drag) the character stutters back and forth,
  the camera stops turning, or the character runs forward on its own;
- the "Pointer Location" overlay looks normal with no touch dropouts, yet the
  in-game multi-touch logic is wrong.

Causes:

1. **A virtual external stylus pollutes `wayland_touch`.** Waydroid creates the
   virtual input FIFO `/dev/input/wl_tablet_events` (device name `wayland_tablet`,
   type `EXTERNAL_STYLUS`). Android's `InputReader` (`TouchInputMapper`) then sets
   `ExternalStylusConnected` to `true` and merges the touchscreen's `Sources` into
   `0xD002` (`TOUCHSCREEN | STYLUS | BLUETOOTH_STYLUS`).
2. **Unity's InputSystem sees a single-point `Pen`.** Every finger `MotionEvent`
   then carries `SOURCE_STYLUS (0x4002)`, so the InputSystem injects a `Pen` event
   locked to pointer index 0 (`getX(0), getY(0)`) alongside the real multi-touch
   events, and the two fight each other.
3. **Missing `jazzhand` feature declaration.** Waydroid does not declare
   `android.hardware.touchscreen.multitouch.jazzhand`, so some applications fall
   back to a reduced touch mode.

## 2. Persistent fix (Waydroid overlay)

The repository provides [scripts/setup-waydroid-touch.sh](../scripts/setup-waydroid-touch.sh),
which writes two static overlay files (mode `0644`, `root:root`), modifies no
binary or framework library, and **keeps `/dev/input/wl_keyboard_events` untouched**:

| Overlay path | Effect |
|---|---|
| `/var/lib/waydroid/overlay/system/etc/init/elish-waydroid-touch.rc` | removes `/dev/input/wl_tablet_events` after `sys.boot_completed=1`, releasing the `EXTERNAL_STYLUS` binding |
| `/var/lib/waydroid/overlay/vendor/etc/permissions/android.hardware.touchscreen.multitouch.jazzhand.xml` | declares `touchscreen`, `multitouch`, `multitouch.distinct`, `multitouch.jazzhand` |

### Install and revert

Run on the device, in a terminal of an already installed and initialised Waydroid
(from the repository root, or after copying the script):

```sh
# 1. preview paths and contents (dry-run by default, writes nothing)
bash scripts/setup-waydroid-touch.sh --dry-run

# 2. write the overlay (needs root for /var/lib/waydroid/overlay)
sudo bash scripts/setup-waydroid-touch.sh --apply

# 3. confirm both files exist with the expected content (expect two OK lines)
bash scripts/setup-waydroid-touch.sh --status

# 4. restart Waydroid so the overlay takes effect
waydroid session stop
sudo systemctl restart waydroid-container
```

To undo, remove the two managed files and restart the container:

```sh
sudo bash scripts/setup-waydroid-touch.sh --revert
waydroid session stop
sudo systemctl restart waydroid-container
```

### One-shot check without writing anything

To confirm the root cause before touching the overlay, remove the node once inside
the running container (it returns after a restart):

```sh
sudo waydroid shell -- rm -f /dev/input/wl_tablet_events
```

## 3. Device-side verification

After restarting the session, on the device:

```sh
sudo waydroid shell -- dumpsys input | grep -E 'wayland_touch|Sources:|ExternalStylusConnected'
sudo waydroid shell -- pm list features | grep -i touch
```

Expected (verified on the elish device after restarting Waydroid):

- `wayland_touch` `Sources:` contains only `TOUCHSCREEN`, with no `STYLUS` or
  `BLUETOOTH_STYLUS`;
- `ExternalStylusConnected: false`;
- `pm list features` includes `feature:android.hardware.touchscreen.multitouch.jazzhand`;
- two-finger and multi-finger input (stick plus camera drag) is stable.

### About the virtual keyboard device `wl_keyboard_events`

The script keeps `/dev/input/wl_keyboard_events`, so host and external keyboards
keep working. Because Android then sees a physical keyboard, the on-screen keyboard
may stay hidden; open **Settings → System → Languages & input → Physical keyboard**
inside Waydroid and enable **Show virtual keyboard** if you need it.
