# Kernel: hardware baseline

The kernel keeps the `main` branch `configs/kernel` contract: the postmarketOS
SM8250 config, nine local patches (`0001`–`0009`) and five fragments. A desktop change is not new
hardware verification; do not touch the kernel contract when changing user space.

| File | Purpose |
|---|---|
| `config-postmarketos-qcom-sm8250.aarch64` | postmarketOS SM8250 baseline |
| `patches/0001-sm8250-per-codec-tdm-slots.patch` | TDM slots, `right_slot=2`, channel map **and** CS35L41 component sysclk in one loop inside `TERTIARY_TDM_RX_0` (B-034 / B-159 / B-168 / B-176) |
| `patches/0002-sm8250-xiaomi-elish-wcd938x-capture.patch` | WCD938x analogue capture, separate MultiMedia2 (B-131) |
| `patches/0003-ov13b10-dt-match.patch` | OV13B10 device-tree match |
| `patches/0004-elish-depth-detach.patch` | detach the depth-camera node and its endpoints |
| `patches/0005-drm-msm-dsi-publish-hdr-capabilities.patch` | connector publishes Colorspace / HDR_OUTPUT_METADATA + synthetic EDID |
| `patches/0006-drm-msm-dpu-tone-map-pq-for-bt2020.patch` | program DSPP GC/PCC automatically in BT2020 |
| `patches/0007-drm-panel-nt36523-round-up-elish-clock.patch` | round the 120 Hz panel pixel clock up; quiet the per-frame HDR log |
| `patches/0008-elish-camera-rotation-landscape.patch` | set front OV8856 `rotation = <180>` and rear OV13B10 `rotation = <0>` for landscape UI (B-204) |
| `patches/0009-ov8856-ov13b10-drop-flip-controls.patch` | omit `V4L2_CID_HFLIP`/`VFLIP` on OV8856/OV13B10 so libcamera keeps rotation in PipeWire tags instead of triggering broken OV8856 vflip (B-204) |
| `fragments/50-f2fs-builtin.config` | f2fs available before the root mount |
| `fragments/60-bluetooth-full.config` | RFCOMM/BNEP/MSFTEXT/AOSPEXT for full BT support (B-049) |
| `fragments/70-thp-madvise.config` | THP `madvise` policy |
| `fragments/80-landlock-sandbox.config` | `CONFIG_SECURITY_LANDLOCK=y` so pacman 7 can run its download sandbox |
| `fragments/90-devfreq-thermal.config` | `CONFIG_DEVFREQ_THERMAL=y` so the Adreno 650 GPU registers as a thermal cooling device (B-196) |

Patches apply in filename order with `-p1`; fragments merge in filename order.
The CS35L41 reference-clock fix stays inside `0001` (not a separate patch),
keeping the channel map and the sysclk call in a single
`for_each_rtd_codec_dais` loop; `0008` and `0009` are the later camera
orientation patches (B-204).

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
  `for_each_rtd_codec_dais` exists there, that `right_slot = 2` is the default, and
  that every symbol in `configs/kernel/config-requirements` (`CONFIG_SECURITY_LANDLOCK=y`,
  `CONFIG_DEVFREQ_THERMAL=y`) survived `olddefconfig` (`scripts/check-kernel-config.sh`).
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
