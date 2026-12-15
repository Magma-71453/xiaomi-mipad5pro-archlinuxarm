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

## Still uncovered

- Camera: M2 device checks (2026-12-15) verify both sensors, libcamera
  enumeration + still capture (`cam`), PipeWire camera nodes and
  `IsCameraPresent=true`. The later orientation retest confirms Snapshot
  previews/photo in the default landscape UI (B-204); remaining gaps are
  Snapshot display-rotation following (upstream GNOME Snapshot #364),
  autofocus (no VCM node/driver), calibration (B-202), depth, and the V4L2
  flash class (B-203, OPEN; the Kconfig-only fragment was reverted). See
  `docs/camera-bringup.md` sections 7-9.
- Full acoustic metrics (noise floor, full duplex) and quantified charge
  power/temperature rise.
- Dolby Vision output (mainline has no DV display path).
- Multi-unit uniqueness: the derivation guarantees it, but no multi-device
  comparison has been done.
