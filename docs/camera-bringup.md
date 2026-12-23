# Camera bring-up: current state and gaps (M1)

Date: 2026-12-14 (M1), M2 device checks and camera orientation fix added
2026-12-15. Scope: read-only investigation of the camera stack for the Xiaomi
Mi Pad 5 Pro (`xiaomi-elish`): screen-orientation following, focus, and
third-party application access. No kernel configuration, device tree, package
list, rootfs file or device was changed for M1; the later kernel-side
orientation fix (patches 0008/0009) is documented in section 9. **M1 device
commands were not executed; M2 results are in section 7 (executed on
2026-12-15), M3 status in section 8.**

Paths are relative to the repository root. `.build/upstream-linux-sm8250-7.3.0`
is the upstream 7.3.0 source tree, `.build/kbuild/src/linux-sm8250-7.3.0` is the
patched build tree, `.build/kbuild/obj/.config` is the effective kernel config,
and `.build/rootfs/tree` is the assembled aarch64 rootfs (inspected read-only).
Below, `.config` is shorthand for `.build/kbuild/obj/.config`. Kernel source
citations such as `drivers/...` and `ov13b10.c` are relative to
`.build/upstream-linux-sm8250-7.3.0` unless the build tree is named. Rootfs file
citations such as `wireplumber.conf`, `gnome.portal`, `gnome-portals.conf`,
`org.freedesktop.portal.Camera.xml` and `find-portal-access.lua` are under
`.build/rootfs/tree/usr/share/` (full paths are listed in section 6).

## 1. Kernel state

### 1.1 Configuration and modules

| Item | Value / finding | Evidence |
|---|---|---|
| Media camera core | `CONFIG_MEDIA_CAMERA_SUPPORT=y` | `.build/kbuild/obj/.config:4402`; baseline `configs/kernel/config-postmarketos-qcom-sm8250.aarch64:4377` |
| Qualcomm CAMSS | `CONFIG_VIDEO_QCOM_CAMSS=m`. There is no `CONFIG_VIDEO_CAMSS` symbol; the Kconfig symbol is `VIDEO_QCOM_CAMSS` | `.build/kbuild/obj/.config:4517`; baseline `configs/kernel/config-postmarketos-qcom-sm8250.aarch64:4492`; `drivers/media/platform/qcom/camss/Kconfig:1` |
| SM8250 CAMCC | `CONFIG_SM_CAMCC_8250=y` | `.build/kbuild/obj/.config:6799`; baseline `configs/kernel/config-postmarketos-qcom-sm8250.aarch64:6743`; `drivers/clk/qcom/camcc-sm8250.c` exists |
| Rear sensor OV13B10 | `CONFIG_VIDEO_OV13B10=m` | `.build/kbuild/obj/.config:4620`; baseline `configs/kernel/config-postmarketos-qcom-sm8250.aarch64:4593`; `drivers/media/i2c/ov13b10.c` |
| Front sensor OV8856 | `CONFIG_VIDEO_OV8856=m` | `.build/kbuild/obj/.config:4644`; baseline `configs/kernel/config-postmarketos-qcom-sm8250.aarch64:4617`; `drivers/media/i2c/ov8856.c` |
| Depth sensor Hi556 | `# CONFIG_VIDEO_HI556 is not set` | `.build/kbuild/obj/.config:4582`; baseline `configs/kernel/config-postmarketos-qcom-sm8250.aarch64:4557` |
| Lens / autofocus | `CONFIG_VIDEO_CAMERA_LENS=y`, but every VCM driver is unset: `DW9807_VCM`, `DW9714`, `DW9719`, `DW9768`, `AK7375`, `AD5820` | `.build/kbuild/obj/.config:4672-4678`; baseline `configs/kernel/config-postmarketos-qcom-sm8250.aarch64:4651` |
| DMA heaps | `DMABUF_HEAPS=y`, `DMABUF_HEAPS_CMA=y`, `DMABUF_HEAPS_SYSTEM` not set | `.build/kbuild/obj/.config:6560-6562`; baseline `configs/kernel/config-postmarketos-qcom-sm8250.aarch64:6516-6518` |
| Flash LED class | `LEDS_CLASS_FLASH=y`, `LEDS_QCOM_FLASH=y`, `V4L2_FLASH_LED_CLASS` not set | `.build/kbuild/obj/.config:6243,6306,4422` |
| Camera EEPROM | `CONFIG_EEPROM_AT24=m`, but no camera EEPROM device-tree node exists | `.build/kbuild/obj/.config:7924`; DT grep below |
| Built modules | `qcom-camss.ko.zst`, `ov13b10.ko.zst`, `ov8856.ko.zst` | `.build/kbuild/modinstall/lib/modules/7.3.0/kernel/drivers/media/platform/qcom/camss/qcom-camss.ko.zst`; `.../drivers/media/i2c/ov13b10.ko.zst`; `.../drivers/media/i2c/ov8856.ko.zst` |

`camcc-sm8250` is built in (`=y`), so it has no `.ko`. The OV13B10 OF match is
carried by `configs/kernel/patches/0003-ov13b10-dt-match.patch`
(`configs/kernel/patches/series:3`): the upstream tree still gates the table
with `#ifdef CONFIG_OF` and `of_match_ptr()`
(`.build/upstream-linux-sm8250-7.3.0/drivers/media/i2c/ov13b10.c:1708-1722`),
while the patched build tree uses it unconditionally
(`.build/kbuild/src/linux-sm8250-7.3.0/drivers/media/i2c/ov13b10.c:1708-1719`).

### 1.2 Device tree nodes

The shared elish DTSI is
`arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi` (upstream tree shown
below; the build tree has the same nodes with the line shifts noted).

| Node | State | Evidence |
|---|---|---|
| `&camss` | `status = "okay"`; CSIPHY1 → OV13B10, CSIPHY4 → OV8856 | upstream `sm8250-xiaomi-elish-common.dtsi:559-593` (csiphy1 `:575-582`, csiphy4 `:584-591`); build tree `:559-584` (csiphy1 `:566-573`, csiphy4 `:575-582`) |
| `&cci0`, `&cci1` | Both enabled (`status = "okay"`) | upstream `:595-597,663-665`; build tree `:586-588,653-655` |
| Rear camera | `camera@10` on `cci0_i2c0`, compatible `"ovti,ov13b10"`, reg `0x10`, MCLK0, reset GPIO 93, `orientation = <1>` (back), `rotation = <0>` (upstream `<270>`; local patch 0008) | upstream `:599-629` (`:601` compatible, `:618-619` orientation/rotation); `configs/kernel/patches/0008-elish-camera-rotation-landscape.patch` |
| Front camera | `camera@10` on `cci1_i2c1`, compatible `"ovti,ov8856"`, reg `0x10`, MCLK3, reset GPIO 109, `orientation = <0>` (front), `rotation = <180>` (upstream `<270>`; local patch 0008) | upstream `:667-699` (`:669` compatible, `:686-687` orientation/rotation); `configs/kernel/patches/0008-elish-camera-rotation-landscape.patch` |
| Depth camera | Upstream node is `hynix,hi556` on `cci0_i2c1`, but the effective tree sets `status = "disabled"` and removes its endpoint | upstream `:631-661` (`:633` compatible); build tree `:628-655` (`:629-632`); `configs/kernel/patches/0004-elish-depth-detach.patch` |
| Flash | `&pm8150l_flash` is enabled with `led-0`, function `LED_FUNCTION_FLASH`, 1.5 A max / 1.28 s timeout | upstream `:1262-1273`; build tree `:1252-1263` |
| SoC base nodes | `cci0`, `cci1` and `camss` (compatible `qcom,sm8250-camss`, disabled by default) exist in the SoC DTSI | `sm8250.dtsi:4408-4447`, `:4449-...`, `:4490-4492` |

Concrete missing items in the effective device tree:

- No camera EEPROM node, no actuator/VCM node, no lens/OIS node. The probe
  `grep -nEi 'eeprom|actuator|vcm|ois|focus'` over
  `sm8250-xiaomi-elish-common.dtsi` returns no matches.
- No link from the sensor nodes to the flash LED; the `leds` property is absent
  from both camera nodes and the sensor drivers do not reference the flash
  (`grep -nEi 'flash' drivers/media/i2c/ov13b10.c` only matches error messages).
- The depth camera is deliberately disabled and detached: both the CSIPHY0
  endpoint and the Hi556 endpoint are removed by patch `0004`; the patch comment
  says the SKU (`Hi556` or `S5K5E8YX`) is unconfirmed
  (`.build/kbuild/src/linux-sm8250-7.3.0/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi:621-627`).
- `Documentation/devicetree/bindings/media/i2c/` has `ovti,ov8856.yaml` but no
  `ovti,ov13b10.yaml`; `orientation`/`rotation` are documented for OV8856 only
  (`ovti,ov8856.yaml:63-64`). `to verify` whether an OV13B10 binding is needed
  upstream; the driver already consumes the properties.

### 1.3 What the kernel exposes for orientation

Both sensor drivers parse the DT properties and register V4L2 controls:

- `ov13b10.c:1451-1456` and `ov8856.c:1961-1966` call
  `v4l2_fwnode_device_parse()` and `v4l2_ctrl_new_fwnode_properties()`.
- `v4l2-fwnode.c:822-862` reads `orientation` (0=front, 1=back, 2=external;
  `include/media/v4l2-fwnode.h:69-71`) and `rotation` (0-359 degrees).
- `v4l2-ctrls-core.c:2866-2907` creates `V4L2_CID_CAMERA_ORIENTATION` and
  `V4L2_CID_CAMERA_SENSOR_ROTATION`
  (`include/uapi/linux/v4l2-controls.h:1104,1109`).

So the kernel side has the metadata: upstream has OV13B10 back/270° and OV8856
front/270°. Local patches 0008/0009 change the effective DT to front 180° /
rear 0° and remove both sensors' HFLIP/VFLIP controls; the corrected values
read back on the device (see section 9). The libcamera 0.7.2 binary contains
rotation handling (`computeTransform()`, `Rotation control not available,
default to 0 degrees`; strings from `.build/rootfs/tree/usr/lib/libcamera.so.0.7.2`).

Panel auto-rotation is a separate path: `elish-autorotate` samples the
accelerometer through `ssccli`, watches `orientation-lock`, and calls
`elish-rotate` to change the display transform
(`configs/rootfs/usr/local/bin/elish-autorotate:12-16,31-37,63-67`). Display
auto-rotation is device-verified (`docs/device-verification.md:38`), but that
does not rotate camera buffers or impose camera EXIF/preview orientation.

### 1.4 Focus, flash, calibration and depth

- **Autofocus / VCM:** no VCM node in DT, no VCM driver enabled in the effective
  config, and `ov13b10.c` has no `V4L2_CID_FOCUS_*` controls or VCM calls
  (`grep -nEi 'vcm|actuator|focus|V4L2_CID_FOCUS' drivers/media/i2c/ov13b10.c`
  returns no matches). The earlier note names a CN3927 motor
  (`docs/sensors-camera-plan.md:83`), but `grep -rli cn3927
  .build/upstream-linux-sm8250-7.3.0/drivers/media` returns nothing and no
  CN3927 driver exists in `drivers/media/i2c/`: **to verify** against the vendor
  DT/board documentation.
- **Flash:** the PM8150L flash LED node exists and the QCOM flash driver is
  built (`CONFIG_LEDS_QCOM_FLASH=y`), but `CONFIG_V4L2_FLASH_LED_CLASS` is not
  set and the sensors are not linked to the LED. The LED may still appear under
  `/sys/class/leds`; camera flash control is not wired (`to verify`).
- **Calibration / EEPROM:** no EEPROM DT node and no camera EEPROM driver found
  in `drivers/media` (only unrelated PCI/USB EEPROM helpers). OV8856 has unused
  OTP register constants at `ov8856.c:38-45`; OV13B10 has no OTP/EEPROM
  references. Module calibration data (AWB/CCM/LSC) has no known path yet
  (`to verify`).
- **Depth:** disabled in DT; the Hi556 driver is not built. The SKU remains
  unconfirmed (`Hi556` or `S5K5E8YX`). Do not spend M2/M3 effort here without
  confirming the part; mainline SM8250 also has no working VFE480 processed
  output path (`docs/sensors-camera-plan.md:84-85`).

## 2. User space and GNOME path

### 2.1 Package inventory

`configs/rootfs/packages.list` contains the camera stack explicitly:

| Package (packages.list line) | Assembled rootfs version | Role / evidence |
|---|---|---|
| `xdg-desktop-portal-gnome` (`:13`) | 51.0-2 | GNOME portal backend; binary `.build/rootfs/tree/usr/lib/xdg-desktop-portal-gnome` |
| `snapshot` (`:36`) | 51.0-1 | GNOME camera app |
| `pipewire` (`:37`), `pipewire-pulse` (`:38`), `pipewire-alsa` (`:39`), `wireplumber` (`:40`) | 1:1.6.12-1, 0.5.21-1 | PipeWire graph and session manager |
| `libcamera` (`:98`) | 0.7.2-4 | userspace camera library |
| `libcamera-tools` (`:99`) | 0.7.2-4 | ships `cam`, `qcam`, `lc-compliance`, `libcamera-bug-report` |
| `pipewire-libcamera` (`:100`) | 1:1.6.12-1 | SPA plugin `/usr/lib/spa-0.2/libcamera/libspa-libcamera.so` |

Not listed explicitly in `packages.list`, but present in the assembled rootfs as
transitive dependencies: `xdg-desktop-portal` 1.22.1-2, `xdg-desktop-portal-gtk`
1.15.3-2, `libcamera-ipa` 0.7.2-4, `v4l-utils` 1.32.0-2, `gst-plugin-pipewire`
1:1.6.12-1, `gstreamer` 1.28.9-3 (`ls .build/rootfs/tree/var/lib/pacman/local`).
Whether `v4l-utils` and `gst-plugin-pipewire` should be pinned explicitly in
`packages.list` is a packaging decision for M2, not part of this M1 change.

**`libcamera-hello` is not shipped** by Arch `libcamera-tools` 0.7.2-4: the package
`usr/bin/` entries are only `cam`, `lc-compliance`, `libcamera-bug-report` and
`qcam` (and `find` finds no
`libcamera-hello*`/`libcamera-still*`/`libcamera-vid*` in
`.build/rootfs/tree`). Use `cam -l` or `qcam` in acceptance checks.

### 2.2 GNOME camera call path: portal + PipeWire

The assembled stack supports the standard portal/PipeWire design:

1. **Application → portal.** GNOME Snapshot's binary contains
   `org.freedesktop.portal.Camera`, `IsCameraPresent`, `AccessCamera`,
   `OpenPipeWireRemote`, plus `pipewiresrc` and `pipewiredeviceprovider`
   (strings in `.build/rootfs/tree/usr/bin/snapshot`). Snapshot depends on
   GStreamer and `gst-plugin-pipewire`, and not on libcamera directly
   (`.build/rootfs/tree/var/lib/pacman/local/snapshot-51.0-1/desc:43`).
2. **Portal API.** `xdg-desktop-portal` installs
   `org.freedesktop.portal.Camera.xml`: interface at `:29`, `AccessCamera` at
   `:48`, `OpenPipeWireRemote` at `:67`, `IsCameraPresent` at `:79`;
   `OpenPipeWireRemote` returns a PipeWire remote file descriptor for the camera
   nodes. The
   xdg-desktop-portal binary contains `PipeWireSocket created, tracking cameras`,
   `Calling backend for device access to camera`, and the permission prompt
   strings.
3. **Permission dialog.** `gnome.portal:3` lists
   `org.freedesktop.impl.portal.Access` (but not a Camera implementation), and
   `gnome-portals.conf:2` selects `default=gnome;gtk`; the Camera portal itself
   is implemented by the xdg-desktop-portal frontend, which asks the GNOME
   backend for the Access dialog.
4. **PipeWire camera node.** `pipewire-libcamera` provides
   `/usr/lib/spa-0.2/libcamera/libspa-libcamera.so`; WirePlumber maps
   `api.libcamera.* = libcamera/libspa-libcamera` (`wireplumber.conf:14`) and
   loads the libcamera monitor scripts (`wireplumber.conf:553-583`,
   `monitor.libcamera`). WirePlumber's `find-portal-access.lua` restricts
   `media.role=Camera` / `media.class=Video/Source` nodes using the portal
   permission store (`find-portal-access.lua:44-51,66-129`).

Installed components therefore look complete on paper (portal, libcamera, SPA
libcamera, WirePlumber monitor, GStreamer PipeWire plugin, `v4l-utils`). The
missing piece is **verified behavior**: `docs/device-verification.md:189-190`
still lists "no application-level photo or video-call path";
`docs/sensors-camera-plan.md:3-5` repeats the same limit. Also, the claim of
"libcamera single-frame/live capture" (`docs/sensors-camera-plan.md:3-5`) has
no dated entry in `docs/device-verification.md` (only `elish-cam-raw` RAW
capture is recorded at `docs/device-verification.md:27`). Both are **to verify**
on the device.

libcamera 0.7.2 binary strings show `SimplePipelineHandler` and `SoftwareIsp`
(`ipa_soft_simple.so` / `soft_ipa_proxy` are installed under
`.build/rootfs/tree/usr/lib/libcamera`), but no dedicated Qualcomm pipeline
handler name; which handler matches the CAMSS media graph is **to verify** with
`cam -l`.

## 3. Capability gap table

| Capability | Current state (evidence) | Gap | Milestone |
|---|---|---|---|
| Camera follows screen orientation | Kernel exports orientation/rotation from DT (`ov13b10.c:1451-1456`, `ov8856.c:1961-1966`); libcamera has rotation logic (strings); display auto-rotate works independently (`docs/device-verification.md:38`) | No evidence that camera preview or captured stills follow the display transform; `rotation = <270>` values are unverified on the device; Snapshot/portal rotation behavior untested | M2: verify metadata readback and output orientation; add app-side transform only if needed |
| Autofocus (VCM/AF) | No VCM/actuator DT node; all VCM drivers unset (`.config:4672-4678`); `ov13b10.c` has no focus controls; CN3927 only named in `docs/sensors-camera-plan.md:83` | VCM part is unconfirmed; no driver/DT binding; no `V4L2_CID_FOCUS_AUTO/ABSOLUTE`; no libcamera AF policy | M3: identify VCM, add DT + driver, expose controls, verify focus |
| Third-party application access | Portal frontend + Camera API, GNOME Access backend, libcamera SPA + WirePlumber monitor, Snapshot/GStreamer PipeWire pieces all installed (Section 2.2) | No device-verified end-to-end path: portal `IsCameraPresent`, permission prompt, PipeWire camera node enumeration, and capture from Snapshot/browser are all untested; `docs/device-verification.md:189-190` says no application-level path | M2: verify portal → PipeWire node → app capture; record in device-verification |
| Flash | PM8150L flash LED node enabled (`dtsi:1262-1273`); `LEDS_QCOM_FLASH=y`; `V4L2_FLASH_LED_CLASS` unset; no sensor link | No V4L2/libcamera flash control; LED sysfs behavior and camera association unverified | M3 |
| Depth camera | Hi556 driver unset (`.config:4582`); DT node disabled and endpoints detached by patch `0004`; SKU unconfirmed | Part identity and driver needed; mainline VFE480 processed path unavailable (`docs/sensors-camera-plan.md:84-85`) | Deferred; do not block M2/M3 |
| Calibration / image quality | No EEPROM node/driver; OV8856 has unused OTP constants only (`ov8856.c:38-45`); OV13B10 none; soft IPA present (`ipa_soft_simple.so`) | No calibration data path; AE/AWB tuning and software-ISP cost unmeasured | M3 |

## 4. Milestones and acceptance commands

All commands below run on the **device** in the logged-in GNOME session
(`XDG_RUNTIME_DIR=/run/user/1000` where SSH is used). They are **not executed**
for this document: the host is x86_64, `.build/aarch64-chroot` has no binfmt, and
M1 explicitly makes no device changes. Expected results are what the current
code should produce; treat them as checks, not observations.

### M2 — Portal/PipeWire application path and camera orientation

Goal: prove that the installed stack enumerates cameras through libcamera and
WirePlumber, exposes them to portal-aware apps, and that preview/capture
orientation follows the panel. Nothing in M2 requires a kernel config change
unless a check shows a missing driver.

Acceptance commands (not executed):

```sh
# 1. V4L2 topology and sensor metadata (read-only)
v4l2-ctl --list-devices
media-ctl -p -d /dev/media0
# Walk the subdevs reported above and expect camera_orientation /
# camera_sensor_rotation controls (back 1/270, front 0/270):
v4l2-ctl -d /dev/v4l-subdevN --list-ctrls

# 2. libcamera enumeration (libcamera-hello is not installed)
cam -l
qcam

# 3. PipeWire / WirePlumber camera nodes
wpctl status
pw-cli ls Node
journalctl --user -u wireplumber --since '10 min ago' | grep -i libcamera

# 4. Portal presence and permission
busctl --user introspect org.freedesktop.portal.Desktop \
  /org/freedesktop/portal/desktop org.freedesktop.portal.Camera
gdbus call --session --dest org.freedesktop.portal.Desktop \
  --object-path /org/freedesktop/portal/desktop \
  --method org.freedesktop.DBus.Properties.Get \
  org.freedesktop.portal.Camera IsCameraPresent

# 5. Manual application test
snapshot
# Also test one non-GNOME portal client (browser getUserMedia) after approval.
# Rotate the device with Auto Rotate enabled and compare preview and captured
# still/video orientation.
```

Expected: rear OV13B10 and front OV8856 entities in `media-ctl`, V4L2 orientation
and rotation controls, `cam -l` lists cameras, a libcamera input node appears in
`wpctl status`/`pw-cli`, `IsCameraPresent` is `true`, the permission dialog
appears, and Snapshot/browser capture works with upright output after rotation.
Prior device evidence only fixes the RAW chain: rear CSIPHY1 → CSID1 → VFE1 RDI0
→ `/dev/video3`, front csiphy4 → `/dev/video0`
(`docs/sensors-camera-plan.md:51-52`, `bug.md:193-194`); enumeration order
varies (`docs/sensors-camera-plan.md:66`), so identify nodes from `media-ctl`.

Known hazards for M2: never tear down a live pipeline with `media-ctl` while
streaming; it triggers a CAMSS use-after-free and reboot
(`docs/sensors-camera-plan.md:73-75`, `bug.md:203`). Do not enable
`CONFIG_DMABUF_HEAPS_SYSTEM`: the documented attempt left the device stuck at
the backlight (`docs/sensors-camera-plan.md:86-87`). The existing `cma=256M`
cmdline (`scripts/lib/boot-cmdline:13`) and `/dev/dma_heap/linux,cma` tempfile
alias (`configs/rootfs/usr/lib/tmpfiles.d/elish-dmaheap.conf:1,5`) are required
by libcamera and must be preserved.
See also `docs/sensors-camera-plan.md:61` for the same cma/alias requirement.

Exit criteria: `IsCameraPresent=true`; WirePlumber exposes camera source nodes;
Snapshot and at least one non-GNOME portal client capture after permission;
preview and output orientation verified under panel rotation; the dated evidence
is added to `docs/device-verification.md` in a follow-up task.

### M3 — Autofocus, flash and tuning

Goal: replace the missing focus and flash paths, then evaluate image quality.
Start by confirming the VCM part (`CN3927` is only a name in
`docs/sensors-camera-plan.md:83`; no driver or DT node exists in this checkout).
Add the DT node and driver, register focus controls, and wire libcamera AF;
decide whether flash uses the LED class only or V4L2 flash; add calibration/EEPROM
or OTP handling before tuning AE/AWB.

Acceptance commands (not executed):

```sh
# Focus controls (after a VCM driver/DT node exists)
v4l2-ctl -d /dev/v4l-subdevN --list-ctrls | grep -Ei 'focus|flash'
media-ctl -p -d /dev/media0 | grep -Ei 'vcm|actuator|lens'
cam -c1 --list-controls

# Flash and image quality
ls /sys/class/leds
qcam
# Capture samples while watching CPU load (soft IPA); compare AE/AWB and focus.

# RAW regression, expected byte counts from prior device verification
elish-cam-raw -s ov13b10 -d 4208x3120
elish-cam-raw -s ov8856 -d 3280x2464
```

Expected: focus controls move the lens and libcamera exposes AF; a flash control
or documented LED path works; `qcam`/`cam` produce stable images; RAW capture
still delivers 16,423,680 B (rear 4208×3120) and 10,131,968 B (front 3280×2464)
as recorded on 2026-12-05 (`docs/device-verification.md:27`,
`docs/sensors-camera-plan.md:77-79`).

Exit criteria: autofocus and flash are controllable and verified on the device;
calibration/tuning limits are documented; RAW regression passes; evidence is
dated in `docs/device-verification.md`.

## 5. Open items (to verify)

- libcamera enumeration/capture on elish: claimed in
  `docs/sensors-camera-plan.md:3-5`, but only RAW `elish-cam-raw` capture is in
  `docs/device-verification.md:27`; run `cam -l`/`qcam`.
- Which libcamera pipeline handler matches `qcom-camss`: binary has
  `SimplePipelineHandler` and `SoftwareIsp`, no Qualcomm-specific name in the
  string scan.
- Actual rotation behavior of preview and still capture (270° metadata versus
  panel transform); no device observation yet.
- VCM part identity and driver: CN3927 is named in an older note, but no driver
  or DT node exists in the tree.
- Camera flash LED association and sysfs name; V4L2 flash class is disabled.
- Depth sensor SKU (Hi556 vs S5K5E8YX); currently disabled by design.
- Portal permission persistence across sessions/reboots and for non-Flatpak
  clients; not tested.

## 6. Host probes used for this M1 document

All were read-only and run from the repository root on the x86_64 host:

- `grep -nE '^CONFIG_(VIDEO_QCOM_CAMSS|SM_CAMCC_8250|VIDEO_OV13B10|VIDEO_OV8856|...)' .build/kbuild/obj/.config`
  and the same over `configs/kernel/config-postmarketos-qcom-sm8250.aarch64`.
- `find .build/kbuild/modinstall -name '*ov13b10*' -o -name '*ov8856*' -o -name '*qcom-camss*'`
  (three modules listed above).
- `grep -nEi 'eeprom|actuator|vcm|ois|focus' .build/upstream-linux-sm8250-7.3.0/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi`
  (no output).
- `grep -nEi 'vcm|actuator|focus|V4L2_CID_FOCUS'` over `ov13b10.c` (no output);
  `grep -rli cn3927 .build/upstream-linux-sm8250-7.3.0/drivers/media` (no output).
- `strings .build/rootfs/tree/usr/bin/snapshot | grep -iE 'pipewire|portal.Camera|camera'`
  (portal methods, `pipewiresrc`, `pipewiredeviceprovider`).
- `strings .build/rootfs/tree/usr/lib/xdg-desktop-portal | grep -iE 'portal.Camera|camera'`
  (`PipeWireSocket created, tracking cameras`, backend device access strings).
- `strings .build/rootfs/tree/usr/lib/libcamera.so.0.7.2 | grep -iE 'rotation|PipelineHandler'`
  (rotation handling, `SimplePipelineHandler`, `SoftwareIsp`).
- `ls .build/rootfs/tree/var/lib/pacman/local` (package versions cited above);
  package `files`/`desc` lists for libcamera-tools, snapshot, pipewire-libcamera,
  wireplumber, xdg-desktop-portal and gst-plugin-pipewire.
- `.build/rootfs/tree/usr/share/wireplumber/wireplumber.conf:14,553-583` and
  `scripts/client/find-portal-access.lua:44-129`.

No command in this document was executed on the device, and no build or test
suite was run; the only delivered artifact is this document.

## 7. M2 device verification (CSOT, 2026-12-15, 7.3.8)

Historical record of the original M2 pass with the upstream DT
(`rotation = <270>` for both sensors) before patches 0008/0009; the corrected
orientation retest is in section 9.

Executed read-only/capture only; no kernel, DT or package changes. The camera
modules (`qcom_camss`, `ov13b10`, `ov8856`) were loaded at boot.

| Check | Result |
|---|---|
| `v4l2-ctl --list-devices` | Qualcomm Camera Subsystem (`platform:ac6a000.camss`) exposes `/dev/video0..13` + `/dev/media0` |
| `media-ctl -p -d /dev/media0` | `ov13b10 20-0010` = `/dev/v4l-subdev24` on `msm_csiphy1`, `ov8856 23-0010` = `/dev/v4l-subdev25` on `msm_csiphy4`; both links `ENABLED,IMMUTABLE`; VFE0 RDI0/video0 and the other RDI nodes present |
| Sensor controls (`v4l2-ctl -d /dev/v4l-subdev24/25 --list-ctrls`) | OV13B10: `camera_orientation=1 (Back)`, `camera_sensor_rotation=270`, exposure 4..3188, analogue_gain 128..1984; OV8856: `camera_orientation=0 (Front)`, `camera_sensor_rotation=270`, exposure 6..2482, analogue_gain 128..2047 |
| `cam -l` | two cameras with pipeline handler `simple`: `Internal back camera` (`/base/soc@0/cci@ac4f000/i2c-bus@0/camera@10`), `Internal front camera` (`.../cci@ac50000/...`) |
| `cam -c1 -p` / `-c2 -p` | back: `Model=ov13b10`, `Location=1 (Back)`, `Rotation=270`, `PixelArraySize=4208x3120`; front: `Model=ov8856`, `Location=0 (Front)`, `Rotation=270`, `PixelArraySize=3280x2464` |
| `cam --capture=1 --file=...ppm` | back: 4200x3120 PPM (39,312,017 B, mean ~16 = dark: rear lens covered while the tablet lay face-up); front: 3272x2464 PPM (24,186,641 B, mean ~58, scene visible with a green/grey cast) |
| libcamera warnings | `Unable to get rectangle 2/1/0 on pad 0/0: Inappropriate ioctl for device` for both sensors (no `get_selection` in the kernel drivers); `Failed to create camera sensor helper` / no static properties for ov13b10/ov8856; IPA falls back to `uncalibrated.yaml` (B-202) |
| PipeWire / WirePlumber | two `Video/Source` nodes with `media.role=Camera`: `内置后摄像头` / `内置前摄像头`, props `api.libcamera.location=back/front`, `api.libcamera.rotation=270`; `gst-launch-1.0 pipewiresrc path=<node> num-buffers=3 ! videoconvert ! fakesink` ran to EOS with exit 0 |
| Portal | `org.freedesktop.portal.Camera.IsCameraPresent = true`; portal exposes `AccessCamera` and `OpenPipeWireRemote`; permission store has no `camera` entry yet, so the first-use permission dialog and app capture (Snapshot / browser) are still untested |
| Flash LED sysfs | `/sys/class/leds/white:flash` with brightness/flash_brightness/flash_strobe/flash_timeout; brightness 8 → 0 works; no V4L2 flash subdev (B-203) |

**Still not verified**: Snapshot / non-GNOME portal client capture after the
permission prompt; whether app preview/stills follow the panel rotation
(PipeWire exposes `api.libcamera.rotation=270`; Snapshot's binary references
`api.libcamera.location` but not `api.libcamera.rotation`); rear image quality
with the lens uncovered.

## 8. M3 status (2026-12-15 / 2026-12-17)

Note (historical): at the time of these 2026-12-17 runs the new host-built
kernel hung at a black screen on warm reboot (`B-205`, reproduced on a
controlled same-slot restart; the user also reported the same on an earlier
repo kernel version). All device results in this section were collected on
the 00:26 boot after a manual power-cycle booted the new kernel healthy.
`B-205` was later fixed by patch `0012` on 7.3.8-2 and device-verified with
two clean warm reboots on 2026-12-18 (B-205/B-208).

- **Orientation (default landscape UI)**: fixed by kernel patches 0008
  (`rotation = <180>` front OV8856, `rotation = <0>` rear OV13B10) and 0009
  (hide OV8856/OV13B10 HFLIP/VFLIP controls so libcamera leaves frames
  untouched and publishes the mounting orientation as the PipeWire tag).
  Verified on the CSOT device: PipeWire transform tags rotate-180 front /
  rotate-0 rear, 1920x1080 capture on both, Snapshot previews correct and
  rear JPEG EXIF Orientation=1. Details in section 9 and B-204.
- **Display rotation following**: not fixed; Snapshot/Aperture ignores the
  current display transform and keeps the camera in the default landscape
  logic when the UI rotates (upstream GNOME Snapshot #364). Needs an
  application-side change.
- **Flash (V4L2 flash class)**: device verified on CSOT 2026-12-17 (T2, B-203).
  `configs/kernel/fragments/91-camera-support.config` enables
  `CONFIG_V4L2_FLASH_LED_CLASS=y` and patch
  `0010-elish-camera-flash-leds-link.patch` links `camera_wide` (`ov13b10`)
  to `&rear_flash` (`pm8150l_flash` `led-0`) via `flash-leds`; `white:flash`
  (subtype Flash; `/dev/v4l-subdev25` on the 00:26 boot; entity and subdev
  numbers are not stable across boots) has the full `V4L2_CID_FLASH_*`
  controls and a brief torch on/off test passed without faults; see section
  10.1 and B-203.
- **Autofocus / VCM**: not wired in DT; read-only device probe on 2026-12-17 was
  inconclusive. Sister-model research (`xiaomi-nabu` /
  `proyy/xiaomi-nabu-camera`) confirms the CN3927 actuator is
  protocol-compatible with mainline `dw9714` (10-bit DAC, 2-byte big-endian,
  7-bit I2C `0x0c` = 8-bit `0x18`), and `pm8008` in
  `sm8250-xiaomi-elish-common.dtsi` has `vreg_l4p` (2.8 V) unused.
  `91-camera-support.config` builds `CONFIG_VIDEO_DW9714=m` as an unloaded
  module so the tablet can be probed safely before adding `lens-focus` to DT
  (an unbound `lens-focus` would block CAMSS async completion); see section 10.3.
- **Calibration / image quality**: partially device verified on CSOT 2026-12-17
  (T3, B-202). Patch
  `0011-ov13b10-ov8856-get-selection.patch` implements `.get_selection` on
  both sensor drivers (eliminating the ENOTTY 2/1/0 warnings), and
  `configs/rootfs/usr/share/libcamera/ipa/simple/{ov13b10,ov8856}.yaml`
  provide the 10-bit OmniVision 64-LSB black-level pedestal (`blackLevel:
  4096`); device loaded both profiles, reported correct PixelArraySize /
  ActiveAreas and captured single frames without the uncalibrated fallback.
  Remaining: `libcamera` `CameraSensorHelper` (`AnalogueGainLinear{1, 0, 0,
  128}`) and `camera_sensor_properties` (`unitCellSize = {1120, 1120}`), plus
  real ColorChecker CCM/AWB tuning (B-202).
- **Depth sensor**: remains disabled/unidentified (plan: deferred).

## 9. Camera orientation fix (2026-12-15)

Snapshot 51.0 ignores `api.libcamera.rotation` and only consumes PipeWire's
`image-orientation` tag (sourced from the `spa_meta_videotransform` buffer
meta). libcamera 0.7.2 maps the DT `rotation` property to the sensor mounting
orientation; when the sensor HFLIP/VFLIP controls are absent it leaves frames
untouched and reports that orientation as the tag.

The sensors' native outputs are opposite relative to the landscape UI:
OV8856 (front) streams upside down and needs 180, while OV13B10 (rear) streams
upright and needs 0. OV8856's VFLIP is also broken at 3280x2464 (with vflip
set, front 1920x1080 streaming hangs), so applying the correction through
sensor flips is not viable.

- `configs/kernel/patches/0008-elish-camera-rotation-landscape.patch`: sets
  `rotation = <180>` for OV8856 and `rotation = <0>` for OV13B10 in
  `sm8250-xiaomi-elish-common.dtsi` (depth hi556 stays 270).
- `configs/kernel/patches/0009-ov8856-ov13b10-drop-flip-controls.patch`:
  removes the `V4L2_CID_HFLIP`/`V4L2_CID_VFLIP` controls from both sensor
  drivers so libcamera cannot apply the transform in hardware.

Verification on the CSOT unit (kernel 7.3.8, Image `90de99b2…`, package
`5ecfe71c…`, after `pacman -U` + reboot):

- sensor controls: `camera_sensor_rotation=180` for ov8856 (front) and `0`
  for ov13b10 (rear), with no horizontal/vertical flip controls;
- PipeWire props `api.libcamera.rotation`: front 180, back 0;
- `gst pipewiresrc target-object=<serial>`: `videotransform: 2 / rotate-180`
  for front and `0 / rotate-0` for rear; 1920x1080 capture succeeds for both
  (front 1080p used to hang when vflip was applied);
- Snapshot previews for front (with its intentional selfie mirror) and rear
  are upright; a rear Snapshot photo is 1920x1080 with EXIF Orientation=1
  and upright pixels.

Caveats: test node selection with `pipewiresrc target-object=<serial>`, not
the deprecated `path=` selector (it silently falls back to the default,
i.e. front, camera). Snapshot/Aperture does not combine the tag with the
current display transform, so portrait/180° UI rotation still leaves the
camera in the landscape logic (GNOME Snapshot #364). No autofocus,
calibration or depth work was part of this fix.

## 10. M3 follow-up: V4L2 flash, get_selection, SoftISP BLC and sister-model notes (2026-12-16 / 2026-12-17)

**Status: device verified on CSOT (2026-12-17) for section 10.1 and partially
for section 10.2; the section 10.3 read-only probe was inconclusive. Kernel boot
cleanliness (B-205) was fixed on 2026-12-18 by patch `0012` on 7.3.8-2, with
two clean warm reboots and Debug + Daily Mode stress verified (B-205/B-208).**

### 10.1 V4L2 flash class wiring (B-203)

Source audit of `linux-elish-7.3.8` confirmed that the kernel already has the
complete async plumbing once both Kconfig and the DT phandle are present:

- `drivers/leds/flash/leds-qcom-flash.c` calls `v4l2_flash_init(dev, child_node,
  ...)` -> `v4l2_async_register_subdev(sd)` when `CONFIG_V4L2_FLASH_LED_CLASS`
  is enabled (`CONFIG_LEDS_QCOM_FLASH=y`, `CONFIG_VIDEO_DEV=y`,
  `CONFIG_LEDS_CLASS_FLASH=y` are all built-in).
- `drivers/media/i2c/ov13b10.c` already calls
  `v4l2_async_register_subdev_sensor(&ov13b->sd)`, which parses `"flash-leds"`
  via `v4l2_async_nf_parse_fwnode_sensor()` (`v4l2-fwnode.c`).
- `v4l2-async.c` binds `white:flash` to `qcom-camss`'s `v4l2_device` and
  creates the `MEDIA_LNK_FL_ANCILLARY_LINK` between `ov13b10` and `white:flash`.
- `camss_subdev_notifier_complete()` (`camss.c`) skips ancillary subdevs
  (`sd->host_priv == NULL`) before calling `v4l2_device_register_subdev_nodes()`.

Changes in tree:
- `configs/kernel/fragments/91-camera-support.config` enables
  `CONFIG_V4L2_FLASH_LED_CLASS=y` (and `CONFIG_VIDEO_DW9714=m`), enforced by
  `configs/kernel/config-requirements` and `packages/local/linux-elish/PKGBUILD`.
- `configs/kernel/patches/0010-elish-camera-flash-leds-link.patch` labels
  `rear_flash: led-0` in `&pm8150l_flash` and adds `flash-leds = <&rear_flash>;`
  to `camera_wide: camera@10`.

Device verification (CSOT, 2026-12-17, 00:26 boot, kernel `7.3.8 #1`
`0849efbc…`, package `586b9f48…`, B-203): media graph has 41 entities
(baseline 40 unique + `white:flash`). On the 00:26 boot `white:flash` (subtype
Flash) was entity 331 with `/dev/v4l-subdev25`; `ov13b10` was entity 329
(`/dev/v4l-subdev24`) and `ov8856` entity 333 (`/dev/v4l-subdev26`). Entity
IDs are not stable across boots: on the post-power-cycle 01:02 boot `ov13b10`
was entity 331 and `white:flash` entity 333, so identify the flash by
name/subtype and link flags, not by a fixed entity number. `media-ctl -p`
cannot render the padless ancillary link (reports 0 pad, 0 link);
`MEDIA_IOC_G_TOPOLOGY` on `/dev/media0` showed the ancillary link from the
`ov13b10` source to the `white:flash` sink (entities 329 -> 331 on that boot)
with flags `0x20000003` `[ENABLED|IMMUTABLE|ANCILLARY]` (1 ancillary link).
`v4l2-ctl -d /dev/v4l-subdev25 --list-ctrls` (00:26 boot) lists the complete
`V4L2_CID_FLASH_*` set (`led_mode`, `strobe_source`, `strobe`, `stop_strobe`,
`strobe_status`, `strobe_timeout`, `intensity_flash_mode` 12500–1500000,
`intensity_torch_mode` 5000–200000 step 5000 default 200000, `faults` 0x9e).
A brief lowest-intensity torch test (`intensity_torch_mode=5000`,
`led_mode=2` Torch) gave `strobe_status=1`, `faults=0`,
`/sys/class/leds/white:flash/brightness=2` (of 255; readback intensity 1568);
switching `led_mode=0` (Off) returned brightness=0, `strobe_status=0`,
`faults=0`.

```sh
media-ctl -p -d /dev/media0 | grep -A4 -E 'white:flash|ov13b10'
v4l2-ctl -d /dev/v4l-subdev25 --list-ctrls | grep -i flash   # 00:26 boot
```

### 10.2 Sensor `get_selection` and SoftISP black-level profiles (B-202)

Informed by Qualcomm `qcom-camss` + `ov13b10` bring-up on Fairphone 6 and
mainline OmniVision drivers (`ov5675.c`, `ov8865.c`, `ov64a40.c`):

- `configs/kernel/patches/0011-ov13b10-ov8856-get-selection.patch` adds
  `.get_selection` (`NATIVE_SIZE`, `CROP_BOUNDS`, `CROP_DEFAULT` and per-mode
  `CROP` for both active and try states) to `ov13b10.c` (native 4240x3152,
  active 4208x3120 at +16,+16) and `ov8856.c` (native 3296x2480, active
  3280x2464 at +8,+8), with mode crop rectangles derived from each mode's
  `0x3800..0x3814` window registers.
- `configs/rootfs/usr/share/libcamera/ipa/simple/{ov13b10,ov8856}.yaml` set
  `BlackLevel.blackLevel: 4096` (OmniVision's 10-bit 64-LSB hardware pedestal
  scaled to 16 bits, matching `blc.cpp` in installed `ipa_soft_simple.so`),
  protected by `NoExtract` in `configs/rootfs/etc/pacman.conf`.
- Device verification (CSOT, 2026-12-17, B-202 partial): 0 `Unable to get
  rectangle` ENOTTY errors (baseline had rectangle 2/1/0 for both sensors) and
  0 `uncalibrated.yaml` fallbacks; libcamera 0.7.2 loaded both
  `/usr/share/libcamera/ipa/simple/ov13b10.yaml` and `ov8856.yaml` (version 1,
  BlackLevel/Awb/Adjust/Agc). `cam -c1 -p` reported ov13b10 Location=1 (Back),
  Rotation=0, ColorFilterArrangement=1 (GRBG), PixelArraySize=4208x3120,
  PixelArrayActiveAreas=(16,16)/4208x3120; `cam -c2 -p` reported ov8856
  Location=0 (Front), Rotation=180, ColorFilterArrangement=3 (BGGR),
  PixelArraySize=3280x2464, PixelArrayActiveAreas=(8,8)/3280x2464. Single-frame
  captures returned rc=0: rear PPM 4200x3120 (39,312,017 B, sha256 `6f5ccd36…`,
  exact full-frame mean 16.01, max 35, dark/covered) and front PPM 3272x2464
  (24,186,641 B, sha256 `d9df3712…`, exact mean 29.05, max 255); remote and
  local hashes matched. Remaining warnings: `No static properties available` /
  `Failed to create camera sensor helper`, plus the new benign
  `Unsupported ancillary entity function 131074` (libcamera sees the
  `white:flash` ancillary entity; capture unaffected).
- Remaining userspace gap (OPEN): upstream `libcamera` 0.7.2 lacks
  `CameraSensorHelperOv13b10` / `CameraSensorHelperOv8856` and
  `camera_sensor_properties` entries, plus real ColorChecker CCM measurements.
  Verified directly from our kernel drivers: `ov13b10.c` writes `ctrl->val << 1`
  to 16-bit reg `0x3508` over `0x80..0x07c0` (`0x0100 = 1×`), and `ov8856.c`
  writes `ctrl->val` to 16-bit reg `0x3508` over `128..2047` (4.7 fixed-point,
  `0x0080 = 1×`), so both sensors use `AnalogueGainLinear{ 1, 0, 0, 128 }`
  (matching sibling `CameraSensorHelperOv8858`, the Fairphone 6 wide-camera
  bring-up at `nondescriptpointer.com`, and `libcamera-devel` discussions) with
  `unitCellSize = { 1120, 1120 }` (1.12 µm pixel pitch).
- Ready-to-upstream `libcamera` additions (`src/ipa/libipa/camera_sensor_helper.cpp`
  and `src/libcamera/sensor/camera_sensor_properties.cpp`):

```cpp
class CameraSensorHelperOv13b10 : public CameraSensorHelper
{
public:
	CameraSensorHelperOv13b10()
	{
		gain_ = AnalogueGainLinear{ 1, 0, 0, 128 };
	}
};
REGISTER_CAMERA_SENSOR_HELPER("ov13b10", CameraSensorHelperOv13b10)

class CameraSensorHelperOv8856 : public CameraSensorHelper
{
public:
	CameraSensorHelperOv8856()
	{
		gain_ = AnalogueGainLinear{ 1, 0, 0, 128 };
	}
};
REGISTER_CAMERA_SENSOR_HELPER("ov8856", CameraSensorHelperOv8856)
```

  **Packaging trade-off:** shipping a forked `packages/local/libcamera` would
  couple us to Arch's rolling `libcamera` / `pipewire-libcamera` SONAME
  (`libcamera.so.0.7.2`) and require `IgnorePkg` maintenance on every upstream
  bump; submitting the two-file addition upstream to `libcamera-devel` (or
  evaluating it first in a local chroot test build) is lower risk. `Ccm` stays
  omitted from `{ov13b10,ov8856}.yaml` until real ColorChecker RAWs are
  captured on elish (`uncalibrated.yaml` notes SoftISP CCM carries significant
  CPU overhead and should only be enabled once tuned).

### 10.3 Sister-model findings for CN3927 / DW9714 autofocus (device probe inconclusive)

Sister tablet `xiaomi-nabu` (Mi Pad 5, sharing rear OV13B10 + front OV8856;
`proyy/xiaomi-nabu-camera` / `xianlly/nabu-linux-camera` / LineageOS vendor
blobs `com.qti.actuator.nabu_cn3927.so`) uses a CN3927 VCM actuator, which is
protocol-compatible with mainline `drivers/media/i2c/dw9714.c` (10-bit current-
sink DAC `(val << 4) | s`, 16-bit big-endian writes, 7-bit I2C address `0x0c` =
8-bit `0x18`). Fairphone 6 (`nondescriptpointer.com`) uses the same `ov13b10` +
`dongwoon,dw9714` pairing over `qcom-camss` + `libcamera`. On `xiaomi-elish`,
`pm8008` in `sm8250-xiaomi-elish-common.dtsi` already defines an unused 2.8 V
rail (`vreg_l4p`), making it the primary candidate for `vcc-supply`.

**Driver and `=m` vs `=y` async probing notes (from `drivers/media/i2c/dw9714.c`):**

- `dw9714_probe()` calls `devm_regulator_get(&client->dev, "vcc")`, enables
  `vcc` + optional `powerdown-gpios`, sleeps 12–14 ms, and registers
  `v4l2_async_register_subdev(&dw9714_dev->sd)` **without issuing any I2C
  transaction**; the first I2C write (`0x0000`) occurs on `pm_runtime_idle()`
  inside `dw9714_vcm_suspend()`. A misconfigured address or unpowered rail
  therefore still registers a broken subdev and only surfaces as
  `dw9714_vcm_suspend I2C failure` in `dmesg`.
- All elish camera drivers are modules (`CONFIG_I2C_QCOM_CCI=m`,
  `CONFIG_MFD_QCOM_PM8008=m`, `CONFIG_REGULATOR_QCOM_PM8008=m`,
  `CONFIG_VIDEO_QCOM_CAMSS=m`, `CONFIG_VIDEO_OV13B10=m`,
  `CONFIG_VIDEO_OV8856=m`, `CONFIG_VIDEO_DW9714=m`). Because `dw9714.c`
  exports `MODULE_DEVICE_TABLE(of, dw9714_of_table)` (`dongwoon,dw9714`), udev
  auto-loads `dw9714.ko` once a DT node is present (and probe defers cleanly
  until `pm8008` supplies `vreg_l4p`). Keeping `=m` adds zero boot impact while
  allowing safe manual probing (`modprobe dw9714` + `i2cdetect`); switching to
  `=y` is unnecessary unless cameras were ever needed in initramfs, though once
  `lens-focus` is added to DT `dw9714.ko` must never be missing or blacklisted.

`lens-focus` is deliberately **not** added to DT yet because an unbound
`lens-focus` blocks `ov13b10`'s async sub-notifier and prevents
`camss_subdev_notifier_complete()` from registering either camera. With
`CONFIG_VIDEO_DW9714=m` built in `linux-elish`, the physical VCM address and
rail must be verified before wiring DT. On-device read-only probe (CSOT,
2026-12-17, T4) was **inconclusive**: ov13b10 sits on `i2c-20` (Qualcomm-CCI)
and `i2c-tools` (`i2cdetect`) is absent; an equivalent raw read-only
`I2C_SLAVE` + SMBus `READ_BYTE` probe to `0x0c` on `i2c-20` during an active
10-frame rear stream (`cam -c1 --capture=10`) returned `rc=-1`, `errno=6`
(`ENXIO`, no device answered), but `vreg_l4p` (`regulator.34`, 2.8 V) was
disabled before, during and after the capture. This does not prove the VCM is
absent; no DT or module changes were made. Re-probe after identifying and
enabling the correct VCM rail while the rear camera is powered, then only after
confirming `0x0c` responds add a `dongwoon,dw9714@c` node under `&cci0_i2c0`
and `lens-focus = <&rear_lens>` on `camera_wide`:

```sh
# Confirm CCI0 I2C0 bus number from ov13b10 (typically i2c-20) and probe 0x0c:
ls -d /sys/bus/i2c/devices/*-0010
sudo i2cdetect -y -r 20
# Only after confirming 0x0c responds and identifying its 2.8V regulator rail,
# add a dongwoon,dw9714@c node under &cci0_i2c0 and lens-focus = <&rear_lens>
# on camera_wide.
```

### 10.4 OV8856 VFLIP root cause versus patch 0009 (B-204)

Source audit of mainline `drivers/media/i2c/ov8856.c` explains why enabling
hardware VFLIP broke elish's front camera streaming while `0009` remains the
safer device-verified choice for now:

- Elish wires the front OV8856 on **2 data lanes** (`data-lanes = <1 2>` in
  `sm8250-xiaomi-elish-common.dtsi`), selecting `lane_2_mode_3280x2464` (used
  for Snapshot's 1920×1080 stream because `1640x1232 < 1920x1080`) and
  `lane_2_mode_1640x1232`. In `lane_2_mode_3280x2464`, the mode table initializes
  `0x3820 = 0x80`, `0x3821 = 0x46` (already H-mirrored), `0x376b = 0x30`,
  `0x5001 = 0x0a`, `0x5004 = 0x06`, `0x502e = 0x03`, and `0x3813 = 0x01`.
- `ov8856_set_ctrl_vflip()` (authored for 4-lane Intel IPU3 `3264x2448`
  modules in Linux 5.14) performs four read-modify-writes (ignoring `ret` on
  the first three): `0x376b |= 0x06`, `0x5001 |= 0x04`, `0x502e &= ~0x03`
  (`0x03 -> 0x00`), and `0x3820 |= 0x46` (`BIT(1)|BIT(2)|BIT(6)`, turning
  `0x80` into `0xc6` whereas the public OV8856 datasheet documents `BIT(1)`
  array VFLIP and `BIT(2)` digital VFLIP in `0x3820`, leaving `BIT(6)`
  undocumented).
- `ov8856_init_controls()` also registers `V4L2_CID_HFLIP`/`V4L2_CID_VFLIP`
  without `V4L2_CTRL_FLAG_MODIFY_LAYOUT`, and `ov8856_start_streaming()` writes
  `bayer_offset_configs` (`0x3813`) *before* `__v4l2_ctrl_handler_setup()`
  without compensating Bayer order or `0x3811`/`0x3813` (unlike
  `ov13b10_set_ctrl_hflip()` / `ov13b10_set_ctrl_vflip()` in `ov13b10.c`).
- **Trade-off:** replacing `0009` with a minimal `0x3820` `BIT(1)|BIT(2)`-only
  VFLIP fix plus Bayer-offset compensation requires hardware testing across
  both `3280x2464` and `1640x1232` (verifying both frame streaming and CFA
  colour order). Keep `0008` + `0009` as the device-verified baseline until
  such a hardware test is run.

## 11. 2026-12-23 Full Stack Acceptance (AF, LSC, WeChat V4L2, 13MP/8MP App)

Device-verified on CSOT (`<device-ip>`, GNOME 51.2, `linux-elish 7.3.8-25`,
`libcamera 0.7.2-8`, `elish-camera-bridge 1.0.0-2`, `elish-camera 1.0.0-2`):

- **Kernel (`0031`–`0032` + prebuilt `v4l2loopback 0.15.4`)**:
  - `dw9768` drives `chipnext,cn3927e` (`20-000c`, `/dev/v4l-subdev26`) with
    stock SAC4 init and `default_pos=253`.
  - Read-only `at24` (`20-0051`, 8192 B) exposes factory AF calibration
    (macro `543`, infinity `271`) and the 17×13 big-endian `uint16` LSC table
    at offset `0x6c` (108).
  - `v4l2loopback 0.15.4` is compiled and packaged as
    `usr/lib/modules/7.3.8/updates/v4l2loopback.ko.zst` (no DKMS/clang needed
    on the tablet).
- **GPU SoftISP + Contrast-AF (`packages/local/libcamera/`, `0001`–`0005`)**:
  - `FD650` processes 1080p in **9.28 ms/frame** (5×5 Malvar-He-Cutler +
    noise-gated sharpening + 17×13 EEPROM LSC on `GL_TEXTURE2` + highlight
    shoulder + low-light chroma denoise + piecewise sRGB OETF) and full 13 MP
    (`4200×3120`) in **27.8 ms/frame**.
  - Slew-limited (`kMaxStepPerFrame=48`) Contrast-AF bounded to `[180, 760]`
    with 12-frame lock cooldown and `0.14` FoM jitter gating eliminates audible
    VCM clicking and hand-shake hunting.
  - `82-elish-camera-hw.rules` grants `video` group read on `20-0051/eeprom`
    (`0440`) and write on `white:flash/*` (`0660`).
- **Third-Party V4L2 / Flatpak WeChat (`elish-camera-bridge 1.0.0-2`)**:
  - `/dev/video20` (Front, `ov8856`) and `/dev/video21` (Rear, `ov13b10`) run
    with `exclusive_caps=1,1`; the bridge writes one neutral black YUYV frame
    at startup so both nodes advertise `V4L2_CAP_VIDEO_CAPTURE` (`0x85200001`)
    while keeping sensors powered off (`vreg_l4p` disabled).
  - `62-elish-v4l2loopback-hide.conf` hides both loopback nodes from
    WirePlumber so GNOME Snapshot sees only the two real libcamera sources.
  - Verified live via `v4l2src` (15 frames on both nodes, auto-stop after
    close) and inside the `com.tencent.WeChat` Flatpak sandbox (`0x85200001`).
- **Full-Resolution Touch App (`elish-camera 1.0.0-2`)**:
  - Native C++ `elish-camera-engine` + GTK4/Libadwaita bilingual UI (`org.elish.Camera.desktop`).
  - Live-verified `--oneshot` `4200×3120` (13.1 MP, 4.3 MB) rear and
    `3272×2464` (8.06 MP, 1.8 MB) front JPEGs with valid EXIF APP1 (`exiv2`),
    PM8150L flash write/safe-off (`10 -> 0`), and clean `SIGTERM` shutdown with
    no orphan engine and `vreg_l4p` `disabled (users=0)`.
