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

## 8. M3 status (2026-12-15)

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
- **Flash (V4L2 flash class)**: not exposed. The earlier Kconfig-only attempt
  (`CONFIG_V4L2_FLASH_LED_CLASS=y` fragment plus a `config-requirements`
  assertion) was reverted; without a sensor `leds` link and a v4l2_device/
  notifier path the flash subdev stays unbound with no usable devnode.
  Flash remains usable only through `/sys/class/leds/white:flash` (B-203,
  OPEN).
- **Autofocus / VCM**: still absent — no actuator/VCM DT node, no driver, and
  the VCM part behind the CN3927 name from the older note is unconfirmed. No
  kernel change was attempted.
- **Calibration / image quality**: no EEPROM/OTP path; libcamera lacks
  ov13b10/ov8856 sensor helpers and the kernel drivers lack `get_selection`
  (B-202). Captures are uncalibrated (green/grey cast).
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
