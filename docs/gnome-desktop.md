# GNOME desktop and first boot

GDM on Wayland + GNOME 51.2, auto-login as `elish`. Device-confirmed: GDM active,
session on tty2, greeter accepts a login, touch keyboard works, auto-rotation
works — see [device-verification.md](device-verification.md).

| Item | Configuration | Source of truth |
|---|---|---|
| GDM | `WaylandEnable=true`, auto-login `elish` | `configs/rootfs/etc/gdm/custom.conf` |
| Default target | `graphical.target`, display-manager → GDM | `scripts/build-rootfs.sh` (`apply_systemd`) |
| OSK | `screen-keyboard-enabled=true` | `configs/rootfs/etc/dconf/db/local.d/00-elish` |
| Display scale | 166% (`1.6666666269302368`, logical `1536×960` on `2560×1600@120`) | `configs/rootfs/home/elish/.config/monitors.xml` |
| dconf | user profile + system:local, `dconf update` at build time | `configs/rootfs/etc/dconf/profile/user` |
| User | `elish`, extra groups wheel/audio/video/input/render, passwordless sudo | `scripts/build-rootfs.sh` (`apply_users`) |
| Applications | shell/session, control centre, Nautilus, portals, extension host | `configs/rootfs/packages.list` |
| Audio/sensors | PipeWire, WirePlumber, iio-sensor-proxy | same |
| Charging control | App **Charging Control** / **充电控制** + `elish-charge-control.service`: enable switch, pause (simulated bypass), 50/80/90 % limit, top-right Apply, Chinese/English UI | standalone `elish-charge-control` package in `packages/local/elish-charge-control` (published in `[elish]`; details: [power-charging.md](power-charging.md)) |

Package versions: [research/versions.md](research/versions.md). When overriding
`ELISH_USER`, also check the static `AutomaticLogin=elish`; it does not follow
automatically. Auto-login is not a lock-screen security policy — manage
credentials on first boot.

## Confirm the desktop works

Run these inside the `elish` GNOME session; the root dconf database is not a
substitute for a user session.

```sh
systemctl status gdm --no-pager
loginctl list-sessions
gsettings get org.gnome.desktop.a11y.applications screen-keyboard-enabled   # expect true
gdctl show                                                                 # expect Scale: 1.6666666269302368 (166%, fractional scaling built into GNOME 51.2)
```

| Scenario | Pass criterion |
|---|---|
| Cold boot | straight into `elish`, Wayland session, no crash loop |
| OSK | appears on touch focus, keys actually type, focus changes are correct |
| Rotation | all four orientations track the device, touch follows |
| Portals | file chooser and authorisation dialogs are interactive |

## Auto-rotation

Accelerometer samples reach user space through libssc;
`elish-autorotate.service` (user unit, `graphical-session.target`) decides the
orientation and calls `elish-rotate`. The iio-sensor-proxy claim race and the udev
mount matrix are fixed in the local packages (bug.md B-162).

The switch is **Auto Rotate** in the quick settings, provided by the
`elish-autorotate@elish` extension
(`configs/rootfs/usr/share/gnome-shell/extensions/`). The extension only reads and
writes `org.gnome.settings-daemon.peripherals.touchscreen orientation-lock`;
`elish-autorotate` watches the same key — when locked it stops writing transforms,
when unlocked it immediately restores the current posture. There is no second
state, which matches how mutter treats other rotatable devices.

GNOME's own switch (gnome-shell 51.2 `js/ui/status/autoRotate.js`) appears only
when mutter reports `panel-orientation-managed`, which is derived from the seat's
touch mode (`SW_TABLET_MODE`). This device tree has only `SW_LID`, and a pure
tablet form factor means the built-in switch would never appear — hence an
extension that offers the same switch instead of a second settings UI. The
extension binds visibility to the inverse of `SystemActions can-lock-orientation`:
if a kernel or mutter version starts reporting touch mode, the built-in switch
appears and the extension hides itself, so two switches never write one key. The
label comes from `GLib.dgettext('gnome-shell', 'Auto Rotate')`, reusing the shell's
own translation. `usr/share/glib-2.0/schemas/99-elish-shell.gschema.override`
sets the schema default for `org.gnome.shell enabled-extensions`, applied by
`glib-compile-schemas` at build time. The default is deliberately not in
`/etc/dconf/db/local.d`: a system value masks the user value and list keys do not
merge, which would also block other extensions the user enables later. Re-check
`metadata.json`'s `shell-version` after a shell major update.

Locking orientation only affects auto-rotation: `Ctrl+Alt+R` manual rotation works
in any state, and after a lock/unlock cycle the service realigns to the current
posture.

```sh
systemctl --user status elish-autorotate
gsettings get org.gnome.settings-daemon.peripherals.touchscreen orientation-lock  # false=follow, true=locked
elish-accel-status          # DSP samples, body-frame conversion, panel transform, switch state
elish-rotate left|normal|right|inverted|status
gnome-extensions list --enabled   # expect elish-autorotate@elish
```

The `<Control><Alt>r` shortcut stays as a manual fallback (system dconf:
`configs/rootfs/etc/dconf/db/local.d/10-elish-rotate`). The old comment saying the
panel cannot rotate described the pre-B-162 state and is obsolete.

Verification boundary: extension loading and switch semantics are host-verified by
`tests/test-autorotate-toggle.sh` (stub shell modules around the real
`extension.js`, plus a fake sensor stream driving `elish-autorotate`); the real
quick-settings switch was confirmed on the device on 2026-12-11. The translated
label and the lock/unlock latency are still unmeasured.

## Charging control

**Charging Control** / **充电控制** appears in the GNOME app grid
(`org.elish.ChargingControl.desktop`, icon `battery-good-charging-symbolic`).
It has an **Enable charging control** switch, a **Pause charging** switch, a
**Charge limit** selector limited to 50 %, 80 % and 90 %, and a top-right
**Apply** button. The window edits only a draft; pressing Apply sends the
three values to the system-level `elish-charge-control.service` over the
system bus (`org.elish.ChargeControl`, interface
`org.elish.ChargeControl1`). The service persists
`/etc/elish-charge-control.conf` and writes the SC8551 manager debugfs
controls; the app never writes sysfs/debugfs itself. Status rows show the
battery percentage and whether the kernel is holding at the pause or limit,
with a `Bypass` suffix while simulated bypass is active.

The interface follows the session locale: Chinese for `zh_CN`/`zh` and
English otherwise (`ELISH_CHARGE_CONTROL_LANG=zh|en` is a testing override).
The desktop entry carries `Name[zh_CN]=充电控制`; all labels, toasts, status
rows and error prefixes are translated. Pause and charge-limit holds keep
SMB5 online as simulated bypass so the charger powers the tablet while pack
current stays near zero (details in [power-charging.md](power-charging.md)).

The standalone `elish-charge-control` package (`packages/local/elish-charge-control`,
`1.0.0-2`) was published signed in `pacman-latest` on 2026-12-19. Its backend
uses portable `GLib.unix_signal_add` instead of `GLibUnix.signal_add` and
declares `glib2` explicitly, because the Ubuntu runner lacks the former method
and its clean chroot namcap requires the latter dependency. The published
package and full-image workflows passed CI; the tablet was not re-synced or
installed with the new package.

```sh
systemctl status elish-charge-control --no-pager
elish-charge-control --status                 # JSON: config, hold state, battery
systemctl reload elish-charge-control        # SIGHUP re-reads /etc/elish-charge-control.conf
busctl call org.elish.ChargeControl /org/elish/ChargeControl \
    org.elish.ChargeControl1 GetStatus
```

The kernel controls, limit hysteresis (2 points), topoff interaction and
suspend behavior are documented in [power-charging.md](power-charging.md).
The service is enabled by `scripts/build-rootfs.sh` and clean stop restores
normal charging; validation and D-Bus behavior are host-tested by
`tests/test-charge-control.sh` (94 checks, including both locale
selections). The real window and touch Apply were exercised on the device
under Denial Wayland on 2026-12-19; on the same date the following GNOME
51.2 session check passed: the window opened in GNOME and accessibility
reported frame titles `Charging Control` (English) and `充电控制` (Chinese),
while `GetStatus` reported `Held=true`, `HoldReason=limit`, `Bypass=true`
and `BypassIcl=300000`. GNOME does not allow `org.gnome.Shell.Screenshot`
from a non-shell caller, so the Chinese UI verification is via accessibility
labels and the Denial screenshots in `.build/tmp/charge-app*.png` rather
than a GNOME screenshot; GNOME touch Apply itself was not re-tapped.
