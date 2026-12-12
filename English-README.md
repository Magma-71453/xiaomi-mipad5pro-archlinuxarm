# Arch Linux + GNOME on the Xiaomi Mi Pad 5 Pro

A tablet-first Arch Linux aarch64 image (GNOME 51 on Wayland, auto-login) for `xiaomi-elish`, SM8250 / Snapdragon 870, built from the drzee core/extra/forge repositories.

[English](English-README.md) | [Chinese](SChinese-README.md)

## Full local build

Start with the [clean-host build guide](docs/rebuild.md#clean-host-build). It has one command sequence from an empty checkout to verified images; nothing is flashed or published. Use networked Arch Linux x86_64 or Ubuntu 26.04 with sudo, loop mounts, f2fs support and disk space for an 8 GiB image **and a probe copy**.

Prefer GitHub Actions? [Run the full-image workflow](docs/rebuild.md#build-on-github-actions); the boot-only workflow is not a complete installation.

1. [Install host tools](docs/rebuild.md#install-the-host-tools) and [prepare the signed bootstrap and build chroot](docs/rebuild.md#set-up-the-checkout-and-chroot). On x86_64, enable static QEMU binfmt and create the aarch64 GCC sysroot **before** compiling the kernel. Full-image CI uses `ubuntu-26.04-arm` for compilation and `ubuntu-24.04-arm` for the rootfs and needs no emulation.
2. [Build the kernel, packages and U-Boot](docs/rebuild.md#build-the-kernel-bootloader-and-packages). Kernel `sm8250-7.2.0_git20261010` uses LLVM; U-Boot `v2026.10` links with GNU `ld.bfd`. Sources are pinned, but host tools and drzee packages roll.
3. [Build device binaries and fetch firmware](docs/rebuild.md#build-device-binaries-and-fetch-firmware). Upstream prebuilt packages and firmware are downloaded. Use the complete `elish-rootfs` firmware tree, not just the three GPU blobs.
4. [Assemble and verify the delivery](docs/rebuild.md#assemble-and-verify-the-delivery). Rootfs assembly creates the tarball and both ESPs; the separate root/loop build creates and checks the f2fs image. Stop on any failed gate.

| Under `output/YYYYMMDD/` | Result |
|---|---|
| `boot/` | Kernel-less `u-boot.img`; `esp-csot.img` and `esp-boe.img` with systemd-boot, kernel, DTBs and initramfs |
| `kernel/` | `Image`, `Image.gz`, both panel DTBs, `modules.tar.zst`, headers archive, config and `linux-elish` / `linux-elish-headers` pacman packages |
| `gnome-rootfs/` | `ArchLinux-aarch64-elish-gnome-rootfs.tar.zst` (not flashable); `linux-rootfs-f2fs.img` and its raw-image `.sha256` |
| Date directory itself | `MANIFEST.kernel`, `MANIFEST.boot`, `MANIFEST.rootfs`, aggregate `MANIFEST` and `SHA256SUMS` |

Verify `SHA256SUMS` from the date directory. CI delivers `.img.zst` instead of the local raw image: decompress it, then verify `linux-rootfs-f2fs.img.sha256` from `gnome-rootfs/`. The sidecar is **not** a checksum of the compressed download. `.build/` holds intermediates, not deliverables.

**First login:** GDM logs in as `elish` with passwordless sudo. Change the user and root passwords locally before enabling remote access. See [GNOME and first boot](docs/gnome-desktop.md) and the [device verification checklist](docs/device-verification.md).

## Flashing guide (starting after unlocking the bootloader)

**Existing Linux installation:** do not repartition, erase `dtbo_b` or reflash `linux`.
For a kernel update, confirm the ESP is mounted at `/boot`, then install the matching
`linux-elish` package with `pacman -U`. For other maintenance, update only the affected files.

**First installation only:** back up Android and Linux data and confirm you can recover
the tablet before writing anything. Preparing the layout can destroy Android `userdata`;
writing `linux` replaces its entire filesystem.

1. In the Android or recovery shell, read `/proc/cmdline`. Use the CSOT ESP for
   `42_02_0a` or the BOE ESP for `35_02_0b`; the kernel is shared but the default
   DTB differs. Stop if the panel is unknown. Only CSOT was tested on hardware.
2. Verify the existing [partition layout](docs/partitioning.md) by label: a 512 MiB
   `esp` partition with GPT type ESP, and `linux` at least as large as the raw image.
   If the layout is absent, stop and prepare it separately. Do not copy a disk path,
   partition number or `userdata` boundary from another device.
3. Follow the [first-install procedure](docs/flash-guide.md#first-installation) from the
   checkout root: verify the exact release (both artifacts from the same full-image CI
   run if downloaded), decompress and check the raw image, and inspect the dry-run.
   Only `dtbo_b` is erased; only `boot_b`, `esp` and `linux` are flashed.
4. Treat slot selection and reboot as separate decisions. On the Dec 12 CSOT unit,
   the `dtbo_b` erase and all three flashes succeeded (eight `linux` chunks). The next
   command in the chain, `fastboot set_active b`, failed at the host, so
   `fastboot reboot` never ran; the maintainer restarted the unit by hand and it booted
   Linux from slot `b`. The failure was a host-side USB cable/link fault, not a device
   limitation: slot `a`/`b` selection and reboots work normally on this tablet. That
   run covers **that unit and image only**; do not infer another tablet’s slot or the
   BOE panel from it, and do not repeat a flash. Use a known-good cable and port; stop
   on any error and keep the output. Check the slot with `fastboot getvar current-slot`
   and select it with `fastboot set_active <slot>` (from Linux:
   `/usr/local/bin/qbootctl -s 0|1`).

To return to Android, confirm slot `a` contains the intact Android installation and
follow [Back to Android](docs/flash-guide.md#back-to-android). No image write is needed.

Real-device evidence, per-topic commands and known defects live in
[docs/device-verification.md](docs/device-verification.md) and [bug.md](bug.md);
build internals in [docs/rebuild.md](docs/rebuild.md) and [docs/decisions.md](docs/decisions.md).
