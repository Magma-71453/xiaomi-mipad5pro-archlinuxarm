# Kernel: hardware baseline

The kernel keeps the `main` branch `configs/kernel` contract: the postmarketOS
SM8250 config, twelve local patches (`0001`–`0012`) and eight fragments. A desktop change is not new
hardware verification; do not touch the kernel contract when changing user space.

| File | Purpose |
|---|---|
| `config-postmarketos-qcom-sm8250.aarch64` | postmarketOS SM8250 baseline |
| `patches/0001-sm8250-per-codec-tdm-slots.patch` | TDM slots, `right_slot=1` (DT prefix L/R, rx_mask=0x03 slots 0/1), channel map **and** CS35L41 component sysclk in one loop inside `TERTIARY_TDM_RX_0` (B-034 / B-159 / B-168 / B-176 / B-221) |
| `patches/0002-sm8250-xiaomi-elish-wcd938x-capture.patch` | WCD938x analogue capture, separate MultiMedia2 (B-131) |
| `patches/0003-ov13b10-dt-match.patch` | OV13B10 device-tree match |
| `patches/0004-elish-depth-detach.patch` | detach the depth-camera node and its endpoints |
| `patches/0005-drm-msm-dsi-publish-hdr-capabilities.patch` | connector publishes Colorspace / HDR_OUTPUT_METADATA + synthetic EDID |
| `patches/0006-drm-msm-dpu-tone-map-pq-for-bt2020.patch` | program DSPP GC/PCC automatically in BT2020 |
| `patches/0007-drm-panel-nt36523-round-up-elish-clock.patch` | round the 120 Hz panel pixel clock up; quiet the per-frame HDR log |
| `patches/0008-elish-camera-rotation-landscape.patch` | set front OV8856 `rotation = <180>` and rear OV13B10 `rotation = <0>` for landscape UI (B-204) |
| `patches/0009-ov8856-ov13b10-drop-flip-controls.patch` | omit `V4L2_CID_HFLIP`/`VFLIP` on OV8856/OV13B10 so libcamera keeps rotation in PipeWire tags instead of triggering broken OV8856 vflip (B-204) |
| `patches/0010-elish-camera-flash-leds-link.patch` | label PM8150L `led-0` as `rear_flash` and link rear OV13B10 via `flash-leds` for V4L2 flash subdev binding (B-203, device verified 2026-12-17 on the 00:26 boot: T2 `white:flash` `/dev/v4l-subdev25`, ancillary link flags `0x20000003`, torch; entity/subdev numbers can renumber across boots) |
| `patches/0011-ov13b10-ov8856-get-selection.patch` | implement `.get_selection` (`NATIVE_SIZE`/`CROP_BOUNDS`/`CROP_DEFAULT`/`CROP`) in OV13B10 and OV8856 drivers (B-202, device verified 2026-12-17 partial: T3 0 ENOTTY, YAML profiles loaded, captures) |
| `patches/0012-misc-fastrpc-allocate-reusable-reserved-memory-before-scm-assign.patch` | allocate the `adsp-rpc-remote-heap` DMA/CMA region before `qcom_scm_assign_mem()`, verify `dma_addr == res.start`, release it on remove/error, and return it to HLOS on reboot when the Audio PD was never initialized (B-208, B-205; device verified 2026-12-18 on 7.3.8-2 Debug + Daily Mode and two warm reboots) |
| `fragments/50-f2fs-builtin.config` | f2fs available before the root mount |
| `fragments/60-bluetooth-full.config` | RFCOMM/BNEP/MSFTEXT/AOSPEXT for full BT support (B-049) |
| `fragments/70-thp-madvise.config` | THP `madvise` policy |
| `fragments/80-landlock-sandbox.config` | `CONFIG_SECURITY_LANDLOCK=y` so pacman 7 can run its download sandbox |
| `fragments/90-devfreq-thermal.config` | `CONFIG_DEVFREQ_THERMAL=y` so the Adreno 650 GPU registers as a thermal cooling device (B-196) |
| `fragments/91-camera-support.config` | `CONFIG_V4L2_FLASH_LED_CLASS=y` (B-203, device verified 2026-12-17, paired with `0010`) and `CONFIG_VIDEO_DW9714=m` (CN3927/DW9714 VCM module for M3 probing; T4 read-only probe inconclusive) |
| `fragments/92-debug-observability.config` | cmdline-gated Debug Mode observability (`DETECT_HUNG_TASK`, `DETECT_HUNG_TASK_BLOCKER`, `DEFAULT_HUNG_TASK_TIMEOUT=0`, `WQ_WATCHDOG`, `SOFTLOCKUP_DETECTOR`, `HARDLOCKUP_DETECTOR`, `HARDLOCKUP_DETECTOR_PREFER_BUDDY`, `ARM64_PSEUDO_NMI`, `U_SERIAL_CONSOLE`, `NETCONSOLE=m`, `NETCONSOLE_DYNAMIC`, `NETCONSOLE_EXTENDED_LOG`); paired with `elish-debug.service`/`elish-debug-mode` and the `usb0` unmanaged NetworkManager conf; active only when `elish.debug=1` is on the cmdline (device verified 2026-12-18 in Debug and Daily Mode) |
| `fragments/95-elish-thinlto.config` | `CONFIG_LTO_CLANG_THIN=y` ThinLTO kernel profile (D-023; 7.3.8-2 device-verified via package update in Debug + Daily Mode and two warm reboots on 2026-12-18, B-205/B-208; fresh full-flash device verification pending) |

Patches apply in filename order with `-p1`; fragments merge in filename order.
The CS35L41 reference-clock fix stays inside `0001` (not a separate patch),
keeping the channel map and the sysclk call in a single
`for_each_rtd_codec_dais` loop; `0008` and `0009` are the camera orientation
patches (B-204), `0010` wires V4L2 flash (B-203), `0011` adds sensor
`get_selection` (B-202), and `0012` fixes the fastrpc CMA/XPU assignment
(B-208, B-205).

## Packaging

`packages/local/linux-elish` builds two packages:

| Package | Contents |
|---|---|
| `linux-elish` | `/usr/lib/modules/<krel>/vmlinuz` (uncompressed `Image` with EFI stub), `pkgbase`, `kernel/**`, `modules.*`, `/boot/dtbs/qcom/sm8250-xiaomi-elish-{csot,boe}.dtb` |
| `linux-elish-headers` | `/usr/lib/modules/<krel>/build/**`, `/usr/src/linux-elish` |

`linux-elish` declares `depends=('coreutils' 'kmod' 'mkinitcpio')` and
`provides=('WIREGUARD-MODULE' 'KSMBD-MODULE')`, and installing it triggers the
standard `90-mkinitcpio-install` hook. The PKGBUILD has two modes: with
`ELISH_PREBUILT_DIR` it packages an existing build output (the host/CI path,
driven by `scripts/build-kernel-pkg.sh`); without it, `makepkg -si` on the device
downloads the pinned tarball, applies the patches and fragments and compiles with
LLVM. `/etc/mkinitcpio.d/linux-elish.preset` is owned by the rootfs overlay so the
PKGBUILD never conflicts with it.

`configs/rootfs/etc/pacman.conf` keeps upstream `linux` and `linux-mainline`
blocked through `IgnorePkg`; otherwise a `-Syu` would replace the device kernel with
an unusable generic one.

## Build conventions

- Default tag `elish-7.3.8` (mainline v7.3.8 + fork `sm8250-7.3.0` device
  delta), overridable with `KERNEL_TAG`.
  `config-*`, the module versions and `MANIFEST.kernel` are the authority — a local
  kbuild cache is not proof of a release version.
- Always use `--rebuild` after changing the config: an incremental build mixes
  object files from different toolchains and has produced an unbootable kernel.
- `build-kernel.sh` exports both `Image.gz` (packing) and the uncompressed `Image`
  (the `linux-elish` EFI payload) and asserts after patching that the channel map
  and the component sysclk are inside `TERTIARY_TDM_RX_0`, that exactly one
  `for_each_rtd_codec_dais` exists there, that `right_slot = 1` is the default
  and the side comes from the DT `sound-name-prefix` (`L`/`R`),
  that `0010` wires `flash-leds = <&rear_flash>;` under `camera_wide` and
  `rear_flash: led-0` under `&pm8150l_flash`, that `0011` wires
  `ov13b10_get_selection` / `ov8856_get_selection`, and that every symbol in
  `configs/kernel/config-requirements` (`CONFIG_SECURITY_LANDLOCK=y`,
  `CONFIG_DEVFREQ_THERMAL=y`, `CONFIG_V4L2_FLASH_LED_CLASS=y`,
  `CONFIG_VIDEO_DW9714=m`, `CONFIG_LTO_CLANG_THIN=y`) survived `olddefconfig`
  (`scripts/check-kernel-config.sh`).
- Module archives must match the boot kernel version. The rootfs gets the full
  `modules.tar.zst`; the initramfs gets only the curated early set.

## Verification layers

| Layer | Content |
|---|---|
| Host static/simulation | `bash tests/run.sh`, 9 steps, includes the ESP/initcpio and f2fs gates |
| Build consistency | `Image`, `Image.gz`, DTBs and modules from one source tree; patch placement guards |
| Device run | `uname -r`, `systemctl --failed`, audio/wireless/rotation by hand — see [device-verification](../device-verification.md) |

See [audio](../audio.md), [hdr](../hdr.md), [boot](boot.md) and
[bug.md](../../bug.md).

## 7.3.8 rebase (2026-12-15)

`linux-elish` builds mainline v7.3.8 + the fork `sm8250-7.3.0` device delta.
The fork archive was extracted and the cumulative `patch-7.3.8.xz` applied
with `--fuzz=0`. Only `drivers/power/supply/qcom_smbx.c` conflicted
(11/13 hunks); the fork driver has SMB2/SMB5 support and already carries the
other upstream v7.3.8 fixes, so the resolution keeps the fork file and adds the
missing v7.3.8 ordering fix: `CHARGING_ENABLE_CMD` is programmed after
`CHGR_CFG2` in `smb2_init_seq`. `sound/soc/qcom/qdsp6/q6afe.c` and
`q6dsp-lpass-clocks.c` were reported reversed/already-applied — the fork
already contains those hunks. The seven local patches present at the rebase
applied cleanly on top; patches `0008` and `0009` were later added for camera
orientation (B-204).
Source mirror tarball: `.build/dl/linux-elish-7.3.8.tar.gz`, sha512
`3b9d89effded10222a842794a3d62a3aa47babadc95fd0fd3eb82c25e017ba8fb5efc1f3a9d8872760de2511ae3044aa8c759b89b151aa74a270fc3b54397ddf`
(publication of the GitHub mirror is deferred).

Patch 0006 in this series also carries the B-200/B-201 HDR fixes: the helper
takes the atomic commit passed to `atomic_begin`, reserves the LM-paired DSPP
blocks unconditionally, and scans the current connector states. Device kprobe
test on 7.3.8 passes (PCC/GC programmed only on colour-mode transitions).

### Patch-series and DTB baseline traps (2026-12-19)

The pinned `elish-7.3.8` archive already contains the `CHARGING_ENABLE_CMD`
ordering fix in `qcom_smbx.c`, so a patch that reintroduces the same hunk fails
on a clean extraction even if an older cached tree applies it. Patch `0013`'s
trailing two `qcom_smbx.c` hunks were removed; verify any series change on a
freshly extracted tarball with `patch --fuzz=0` and
`scripts/check-kernel-patches.sh`, not only `.build/kbuild/src`. The 16-patch
series now applies cleanly (patchset
`269768cff644b3c21c91ca96097ae8adb34460cd5cc172d2f6b19020dbd3aab6`), and
`tests/run.sh` rejects `CHARGING_ENABLE_CMD` in `0013`.

`configs/kernel/dtbs-check-baseline.txt` must follow exact DTS byte values:
`0013` sets `max-temp-decidegrees = <500>` in both panel DTBs (old 480 encoded
as `b'\x00\x00\x01\xe0'`, new 500 as `b'\x00\x00\x01\xf4'`). The local
host lacks `python-dtschema`, so `tests/run.sh` does not run `--dtbs-check`;
the CI `publish-pacman` and `build-full-image` gates do, and passed with 40
findings all baselined, 0 new and 0 stale after both `cp-manager` lines were
updated (an earlier clean run failed with 2 new / 2 stale).

The 2026-12-20 speaker/fingerprint port expands the series to 25 patches
(`0017`–`0025`) and four DTBs (Goodix + FPC for CSOT/BOE). On a fresh 7.3.8
extraction all 25 patches apply at `--fuzz=0` (patchset
`c4b7c91ab085921dd9a4999100e9aa0bd483a47670e807b0d94386211ec7cd7f`);
`--dt-binding-check` passed for the two touched bindings (scoped via
`DT_SCHEMA_FILES`), and `--dtbs-check` reported 80 findings, 80 baselined
(20 per DTB), 0 new, 0 stale.

The 2026-12-21 GPS port expands the series to 27 patches (`0026`–`0027`):
`0026-gnss-airoha-gps-power.patch` adds `drivers/misc/airoha_gps.c` and
the `airoha,ag3335-gps.yaml` binding; `0027-elish-airoha-gps-dts.patch`
adds `uart5@994000`, `qup_uart5_default`, `serial1 = &uart5` and the
`airoha-gps` node to the shared elish DTSI. The driver was originally
placed under `drivers/gnss`; because `drivers/Makefile` descends into
that directory only for `CONFIG_GNSS=y` while elish keeps `CONFIG_GNSS=m`,
it was not linked into the 7.3.8-16 kernel even though `/proc/config.gz`
reported `CONFIG_AIROHA_GPS=y` (B-219). It now lives under `drivers/misc`
and is built into 7.3.8-17; patch 0027 was then extended with the PM8150
GPIO3 `gps_clk_default` pinctrl state (`func1`, `output-low`, `bias-disable`,
`power-source = <0>`) referenced from the `airoha-gps` node, fixing the silent
GNSS firmware in 7.3.8-18 (B-220), device-verified on the CSOT unit after the
7.3.8-18 reboot (docs/gps.md). On a fresh 7.3.8 extraction all 27 patches apply at
`--fuzz=0` (patchset `69dba24b8293b29d0f021543f43bc6a9d2daf7b430f3584f867d724814f1aa11`); checkpatch reports 28 findings, 28
baselined, 0 new, 0 stale; dt-binding check passes; `--dtbs-check` reports
80 findings, 80 baselined, 0 new, 0 stale (the new root node shifted the
fuel-gauge phandle byte strings from F/G to G/H, refreshed in
`configs/kernel/dtbs-check-baseline.txt`); 28 config requirements hold and
the Image sha256 is `3174a99b4f5aa27912df38ed0bd5be7a59e07f2ee4b73082014c4292c96814dc` (7.3.8-19, B-221; 7.3.8-18 was `42a537e1…`). The
rebuilt 7.3.8-18 DTBs carry `gps_clk_default` as the `airoha-gps`
`pinctrl-0` phandle (CSOT FPC DTB sha256
`4231468d1c41177c8b362f375909f30c60afb8cc6a9afebbea59d2f9756e2bc7`); the
dtbs_check baseline stayed 80/80 with 0 new and 0 stale.

## Device status (2026-12-17)

On the CSOT unit, the rebuilt 7.3.8 package (`linux-elish` `586b9f48…`, Image
`0849efbc…`, 11 patches including `0010`/`0011`, ThinLTO; later extended to
12 patches with `0012`) ran device tests
T1–T7 on the 00:26 boot after a manual power-cycle (T1–T3 and T5–T7 pass; T4
inconclusive): B-203 V4L2 flash is device verified, B-202
`get_selection`/SoftISP profiles are partially device verified (upstream
libcamera helpers/CCM remain open), and the `dw9714` read-only VCM probe was
inconclusive. A post-install warm reboot hung at a black screen (B-205); a
controlled same-slot `systemctl reboot` at 00:48:52 CST reproduced the hang
(9/9 ICMP checks failed 16:49:44Z–16:57:59Z, journal `-b -1` ends 00:48:54
after log2ram stops, no Shutdown target/systemd-shutdown/panic), and a manual
power-cycle at 01:02:17 CST booted healthy. The user also reports the same
black-screen warm-reboot issue on an earlier kernel version from the repo
(exact version not recorded), so at the time B-205 root cause was unresolved
and a new-build regression was not proven. Host flash-probe audit found only bounded
SPMI polling (~1 ms/transfer) and no shutdown/reboot callback; the scratch
`CONFIG_V4L2_FLASH_LED_CLASS=n` incremental plan (~6-8 min) is documented but
was not run. Recovery entry `arch-elish-prev.conf` was hardened to the
extracted `sm8250-xiaomi-elish-{csot,boe}-prev.dtb` (csot `f9ce9187…`, boe
`e8117eb4…`) with prev kernel `3d843c8a…` and initramfs `25fa26cc…`; the
cached rollback pkg `5ecfe71c…` is older non-LTO `90de99b2…`, not the
pre-install kernel. (Historical: B-205 was fixed on 2026-12-18 by `0012`; see
below.) See [device-verification](../device-verification.md).

## Device status (2026-12-18)

On the CSOT unit, the host-built `linux-elish 7.3.8-2` package (12 patches
including `0012`, ThinLTO; package `ee83badc…`, headers `b6a87471…`, Image/
vmlinuz `2f577d19…`, 51,241,472 B) was installed over `7.3.4-6` with
`pacman -U`; the boot-kernel hook synced `/boot/vmlinuz-linux-elish` and
`mkinitcpio` rebuilt both initramfs images, DTBs unchanged (`5fb94844…` csot /
`3ffb8cef…` boe). `drivers/misc/fastrpc.c` patch `0012` allocates the 8 MiB
`adsp-rpc-remote-heap` CMA pool before `qcom_scm_assign_mem()` and returns it
to HLOS on reboot when `!audio_init_mem` (B-208).

- Debug Mode (`arch-elish-csot-debug.conf`): `Linux elish 7.3.8 #6 SMP PREEMPT
  Fri Dec 18 02:19:14 CST 2026 aarch64`; cmdline `elish.debug=1
  irqchip.gicv3_pseudo_nmi=1 workqueue.watchdog_thresh=30`; dmesg reports the
  8 MiB CMA pool at `0xff800000` mapped `reusable adsp-rpc-remote-heap` and
  assigned to the ADSP fastrpc node, with zero heap-allocation errors;
  `/dev/fastrpc-{adsp,cdsp,cdsp-secure,sdsp}` and
  `/dev/dma_heap/adsp-rpc-remote-heap` exist; `/proc/vmstat` `nr_free_cma
  6646`, `cma_alloc_success 8`, `cma_alloc_fail 0`. The extended stress run
  (`VERIFY_738_DEBUG_*`, 18:27:31Z–18:30:37Z: apps, 128 MiB push+depmod, 4x
  tar+zstd+extract, 5 torture rounds with 4-job io_uring fio, extra 128 MiB
  push + 60 s idle) passed with all rc=0 and 0 lockup signatures in device
  dmesg and host netconsole (1713-line current-boot segment).
- Warm reboot and Standard Daily Mode (`arch-elish-csot.conf`): two
  consecutive clean warm reboots, both initiated from Debug Mode — Debug
  Mode → Debug Mode (marker `VERIFY_738_WARM_REBOOT_START
  2026-12-17T18:31:30Z`, SSH_OK 18:32:05Z) and Debug Mode → Daily Mode
  (marker `VERIFY_738_WARM_REBOOT2_DAILY_START 2026-12-17T18:34:33Z`, SSH
  returned 18:35:19Z, uptime 18.46 s) — confirmed B-205 fixed (a reboot
  initiated from Standard Daily Mode was not separately exercised; same
  kernel binary/reboot-notifier path). Daily Mode cmdline `console=tty0
  loglevel=7 systemd.gpt_auto=no cma=256M nowatchdog
  workqueue.watchdog_thresh=0` (no `elish.debug=1`/`irqchip.gicv3_pseudo_nmi=1`),
  `elish-debug.service` inactive (condition unmet), no `usb0` gadget, 0
  failed units, gdm/hexagonrpcd-sdsp/iio-sensor-proxy active, GNOME session,
  Wi-Fi, Bluetooth, audio and adb healthy, fastrpc/CMA dmesg clean. Daily
  stress (`VERIFY_738_DAILY_*`, 18:35:54Z–18:37:38Z: apps, 128 MiB
  push+depmod, 3 torture rounds, 30 s idle) completed with apps/push/depmod
  rc=0, all 3 fio runs complete 8001 ms reports (short=0/dropped=0; Daily
  `fio_rc` captured `tail`, not fio), and 0 lockups; 10 WARNINGs were
  pre-existing boot-time SPMI/clk lines at t<2 s. Device left healthy in
  Daily Mode. See [device-verification](../device-verification.md) and B-208.
