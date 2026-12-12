# Device verification record

Items executed on a real Xiaomi Mi Pad 5 Pro (`xiaomi-elish`), with the result.
Commands ran over SSH as the `elish` user, `<device-ip>` is a placeholder. Device
addresses, SSIDs and MACs are never recorded.

## Verified automatically (2026-12-05)

Image generation at that time used the ABL `boot.img` chain; the user-space
results below are independent of the boot path.

| Item | Result | How it was checked |
|---|---|---|
| Boot to GNOME | GDM active, `get-default` = graphical.target, GNOME Shell 51.2, session on tty2 | `systemctl is-active gdm`, `systemctl get-default`, `gnome-shell --version`, `loginctl list-sessions` |
| Kernel and patches | 7.3.0 with the HDR patch shipped in `boot_b` | `uname -r`, `/sys/module/msm/parameters/hdr_tone_map` exists |
| System health | 0 failed units | `systemctl --failed` |
| Panel output | DSI-1 reports XMI / Mi Pad 5 Pro, dpms On | `gdctl show`, `/sys/class/drm/card0-DSI-1/dpms` |
| Backlight | ktz8866 readable and writable, range 2047 | `/sys/class/backlight/ktz8866-backlight/` |
| Colour modes | `[default, sdr-native, bt2100]` switching both ways, KMS Colorspace = 9 after switching | `elish-hdr on/off`, `modetest -M msm -c` |
| Wi-Fi | `wlp1s0` connected with the serial-derived address | `nmcli -t -f DEVICE,STATE device`, `ip -o link` |
| Bluetooth | `bluetooth` active, controller published with derived BD_ADDR | `systemctl is-active bluetooth`, `bluetoothctl list` |
| Audio path | PipeWire 1.6.12 + WirePlumber running, card enumerated | `wpctl status`, `aplay -l`, `arecord -l` |
| Logging and TRIM | `/var/log` is tmpfs, `fstrim.timer` masked | `findmnt /var/log`, `systemctl is-enabled fstrim.timer` |
| First-boot keyring | `/etc/pacman.d/gnupg/.elish-initialized` exists | `ls -l` |
| OSK toggle | `screen-keyboard-enabled` = true | `gsettings get org.gnome.desktop.a11y.applications …` |
| Sensor services | iio-sensor-proxy active, 3 iio devices | `systemctl is-active`, `ls /sys/bus/iio/devices/` |
| Camera RAW | front 3280×2464 (10,131,968 B), rear 4208×3120 (16,423,680 B), repeated frames | `elish-cam-raw -s ov8856 -d 3280x2464` |
| HDR capability | connector exposes Colorspace / HDR_OUTPUT_METADATA, EDID conformity PASS | see [hdr.md](hdr.md) |

## Confirmed by the maintainer (2026-12-06)

Manual use, not automated collection:

| Item | Result | How to reproduce |
|---|---|---|
| On-screen keyboard | appears when an input field is tapped, typing works | unplug any external keyboard, tap any text field |
| Audio by ear | speaker playback and microphone recording work | pick the device in `wpctl status`, play and record once |
| Auto-rotation | screen orientation follows the device | unlock orientation, rotate the device |
| GDM greeter | greeter renders and accepts a login | log out, or disable auto-login temporarily |
| Suspend and resume | resume with the power key works | `systemctl suspend`, then wake |
| Performance and battery | responsive in daily use, battery life as expected | normal use |

Manual confirmations come from real use, not automation. Individual units differ;
when something disagrees, reproduce locally and add an entry to
[bug.md](../bug.md).

## Verified later against the same device (2026-12-11 / 2026-12-12)

| Item | Result | Evidence |
|---|---|---|
| Auto Rotate quick-settings switch (B-172) | works after a cold boot | maintainer confirmation; translated label and latency figures still missing |
| Digital amp gain (B-174) | 8 × `865`, 8 × `Analog 20`, `0x6000` = `0x00008184` | `amixer -c0`, regmap readback |
| Speaker silence root cause (B-176) | `0x2c04` = `0x00000670` on all eight amps, `Enable(1) failed` 400 → 0, audio present immediately after boot | read-only `dmesg` + regmap collection on a live device; kernel build timestamp matched the local commit |

## Pending with the U-Boot / ESP / packaged-kernel chain

The following are **not** verified on a device and must not be reported as
passing. They are the acceptance list for the next flash of `boot_b`, `esp` and
`linux`:

| Item | Command | Expected |
|---|---|---|
| U-Boot boots `systemd-boot` from the ESP | power on | `systemd-boot` menu with `arch-elish-{csot,boe}` entries |
| ESP is readable at 4K sectors | `bootctl status`, `findmnt /boot` | `/boot` mounted from `PARTLABEL=esp`, no I/O errors |
| `linux-elish` package ownership | `pacman -Q linux-elish linux-elish-headers` | both installed, `pacman -Qkk` reports 0 altered |
| `mkinitcpio` hooks | `lsinitcpio /boot/initramfs-linux-elish.img \| grep -E 'fsck.f2fs|resize.f2fs|a650'` | f2fs tools and GPU firmware present |
| First-boot resize through the hook | `cat /var/log/resize.log` | fsck rows `[Ok..]`, `fsck_rc=0 resize_rc=0` |
| Landlock pacman sandbox | `sudo pacman -Syu` (or a package download) | downloads succeed with the sandbox enabled, no `DisableSandbox` in `/etc/pacman.conf` |
| Reboot with `systemd.gpt_auto=no` | `systemctl --failed` after reboot | 0 failed units, no `boot.automount` (B-029) |
| Kernel update without reflashing `boot_b` | `sudo pacman -U linux-elish-*.pkg.tar.zst` | initramfs regenerated by the hook, next boot uses the new kernel |

## Retest commands

```sh
ssh elish@<device-ip> 'uname -r; systemctl --failed --no-pager | tail -1'
ssh elish@<device-ip> 'systemctl is-active gdm iio-sensor-proxy bluetooth'
ssh elish@<device-ip> 'nmcli -t -f DEVICE,STATE device; bluetoothctl list'
ssh elish@<device-ip> 'findmnt /boot; bootctl status | head -20'
ssh elish@<device-ip> 'sudo cat /var/log/resize.log'
```

An idle device on battery suspends itself; confirm it is awake before running
remote commands (see [power-charging.md](power-charging.md)).

## Still uncovered

- Camera usability in daily use: no autofocus, no application-level photo or
  video-call path.
- Full acoustic metrics (noise floor, full duplex) and quantified charge
  power/temperature rise.
- Dolby Vision output (mainline has no DV display path).
- Multi-unit uniqueness: the derivation guarantees it, but no multi-device
  comparison has been done.
