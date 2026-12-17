# Sensors and cameras

Both work on the device: auto-rotation is device-verified, and cameras deliver
RAW frames, `libcamera` capture, and landscape application-level preview/photo
capture through PipeWire + `xdg-desktop-portal` + GNOME Snapshot (`B-204`).
On CSOT (2026-12-17), V4L2 flash (`B-203`) is device verified and sensor
`get_selection` plus SoftISP black-level profiles (`B-202`) are partially
device verified (remaining upstream `libcamera` helpers/CCM are open); the VCM
read-only probe was inconclusive. Display-rotation following in Snapshot
(`#364`), autofocus, and full color calibration remain open. The post-install
warm-reboot black-screen hang (`B-205`) was fixed on 7.3.8-2 by patch `0012`
and device-verified with two clean warm reboots on 2026-12-18 (B-208). See
[camera-bringup.md](camera-bringup.md)
sections 7–10 for dated device evidence and M3 details.

## Sensors

Data path: physical sensor → SLPI (`sensor_process`) → QRTR/QMI service 400 →
libssc → iio-sensor-proxy → GNOME. Accel, gyro and ambient light all live on the
DSP; there is no kernel iio driver to write.

| Component | Role | Location |
|---|---|---|
| hexagonfs | DSP `socinfo`, `sensors/config`, registry data | `scripts/fetch-hexagonfs.sh` → `/usr/share/qcom/sm8250/Xiaomi/elish` |
| hexagonrpcd | FastRPC daemon exposing `/dev/fastrpc-sdsp` | `scripts/build-hexagonrpcd.sh`, injected through the device overlay |
| libssc | user-space SSC library (locally patched) | `packages/local/libssc` |
| iio-sensor-proxy | D-Bus SensorProxy (locally patched) | `packages/local/iio-sensor-proxy` |
| elish-autorotate | reads libssc samples, decides orientation, calls `elish-rotate` | `configs/rootfs/usr/local/bin/elish-autorotate`, user unit |

Key conventions:

- hexagonfs is pinned to commit `51e9ac8` (`lujianhua/xiaomi-elish-firmware`),
  28 MB / 289 files on the device, fetched by script — firmware is never committed.
- The registry must be overridden with this device's `/persist` data: it is indexed
  by msm-id/board-id, so copying another unit's data fails outright.
- iio-sensor-proxy ships only a static unit without a D-Bus activation file, so the
  builder must create the `multi-user.target.wants` link; otherwise GNOME sees no
  sensors at all (bug.md B-160).
- `hexagonrpcd-sdsp.service` in the overlay is configuration only. Without the
  daemon binary from the overlay, `ConditionFileIsExecutable` skips the unit and
  the accelerometer silently disappears (B-167).
- When debugging QRTR, create the socket and read the local node with
  `getsockname`; do not bind explicitly (it returns `EINVAL` on this device).

Checks:

```sh
systemctl status hexagonrpcd-sdsp iio-sensor-proxy
monitor-sensor
elish-accel-status      # DSP samples, body-frame conversion, inferred vs actual transform
```

Device result: `HasAccelerometer=true`, `HasAmbientLight=true`, ~3 Hz samples with
a magnitude of ≈ 9.9 m/s², four-way rotation matching the touch direction. The root
cause chain (claim race, udev mount matrix, portrait sign) is recorded in bug.md
B-162.

## Cameras

Hardware: rear OV13B10 (CSIPHY1 → CSID1 → VFE1 RDI0 → `/dev/video3`), front OV8856
(csiphy4 → `/dev/video0`). The depth sensor (Hi556 / S5K5E8YX depending on the
supplier) is disabled in the device tree **and** both endpoints are detached —
disabling the node alone leaves the unbound remote blocking CAMSS async completion.

| Step | Explanation |
|---|---|
| Driver match | `0003-ov13b10-dt-match.patch` adds the OF match; `ov13b10 20-0010` appears in the media graph |
| Depth removal | `0004-elish-depth-detach.patch`; both panels share the dtsi, and this does not make the depth camera work |
| Frame capture | `elish-cam-raw` resolves csiphy/csid/rdi/video from the media graph, sets the format, links the pipeline and captures |
| libcamera | needs `cma=256M` on the cmdline and the `/dev/dma_heap/linux,cma` alias (created by tmpfiles) |

```sh
elish-cam-raw -s ov8856 -d 3280x2464     # front
elish-cam-raw -s ov13b10 -d 4208x3120    # rear
cam -l                                   # enumeration order varies; check before capturing
```

**Two sources of `EPIPE`:** the sensor pad is `SGRBG10_1X10`, so writing
`SGBRG10_1X10` fails; and the video node still defaults to UYVY, so it needs
`--set-fmt-video=pixelformat=pgAA` — changing the subdev pad alone is not enough.

**Dangerous operation:** tearing down a live pipeline with `media-ctl` triggers a
CAMSS use-after-free and an immediate reboot. The helper refuses to touch a busy
pipeline.

Device result: front 3280×2464 delivers 10,131,968 B, rear 4208×3120 delivers
16,423,680 B; repeated captures in either order succeed and do not reboot the
device by themselves.

## Limits

- **Display-rotation following:** landscape UI preview/still capture in GNOME
  Snapshot works (`0008`/`0009`, `B-204`), but Snapshot/Aperture ignores the
  current display transform in portrait or 180° rotation (upstream GNOME
  Snapshot #364).
- **Autofocus (CN3927 / DW9714 VCM):** `CONFIG_VIDEO_DW9714=m` is built for
  live device probing (`i2cdetect` / `vreg_l4p`), but `lens-focus` is not yet
  wired in DT because an unbound actuator blocks CAMSS async completion
  ([camera-bringup.md](camera-bringup.md) section 10.3). A read-only probe on
  CSOT (2026-12-17, T4) was inconclusive: `0x0c` on `i2c-20` returned ENXIO
  while `vreg_l4p` stayed disabled before/during/after a rear stream, so VCM
  absence is not proven.
- **Flash (`B-203`):** device verified on CSOT 2026-12-17 (T2 on the 00:26
  boot). `CONFIG_V4L2_FLASH_LED_CLASS=y` and patch `0010`
  (`flash-leds = <&rear_flash>`) give `white:flash` (subtype Flash;
  `/dev/v4l-subdev25` on the 00:26 boot) an ancillary link from `ov13b10`
  (MEDIA_IOC_G_TOPOLOGY flags `0x20000003`) and the full
  `V4L2_CID_FLASH_*` control set; a brief lowest-intensity torch on/off test
  passed with `faults=0`. Entity and subdev numbers are not stable across
  boots: on the post-power-cycle 01:02 boot `ov13b10` was entity 331 and
  `white:flash` entity 333, so identify the flash by name/subtype and link
  flags, not fixed IDs.
- **Calibration / image quality (`B-202`, partial):** device verified on CSOT
  2026-12-17 (T3) for patch `0011` (`get_selection`) and SoftISP black-level
  profiles (`ov13b10.yaml`, `ov8856.yaml`): 0 ENOTTY rectangle errors, 0
  uncalibrated fallback, correct PixelArraySize/ActiveAreas (4208x3120 at
  16,16 rear; 3280x2464 at 8,8 front), single-frame captures rc=0 with matching
  remote/local hashes. Upstream `libcamera` still lacks
  `CameraSensorHelper`/`camera_sensor_properties` entries for OV13B10/OV8856
  (`unitCellSize = {1120, 1120}`), and ColorChecker CCM/AWB tuning is not yet
  measured.
- **Kernel warm-reboot hang (`B-205`, fixed 2026-12-18):** historically, the
  first post-install reboot hung at a black screen and a controlled same-slot
  `systemctl reboot` at 00:48:52 CST reproduced it (9/9 ICMP checks failed
  16:49:44Z–16:57:59Z; journal `-b -1` ends 00:48:54 after log2ram stops, no
  Shutdown target/systemd-shutdown/panic); a manual power-cycle at 01:02:17
  CST booted healthy. The user also reported the same black-screen warm-reboot
  issue on an earlier repo kernel version (exact version not recorded). Root
  cause was established by the 7.3.4–7.3.8 bisect (B-208): fastrpc assigned
  the reusable 8 MiB `adsp-rpc-remote-heap` CMA region at probe without
  allocating it, and the assignment was never undone on reboot. Patch `0012`
  allocates the region and adds a reboot notifier that returns it to HLOS when
  `!audio_init_mem`; on 7.3.8-2 (CSOT) two consecutive warm reboots were clean
  and Debug + Daily Mode stress passed on 2026-12-18. Recovery entry
  `arch-elish-prev.conf` remains hardened to extracted
  `sm8250-xiaomi-elish-{csot,boe}-prev.dtb` (csot `f9ce9187…`, boe
  `e8117eb4…`) with prev kernel `3d843c8a…` and initramfs `25fa26cc…`; cached
  rollback pkg `5ecfe71c…` is older non-LTO `90de99b2…`.
- **Depth sensor:** disabled and detached (`0004`); mainline SM8250 has no
  working VFE480 processed YUV/RGB output, so do not spend time on that path.
- `CONFIG_DMABUF_HEAPS_SYSTEM=y` prevents the kernel from booting (three attempts,
  backlight only, then fastboot); the CMA heap alias is used instead.

## References

- Device tree and firmware: [pmOS elish](https://wiki.postmarketos.org/wiki/Xiaomi_Mi_Pad_5_Pro_(xiaomi-elish)), [elish-firmware](https://github.com/lujianhua/xiaomi-elish-firmware)
- Sensor stack: [m2172 vendor-data](https://github.com/meizu-m2172-mainline/vendor-data), [gts6l SENSORS.md](https://raw.githubusercontent.com/Bentlybro/gts6l-mainline-linux/master/docs/SENSORS.md)
- Camera: [proyy/xiaomi-nabu-camera](https://github.com/proyy/xiaomi-nabu-camera), [lmi CAMERA_BRINGUP](https://github.com/ccc007ccc/linux-sm8250-xiaomi-lmi/blob/master/lmi/CAMERA_BRINGUP.md)

Nabu is SM8150: its sensor register settings can be borrowed, its CAMSS/CSIPHY
drivers cannot.
