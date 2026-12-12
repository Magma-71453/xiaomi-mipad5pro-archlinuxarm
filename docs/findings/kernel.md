# Kernel: hardware baseline

The kernel keeps the `main` branch `configs/kernel` contract: the postmarketOS
SM8250 config, seven local patches and four fragments. A desktop change is not new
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
| `fragments/50-f2fs-builtin.config` | f2fs available before the root mount |
| `fragments/60-bluetooth-full.config` | RFCOMM/BNEP/MSFTEXT/AOSPEXT for full BT support (B-049) |
| `fragments/70-thp-madvise.config` | THP `madvise` policy |
| `fragments/80-landlock-sandbox.config` | `CONFIG_SECURITY_LANDLOCK=y` so pacman 7 can run its download sandbox |

Patches apply in filename order with `-p1`; fragments merge in filename order.
There is no `0008`: the CS35L41 reference-clock fix is part of `0001`, which keeps
the channel map and the sysclk call in a single `for_each_rtd_codec_dais` loop.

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

- Default tag `sm8250-7.2.0_git20261010`, overridable with `KERNEL_TAG`.
  `config-*`, the module versions and `MANIFEST.kernel` are the authority — a local
  kbuild cache is not proof of a release version.
- Always use `--rebuild` after changing the config: an incremental build mixes
  object files from different toolchains and has produced an unbootable kernel.
- `build-kernel.sh` exports both `Image.gz` (packing) and the uncompressed `Image`
  (the `linux-elish` EFI payload) and asserts after patching that the channel map
  and the component sysclk are inside `TERTIARY_TDM_RX_0`, that exactly one
  `for_each_rtd_codec_dais` exists there, that `right_slot = 2` is the default, and
  that `CONFIG_SECURITY_LANDLOCK=y` survived `olddefconfig`.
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
