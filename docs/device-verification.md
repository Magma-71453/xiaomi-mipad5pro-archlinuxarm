# Device verification record

Items executed on a real Xiaomi Mi Pad 5 Pro (`xiaomi-elish`), with the result.
For SSH checks, commands ran as the `elish` user; `<device-ip>` is a placeholder. Device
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

## Boot-chain acceptance, CSOT unit (2026-12-12)

The U-Boot → ESP → packaged-kernel chain ran on the tablet on 2026-12-12 — the
first device run of this chain in this record, and the items that were pending
before it. This is one unit with the CSOT panel; no BOE unit was retested. The
table keeps the reported result and names the kind of evidence for each row; the
commands under "Retest commands" reproduce it, they were not re-run for this
record.

| Item | Result | Evidence |
|---|---|---|
| Boot chain | `boot_b` U-Boot → `systemd-boot` `262.2-1-arch` → entry `arch-elish-csot.conf` → kernel `7.2.0`, booted from slot `b` | device console, 2026-12-12 |
| ESP | 384 MiB 4K-sector FAT32 image; loader, entries, kernel, initramfs and panel DTB were all read from it | same session |
| First-boot resize | f2fs grew 2,097,152 → 51,250,944 blocks (8,589,934,592 → 209,923,866,624 B, 8 GiB → ≈195.5 GiB), `fsck_rc=0`, `resize_rc=0` (B-180) | `/var/log/resize.log` on the device |
| Session | GDM auto-login → GNOME on Wayland | maintainer |
| Panel | CSOT panel active, panel firmware reported `0x1A` | device report |
| Pen and touch | pen and touch digitizers enumerated, touch usable by hand, on-screen keyboard used | maintainer interaction |
| Remoteprocs | 3 running (`adsp`, `cdsp`, `slpi`) | device report |
| Package manager | `pacman -Syu` including downloads completes with the Landlock sandbox enabled | maintainer |

### First-install flash and restart (CSOT, verified-1328)

The local `output/20261212/FLASH-LOG` records the gated `dtbo_b` erase and three
successful flashes from `output/20261212/verified-1328/`: `boot/u-boot.img` → `boot_b`,
`boot/esp-csot.img` → `esp`, and `gnome-rootfs/linux-rootfs-f2fs.img` → `linux`.
The host session reported eight sparse chunks for the raw root image, all sent and
written successfully. `Invalid sparse file format at header magic` was not fatal in
this run; do not disregard it without a verified raw image, every chunk `OKAY` and
a successful flash exit status.

Only **after** those writes, the next command in the chain, `fastboot set_active b`,
failed at the host. Because the commands were joined by `&&`, `fastboot reboot` was
never executed. The maintainer physically restarted this tablet and it booted Linux
from slot `b`. The failure was a host-side USB cable/link fault, not a device
limitation: slot `a`/`b` selection and reboots work normally on this tablet. That
statement rests on the maintainer's current confirmation, not on this run. This run
does not show that the command switched slots or that another unit is already on `b`,
and the physical restart is not a recovery procedure. Do not repeat the writes.

Evidence limits of this acceptance:

- One unit, CSOT panel and CSOT DTB only; the BOE entry, BOE DTB and BOE panel
  firmware are untested on hardware.
- `fw 0x1A` says the CSOT firmware file in the image loaded; it says nothing about
  the BOE file or about a CSOT unit with a different panel batch.
- These results belong to the image recorded in `output/20261212/`. They do not
  certify a build produced after this date, and no cloud/Actions image was run on
  hardware.
- This is a success after a bundle of U-Boot changes, not a bisect. An attempt
  earlier the same day flashed `esp-csot.img` and stayed at the first logo,
  restarting repeatedly, with no tty; it was recovered through the bootloader. No
  serial log or image hash was kept from that run, so which stage looped is not
  established (bug.md B-178). Do not quote this acceptance as proof of any single
  U-Boot fix.
- Do not substitute the parent `output/20261212/MANIFEST`: it predates the mapping
  fix and also assigns `kernel/Image` to `boot_b` (B-185). The flash log names the
  `verified-1328` subtree, whose manifest maps only `boot/u-boot.img` to `boot_b`.
- Rows marked "maintainer" report manual use, not collected command output.

### Accepted limitation — sporadic SLPI restart

The `slpi` remoteproc restarts occasionally during use while `adsp` and `cdsp`
stay up. It recovers on its own, sensors keep working afterwards, and it is
accepted as-is for this image: no fix is applied and no workaround is claimed. If
it becomes frequent, collect the `remoteproc`/`qcom_q6v5_pas` messages of the
restart from the journal before changing anything.

## Kernel package update through the boot-kernel hook (CSOT, 2026-12-14)

The documented update path (`pacman -U linux-elish*.pkg.tar.zst`) is verified end
to end on this unit; before it, the package owned only the module tree and the
ESP kept the kernel it was flashed with (bug.md B-195).

| Step | Command | Result |
|---|---|---|
| Install | `sudo pacman -U linux-elish-7.3.0-1-aarch64.pkg.tar.zst linux-elish-headers-7.3.0-1-aarch64.pkg.tar.zst` | exit 0; both packages reinstalled at 7.3.0-1 |
| Hook order | `grep elish-boot-kernel /var/log/pacman.log` | `18:11:05 running '80-elish-boot-kernel.hook'…` then `elish-sync-boot-kernel: /usr/lib/modules/7.3.0/vmlinuz -> /boot/vmlinuz-linux-elish`; the two initramfs images were written at 18:11:18 and 18:11:30, i.e. after the copy |
| ESP copy | `ls -l /boot/vmlinuz-linux-elish`, `sha256sum` | mtime 18:11:06, digest equals `/usr/lib/modules/7.3.0/vmlinuz` (`6b9369b2…`) |
| Reboot | `systemctl reboot` | booted 15 s later; `uname -r` = 7.3.0, `systemctl --failed` = 0 units, `qbootctl -n 1` = "is marked successful" |

Still open on this row: a release-crossing update (7.3.0 → a later tag), where the
module directory and the booted image both change name. The B-183 header helper
row below stays pending.

## Pending with the U-Boot / ESP / packaged-kernel chain

The following are **not** verified on a device and must not be reported as
passing:

| Item | Command | Expected |
|---|---|---|
| ESP mounted from its partition label | `findmnt /boot`, `bootctl status` | `/boot` from `PARTLABEL=esp`, no I/O errors, `linux-elish` entries listed |
| `linux-elish` package ownership | `pacman -Q linux-elish linux-elish-headers` | both installed, `pacman -Qkk` reports 0 altered |
| `mkinitcpio` hooks on the flashed image | `lsinitcpio /boot/initramfs-linux-elish.img \| grep -E 'fsck.f2fs|resize.f2fs|a650|/tr$'` | f2fs tools, GPU firmware and `tr` present (B-179/B-180) |
| Reboot with `systemd.gpt_auto=no` | `systemctl --failed` after reboot | 0 failed units, no `boot.automount` (B-029) |
| BOE panel chain | power on with the BOE DTB entry | panel output through the BOE entry and DTB |
| Headers package helpers (B-183) | `file /usr/lib/modules/7.2.0/build/scripts/mod/modpost`, then `make -C /usr/lib/modules/7.2.0/build M=<module> modules` | `ARM aarch64` ELF, out-of-tree module build succeeds |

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
