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
| Kernel and patches | 7.3.0 with the HDR patch shipped in `boot_b` (2026-12-05); 7.3.8 with fixed patch 0006 verified 2026-12-15 | `uname -r`; the parameter is `/sys/module/msm/parameters/hdr_curve` (the old record named `hdr_tone_map`, which the patch never exposed; verified on 7.3.8 on 2026-12-15) |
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

## Chain rows checked on 2026-12-15 (CSOT, 7.3.0 image)

| Item | Command | Result |
|---|---|---|
| ESP mounted from its partition label | `findmnt /boot`, `sudo bootctl status` | PASS: `/boot` vfat `/dev/sda35` (PARTLABEL=esp); default entry `arch-elish-csot.conf`, cmdline loglevel=7, `/boot` entries present (incl. `loader/`, `dtbs/`, `vmlinuz-linux-elish`) |
| `linux-elish` package ownership | `pacman -Q linux-elish linux-elish-headers; sudo pacman -Qkk ...` | PASS with expected vfat/depmod noise: both 7.3.0-1 installed; `linux-elish` 846 files, 16 altered = mtime/parent-dir permission mismatches from the vfat `/boot` mount and `depmod`-generated `modules.*` (no content/size mismatch); headers 11016 files, 0 altered |
| `mkinitcpio` hooks on the flashed image | `sudo lsinitcpio /boot/initramfs-linux-elish.img \| grep -E 'fsck.f2fs|resize.f2fs|a650|/tr$'` | PASS: `usr/bin/fsck.f2fs`, `usr/bin/resize.f2fs`, `usr/bin/tr`, `a650_gmu.bin`/`a650_sqe.fw`/`a650_zap.mbn` present |
| Reboot with `systemd.gpt_auto=no` | `systemctl --failed`; `systemctl list-units --all \| grep boot.automount` | PASS: 0 failed units, no `boot.automount` |
| BOE panel chain | power on with the BOE DTB entry | STILL UNTESTED: only the CSOT unit was available |
| Headers package helpers (B-183) | `file /usr/lib/modules/7.3.0/build/scripts/mod/modpost`; host `tests/test-external-module.sh` | PASS: `ARM aarch64` static ELF + `Module.symvers` present; host test built `hello.ko` with `vermagic=7.3.8 SMP preempt mod_unload aarch64` against `linux-headers-7.3.8.tar.zst`; on-device make not rerun (device has make/gcc only, kernel built with clang) |

## Boot timing evidence (启动时间取证)

The diagnostic boot cmdline (`loglevel=7`, no `quiet`; D-020) exposes the full
kernel log. Both `scripts/lib/boot-cmdline` and `scripts/make-bootimg.py`
honour pre-set `ELISH_BOOT_LOGLEVEL` / `ELISH_BOOT_QUIET` overrides (for the
previous quieter profile: `ELISH_BOOT_LOGLEVEL=4 ELISH_BOOT_QUIET=1`). Collect
the boot timing evidence on the device before another reboot:

```sh
systemd-analyze
systemd-analyze critical-chain
journalctl -b -o short-monotonic
dmesg -t
bootctl status
```

Copy the output off the device before shutdown. `/var/log` is a tmpfs owned by
log2ram, not persistent storage: `configs/rootfs/etc/log2ram.conf` caps it at
`SIZE=256M` and `journald.conf.d/10-log2ram.conf` caps the journal at 64 MiB.
`/var/hdd.log` on disk must stay below that SIZE or log2ram refuses to start.
Logs from earlier boots are therefore not guaranteed to exist. These timings
were collected on-device on 2026-12-15 (see the next section).

## Boot optimization and feature retests (CSOT, 2026-12-15)

Device: CSOT unit, `output/20261214` images. `systemd-analyze` timings:

| Boot | firmware | loader | kernel | userspace | total | graphical.target |
|---|---:|---:|---:|---:|---:|---:|
| first boot after flash (D-020 cmdline) | 4.793 | 3.212 | 15.037 | 16.830 | 39.873 | @16.326 |
| steady state, before D-021 | 4.758 | 3.182 | 3.690 | 12.213 | 23.845 | @12.212 |
| steady state, after D-021 (BT timers, loader `timeout 1`, masks) | 4.752 | 1.186 | 3.533 | 12.280 | 21.753 | @6.375 |
| first boot after the D-021 + backlight reflash | 4.792 | 1.197 | 15.371 | 10.842 | 32.202 | @10.798 |

- The 15 s "first after flash" kernel times are the B-173 initramfs f2fs
  fsck+resize (`resize.f2fs` 8.4→14.4 s). Steady state logs
  `resize: filesystem already fills the partition (51250944 >= 51250944 blocks)`.
- D-021 verified: `elish-bt-mac.timer` / `elish-bt-autoconnect.timer`
  active (`OnBootSec=2s`); `elish-bt-mac` configured
  `02:D4:E6:22:5C:D5`; `elish-bt-autoconnect` logged `no trusted devices,
  nothing to do`; `alsa-restore.service`, `alsa-state.service`,
  `archlinux-keyring-wkd-sync.{timer,service}` masked; ESP `loader.conf`
  is `timeout 1`.
- `systemd-backlight@backlight:ktz8866-backlight.service` full override
  (`/etc/systemd/system/systemd-backlight@.service`, Before=shutdown.target,
  After=multi-user.target): it ran after multi-user at monotonic 25.99 s for
  12 ms (was 2.917 s before sysinit in the critical chain). The boot observed
  was a first-after-flash boot, so a clean post-override steady-state number
  is pending the next reflash.
- RTC reads 1970-03-15; early-boot journal entries carry 1970/March timestamps
  and the first `elish-pacman-keyring` / `elish-flatpak-setup` attempts fail
  until NTP sets the clock, then the timers retry and succeed (markers
  written). No failed units afterwards.
- B-196 (GPU cooling): `cooling_device3` = `devfreq-3d00000.gpu`
  (max_state 6), no registration error; `emul_temp=86000` on
  `gpu-top-thermal` raised `cur_state` 0→1 and lowered devfreq `max_freq`
  670→587 MHz; `emul_temp=0` restored 0 / 670 MHz.
- B-197/B-200 (HDR): `/sys/module/msm/parameters/hdr_curve` exists (default
  0; writes 1 and 0 apply). Kprobe/ftrace on the 7.3.0 image showed
  `_dpu_crtc_setup_cp_blocks` is inlined into `dpu_crtc_atomic_begin` and
  `dpu_setup_dspp_pcc`/`gc` never ran: `crtc_state->state` is NULL after
  `drm_atomic_helper_swap_state()` (B-200). Patch 0006 is fixed; the device
  retest is pending the 7.3.8 reflash.
- B-198 (schedplace): synthetic `/tmp/cc1` under `taskset -c 0-3` logged
  `rule=compile-keep old_mask=0-3 new_mask=0-7 result=applied`. A real
  `taskset -c 0-3 make -j4` (4 generated 1000-function C files, 3 rounds)
  logged 15 `compile-keep` decisions (12 `cc1`, 3 `make`), all 0-3 → 0-7,
  `cpuset=- nice=-`, no other rule matched. The gcc driver (`comm=gcc`) is
  not in the regex; compiler work is matched at `cc1`.
- Packages: `linux-elish 7.3.0-1` + headers installed; `pacman -Qi` shows
  the new Description. Kernel 7.3.8 packages built locally and passed the
  package quality gate; device smoke pending the reflash.
- Other checks: GDM active, Wayland session on tty2, GNOME Shell 51.2, OSK
  setting true, `wlp1s0` connected (derived MAC), Bluetooth controller
  `02:D4:E6:22:5C:D5`, `fstrim.timer` masked, `/var/log` log2ram tmpfs
  (256M), `/boot` vfat `/dev/sda35`, `bootctl status` default entry
  `arch-elish-csot.conf` with the D-020 cmdline; 8× `cs35l41 Enable(0)
  failed: -110` at boot = known B-175 noise.

## Camera M2 verification (CSOT, 2026-12-15)

Initial pass with the upstream DT (`rotation = <270>` for both sensors); the
corrected orientation retest is in the next subsection.

Read-only/capture checks on the 7.3.8 image: `qcom_camss` + `ov13b10` +
`ov8856` loaded; `/dev/media0` + `/dev/video0..13` present; sensor subdevs
`/dev/v4l-subdev24` (ov13b10 20-0010) and `/dev/v4l-subdev25` (ov8856
23-0010) report `camera_orientation` Back/Front and
`camera_sensor_rotation=270`; `cam -l` lists back/front cameras;
`cam -c1/-c2 --capture=1 --file=...ppm` produce 4200x3120 / 3272x2464 PPM
(front scene visible, rear dark with lens covered); PipeWire shows two
`Video/Source` nodes with `api.libcamera.location`/`rotation` and
`gst pipewiresrc` captured 3 buffers; portal `IsCameraPresent=true`
(permission store has no camera entry yet); `/sys/class/leds/white:flash`
brightness 8→0 works. libcamera logs missing `get_selection` rectangles and
missing sensor helpers (B-202); V4L2 flash class is unset (B-203). Full details
in `docs/camera-bringup.md` sections 7-8.

### Camera orientation fix verification (CSOT, 2026-12-15, later retest)

Kernel `linux-elish 7.3.8-1` rebuilt from patches 0008 (front OV8856
`rotation = <180>`, rear OV13B10 `rotation = <0>`) and 0009 (drop sensor
HFLIP/VFLIP controls), Image `90de99b2…`, package `5ecfe71c…`; deployed with
`pacman -U` and cold reboot (both `/usr/lib/modules/7.3.8/vmlinuz` and
`/boot/vmlinuz-linux-elish` match the Image sha256).

- Sensor controls: ov8856 `camera_sensor_rotation=180`, ov13b10
  `camera_sensor_rotation=0`; no horizontal/vertical flip controls on either
  sensor (subdev numbering can swap across boots).
- PipeWire `Video/Source`: `api.libcamera.rotation` front 180 / back 0.
  `gst pipewiresrc target-object=<object.serial>` reports `videotransform: 2
  / rotate-180` for front and `0 / rotate-0` for back; 1920x1080
  single-buffer captures exit 0 for both. (The deprecated `path=` selector
  silently falls back to the default front node and must not be used.)
- Snapshot: user confirmed front and rear previews are upright in the default
  landscape UI (front keeps Snapshot's intentional selfie horizontal mirror);
  a rear photo was saved as 1920x1080 JPEG with EXIF Orientation=1 and
  upright pixels.
- Remaining: Snapshot/Aperture ignores the current display transform, so
  portrait/180° UI rotation leaves the camera in landscape logic (upstream
  GNOME Snapshot #364). Autofocus/VCM, calibration (B-202), depth and the
  V4L2 flash class (B-203, OPEN) are unchanged.

## BOE panel applicability of the 7.3.8 / B-201 changes (reasoning, untested)

Static reasoning only — no BOE unit is available; the last hardware check was
on the CSOT unit. The panel-specific split in the kernel is small: `-csot.dts`
and `-boe.dts` differ only in the model string, the `display_panel`
compatible (`xiaomi,elish-{csot,boe}-nt36523`) and the touchscreen
`firmware-name` (`novatek/nt36523-{csot,boe}.bin`); everything else is in the
shared `sm8250-xiaomi-elish-common.dtsi`.

- Kernel 7.3.8 rebase builds both DTBs (`kernel/dtbs/qcom/sm8250-xiaomi-elish-boe.dtb`
  is in `output/20261215`, 138,364 B, and in both ESP images); the dtbs-check
  baseline covers 20 findings for BOE and 20 for CSOT (0 new).
- Patch 0007 edits both `elish_boe_modes` and `elish_csot_modes` (BOE
  571899 kHz, CSOT 626177 kHz) and `build-kernel.sh` asserts both arrays;
  the driver maps `xiaomi,elish-boe-nt36523` to `elish_boe_desc` /
  `elish_boe_init_sequence`.
- Patches 0005 (DSI HDR caps), 0006 (DPU PCC/GC tone map) and the B-200/B-201
  fixes touch generic `dsi_manager.c` / `dpu_crtc.c` code common to both
  panels; `elish-hdr` operates on the DSI connector colour mode, not on panel
  identity.
- The device overlay/rootfs is panel-neutral: boot cmdline (shared
  `scripts/lib/boot-cmdline`), backlight override (`ktz8866-backlight` from
  the common DTSI), BT/Wi-Fi MAC, auto-rotate, UCM, schedplace, camera, Turnip
  and both touchscreen firmwares (`nt36523-csot.bin`, `nt36523-boe.bin`) are
  present in the rootfs.
- ESP images: `build-rootfs.sh` builds `esp-csot.img` (default entry
  `arch-elish-csot.conf`) and `esp-boe.img` (default `arch-elish-boe.conf`);
  both contain both loader entries and both DTBs. A BOE unit must flash
  `esp-boe.img` (or select the BOE entry manually).
- U-Boot: one image for both panels; its control DT is CSOT
  (`CONFIG_DEFAULT_DEVICE_TREE=qcom/sm8250-xiaomi-elish-csot`), but U-Boot
  does not drive the panel itself (simple-framebuffer node is in the common
  DTSI, panel setup comes from ABL), and patch 0002 makes the SMBIOS model
  panel-neutral. No BOE-specific U-Boot change is needed for these updates.

**Conclusion**: all recent code/config/artifact changes apply to the BOE variant
(and the build produces BOE DTBs, ESP and firmware); the only unproven part is
real BOE hardware — panel init sequence, touch firmware, brightness/colour
behaviour and HDR tone-map appearance on a BOE panel remain untested.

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

## 7.3.8 device verification (CSOT, 2026-12-15, second flash)

After flashing `output/20261214` (boot_b, esp-csot, linux; all sha256 ok):

- Boot: `uname -r` = 7.3.8, `linux-elish`/`linux-elish-headers` 7.3.8-1,
  `/usr/lib/modules/7.3.8`, config has `CONFIG_DEVFREQ_THERMAL=y`, cmdline
  has `loglevel=7` and `systemd.gpt_auto=no`, model CSOT, 0 failed units.
  `systemd-analyze` 21.206 s total (firmware 4.797 + loader 1.185 + kernel
  3.405 + userspace 11.818), `graphical.target @7.176 s`; this boot was past
  the resize (log: `filesystem already fills the partition (51250944 >=
  51250944 blocks)`). `systemd-backlight@backlight:ktz8866-backlight` ran at
  monotonic 10.379–10.412 s (33 ms) via the override
  `/etc/systemd/system/systemd-backlight@.service` and is off the critical
  chain.
- GPU cooling (B-196 on 7.3.8): `cooling_device3` = `devfreq-3d00000.gpu`
  (max_state 6); `emul_temp=86000` on `gpu-top-thermal` gave cur_state 1,
  max_freq 587 MHz (from 670 MHz); `emul_temp=0` restored 0 / 670 MHz.
- Audio/desktop: PipeWire 1.6.12 + WirePlumber active, sink "内置音频 Speaker
  playback", source WCD938x; GDM active, 3 sessions, 0 failed units;
  `wlp1s0` connected; Bluetooth controller `02:D4:E6:22:5C:D5`; schedplace
  active. Journal errors are the known B-175 `cs35l41 Enable(0) failed: -110`
  and q6afe `Unknown cmd 0x100f6` noise.
- Power/charging: `bq27z561-0/1` Charging at 62/63 mA, 97%, 4.385 V;
  `tcpm-source-psy` online=1 (5 V / 3 A, sink). Note `qcom_smbx` is not built
  in the elish config (`# CONFIG_CHARGER_QCOM_SMB2 is not set` in both 7.3.0
  and 7.3.8), so charging is handled by the bq27xxx/tcpm path.
- HDR (B-200/B-201): the first retest on the flashed kernel showed dynamic
  debug logging "HDR tone map: curve 0 -> 1" but kprobes on
  `dpu_setup_dspp_pcc`/`gc` recording 0 hits and `mixers[0].hw_dspp = 0x0`
  (B-201: DSPP not reserved; the helper also only inspected connectors present
  in the commit state, so the first plane-only update disabled the map).
  Patch 0006 was fixed (unconditional DSPP reservation + current connector
  state scan), kernel and `linux-elish` package rebuilt (Image sha256
  `2bac3452…`, pkg sha256 `808af5c0…`, patchset `b2145b70…`) and installed
  on the device with `pacman -U`; the boot-kernel hook copied vmlinuz to
  `/boot` and mkinitcpio regenerated both initramfs images. After reboot
  (`uname -r` 7.3.8, 0 failed units; `systemd-analyze` 20.942 s: firmware
  4.813 + loader 1.178 + kernel 3.679 + userspace 11.271, `graphical.target
  @8.699 s`) the kprobe test passes:
  - `elish-hdr on` (hdr_curve=1): `dpu_setup_dspp_pcc`/`gc` called once per
    mixer (2 calls each) with non-NULL `cfg`/`lut`, dynamic debug
    "HDR tone map: curve 0 -> 1";
  - BT.2100 window activity (108 and 134 commits): 0 further pcc/gc calls;
  - `elish-hdr off`: 2 calls each with `cfg=0x0`/`lut=0x0`;
  - SDR activity after off: 0 calls; all probes, dynamic debug, `hdr_curve`
    and colour mode were restored.
  Host gates after the fix: checkpatch 12 baselined / 0 new, `W=1`
  `dpu_crtc.o` 0 warnings, `tests/run.sh` 9/0, package quality gate OK.
- Turnip (WP-J): `vulkan-freedreno` replaced with
  `mesa-turnip-git 27.0.0devel.42859b98-1` (`pacman -U`), `vulkan-tools`
  installed from extra; `vulkaninfo --summary` shows GPU0
  `Turnip Adreno (TM) 650`, `driverName = turnip Mesa driver`,
  `driverInfo = Mesa 27.0.0-devel`, apiVersion 1.3.370, driverID
  `DRIVER_ID_MESA_TURNIP`; GDM/session and 0 failed units unaffected.
  Rollback: `sudo pacman -S vulkan-freedreno`.

Still pending: a BOE panel check (only a CSOT unit is available). The fixed
full release (kernel, packages, rootfs, ESP images, f2fs image, manifest) was
rebuilt into `output/20261215` after the B-201 fix; `output/20261214`
remains the image that was flashed (pre-B-201 kernel) and the device itself now
runs the fixed kernel from the package update.

## 7.3.8 camera M3, package update and reboot hang (CSOT, 2026-12-17)

Host-built packages from `.build/swarm-pkgs` (`linux-elish` `586b9f48…`,
`linux-elish-headers` `c4b20fb0…`, overlay `pacman.conf` `4b349ff0…`,
`ov13b10.yaml` `dbc0264c…`, `ov8856.yaml` `442f5ba3…`) were installed on the
CSOT unit while it ran the 2026-12-15 Actions ThinLTO kernel (`3d843c8a…`,
`7.3.8 #1 SMP PREEMPT Tue Dec 15 19:44:48 UTC 2026`). `pacman -U` plus
`80-elish-boot-kernel.hook` synced `/boot/vmlinuz-linux-elish` to `0849efbc…`,
and `mkinitcpio` rebuilt both initramfs images (`8d648111…`); DTBs became csot
`5fb94844…` / boe `3ffb8cef…`.

- **B-205 (historical: fixed 2026-12-18 on 7.3.8-2, see the 2026-12-18
  section): post-install warm-reboot hang.** After installation,
  `sudo -n systemctl reboot` at
  00:14:22 CST left the tablet on a black screen and unreachable for more
  than 10 min; a manual power-cycle was required. The new kernel then booted
  healthy at 00:26:26 CST and T1–T7 ran on that boot. A controlled same-slot
  `sudo -n systemctl reboot` from that boot at 00:48:52 CST reproduced the
  hang: 9/9 ICMP checks failed between 16:49:44Z and 16:57:59Z (at least
  9m07s after reboot), with no TCP:22 connection attempts observed; a manual
  power-cycle at 01:02:17 CST brought the device back, booting healthy on the
  same kernel (0 failed units). The user also reported that the same
  black-screen warm-reboot issue occurs on an earlier kernel version from
  this repository (exact version not recorded), so root cause was unresolved
  at the time and it was not proven to be a regression of the new kernel/image.
  (Historical: the kernel was not claimed boot-clean while B-205 was open; it
  was fixed on 7.3.8-2 and warm-reboot verified on 2026-12-18.)
  - Previous boot `journalctl -b -1` (5040 lines) started on the pre-install
    `runner@…` Ubuntu clang 21.1.8 ThinLTO `7.3.8 #1 … Tue Dec 15 19:44:48 UTC
    2026` kernel. Shutdown ran 00:14:22–00:14:25, stopping sessions, GDM, iio,
    Bluetooth, NetworkManager, wpa_supplicant and D-Bus; the last logged line
    was `Stopped Load Kernel Modules.` at 00:14:25. Because `/var/log` is tmpfs
    synced by log2ram, logging stops when Log2Ram stops; no system-level
    `Reached target Shutdown`, no `systemd-shutdown`, no `reboot: Restarting`,
    and no panic/oops appear in the saved excerpts or current dmesg. The
    journal cannot by itself distinguish a late-shutdown hang from a next-boot
    hang.
  - Controlled restart `journalctl -b -1` (6234 lines) started on the new
    kernel `7.3.8 (magma@sandbox) clang 23.1.7 #1 ... Wed Dec 16 23:10:52 CST
    2026` and ended at 00:48:54 after orderly service stops and `Stopping
    Log2Ram...`, with final saved lines `Stopped Load Kernel Modules.` and
    `Stopped Load/Save OS Random Seed.` (tail-80 redacted, 0 dropped
    network/SSID lines). No system-level Shutdown target, `systemd-shutdown`,
    `reboot: Restarting`, panic/oops or SPMI error appears in the saved tail;
    the same log2ram cutoff caveat applies.
  - The failed boot left zero journal entries. `/sys/fs/pstore` is empty:
    ramoops at `0xb0000000..0xb03fffff` (4096 KiB) logged 445 ramoops
    header-error messages (10 `uncorrectable error in header` + 435 `error in
    header, N`) at 0.104–0.121 s before registering `0x400000@0xb0000000, ecc:
    16`; no crash console record was recoverable after the hard power-off.
  - `qbootctl -n 1` reports slot `_b` marked successful; read-only status:
    `_b` Active 1, Successful 1, Bootable 1; `_a` Active 0, Successful 0,
    Bootable 1. Slot state is intact; slot `_a` was untouched.
  - Host package audit: the cached rollback package `5ecfe71c…` contains
    vmlinuz `90de99b2…` (47,833,600 B, clang 23.1.7, `CONFIG_LTO_NONE=y`), not
    the pre-install `3d843c8a…` ThinLTO kernel. Config delta old rollback vs
    new is LTO/ThinLTO plus `CONFIG_V4L2_FLASH_LED_CLASS=y` and
    `CONFIG_VIDEO_DW9714=m`; vs `output/20261215` config it is those two camera
    symbols plus compiler-version symbols and `CONFIG_WARN_CONTEXT_ANALYSIS=y`.
    Module set adds only `dw9714.ko.zst`; built-in
    `v4l2-flash-led-class.o` is newly linked; DTB semantic diff is only
    `flash-leds = <0xdf>` on `camera@10` plus phandle renumbering; initramfs
    hooks/dependencies are unchanged. New with `CONFIG_V4L2_FLASH_LED_CLASS=y`,
    `leds-qcom-flash` probe calls `v4l2_flash_init()` -> `v4l2_ctrl_handler_setup()` instead of
    the old `qcom_flash_v4l2_init()` stub (old baseline: reads `0xd304`/
    `0xd305` and final `0xd3ec` TORCH_CLAMP=39); default LED_MODE NONE runs
    brightness 0 plus `strobe_set(false)`, adding about 17 field
    read-modify-write calls (conditional writes) to PM8150L flash registers
    `0xd340`/`0xd343`/`0xd346`/`0xd347`/`0xd349`/`0xd34c`. Locks are
    `hdl->lock`, `flash_data->lock`, regmap spinlock and SPMI arb raw
    spinlock; SPMI polling is bounded at `PMIC_ARB_TIMEOUT_US=1000` x
    `udelay(1)` (~1 ms per transfer) with no completion/sleep/unbounded wait,
    worst-case error path about 34 ms. Neither driver registers a reboot
    notifier, `.shutdown` or PM resume callback; `0010` is DT-only, `0011`
    only adds `get_selection`, and `dw9714` is unloaded/absent from DT. Host
    audit found no unbounded wait or blocking defect explaining a
    multi-minute hang, though the new early-boot PMIC register writes remain
    an untested behavioral difference. The largest untested build difference
    is the host clang 23.1.7 ThinLTO rebuild versus the pre-install Actions
    clang 21.1.8 ThinLTO build; root cause was unresolved at the time (later
    resolved by `0012`, B-208). A scratch
    incremental `CONFIG_V4L2_FLASH_LED_CLASS=n` test plan (~6-8 min, reflink
    copy of `.build/kbuild/obj`, only `leds-qcom-flash.o` recompiled and
    `v4l2-flash-led-class.o` dropped from ThinLTO `vmlinux`, tracked files
    untouched) is documented in B-205 but **was not run**; the host has only
    clang 23.1.7 (no clang-21), and a non-LTO clang23 build would need a full
    ~16-18 min rebuild.
  - Recovery entry hardened during diagnosis:
    `/boot/dtbs/qcom/sm8250-xiaomi-elish-csot-prev.dtb` (`f9ce9187…`, 138,368 B)
    and `…-boe-prev.dtb` (`e8117eb4…`, 138,364 B) were extracted from cached
    rollback package `5ecfe71c…` (identical to `output/20261215` DTBs);
    `arch-elish-prev.conf` now uses `-prev.dtb` with
    `/boot/vmlinuz-linux-elish-prev` (`3d843c8a…`) and
    `initramfs-linux-elish-prev.img` (`25fa26cc…`). `loader.conf` default
    `arch-elish-csot.conf` / timeout 1 / console-mode max / editor no remained
    unchanged; current DTBs are csot `5fb94844…` / boe `3ffb8cef…`. `/boot` is
    vfat with `fmask/dmask=0077`, so its files display as `700 root:root`.
- **T1 boot smoke (pass):** `uname -a` = `Linux elish 7.3.8 #1 SMP PREEMPT Wed
  Dec 16 23:10:52 CST 2026 aarch64`; config has `CONFIG_LTO_CLANG_THIN=y`,
  `CONFIG_V4L2_FLASH_LED_CLASS=y`, `CONFIG_VIDEO_DW9714=m`,
  `CONFIG_VIDEO_OV13B10=m`, `CONFIG_VIDEO_OV8856=m`, `CONFIG_LEDS_QCOM_FLASH=y`;
  0 failed units; gdm, iio-sensor-proxy, bluetooth and NetworkManager active;
  wlp1s0 connected; 2 Bluetooth controllers; audio card 0 devices
  MultiMedia1/2 for playback and capture; `iio:device0..2`; `systemd-analyze`
  51.328 s total (firmware 4.606 + loader 1.190 + kernel 3.465 + userspace
  42.065; `chrony-wait.service` 33.144 s explains the cold-boot delay).
- **T2 V4L2 flash (pass, B-203):** 41 media entities = baseline 40 unique +
  `white:flash`. On the 00:26 boot `white:flash` (subtype Flash) was entity
  331 with `/dev/v4l-subdev25`; `ov13b10` was entity 329
  (`/dev/v4l-subdev24`) and `ov8856` entity 333 (`/dev/v4l-subdev26`).
  Entity IDs are not stable across boots: on the post-power-cycle 01:02 boot
  `ov13b10` was entity 331 and `white:flash` entity 333, so identify them by
  name/subtype and link flags, not fixed numbers. `media-ctl -p` reports 0
  pads/0 links for `white:flash` (padless ancillary link is not rendered by
  media-ctl), but `MEDIA_IOC_G_TOPOLOGY` on `/dev/media0` reported the
  ancillary link from the `ov13b10` source to the `white:flash` sink
  (entities 329 -> 331 on that boot), flags `0x20000003`
  `[ENABLED|IMMUTABLE|ANCILLARY]`, `ANCILLARY_TOTAL=1`.
  `v4l2-ctl -d /dev/v4l-subdev25 --list-ctrls` (00:26 boot) lists all
  `V4L2_CID_FLASH_*` controls (`led_mode`, `strobe_source`, `strobe`,
  `stop_strobe`, `strobe_status`, `strobe_timeout`, `intensity_flash_mode`
  12500–1500000, `intensity_torch_mode` 5000–200000 step 5000 default
  200000, `faults` 0x9e).
  Lowest-intensity torch test (`intensity_torch_mode=5000`, `led_mode=2`):
  `strobe_status=1`, `faults=0`, sysfs brightness 2/255 (readback intensity
  1568); `led_mode=0` Off returned brightness 0, `strobe_status=0`,
  `faults=0`.
- **T3 get_selection and SoftISP profiles (pass, B-202 partial):** 0
  `Unable to get rectangle` ENOTTY errors (baseline rectangle 2/1/0), 0
  `uncalibrated.yaml` fallbacks; `ov13b10.yaml` and `ov8856.yaml` loaded
  (version 1). `cam -c1 -p`: ov13b10 Location=1 Back, Rotation=0,
  ColorFilterArrangement=1 GRBG, PixelArraySize=4208x3120,
  PixelArrayActiveAreas=(16,16)/4208x3120. `cam -c2 -p`: ov8856 Location=0
  Front, Rotation=180, ColorFilterArrangement=3 BGGR, PixelArraySize=3280x2464,
  PixelArrayActiveAreas=(8,8)/3280x2464. Single-frame captures rc=0: rear PPM
  4200x3120, 39,312,017 B, sha256 `6f5ccd36…`, exact full-frame mean 16.01
  (max 35, dark/covered); front PPM 3272x2464, 24,186,641 B, sha256
  `d9df3712…`, exact mean 29.05 (max 255); remote and local hashes match.
  Remaining warnings: `No static properties available` /
  `Failed to create camera sensor helper`, plus new benign
  `Unsupported ancillary entity function 131074`. Upstream `CameraSensorHelper`
  / static properties (`unitCellSize = {1120, 1120}`) and ColorChecker CCM/AWB
  tuning remain open.
- **T4 VCM probe (inconclusive):** ov13b10 is on `i2c-20` (Qualcomm-CCI);
  `i2cdetect`/`i2c-tools` is absent on the device. A read-only raw
  `I2C_SLAVE` + SMBus `READ_BYTE` to `0x0c` during a live 10-frame rear stream
  returned `rc=-1`, `errno=6` (`ENXIO`); `vreg_l4p` (`regulator.34`, 2.8 V) was
  disabled before, during and after the stream. This does not prove the VCM is
  absent; no DT or module changes were made.
- **T5 audio regression (pass, B-175):** before playback, `cs35l41` counters
  were `Enable(0) failed = 8`, `Enable(1) failed = 0`, `Wake failed = 0`;
  PipeWire 1.6.12 default sink speaker; a 2 s 48 kHz 440 Hz stereo tone played
  with `pw-play` returned rc=0 in 2.242 s; counters after playback were
  unchanged (8/0/0) with no new errors. Audible output is not remotely verified.
- **T6 read-only power observation (pass, not quantified):** three power
  supplies: `bq27z561-0` Battery Discharging 59% (-565,000 µA, 3,898,000 µV,
  295, 373 cycles), `bq27z561-1` Discharging 60% (-572,000 µA, 3,895,000 µV,
  294, 379 cycles), `tcpm-source-psy` online=0 current/voltage 0 with USB
  `PD PD_PPS PD_SPR_AVS PD_PPS_SPR_AVS` capabilities; `typec` port0 dual
  source/sink, power_role source [sink], preferred sink, PD3.0, op mode
  default, vconn_source=no, waiting_for_supplier=0; no partner/cable nodes or
  extcon; no driver loaded/unloaded. Charging remains not quantified.
- **T7 read-only accessories report (pass):** sysfs USB `3206:3ffc` at `1-1`
  product Pad, manufacturer Xiaomi (4 interfaces), inputs `Xiaomi Pad Keyboard`,
  `Xiaomi Pad Mouse`, `Xiaomi Pad`; `nt36523` reports `novatek,pen-support=1`,
  `novatek,wgp-stylus=1`, `NVTCapacitivePen` input2/event2, firmware
  `novatek/nt36523-csot.bin` update success (140,182 µs), `fw_ver 0x1A`,
  `fw_type 0x01`, `PID=5961`. Serials are redacted and not recorded here.
- **Safety:** no slot switch, flashing, network-config change, suspend, module
  load/unload, DT edit, repo edit or `output/` write was performed in these
  device runs; `qbootctl -n 1` checked/wrote only the existing slot `_b`
  success latch, and slot `_a` was untouched.

## 7.3.8-2 fastrpc/CMA fix, warm-reboot retest and Debug/Daily Mode acceptance (CSOT, 2026-12-18)

Host-built `linux-elish` `7.3.8-2` (`ee83badc…`, 30,521,724 B) and
`linux-elish-headers` `7.3.8-2` (`b6a87471…`, 11,948,952 B) carrying patch
`0012` (B-208/B-205) were installed over `7.3.4-6` via `pacman -U`; the
boot-kernel hook synced `/boot/vmlinuz-linux-elish` (`2f577d19…`, 51,241,472 B,
identical to `/usr/lib/modules/7.3.8/vmlinuz`) and `mkinitcpio` rebuilt both
initramfs images for `7.3.8`; DTBs csot `5fb94844…` / boe `3ffb8cef…` and
`config-7.3.8` (`2ee7662a…`) were unchanged from 7.3.8-1. Package contents
were 607 modules plus both DTBs and the boot-kernel hook.

### Phase 1 — Debug Mode (`arch-elish-csot-debug.conf`) pass

- Boot: `Linux elish 7.3.8 #6 SMP PREEMPT Fri Dec 18 02:19:14 CST 2026
  aarch64`; `/proc/cmdline` carries `elish.debug=1
  irqchip.gicv3_pseudo_nmi=1 workqueue.watchdog_thresh=30`; `pacman -Q
  linux-elish linux-elish-headers` = `7.3.8-2`; 0 failed units; gdm and
  hexagonrpcd-sdsp active; `usb0 UP <device-ip>/24`; `adb devices` online;
  host netconsole live (`MARKER_738_DEBUG_CHECK_20261217T182712Z`, line
  23394).
- fastrpc/CMA: dmesg reports `Reserved memory: created CMA memory pool at
  0x00000000ff800000, size 8 MiB`, `OF: reserved mem:
  0xff800000..0xffffffff (8192 KiB) map reusable adsp-rpc-remote-heap` and
  `qcom,fastrpc 17300000.remoteproc...: assigned reserved memory node
  adsp-rpc-remote-heap`, with **zero** `failed to allocate reserved heap` or
  `reserved heap allocated at ... expected ...` errors.
  `/dev/fastrpc-{adsp,cdsp,cdsp-secure,sdsp}` and
  `/dev/dma_heap/adsp-rpc-remote-heap` exist; `/proc/vmstat` reports
  `nr_free_cma 6646`, `cma_alloc_success 8`, `cma_alloc_fail 0` (debugfs
  `/sys/kernel/debug/cma` was not mounted).
- Stress `VERIFY_738_DEBUG_*` (18:27:31Z–18:30:37Z, monotonic 80.19–265.85 s),
  all rc=0: Step 1 three Android apps launched; Step 2 128 MiB dd+adb
  push+rm+depmod; Step 3 4x tar+zstd+extract (37,489,181 B each); Step 4 5
  torture rounds (~10 s idle + 8 s 4-job io_uring fio 291–335 MiB/s r/w + 64
  MiB adb push + force-stop/relaunch); Step 5 extra 128 MiB push (169.7 MB/s)
  + 60 s idle -> `ALL_DONE`.
- Audit: device dmesg strict lockup signature count (`Watchdog detected
  hard/soft LOCKUP`, `rcu_preempt detected stalls`, `detected stalls on
  CPUs`, `haven't responded to the NMI`, `kernel BUG`, `Oops`, `panic`, `task
  blocked >20s`, `workqueue lockup`) = **0**; only pre-existing boot-time
  SPMI/clk WARNINGs at t=0.38–1.96 s; no lockup/WARNING/kernel error after
  t=30 s (benign Android userspace apexd/servicemanager/certinstaller lines at
  44–51 s excluded). Host
  `elish-pnmi-netconsole.log` current-boot segment (1713 lines) had **0**
  strict lockups and no fastrpc errors.

### Phase 2 — Warm-reboot B-205 retest and Standard Daily Mode pass

- Warm reboot #1 from Debug Mode: `=== VERIFY_738_WARM_REBOOT_START
  2026-12-17T18:31:30Z ===` was written to `/dev/kmsg`, then one
  `sudo -n systemctl reboot` was issued. The device returned healthy in under
  1 min (SSH_OK at 18:32:05Z, ~35 s after the marker) with no black-screen
  hang (B-205 did not reproduce). systemd-boot selected the Debug Mode entry
  again (`LoaderEntrySelected` = debug entry; `LoaderEntryOneShot` absent
  from the efivar list), while `loader.conf` default remained
  `arch-elish-csot.conf`.
- Warm reboot #2 into default Daily Mode: `===
  VERIFY_738_WARM_REBOOT2_DAILY_START 2026-12-17T18:34:33Z ===`, one
  `sudo -n systemctl reboot` (also initiated from Debug Mode); SSH returned
  at 18:35:19Z (uptime 18.46 s) in Standard Daily Mode. Two consecutive clean
  warm reboots fixed B-205. Both warm reboots were initiated from Debug Mode
  (Debug → Debug and Debug → Daily); a warm reboot initiated from Standard
  Daily Mode was not separately exercised, though the kernel binary and
  reboot-notifier path are identical.
- Standard Daily Mode checks (`arch-elish-csot.conf`): `Linux elish 7.3.8 #6
  SMP PREEMPT Fri Dec 18 02:19:14 CST 2026 aarch64`; cmdline `console=tty0
  loglevel=7 systemd.gpt_auto=no cma=256M nowatchdog
  workqueue.watchdog_thresh=0` (no `elish.debug=1`, no
  `irqchip.gicv3_pseudo_nmi=1`); `elish-debug.service` `inactive (dead)` with
  `ConditionKernelCommandLine=elish.debug=1 was not met`; no `usb0` gadget
  and netconsole silent (25140 lines); vmlinuz `2f577d19…`;
  `/dev/fastrpc-sdsp` and `/dev/dma_heap/adsp-rpc-remote-heap` present;
  fastrpc/CMA dmesg clean (same CMA pool and assigned remote-heap, 0 heap
  errors); 0 failed units; gdm, hexagonrpcd-sdsp and iio-sensor-proxy active;
  GNOME session `elish` seat0 tty2; wlp1s0 Wi-Fi connected; Bluetooth
  controller `elish` default; audio card0 Pro + PipeWire; adb online;
  `cma_alloc_success 8`, `cma_alloc_fail 0`.
- Daily stress `VERIFY_738_DAILY_*` (18:35:54Z–18:37:38Z, monotonic
  52.61–156.09 s): 3 Android apps, 128 MiB dd+adb push (103 MB/s)+depmod and
  3 torture rounds (10 s idle + 64 MiB push + 8 s 4-job io_uring fio
  203–492 MiB/s r/w + force-stop/relaunch) + 30 s idle -> `ALL_DONE`.
  Apps/push/dd/depmod rc=0; all 3 fio runs printed complete 8001 ms reports
  with short=0/dropped=0, while the Daily script's `fio_rc` captured `tail`'s
  status rather than fio's (the Debug script used `PIPESTATUS[0]`). Post-run
  dmesg strict lockup signatures = **0**; no lockup/WARNING/kernel
  error/fastrpc error after t=30 s (10 WARNINGs, all pre-existing boot-time
  SPMI/clk at t<2 s). Host netconsole post-reboot segment (1584 lines) strict
  lockup matches = **0**.
- Safety: no commits/pushes, no slot switches or reflashes, no Wi-Fi/network
  configuration changes. Device left healthy in Standard Daily Mode on
  `7.3.8-2`. Logs are redacted in the device scratch directory; host log is
  `elish-pnmi-netconsole.log`.

### Host and parity checks (2026-12-18)

- `check-kernel-patches.sh --patches configs/kernel/patches --tree
  .build/kbuild/src/linux-elish-7.3.8`: 12 patches, reverse fuzz 0 clean,
  digest `0bba79258b5aca9a349110406e870da00f81e73e455a3aea130cb364b7b0a055`.
- `check-kernel-quality.sh --checkpatch`: 12 findings, 12 baselined, 0 new, 0
  stale; W=1 `drivers/misc/fastrpc.o` compile 0 warnings and `--w1-log` 0
  new; `check-kernel-config.sh` 14/14 requirements hold.
- `TMPDIR=/tmp bash tests/run.sh`: `9 step(s), 0 failed`.
- `check-package-quality.sh --allow-missing-namcap` passed (namcap skipped on
  x86_64 host); `check-kernel-headers.sh` passed.
- GitHub Actions parity: `build-boot.yml`, `build-full-image.yml`,
  `publish-pacman.yml` run the same `scripts/build-kernel.sh` with
  `KERNEL_W=1` (all fragments including `92-debug-observability.config` and
  `0012`), `check-kernel-patches.sh`, `check-kernel-quality.sh`,
  `build-kernel-pkg.sh` and `check-package-quality.sh --require-namcap`; all
  package paths use `linux-elish-[0-9]*` globs so `pkgrel=2` works unchanged.
  `ci.yml` runs `tests/run.sh` and host-only `checkpatch`; `build-rootfs.sh`
  enables `elish-debug.service` and `make-esp-image.sh` emits the `-debug`
  boot entries for both panels on the same kernel binary.

## 7.3.8-8 charging, thermal and suspend verification (CSOT, 2026-12-19)

Package `linux-elish 7.3.8-8` / `linux-elish-headers 7.3.8-8` installed by
`pacman -U` on the running device (no rootfs reflash; old userspace
`elish-fastcharge` service/script absent). Kernel `7.3.8 #15`, vmlinuz
`543608923ebb5d346025f58cb3ed142404d0d32a052257837f818e24d2fad66b` on
`/usr/lib/modules/7.3.8/vmlinuz` and `/boot/vmlinuz-linux-elish`; patchset
`355062e89ccb663e5ab428dbd26701385a8d3f701a33bc7ed208ff90f89970cc` (13
patches); checkpatch 12 baselined / 0 new; host `tests/run.sh` with
`TMPDIR=/tmp`: `9 step(s), 0 failed`; `sha256sum -c` on all 8 kernel
artifacts passed. The package build was incremental (compiled only
`qcom_smbx.o` for this revision; link/modules 323 s, warnings 0).

- Boot/probe: dmesg `sc8551 15-0065/0066: SC8551 master/slave probed (part id
  0x51)` and `sc8551 CP manager ready (limits Vbus=12000000 Ibus=6200000
  Fcc=12400000, PDO=8000000..11000000 uV)`; power supplies `battery`,
  `bq27z561-0/-1`, `pm8150b-charger`, `sc8551-master/slave`,
  `tcpm-source-psy-*`. Debugfs defaults: `max_temp=500 cutoff_temp=550
  lock=0 sensor_fault=0 topoff_soc=80 auto=1`; SMB5 `current_max=500000`
  after probe (the getter now reads the programmed ICL register, not the
  stale AICL status).
- Fast charge (PD charger replugged after boot; PPS online=2): at uptime
  149 s, pack current 9.061 A at 4.527 V (41.0 W), SOC 72 %, pack
  temperature 40.4 °C, `faults=0`, `cp=111`, TCPM 9 V PPS, request
  10.564 V / 5.4 A; both pumps delivered (master/slave input ~2.9 A /
  2.35 A in steady samples). 7.3.8-7 reached 9.679 A at 4.302 V
  (~41.6 W) with faults 0. The reset/recovery regressions were run on
  7.3.8-7 and `sc8551_cp_manager.c` is unchanged in 7.3.8-8: a controlled
  target-fcc dip (10 A -> 4 A -> 10 A) recovered normally; forcing TCPM's
  live limit to 3 A was corrected to 5.4 A within one regulation tick;
  forcing an idle pump at 11 V (`VBUS_ERRORHI` state) triggered `pumps
  idle ... restarting at 8244mV` and switching resumed. At high SOC the
  log recorded pump-idle
  restarts at 159 s (`8804 mV`), 274 s (`8846 mV`) and 784 s (`8886 mV`)
  during CV/low-power transitions; low-power topoff handed off at SOC 74 %
  (VBAT 4355 mV) and voltage topoff at SOC 77 % (VBAT 4572 mV).
- Thermal protection (synthetic debugfs thresholds; defaults restored):
  `max_temp=300 cutoff_temp=450` throttled the target to 2 A (`req_curr=1400`
  mA, pumps still on, `lock=0`); `cutoff_temp=320` produced `cp=000`, TCPM
  fixed 9 V / 3 A, `thermal lock=1`, `pm8150b-charger/current_max=1500000`,
  SMB5 input `current_now` ≈ 1.49 A, pack current ≈ 1.65 A at 4.24 V
  (≈ 7 W), `faults=0`. Restoring `cutoff_temp=550` then `max_temp=500`
  cleared the lock with the production defaults back in place, re-entered
  PPS and resumed pumping.
- Topoff/re-arm: default 80 % (`topoff_soc=80`); handoffs logged as above;
  at SOC 76 %, the 120 s dwell cleared after `topoff_soc` was briefly set
  to 83 (then restored to 80) and logged `SOC 76%: topoff dwell done, fast
  charge re-armed`, PPS resumed; at SOC 80–81 % with default 80 % the
  manager remained on the SMB5/topoff path (recorded neutrally).
- Suspend/resume: before suspend, pumps active (`tcpm=2/8.88 V/2.2 A`,
  `cp=110`, `pps=1`, `topoff_soc=100` used temporarily to keep pumps on at
  SOC 80 %); `systemctl suspend`; user pressed the power key; dmesg
  `PM: suspend entry (s2idle)` at 790.45 s and `PM: suspend exit` at
  791.94 s; post-resume `tcpm=2/9.0 V/4.15 A`, `cp=111`, `pps=1`,
  `faults=0`; `topoff_soc` restored to 80 and SMB5/topoff path applied at
  SOC 81 %.
- Known platform behavior: with the charger connected across a reboot TCPM
  can report a non-PD/fixed 5 V source after boot until the cable is
  unplugged/reinserted; retained as-is and not a defect of this change.
  Natural discharge below 75 % with the charger plugged was not run; the
  re-arm path was exercised with the threshold nudge above. Full-flash
  image acceptance of the 14-patch kernel and Debug/Daily Mode stress on
  7.3.8-8 remain pending.

## 7.3.8-9 charge pause/limit and UI verification (CSOT, 2026-12-19)

Package `linux-elish 7.3.8-9` / `linux-elish-headers 7.3.8-9` was installed
with `pacman -U` on the running device (no rootfs reflash; overlay files were
copied and verified by SHA-256 and mode). Kernel `7.3.8 #16`;
`/usr/lib/modules/7.3.8/vmlinuz` and `/boot/vmlinuz-linux-elish` both equal
`ae6560711cea4df749d9658ce1385792c7580565d2a51292ab9de60c9a01a8c4`;
patchset `931470c70eb0e52de91ec70639d84db9d6f7aa32adf6f400276f8825246c9439`
(14 patches). Host gates: `check-kernel-patches.sh` 14 patches, checkpatch 12
baselined / 0 new, `TMPDIR=/tmp bash tests/run.sh` `9 step(s), 0 failed`
(including `tests/test-charge-control.sh`, 60 checks), and `sha256sum -c` on
the kernel artifacts. The built-in `sc8551_cp_manager.o` was recompiled and
the image relinked (247 s reported, warnings 0). The device's active GDM
session at test time was Denial (the maintainer's own setup); it was not
changed, and the production target remains GNOME 51.2.

- Service/UI bring-up: `elish-charge-control.service` (Type=dbus) was active
  and owned `org.elish.ChargeControl`; `elish-charge-control --status`
  reported `kernel_available=true` with the disabled defaults. The
  GTK4/libadwaita app launched in the active Wayland session: screenshot at
  19:51 showed battery 69 % (Discharging), `Off (normal charging)`, the
  enable/pause switches, the 50/80/90 limit buttons and top-right **Apply**.
  A D-Bus Apply of `(true, true, 80)` while unplugged updated the app to
  `Paused` after the poll. On the user's touch operation (enable on, pause
  off, 80 % selected) and Apply at 20:00: config `enabled=true paused=false
  limit=80`, debugfs `charge_limit=80 charge_paused=0 charge_hold=0`,
  status `Active, limit 80%`, battery 73 % Charging 3.98 A (screenshot 20:01).
- Pause with charger connected: Apply `(true, true, 90)` while actively
  charging produced `charging paused by user control`, `charge_hold=1`,
  `charge_limit=90`, `charge_paused=1`, `cp=000`, `pps=0`, TCPM fixed
  9 V / 3 A, SMB5 `online=0 status=Discharging current_now=0`; pack current
  went +3.80 A to -0.90 A (the tablet runs from the battery while charging is
  held). Disabling the master switch `(false, true, 90)` cleared
  `charge_limit=0 charge_paused=0 charge_hold=0` and resumed charging.
- Limit with charger connected: Apply `(true, false, 50)` at SOC 69 % logged
  `SOC 69% reached charge limit 50%: charging held` with `charge_hold=2`,
  `charge_limit=50`, `charge_paused=0`, `cp=000`, `pps=0`, TCPM fixed
  9 V / 3 A, SMB5 suspended, battery Discharging -0.87 A, `faults=0`. Raising
  the limit to 90 released the hold (`charge_hold=0`), PPS and both pumps
  returned, and pack current ramped 1.6 A to 3.8 A in 12 s with faults 0. With
  limit 80 active, charging continued at SOC 74-76 % and then logged
  `SOC 80% reached charge limit 80%: charging held` at 20:07:55 (capacity
  80 %, Discharging -0.84 A, `charge_hold=2`, `cp=000`, `pps=0`, `faults=0`).
- Stop/start/reload: `systemctl stop` while held wrote 0/0 and charging
  resumed; `systemctl start` re-read the saved limit 50 and re-entered hold=2;
  editing the config file to disabled/80 and running `systemctl reload` logged
  `reloaded enabled=False paused=False limit=80%` and resumed charging.
- Suspend/resume: (1) limit 50 hold active: `systemctl suspend` at 19:57:12,
  user pressed the power key to wake at 19:57:48 (36 s s2idle); after wake
  `charge_hold=2`, `charge_limit=50`, `charge_paused=0`, `cp=000`,
  `pps=0`, SOC 70 % unchanged, faults 0. (2) policy disabled and charging
  active: suspend at 19:58:44, power-key wake at 19:58:58 (14 s); after wake
  battery status Charging, current 6.25 A, `cp=1`, `pps=1`, faults 0.
- Repeated non-fatal `WARNING ... tcpm.c:1999 tcpm_vdm_discovery_work`
  messages appeared during PPS renegotiation; charging continued with
  `faults=0`. TCPM source is unchanged by patches 0013/0014; this warning is
  reported separately, not fixed here.
- Remaining gaps: natural 2-point re-arm by battery drain, the GNOME-session
  window/app-grid check (current device session is Denial), and full-flash
  acceptance of the 14-patch image/Debug/Daily stress on 7.3.8-9.

## 7.3.8-13 simulated bypass and bilingual UI verification (CSOT, 2026-12-19)

Final package `linux-elish 7.3.8-13` / `linux-elish-headers 7.3.8-13` was
installed with `pacman -U` (no rootfs reflash; overlay files were synced and
verified by SHA-256/mode). Kernel `7.3.8 #20`;
`/usr/lib/modules/7.3.8/vmlinuz` and `/boot/vmlinuz-linux-elish` both equal
`984e3814b8c7167333e75aeab6e333514b74ff6dcffea26de8974da8881eded8`;
patchset `87933bd7affd068b77e41f5fb2d516cc208889628cea129ba8658d21bb5926a7`
(16 patches). The incremental build recompiled the manager, dual fuel gauge
and bq27xxx and relinked (275 s, warnings 0). Host gates:
`check-kernel-patches.sh` 16 patches, checkpatch 12 baselined / 0 new,
`TMPDIR=/tmp bash tests/run.sh` `9 step(s), 0 failed` (including
`tests/test-charge-control.sh`, 69 checks) and `sha256sum -c SHA256SUMS`
passed. Intermediate 7.3.8-10/11/12 packages were not accepted: release 10
did not set `charge_held` in the bypass path (hold reported 0 and release
never fired), release 11 used filtered AverageCurrent (slow swings that did
not settle), and release 12 read the wrong gauge register index; release 13
fixes all three. Synced overlay hashes: backend
`1227f02f9c1c26dc11a67d18a1d32c16a9221c7b1c38a9a95b2d856bccd83493`, app
`7e3ed336036794b96d7ea33e4781253ad1769dd53f5dd31e0b3069d2f2edff5e`, desktop
`25115bcf1deff0598e8eb8177dd1c0fc80c3d04d4291bf2a96b86c7ec19851de`.
The active GDM session at test time was GNOME 51.2; session configuration
was not changed.

- Limit 80 simulated bypass: with `enabled=true paused=false limit=80`, the
  charger connected at SOC 78 and fast-charged to 80. At 21:22:50 the log
  showed `SOC 80% reached charge limit 80%: charging held` then
  `simulated bypass enabled (ICL 500 mA)`; `charge_hold=2`,
  `charge_bypass=1`, `cp=000`, `pps=0`, `smb5=1`, `faults=0`, TCPM fixed
  9 V / 3 A. Within about 12 s the controller stepped ICL 500 -> 350 -> 300
  -> 250 mA; `battery/current_now` fell from 2.51 A to 0.08 A -> -0.02 A
  and settled at +4 mA (the filtered `current_avg` decayed to Discharging).
  Battery stayed at 80 %, SMB5 input ~240 mA at 9.0 V supplied the tablet,
  and faults stayed 0.
- Release and re-apply limit: D-Bus `Apply(true,false,90)` cleared the hold
  and bypass (`hold=0 bypass=0 bypass_icl=0`), logged
  `charging resumed (charge control released)` and pack current ramped
  2.32 -> 4.38 A within 4 s. Disabling with `Apply(false,false,80)` cleared
  `charge_limit`/`charge_paused` and bypass and resumed 4.37 A. Re-applying
  `Apply(true,false,80)` at SOC 80 immediately re-entered hold=2/bypass=1,
  ICL 500 -> 250 mA and `current_now` 4.0 A -> 0.058 A in 9 s; the config
  file ended `enabled=true paused=false limit=80`.
- Pause simulated bypass: `Apply(true,true,90)` while charging gave
  `charge_hold=1`, `charge_bypass=1`, `charge_paused=1`, `charge_limit=90`,
  `smb5=1`, `cp=000`, `pps=0`, `faults=0`; log `charging paused by user
  control` + `simulated bypass enabled (ICL 500 mA)`. `current_now` fell
  2.75 A -> 0.447 A -> 0.082 A -> 0.031 A in 11 s while ICL settled at
  300 mA. Releasing/disable returned to normal charging.
- Suspend/resume with limit hold: `systemctl suspend --no-block` at 21:26:00
  (journal `PM: suspend entry (s2idle)`), user power-key wake at 21:26:13
  (13 s s2idle). After wake the service was active, `charge_limit=80`,
  `charge_paused=0`, `charge_hold=2`, `charge_bypass=1`, `bypass_icl=350000`
  (settled to 300000), `smb5=1`, `cp=0`, `pps=0`, `faults=0`, charger
  online, SOC 80, `current_now=+24 mA` then -12 mA; dmesg logged the
  post-resume `simulated bypass enabled (ICL 500 mA)`.
- Bilingual UI in GNOME 51.2: the GTK app launched in the active GNOME
  session; AT-SPI accessibility reported frame titles `Charging Control`
  with `ELISH_CHARGE_CONTROL_LANG=en` and `充电控制` with
  `LANG=zh_CN.UTF-8`. `org.elish.ChargeControl` GetStatus then reported
  `Held=true`, `HoldReason=limit`, `Bypass=true`, `BypassIcl=300000`,
  `Capacity=80`, `BatteryStatus=Discharging`, `Error=''`. The Chinese window
  remains open on the device; GNOME's screenshot D-Bus interface denies
  non-shell callers, so there is no GNOME screenshot (earlier Denial
  screenshots are `.build/tmp/charge-app*.png`); GNOME touch Apply was not
  re-tapped (touch Apply was verified under Denial on 7.3.8-9).
- Remaining gaps: natural 2-point limit re-arm by battery drain (verified
  earlier on 7.3.8-9; final 7.3.8-13 test held at 80 %), full-flash
  acceptance of the 16-patch image/Debug/Daily stress, and the earlier
  non-fatal TCPM `tcpm_vdm_discovery_work` warning (not fixed here).

### Host/CI package publication check (2026-12-19)

This was not a device retest: the tablet was not re-synced, installed or
rebooted for it. On the pushed standalone-package series (`336829d` through
`c49dcfa`):

- Local checks: `TMPDIR=/tmp bash tests/run.sh` reported `9 step(s), 0 failed`;
  `tests/test-charge-control.sh` passed 94 checks; makepkg built
  `elish-charge-control 1.0.0-2` (aarch64) and the package quality gate with
  `--require-namcap` passed.
- `ci` run 50503882363 succeeded.
- `publish-pacman` run 50503882472 (36m34s) built and signed all seven
  packages and uploaded `pacman-latest`; `REPO-INFO` reports `signed=yes` and
  seven package entries including `elish-charge-control-1.0.0-2-aarch64.pkg.tar.zst`
  and its `.sig`.
- `build-full-image` run 50503924206 succeeded in both jobs and uploaded
  `elish-flashable-boot-20261219` and `elish-flashable-rootfs-20261219` plus
  the internal boot stage.

Problems exposed and fixed during this publication: patch `0013` repeated
baseline `CHARGING_ENABLE_CMD` hunks and failed pristine-source CI; two
`dtbs-check-baseline.txt` entries still carried the 480 max-temp encoding;
`GLibUnix.signal_add` is absent on Ubuntu 24.04 PyGObject, crashing the
service D-Bus checks; and clean-chroot namcap reported `glib2` missing from
the `elish-charge-control` `depends`. The fixes and guards are recorded in
[AGENTS.md](../AGENTS.md), [pacman-repo.md](pacman-repo.md) and
[rebuild.md](rebuild.md).

## 2026-12-20 speaker and fingerprint port: host verification and live install (fingerprint verified usable)

Follow-up: fingerprint support is verified usable on the FPC unit (see the
2026-12-20 FPC fingerprint section below, B-212-B-214); the audio and fresh
full-flash device checks remain pending.

This run was host build/package verification plus an in-place install of the
affected packages and files on the live CSOT unit. The device was **not**
rebooted, no slot was switched and no partition was erased or written; audio,
kernel and suspend/power acceptance remained pending the user's reboot test
(B-210, B-211), while fingerprint support was subsequently verified usable.

Host evidence:

- Kernel: fresh `linux-elish-7.3.8.tar.gz` extraction; all 25 patches applied
  with `--fuzz=0`, patchset
  `c9ea803b749e367b47e72ae150a9d253540e118c0603d89e5f4d6f1c8dccd7ed`; clean
  rebuild 878 s (under concurrent package builds), four DTBs, all 23
  `config-requirements` hold; checkpatch 23 findings / 23 baselined / 0 new /
  0 stale; W=1 patched-file gate 0/0. The two compiler warnings were
  pre-existing upstream `qcom_fg.c` missing-prototype warnings in a file not
  touched by this series. `Image` sha256
  `9815786eba5f7d28dfb8d002cbf0137c2f382be8c3a84d62589045a93582d248`
  (51,376,640 B), `Image.gz` sha256
  `00308f886de98bf8ab42f7dd4f7f7d3aab3758a3cd32d2183edfe4833d79dc66`
  (16,271,498 B); `linux-elish`/`linux-elish-headers` 7.3.8-14 built and
  passed `check-package-quality.sh`/namcap.
- DTB gates (2026-12-20, local dtschema venv): `--dt-binding-check` passed for
  the touched `input/goodix-fingerprint.yaml` and
  `input/xiaomi,elish-fpc-qsee.yaml` (scoped with `DT_SCHEMA_FILES`, rc 0);
  `--dtbs-check` reported 80 findings, 80 baselined, 0 new, 0 stale (20 per
  DTB across the four DTBs). DTB inspection: CSOT/BOE carry `fingerprint {
  compatible = "goodix,gf3626"; firmware-name = "gfenu"; }`; the `-fpc`
  variants keep that node `status = "disabled"` and add `fingerprint-fpc {
  compatible = "xiaomi,elish-fpc-qsee"; firmware-name = "fpcenu"; }`.
- Local packages (aarch64 chroot): `qsee-supplicant 0.1.1-1` (make check
  passed), `libfprint 1.94.100-7` (5 tests OK, 1 skipped `fpi-assembling`, 0
  failed; local `0004` include fix; LTO stripped for `--wrap`),
  `elish-speaker-compressor 0.1.0-1`, `pipewire-pulse 1:1.6.12-4` (RUNPATH
  restored to `/usr/lib/pipewire-0.3`), `wireplumber 0.5.21-3`, `libpulse
  17.0+r134+g77d25a1e6-5`. Local package cache: 10 checked, 0 need rebuild.
  Namcap/quality gate: OK for the six new packages and both kernel packages
  (the split-package `pipewire-pulse -> pipewire` symlink is allowlisted).
- Host regression: `TMPDIR=/tmp bash tests/run.sh` -> `9 step(s), 0 failed`.
- Device firmware staging (ignored, never committed): 9 `fpcenu.*` + 9
  `gfenu.*` extracted read-only from `modem_a` (identical hashes in
  `modem_b`). On this unit `fpcenu.mdt` (`5d227ee6...`) and `fpcenu.b01`
  (`f1bea519...`) differ from arch4elish's reference hashes; the other seven
  `fpcenu` files match. The unit's own TA is used for the test.

Live-device install (no reboot):

- Installed with `pacman -U`: `linux-elish 7.3.8-14`, `linux-elish-headers
  7.3.8-14`, `qsee-supplicant 0.1.1-1`, `libfprint 1.94.100-7`, `fprintd
  1.94.5-2`, `elish-speaker-compressor 0.1.0-1`, `pipewire-pulse
  1:1.6.12-4`, `wireplumber 0.5.21-3`, `libpulse 17.0+r134+g77d25a1e6-5`.
  The kernel hook copied `/usr/lib/modules/7.3.8/vmlinuz` to
  `/boot/vmlinuz-linux-elish` (sha256 `9815786e...`) and mkinitcpio rebuilt
  both initramfs images (18,592,657 B each).
- Synced overlay/firmware files: `HiFi.conf`, udev rules 60/61,
  `/etc/pam.d/gdm-fingerprint`, `/etc/polkit-1/rules.d/50-elish-fprint.rules`,
  and all 18 `fpcenu.*`/`gfenu.*` firmware files; modes 0644 root:root
  (`/usr/libexec/fpcqsee-fprintd` 0755), SHA-256 values equal the repository
  and build artifacts. `pacman -Qkk` shows only the expected `/boot` vfat
  mode/mtime differences and depmod metadata mtimes.
- `/boot/dtbs/qcom` carries all four DTBs with hashes matching the build:
  csot `f41fe1924f233c5cb49dfe129544bbbd94fc025f72d794c3d298f37758639d3c`,
  boe `eff69668714e2af0fad2850789bc16d33234861c7be1a7c8935dd9a386002fa8`,
  csot-fpc `6ad6974bbdfb69ae902a1da43c0cb33d82f6c8ff72acf9e08cd5d7588c22b10a`,
  boe-fpc `40f5f4a679886e59873567070867adb9d31e0a419e26007f4087f7ecdb1fe985`.
- Loader: six existing Goodix entries kept; six FPC entries added
  (`arch-elish-{csot,boe}-fpc{-debug,-fallback}.conf`) with matching
  options/initrds; `loader.conf` default is now
  `arch-elish-csot-fpc.conf`. Backups: `/root/elish-backup-20261220/` on the
  device and `.build/device-backup/20261220/` on the host. (Superseded by the
  three-entry menu in the FPC bring-up section below.)
- The running kernel stayed the pre-reboot 7.3.8 `#20`; the device was not
  rebooted. Device verification of fingerprint enrollment/GDM unlock, audio,
  volume curve and suspend/resume is **pending**.

## 2026-12-20 FPC fingerprint bring-up, fixes and device verification (B-212-B-214)

Follow-up to the host-install section above, run on the live CSOT FPC unit.
No partition, slot or image was written; reboots were performed by the user,
and the temporary fprintd debug drop-in was removed before the final state
check. The unit's FPC TA is `fpcenu` from its own modem partition
(`HWID 0x1811`); `fpc_qsee_hw` binds the `xiaomi,elish-fpc-qsee` node.

Fixes landed during bring-up:

- Kernel `0025-elish-fpc-qsee-hw.patch`: FPC DTSI GPIO23 interrupt changed
  from `IRQ_TYPE_EDGE_RISING` to `IRQ_TYPE_EDGE_BOTH` so both press and lift
  edges notify; `scripts/build-kernel.sh` asserts the property and
  `tests/run.sh` guards it. `linux-elish`/`linux-elish-headers` rebuilt as
  `7.3.8-15` (25-patch series, patchset
  `c4b7c91ab085921dd9a4999100e9aa0bd483a47670e807b0d94386211ec7cd7f`;
  `Image` 51,376,640 B, sha256
  `35ebf8aedcf60d41b9d47c969c709b6f9b4a1f504441ba9842f2fd18e5c09d5e`).
- Local `libfprint` `0005-fpcqsee-wait-hardening.patch`: re-check the TA
  finger-lost state in 100 ms slices, re-read `irq_count` after poll
  timeouts, acquire with `WAKEUP_SETUP -> CAPTURE(wait_for_finger=1)` directly
  (no interleaved `CHECK_FINGER_LOST` and no blocking initial lift wait), and
  confirm both positive and zero `CHECK_FINGER_LOST` results with a
  capture-probe presence query. Retry scans report
  `FP_DEVICE_RETRY_REMOVE_FINGER`.
- Local `libfprint` `0006-fpcqsee-always-on.patch`: set
  `dev_class->temp_hot_seconds = -1`, matching upstream FPC/Goodix drivers,
  so the generic 3-minute temperature model no longer disables the sensor
  during long enrollment or lock-screen verification. Requires
  `libfprint 1.94.100-18`; the installed package is that release.
- `packages/local/libfprint/fpcqsee-fprintd`: retry
  `systemctl restart qsee-app-loader@fpcenu.service` up to 10 times, 1 s
  apart, and warn rather than abort if the loader restart transiently fails
  with `errno=22`; fprintd then starts.
- `tests/run.sh` static guard now checks the dual-edge DTS property, `0005`
  capture-probe strings, `0006` `temp_hot_seconds = -1` and the wrapper
  retry.

Device observations and results (2026-12-20):

- Running kernel after the user's reboot: `Linux version 7.3.8 ... Sun Dec
  20 19:02:37 CST 2026`, package `linux-elish 7.3.8-15` with headers
  `7.3.8-15`; FPC DTB interrupt flags read back as `0x17 0x03`
  (`IRQ_TYPE_EDGE_BOTH`).
- FPC SDK probes on the device (static aarch64 binaries under `/tmp`, not
  committed) established: `WAKEUP_SETUP + CAPTURE(wait_for_finger=1)` returns
  status 1 with no finger and 0 while a finger is down; `CHECK_FINGER_LOST`
  can stay latched at 0 after a capture even when the finger is removed.
- Before `0006`, libfprint logged repeated `Device disabled to prevent
  overheating` / `verify-disconnected` during lock-screen verification and
  interrupted enrollment; after deploying 17/18 every fprintd start logs
  `Not updating temperature model, device can run continuously!`, and long
  enrollment/verification no longer trips the thermal model.
- Enrollment on the FPC path completed all 37 stages (`Enroll result=0
  remaining=0`, `enroll_cb: result enroll-completed`) and persisted
  `left-index-finger` (`fprintd-list elish`). An earlier saved test print
  failed verification and was backed up to `/root/fprint-backup-20261220-202914`
  on the device and cleared before the successful enrollment.
- Final verification with `libfprint 1.94.100-18`: `fprintd-verify elish`
  returned `Verify result: verify-match (done)` and `VERIFY_RC=0`; fprintd
  logged `Identify status=0 matched=1 update_flag=660 result_flag=1` and
  `fpc finger-lost wait: capture probe confirms finger gone`, followed by
  `verify_cb: result verify-match`.
- Loader wrapper retry was exercised live: at 20:35:31 the first
  `qsee-app-loader@fpcenu` restart logged `stage=acquire errno=22 message="Invalid
  argument"`; the wrapper retried and the loader was `application_loaded` at
  20:35:33 with fprintd active. Later `systemctl restart fprintd` runs at
  20:36:21 and 20:42:40 started cleanly.
- Residual: with `libfprint 1.94.100-17`, a cold-boot first enrollment attempt
  once returned TA `0xe9c2813f` at BIO_ENROLL (`FPC enrollment failed at
  enroll sample: -373128897`) before reopening enrollment succeeded.
  `1.94.100-18` adds capture-probe confirmation when `cmd1 > 0` to rule out a
  false lift; the final verify passed and fingerprint support is verified
  usable.

Host gates after the fixes (2026-12-20):

- Kernel: 25 patches at `--fuzz=0`; 4 DTBs; 23 config requirements hold;
  `--dt-binding-check` rc 0; `--dtbs-check` 80 findings, 80 baselined, 0 new,
  0 stale; checkpatch 23 findings, 23 baselined, 0 new, 0 stale.
- Packages: `libfprint 1.94.100-18` tests 5 OK / 1 skipped / 0 failed and
  namcap OK; `linux-elish`/headers 7.3.8-15 namcap OK earlier; local package
  cache 10 checked, 0 need rebuild.
- Regression: `TMPDIR=/tmp bash tests/run.sh` -> `9 step(s), 0 failed`.

Boot-menu follow-up: the user requested removing the extra fingerprint/cross-panel
entries after FPC was confirmed working. `scripts/make-esp-image.sh` now writes
only each panel image's original three entries (standard, debug, fallback;
`arch-elish-<panel>{,-debug,-fallback}.conf`) with the panel's FPC DTB by
default; `scripts/verify-boot-payload.sh` rejects extra entries and the tests
cover the 3-entry layout. The device was at the boot menu and unreachable over
SSH at the time of this change, so the live `/boot` menu sync remains pending;
`build-full-image` run `50637815270` (commit `19fd7b7`) passed both jobs
and uploaded `elish-flashable-boot-20261220` / `elish-flashable-rootfs-20261220`
with the three-entry ESP menu. Live device `/boot` was then synced over SSH:
exactly `arch-elish-csot.conf`, `-debug.conf` and `-fallback.conf` remain,
`loader.conf` defaults to `arch-elish-csot.conf`, all three point to
`sm8250-xiaomi-elish-csot-fpc.dtb`, and the previous 12-entry loader was backed
up to `/root/boot-loader-backup-20261220-232409`; no reboot was performed.

Final device state: `fprintd`, `qsee-supplicant` and
`qsee-app-loader@fpcenu.service` active (no `fpcmenu` unit); packages
`linux-elish 7.3.8-15`, `linux-elish-headers 7.3.8-15`, `libfprint
1.94.100-18`, `fprintd 1.94.5-2`, `qsee-supplicant 0.1.1-1`; both
`/etc/systemd/system/fprintd.service.d` and `/run/systemd/system/fprintd.service.d`
removed; `fprintd-list elish` lists `left-index-finger`. The final install
was verified without a further reboot; fingerprint support is verified usable.
The Goodix GF3626 path is included in the same kernel and package set.

## 2026-12-21 Airoha AG3335 GNSS bring-up (B-218–B-220)

Host gates:

- 27-patch series applies at `--fuzz=0` on a fresh pinned 7.3.8 extraction;
  patchset `62f0dfeae0259e12baa9e4ebef9463b146f63a846d016fa65d660abfc3f456a3`.
- checkpatch 28 findings / 28 baselined (0 new, 0 stale); dt-binding check
  passes; dtbs_check 80 findings / 80 baselined (0 new, 0 stale); 28
  `config-requirements` hold; Image sha256 unchanged
  `42a537e18abac6ffac5d82c9068091687a9c4699cc0f56e3ae95852f0933ffd2`; the
  four DTBs were rebuilt (CSOT FPC sha256
  `4231468d1c41177c8b362f375909f30c60afb8cc6a9afebbea59d2f9756e2bc7`).
- `tests/test-gps-airoha.sh` passes all PTY/static checks;
  `tests/run.sh` passes `9 step(s), 0 failed`. `elish-airoha-gnss 1.0.0-1`
  built in the aarch64 chroot; local package cache and provenance checks pass.
  After user authorisation to package the vendor firmware, `1.0.0-2` adds the
  five pinned AG3335 images (build-fetched, SHA-256 verified, untracked in
  git), the GeoClue drop-in, install-time service enablement and the
  `--ensure-firmware` pre-start; PTY tests cover both the no-write fast path
  and BROM auto-provisioning (including 4 KiB image padding and checksums).

Device observations (CSOT unit):

- 7.3.8-16 boot: `994000.serial: ttyHS1` appeared, pinctrl GPIO12–15 moved
  to `qup5`, `ttyHS0` (Bluetooth) stayed `998000.serial`, and all four DTBs
  carried the `airoha-gps`/UART nodes. `/dev/airoha_gps` was absent and
  `/sys/bus/platform/devices/airoha-gps/driver` did not exist (B-219).
- 7.3.8-17 boot: `airoha_gps` bound, `/dev/airoha_gps` was created, and
  dmesg logged `airoha_gps airoha-gps: Airoha AG3335 GPS power controller
  ready`. A short raw capture on `/dev/ttyHS1` at 115200/921600 showed the
  AG3335 BROM banner and `Leaving the BROM`; the chip had no usable
  firmware in its own flash.
- `--no-write` verified the BROM/DA protocol against the live receiver:
  DA upload, 4-byte complement challenge (`c0 0c 3f f3`), DA baud switch to
  921600, and the 18-byte flash report
  `manufacturer=00ef device=0060/0016 mount=00000000 base=08000000
  size=00400000`. The helper's DA sync sequence and 4 KiB `0xff` padding
  were corrected against the live protocol and covered by the PTY test.
- With explicit user approval, `elish-airoha-gnss --provision --format
  --confirm-write --verbose` erased the GNSS chip's 4 MiB SPI flash and
  wrote `partition_table.bin` (0x08000000), `ag3335_bootloader.bin`
  (0x08003000), `gnss_demo.bin` (0x08013000) and `gnss_config.bin`
  (0x083ff000). Flash content is not exposed by `/dev/ttyHS1`; the
  provisioning completion is proven by the bootloader running from flash.
- After the receiver reset, a raw capture at 921600 showed the bootloader log
  (`set CP10 and CP11 Full Access`, `hal_clock_set_pll_dcm_init`,
  `hal_emi_configure`, `rising freq to 384m level pass!`,
  `hal_flash_init`, `Jump to addr 0x8013000`). The GNSS firmware then
  emitted its banner `$PAIR021,AG3335M_V1.3.0.tms_1_20210628,...`, but
  stayed silent and produced no NMEA.
- Root cause of the silence (B-220): downstream `bcm4775` selects
  `gps_clk_default` on PM8150 GPIO3 (`func1`, `output-low`,
  `bias-disable`); mainline left PM8150 GPIO3 as `normal/input/low`.
  Setting `gpio3 func1` via `pinmux-select` and claiming it as a GPIO
  output-low live on 7.3.8-17 made the firmware operational: `$PAIR382,1*2E`
  returned `$PAIR001,382,0`, `$PAIR002*38` returned
  `$PAIR001,002,0`, and standard NMEA (`$GNGGA`, `$GNRMC`, `$GNGLL`,
  `$GNGSA`, `$GSV`, `$GNVTG`, `$GNZDA`; no-fix indoors) streamed once
  per second. Proprietary `$DACFOC_info`/`$TCFOC`/`$PAIR` lines were
  present on the wire and correctly dropped by the daemon filter.
- With the live clock workaround and the updated `elish-airoha-gnss`
  package, `elish-airoha-gnss.service` ran at 921600, logged
  `NMEA stream started ($GNGG)`, and served clean NMEA on
  `/run/elish-airoha-gnss/nmea.sock` (`$GNGGA,235945.012,...,0,0,,...`
  and subsequent sentences) while remaining `active (running)`.
- Patch 0027 now carries the permanent `gps_clk_default` state and
  `pinctrl-0` reference on `airoha-gps`; `linux-elish` and headers
  `7.3.8-18` were built and installed (`/boot/vmlinuz-linux-elish` sha256
  `42a537e1…`, CSOT FPC DTB sha256 `4231468d…`).
Post-reboot verification on 7.3.8-18 (2026-12-21):

- Device booted `linux-elish 7.3.8-18` / `linux-elish-headers 7.3.8-18` with
  `/boot/dtbs/qcom/sm8250-xiaomi-elish-csot-fpc.dtb` sha256 `4231468d…`.
  `airoha_gps` bound and `/dev/airoha_gps` existed.
- Without any helper, `/sys/kernel/debug/gpio` showed
  `gpio3 : out  low  func1   vin-0 no pull  push-pull  low  atest-1 dtest-0`
  on the PM8150 controller; the driver-core `pinctrl-0` application works.
- `elish-airoha-gnss.service` was enabled and active from boot, logging
  `serving NMEA on /run/elish-airoha-gnss/nmea.sock (tty /dev/ttyHS1, 921600
  baud)` and `NMEA stream started ($GNGG)`. A socket client received
  `$GNGGA,235944.012,,,,,0,0,,,M,,M,,*58` followed by `$GNGLL`, `$GNGSA`,
  `$GSV`, `$GNRMC`, `$GNVTG` and `$GNZDA` sentences; no proprietary
  `$PAIR`/`$DACFOC_info` lines appeared.
- Stop/start cycle: `systemctl stop elish-airoha-gnss.service` removed
  `/run/elish-airoha-gnss/nmea.sock` and drove GPIO46/GPIO158 low; starting
  again restored both high, logged the NMEA stream, and the socket again
  delivered `$GNGGA`. Stop/start leaves `gpio3` at `out low func1`.
- Probe: with the service stopped, `elish-airoha-gnss --probe --seconds 2`
  reported `DCXO type: 1`, `baud 921600: 2591 byte(s), NMEA detected`, other
  baud rates without NMEA, and exit 0. (Running probe while the daemon is
  active shares ttyHS1 and reconfigures its baud, so it must be run with the
  service stopped.)
- GeoClue: `gsettings get org.gnome.system.location enabled` defaulted to
  `false`, so `where-am-i` initially failed with `AccessDenied: Geolocation
  disabled for UID 1000`. With the GNOME location settings temporarily enabled
  (then restored to `false`), `where-am-i` ran, the daemon logged
  `client connected`, and GeoClue returned its GeoIP/WiFi fallback location
  (indoors, no GNSS fix). This confirms GeoClue consumes the NMEA socket once
  location services are enabled; GNSS fix acquisition itself still needs an
  outdoor sky view.
- Regressions: `bluetooth` active with `hci0` under `998000.serial`,
  NetworkManager and GDM active, zero failed systemd units; the 7.3.8-18
  Image is byte-identical to 7.3.8-17 (`42a537e1…`, only the DTBs changed).
  Audio playback was not re-exercised in this pass. Outdoor fix acquisition
  and GNSS suspend/resume remain to be tested.

Packaged firmware and automatic configuration (after the 7.3.8-18 reboot):

- `elish-airoha-gnss 1.0.0-2` was built in the aarch64 chroot and installed on
  the CSOT unit: the package carries `/usr/lib/firmware/airoha/` (five files),
  `/etc/geoclue/conf.d/50-airoha-gps.conf`, the service-enable install hook
  and `ExecStartPre=-/usr/bin/elish-airoha-gnss --ensure-firmware`.
  Restarting the service ran the pre-start and logged `GNSS firmware already
  running; no flash write needed` (no rewrite of the already-provisioned
  chip), then started the daemon and returned `NMEA_OK` from
  `/run/elish-airoha-gnss/nmea.sock`. The BROM auto-provision branch is
  covered by `tests/test-gps-airoha.sh` (PTY BROM/DA emulation); a real BROM
  erase/write was not repeated on this already-provisioned unit.
- Fresh images now include `elish-airoha-gnss 1.0.0-2` through the default
  local-package inventory and are therefore self-contained for GNSS firmware
  and GeoClue configuration; GNOME Location Services still default off
  (`gsettings` switch must be enabled for applications to receive locations).
- Indoor GNSS-only capture (2026-12-21, after the reboot): a 60-second
  `/run/elish-airoha-gnss/nmea.sock` sample and a direct serial probe saw
  zero satellites in view across GP/GL/GA/GB (`$GNGGA,...,0,0,,; $GNRMC,...,V`).
  `$PAIR067,1,1,1,1,1,0`, elevation mask 5° and minimum SNR 9 dB-Hz were
  confirmed, so no fix could be computed; outdoor/window fix acquisition is
  still pending.

## 2026-12-21 speaker DSP port, B-221 fix and 7.3.8-19 verification (CSOT)

Root cause (B-221) and kernel fix:

- During the `elish-speaker-dsp` device pass, only the left speaker produced
  sound. `sm8250_amp_addr()` parsed `cs35l41.N-004X` by reading `p[1],p[2]`
  (`"00"` for every amplifier), so all eight amps fell back to DAI order
  (`j<4` left = i2c3, `j>=4` right = i2c1) and `right_slot=2` selected TDM slot
  2 outside `rx_mask=0x03` (slots 0/1). Live module-parameter A/B and I2C
  readback proved `left_slot=0 right_slot=1` restores both channels.
- Patch `0001-sm8250-per-codec-tdm-slots.patch` now takes the speaker side
  from `codec_dai->component->name_prefix[1]` (`L` → left, else right), defaults
  `right_slot=1` and removes `sm8250_amp_addr()`.
  `configs/rootfs/etc/modprobe.d/50-snd-soc-sm8250.conf` uses `right_slot=1`.
  Patch `0019-cs35l41-ignore-pdn-done-timeout.patch` was corrected to land in
  the `CS35L41_INT_BOOST` branch, so the PDN timeout is a rate-limited warning
  instead of `Enable(0) failed: -110`. `linux-elish` / `linux-elish-headers`
  `7.3.8-19` built with patchset
  `69dba24b8293b29d0f021543f43bc6a9d2daf7b430f3584f867d724814f1aa11`
  (`Image` sha256 `3174a99b4f5aa27912df38ed0bd5be7a59e07f2ee4b73082014c4292c96814dc`).

Device verification (CSOT, 7.3.8-19 kernel package update, no rootfs reflash):

- Packages installed over SSH: `linux-elish 7.3.8-19`,
  `linux-elish-headers 7.3.8-19`; `/boot/vmlinuz-linux-elish` sha256
  `3174a99b…` equals `/usr/lib/modules/7.3.8/vmlinuz`; both initramfs images
  were rebuilt by `90-mkinitcpio-install`. `/etc/modprobe.d/50-snd-soc-sm8250.conf`
  has `tdm_slots=8 tdm_width=32 rx_mask=3 left_slot=0 right_slot=1 tx_mask=0`.
- Rebooted into `Linux 7.3.8 #9 SMP PREEMPT Mon Dec 21 12:54:33 CST 2026`
  (`uname -v`), booted the normal `arch-elish-csot.conf` entry (`/proc/cmdline`
  has no `elish.debug=1`; debug entry is still available in
  `/boot/loader/entries`). Boot backup of the previous `/boot` files is in
  `/root/elish-backup-20261221-audio/` on the device, and the stock
  `elish-speaker-compressor 0.1.0-1` package was copied to
  `/home/elish/` for easy rollback.
- Module parameters read back: `amp_slot_mode=0 left_slot=0 right_slot=1
  rx_mask=3 tdm_slots=8 tdm_width=32 tx_mask=0`. During stereo playback
  (`pw-play` 440 Hz left / 1200 Hz right, 4 s) all eight amps showed
  `0x2014=00000001` (GLOBAL_PWR), `0x2018=00003721`, `0x2c04=00000670`,
  `0x6000=0000bf7c`; `0x4820=00000100` on all four `L`-prefixed amps
  (TLH/TLL/BLH/BLL) and `0x4820=00000101` on all four `R`-prefixed amps
  (TRH/TRL/BRH/BRL), independent of the I2C bus (matches DT
  `sound-name-prefix`: `L` slot 0, `R` slot 1).
- `journalctl -k -b`: 0 `Enable(0) failed`, 0 `PUP timed out`, 0
  `Wake failed, re-enter hibernate: -42`, 8 demoted `Disable handshake timed
  out: -110` warnings at boot; all eight DSP firmwares loaded (`TLH/TLL/TRH/TRL/BLH/BLL/BRH/BRL`).
- UCM readback: all eight `Digital PCM Volume=800`, all eight
  `Analog PCM Volume=20`.
- `elish-speaker-dsp 0.1.0-1` remains installed with `elish-speaker-compressor`
  absent (`/usr/lib/ladspa/` contains only `elish-speaker-dsp.so`, WirePlumber
  has `99-elish-speaker-dsp.conf` and `61-elish-mic-format.conf`). PipeWire
  mapped `/usr/lib/ladspa/elish-speaker-dsp.so` (`maps=4`), and after a clean
  restart the filter node wired to `alsa_output.platform-sound.HiFi__Speaker__sink`.
- Acoustic spectral test (`pw-record` mono mic): 440 Hz left-only tone gave
  440 Hz peak 0.019 (Audio X active) / 0.025 (bypassed), 1200 Hz right-only
  tone gave 1200 Hz peak 0.031 / 0.041, stereo tone gave both peaks
  (0.019 + 0.031 active; 0.025 + 0.040 bypassed). Live CLI `elish-speaker-dsp-ctl`
  (`status`, `bypass`, `set`, `eq`, `reset`, `restore`) updated the shared SHM
  and `~/.config/elish-speaker-dsp/config.json`; GUI binary
  `elish-speaker-dsp-app` stayed running under the GNOME Wayland session
  (timeout rc 124) and its desktop entry points to
  `/usr/local/bin/elish-speaker-dsp-app`.
- Left post-test in Audio X `ACTIVE` mode (`bypass_dsp: false`, defaults
  intensity/Virtual Bass 100 %, GEQ flat) with speaker volume 0.25 unmuted;
  `elish-speaker-dsp-restore.service` ran successfully at boot; no failed
  system and user units, GDM active. Full acoustic loudness/THD and
  suspend/resume audio checks remain unmeasured.

## Display color calibration, 166% scaling, and HDR acceptance (CSOT, 2026-12-23)

Device: CSOT unit, GNOME 51.2 on Wayland, updated via `pacman -U` (no rootfs
reflash) to `linux-elish 7.3.8-23`, `linux-elish-headers 7.3.8-23`, and
`elish-display-color 1.0.0-3` (plus `elish-hdr` and `~/.config/monitors.xml`):

- **EDID & kernel parameters:** `di-edid-decode` reports `EDID conformity: PASS`
  with stock HyperOS 1 Display P3 primaries and
  `Desired content max luminance: 106 (496.743 cd/m^2)` (patch `0005`).
  `/sys/module/msm/parameters/hdr_curve = 4`, `/sys/module/msm/parameters/hdr_pcc = 0`
  (`pcc=1` live-toggled and restored). `/usr/lib/modules/7.3.8/vmlinuz` and
  `/boot/vmlinuz-linux-elish` SHA-256 matched; zero `/etc/polkit-1/rules.d/`
  pacman warnings (`drwxr-x--- root polkitd`).
- **DPU HDR tone-map path:** `dynamic_debug` on `_dpu_crtc_setup_cp_blocks`
  confirmed `HDR tone map: curve 0 -> 4 (gc=hdr pcc=0)` on `elish-display-color hdr on`
  (overriding Mutter 51.2's lingering `GAMMA_LUT` blob) and
  `curve 4 -> 0 (gc=user pcc=0)` on `hdr off`, with zero DRM/DPU/panel errors
  in `dmesg`. Row-major PCC fix (`0028`) and default `hdr_pcc=0` (`0030`)
  eliminated the earlier neon-magenta tint.
- **End-to-end HDR10 playback (**HDR accepted**):** 4K 10-bit HEVC HDR10
  (`yuv420p10le`, `bt2020nc` / `bt2020` / `smpte2084`) played through
  `mpv --profile=elish-hdr` negotiated `wp_color_manager_v1 v2` and
  `VK_FORMAT_R16G16B16A16_UNORM`, reporting `VO: [gpu-next] 3840x1608 yuv420p10`,
  `In: bt.2020/pq | Out: bt.2020/pq`, `A-V: 0.000`. Maintainer visually
  confirmed neutral white balance, contrast, and accepted HDR output.
- **Color calibration, CABC, GUI:** non-root `elish-display-color cabc ui/off`
  (`-rw-rw-r-- root video` via `82-elish-panel-cabc.rules`); passwordless
  `colord` ICC apply (`50-elish-colord.rules`,
  `elish-csot-original-srgb.icc`); `elish-display-color-app` Wayland smoke
  test ran cleanly and parsed live GNOME `gdctl` HDR on/off state.
- **Default 166% GNOME scaling:** `Scale: 1.6666666269302368` (`1536×960`
  logical on `2560×1600@120`) applied persistently via `monitors.xml` and
  preserved across `elish-display-color hdr on/off` and `elish-hdr on/off`.
- **Evidence limit:** BOE panel ICC profiles, DT, and EDID are built and
  host-verified; BOE hardware remains untested (only a CSOT unit is available).

## 2026-12-23 — Power optimizations (`linux-elish 7.3.8-26`, B-225)

Tested on `<device-ip>` (CSOT, GNOME 51.2, Debug Mode, discharging, matched
backlight `628/2047`, `usb_2` untouched) after installing `linux-elish 7.3.8-26`,
`linux-elish-headers 7.3.8-26`, `elish-airoha-gnss 1.0.0-3`,
`elish-display-color 1.0.0-4`, `libssc 0.4.4-5`, updated `elish-autorotate`,
and `elish-pcie-aspm.conf`:

| Metric | Before (`7.3.8-25`) | After (`7.3.8-26`) |
|---|---|---|
| Active idle power (`bl=628`, `120 Hz`) | `1.61 W` (`CABC=off`) | `1.50 W` (`CABC=ui`, lock) |
| Active idle power (`bl=628`, `60 Hz`) | n/a (120 Hz only) | `1.19–1.39 W` (`CABC=ui`, lock) |
| `cx` power domain (0 GNSS clients) | `on (perf=48)` (`994000.serial`) | `off-0` (`suspended`) |
| `ipcc_0` / `glink-smem` (unlocked, screen on) | `33.7` / `33.3 /s` | `3.8–4.2` / `3.8–4.2 /s` |
| `smp2p-slpi` (unlocked, screen on) | `10.2 /s` | `0.0 /s` |
| `980000.i2c` / `a94000.i2c` (unplugged) | `13.8` / `13.8 /s` (`sc8551`) | `0` `sc8551` writes (`upowerd` only, `0–3 /s` avg) |
| `pcie_aspm/parameters/policy` | `[default]` | `[powersupersave]` |

- **GNSS on-demand:** cold standby kept `/dev/ttyHS1` closed and `cx` `off-0`;
  socket connect woke AG3335 in `0.9 s` (`$GNGGA`/`$GNGLL`/`$GNGSA`); 30 s idle
  powered off, closed `/dev/ttyHS1`, and returned `cx` to `off-0`.
- **60 Hz VFP & `CABC=ui` (updated `7.3.8-27`):** `cabc_mode` booted as `ui`;
  `cabc off`/`ui` persisted alongside `MODE=p3` in
  `~/.config/elish-display-color.conf`. `gdctl` switched `2560×1600@120` →
  `@60` → `@120` with zero DSI/DPU/underrun errors. After adding Xiaomi's stock
  NT36523 TDDI refresh-sync write (`Page 0x2A reg 0x23`: `0x0c`=60 Hz,
  `0x0d`=120 Hz) in `nt36523_prepare()` (updated `0033`, rebuilt as
  `linux-elish 7.3.8-27`), `dmesg` logged `0x0c` prior to `nvt_ts_resume` with
  zero `Unknown pen format id!` errors, and the user accepted **60 Hz touch**
  and display on CSOT (2026-12-23).
- **`usb_1` runtime PM reverted:** setting `power/control=auto` on `a6f8800.usb`
  /`a600000.usb` triggered `port-1 HS-PHY not in L2`, left `usb30_prim_gdsc` on,
  and caused `dwc3 a600000.usb: PM: failed to resume: error -16` on `s2idle`
  resume. After removing `83-elish-runtime-pm.rules` and restoring `on`,
  `rtcwake -m mem -s 15` resumed cleanly (`suspend_stats/success=2 fail=0`,
  error `-16` gone).
- **Evidence limit:** both `rtcwake` checks in Debug Mode (`console=ttyGS0`)
  exited after ~2.1 s with `qcom_stats/{aosd,cxsd,ddr}=0` and a pre-existing
  SLPI `frpc_dsp` crash/recovery (~0.20 s) reproduced with `ssccli` stopped;
  long-duration Daily Mode `s2idle` residency remains unmeasured. BOE 60 Hz
  timing is host-verified only.

## Still uncovered

- Camera: M2 device checks (2026-12-15) verify both sensors, libcamera
  enumeration + still capture (`cam`), PipeWire camera nodes and
  `IsCameraPresent=true`. The later orientation retest confirms Snapshot
  previews/photo in the default landscape UI (B-204). On 2026-12-17, CSOT
  device tests verified V4L2 flash (B-203: white:flash `/dev/v4l-subdev25`,
  ancillary link, full controls, torch on/off) and partially verified B-202
  (0 ENOTTY, ov13b10/ov8856 YAML loaded, correct PixelArraySize/ActiveAreas,
  captures); the VCM read-only probe was inconclusive (T4). Remaining gaps are
  Snapshot display-rotation following (upstream GNOME Snapshot #364),
  autofocus (no VCM DT node; `CONFIG_VIDEO_DW9714=m` built for probing),
  `libcamera` helpers/static properties and CCM/AWB calibration, and depth.
  The post-install warm-reboot black-screen hang (B-205) was fixed by patch
  `0012` on 7.3.8-2 and device-verified on 2026-12-18 with two clean warm
  reboots plus Debug and Daily Mode stress (B-208; see the 2026-12-18
  section). Fresh full-flash image acceptance of the ThinLTO kernel and
  Debug Mode remains pending for the current 25-patch, four-DTB set
  (7.3.8-15; B-210/B-211) as well as for the earlier 16-patch image; the
  2026-12-18/19 checks were package updates (`linux-elish 7.3.8-8` through
  `7.3.8-13` on 2026-12-19). See `docs/camera-bringup.md` sections 7-10.
- Full acoustic metrics (noise floor, full duplex). Charge power/temperature
  rise is now measured for 7.3.8-8 (see the 2026-12-19 7.3.8-8 section);
  natural plugged discharge below 75 % topoff re-arm remains unmeasured.
- Dolby Vision output (mainline has no DV display path).
- Multi-unit uniqueness: the derivation guarantees it, but no multi-device
  comparison has been done.
