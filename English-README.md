# Arch Linux + GNOME on the Xiaomi Mi Pad 5 Pro

[English](English-README.md) | [简体中文](SChinese-README.md)

Arch Linux ARM for the Xiaomi Mi Pad 5 Pro (`xiaomi-elish`, SM8250 / Snapdragon 870) with GNOME 51.2 on Wayland — a full desktop Linux tablet.

- **Device:** Xiaomi Mi Pad 5 Pro (`xiaomi-elish`)
- **SoC:** ARM64 / Qualcomm SM8250
- **Desktop:** GNOME 51.2 / Wayland
- **Boot:** U-Boot + systemd-boot
- **Filesystem:** F2FS
- **Packages:** drzee Arch Linux ARM (`core` / `extra` / `forge`)

---

## 1. Full build

You can build the complete installable image from source on a local Linux host, or let GitHub Actions do it. Both routes call **the same scripts and the same configuration** and produce the same layout.

### Local build

**Host requirements:**

- Arch Linux x86_64, or Ubuntu 26.04 (x86_64 / aarch64)
- `sudo`, working mount namespaces, loop devices and F2FS kernel support
- x86_64 hosts must register `qemu-aarch64` binfmt first (`systemctl restart systemd-binfmt`); aarch64 hosts need no QEMU, but **both architectures need** `.build/aarch64-chroot`
- Disk: the 8 GiB system image, a probe copy of the same size (default `/var/tmp`, relocate with `--probe-dir`), plus about 13 GiB of `.build/` (measured here, not a hard limit — the docs only promise "tens of GiB")

**Get the sources:**

```bash
git clone https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm.git
cd xiaomi-mipad5pro-archlinuxarm
```

Exact commands are in the [clean host build guide](docs/rebuild.md#clean-host-build); the order is fixed:

1. `bash scripts/build-rootfs.sh --resolve-only` — download and verify the bootstrap, resolve the package closure (no rootfs yet).
2. `sudo bash scripts/make-aarch64-chroot.sh --chroot "$CHROOT" --packages '…'` — build the ARM64 chroot; the package list is in the guide.
3. `bash scripts/build-kernel.sh` — kernel `Image`, `Image.gz`, both panel DTBs, `modules.tar.zst`, headers archive.
4. `PKG_BACKEND=chroot bash scripts/build-kernel-pkg.sh` — the `linux-elish` and `linux-elish-headers` packages.
5. `bash scripts/build-uboot.sh` — `u-boot.img` with the elish patches and the landscape console.
6. `build-local-pkgs.sh` / `build-hexagonrpcd.sh` / `build-schedplace.sh` / `build-qbootctl.sh` — device binaries, after which `sudo … bash scripts/build-rootfs.sh …` assembles the GNOME rootfs, the initramfs and both ESP images (it calls `make-esp-image.sh`).
7. `make-f2fs-image-root.sh` — the F2FS system image with the first-boot fsck gate.
8. `bash scripts/collect-manifest.sh --date YYYYMMDD` — the aggregate `MANIFEST` and `SHA256SUMS`.

The complete delivery lands in:

```text
output/YYYYMMDD/
├── boot/
│   ├── u-boot.img
│   ├── vmlinuz-linux-elish
│   ├── initramfs-linux-elish.img
│   ├── initramfs-linux-elish-fallback.img
│   ├── dtbs/qcom/*.dtb
│   ├── esp-csot.img
│   ├── esp-boe.img
│   └── u-boot.inputs
├── kernel/
│   ├── Image / Image.gz
│   ├── dtbs/qcom/*.dtb
│   ├── modules.tar.zst
│   ├── config-7.3.8
│   ├── elish-patchset
│   ├── headers/ and linux-headers-7.3.8.tar.zst
│   ├── linux-elish-*.pkg.tar.zst
│   ├── linux-elish-headers-*.pkg.tar.zst
│   └── SHA256SUMS
├── gnome-rootfs/
│   ├── ArchLinux-aarch64-elish-gnome-rootfs.tar.zst
│   ├── linux-rootfs-f2fs.img
│   └── linux-rootfs-f2fs.img.sha256
├── MANIFEST.kernel
├── MANIFEST.boot
├── MANIFEST.rootfs
├── MANIFEST
└── SHA256SUMS
```

What the pieces are:

- `u-boot.img` — the bootloader payload; it is written to `boot_b` and nowhere else.
- `vmlinuz-linux-elish`, the two `initramfs` images and `dtbs/qcom/*.dtb` — ESP contents, packed into `esp-<panel>.img`.
- `esp-csot.img` / `esp-boe.img` — the CSOT / BOE ESP images (384 MiB, written to the `esp` partition).
- `dtbs/qcom/*.dtb`, `elish-patchset` and `config-7.3.8` — panel device trees, patch set and final config, for reproducing the build.
- `linux-rootfs-f2fs.img` — the system image you flash with `fastboot flash linux`.
- `ArchLinux-aarch64-elish-gnome-rootfs.tar.zst` — rootfs archive; it **cannot** be used as a partition image.

**Note:** a local build never flashes the device. The documented local route publishes nothing either; `scripts/build-release.sh` publishes by default, so add `--no-publish` to build only. The default kernel source `elish-7.3.8` has its GitHub Release tarball upload pending (`docs/decisions.md` D-022): a clean checkout needs that release asset published (or `.build/dl/linux-elish-7.3.8.tar.gz` pre-populated locally) before building the kernel.

### GitHub Actions build

No local cross toolchain? Use GitHub Actions.

1. Open the repository's Actions page.
2. Select `build-full-image`.
3. Click `Run workflow`.
4. Wait for the two jobs to succeed (`build-boot` → `build-rootfs-and-image`).
5. Download both delivery artifacts of that same run:
   - `elish-flashable-boot-YYYYMMDD`
   - `elish-flashable-rootfs-YYYYMMDD`

A run also carries an internal `elish-boot-stage-YYYYMMDD` artifact that only moves files between the jobs; it is **not** a deliverable.

The two delivery artifacts must come from the same successful build. Unpack them into **one date directory**, keep the relative paths, then verify in this order:

```bash
sha256sum -c SHA256SUMS.release
sha256sum -c SHA256SUMS
zstd -d gnome-rootfs/linux-rootfs-f2fs.img.zst
sha256sum -c gnome-rootfs/linux-rootfs-f2fs.img.sha256
```

`.img.sha256` covers the **decompressed `.img`**, never the `.zst` you downloaded (bug.md B-173). CI ships only the `.zst`; a local build ships the uncompressed `.img`. The `kernel/linux-headers-*.tar.zst` file is a source archive, not a pacman package.

**Note:** `build-boot` alone produces boot-stage files only — no rootfs, no F2FS image, no ESP — so it is not an installable system.

**[GitHub Actions build guide →](docs/rebuild.md#build-on-github-actions)**

---

## 2. Flashing the complete image

<sub>For a Xiaomi Mi Pad 5 Pro whose bootloader is already unlocked.</sub>

**Prerequisites, all of them:**

- `fastboot` installed on the host (`android-tools`) and a USB link that stays up;
- the tablet in bootloader / fastboot mode, visible in `fastboot devices`;
- the partition layout checked, and Android confirmed intact on slot `a`;
- a recovery path prepared (see below).

A first installation overwrites the `linux` partition and erases `dtbo_b`; it does **not** repartition and does not touch Android's `userdata`. The layout has to exist and be checked beforehand — the flash does not prepare Android data partitions. Back up anything important first.

### Preparing the images

Panel identification is only possible from the **Android system (or recovery)** `/proc/cmdline`; the Linux this project installs does not carry that field. If the panel is unknown, stop.

| Panel | Android `/proc/cmdline` marker | ESP image |
|---|---|---|
| CSOT | `42_02_0a` | `esp-csot.img` |
| BOE | `35_02_0b` | `esp-boe.img` |

In the repository root, point at the unpacked delivery and pick the panel:

```bash
D=output/YYYYMMDD
read -r -p 'Confirmed panel (csot or boe): ' panel
```

### Running the flash

A first installation has to erase `dtbo_b` first: Android's dtbo overlay keeps the panel DTB from taking effect. Do this **once**, as its own invocation, with both confirmations:

```bash
bash scripts/flash-elish.sh --release-dir "$D" --panel "$panel" \
     --erase dtbo_b --allow-dtbo-erase --dry-run

bash scripts/flash-elish.sh --release-dir "$D" --panel "$panel" \
     --erase dtbo_b --allow-dtbo-erase --execute --confirm-erase dtbo_b
```

Routine flashes and re-flashes use only this argument set, with **no** `--erase`:

```bash
args=(--release-dir "$D" --panel "$panel" --manifest "$D/MANIFEST")
bash scripts/flash-elish.sh "${args[@]}" --dry-run
bash scripts/flash-elish.sh "${args[@]}" --execute
```

`--confirm-erase` is only required in a non-interactive run; with a terminal the script asks you to type `dtbo_b`.

Read the dry-run output and confirm:

- the panel is the one you own;
- the three write targets are `boot_b`, `esp` and `linux`;
- only `dtbo_b` is erased;
- every image reports `sha256 ok`. On `WARN no expected sha256`, supply `--boot-sha256` / `--esp-sha256` / `--root-sha256` or the sidecar first — `--execute` refuses an unverified image.

Partition capacity is **not** part of the dry run: it is compared with `fastboot getvar partition-size:<part>` only during `--execute`, and the dry run never talks to the device, so it cannot prove the partition is large enough.

After the flash, confirm the slot before rebooting, and reboot only with separate authorisation. The two paths are exclusive:

- In fastboot mode: `fastboot getvar current-slot` must report `b`; if not, authorise `fastboot set_active b` and check again.
- In the running Linux: `qbootctl -a` shows the active slot, `sudo /usr/local/bin/qbootctl -s 1` switches to `b` (0 = `a` = Android, 1 = `b` = Linux).

Writing `boot_b` does not make it the active slot. `qbootctl -s` only rewrites priority / active / retry and does **not** set the success bit; `elish-abl-mark-success.service` in the image runs `qbootctl -m 1` after the root filesystem is mounted, which is what stops ABL from consuming the retry counter. After booting, confirm:

```bash
systemctl is-enabled elish-abl-mark-success.service
sudo /usr/local/bin/qbootctl -n 1
```

**Settle the recovery path before flashing too:** Android stays intact on slot `a`. To go back, do not re-flash — use `sudo /usr/local/bin/qbootctl -s 0` (or `fastboot set_active a` from the bootloader), check the slot again, and reboot only with separate authorisation. If the slot or the Android state is unclear, stop.

> `scripts/flash-elish.sh` is the only flash entry point that carries the full gates: it is dry-run by default, writes only with an explicit `--execute`, and touches only `boot_b`, `esp` and `linux` plus the gated `dtbo_b` erase. The bare `fastboot flash` sequence printed in the release notes writes the same partitions but **drops** the image digests, the capacity check and the erase confirmation, so it will not stop when something is wrong.

### An existing Linux install

If the tablet already runs this project, do not re-flash the whole image.

**Kernel update:** confirm the ESP is mounted at `/boot` (`findmnt --mountpoint /boot`) and install the packages:

```bash
sudo pacman -U linux-elish*.pkg.tar.zst
```

That glob matches only `linux-elish` and `linux-elish-headers`; it does not match the `*.pkg.tar.zst.sha256` sidecars (with `*.pkg.tar.*` pacman receives a sidecar and aborts the whole transaction).

`linux-elish` ships `80-elish-boot-kernel.hook`: it copies `/usr/lib/modules/<krel>/vmlinuz` to `/boot/vmlinuz-linux-elish`, the file the bootloader actually starts, and `90-mkinitcpio-install` then regenerates the initramfs from that new image. Confirm afterwards:

```bash
ls -l /boot/vmlinuz-linux-elish
sudo pacman -Q linux-elish linux-elish-headers
```

`uname -r` reports the new release after the reboot; if `/boot` is not the mounted ESP the hook warns instead of silently succeeding.

> Same-release `pacman -U` updates are verified on the CSOT tablet (`7.3.0-1` on 2026-12-14 and `7.3.8-1` on 2026-12-15; see [docs/device-verification.md](docs/device-verification.md) and [docs/kernel-update.md](docs/kernel-update.md)). A release-crossing `pacman -U` across tags without reflashing is still unverified.

Every other maintenance action updates the affected files only — never repartition and never overwrite the whole `linux` partition.

---

## 3. System notes

- GDM auto-login user: `elish`.
- The `elish` user has passwordless sudo.
- GNOME 51.2 on a Wayland session.
- Both a CSOT and a BOE ESP image are built; **only CSOT was tested on hardware**, the BOE chain is still pending.
- Kernel, device binaries and firmware are specific to `xiaomi-elish`.
- The image **enables** `sshd.service` and ships public default passwords (`elish` / `elish`, `root` / `1234`).

**Change both passwords immediately after the first boot**, before the tablet reaches a network or you enable remote access; if you do not need SSH yet, `sudo systemctl mask --now sshd` first.

---

## 4. Documentation

| Document | Content |
|---|---|
| [docs/rebuild.md](docs/rebuild.md) | Local full build and GitHub Actions |
| [docs/flash-guide.md](docs/flash-guide.md) | Complete-image flashing, kernel updates, going back to Android |
| [docs/kernel-update.md](docs/kernel-update.md) | On-device kernel package upgrades, external modules and rollback |
| [docs/partitioning.md](docs/partitioning.md) | GPT partition layout and filesystems |
| [docs/gnome-desktop.md](docs/gnome-desktop.md) | GNOME configuration and first boot |
| [docs/device-verification.md](docs/device-verification.md) | Device verification record |
| [docs/decisions.md](docs/decisions.md) | Technical decisions and their reasoning |
| [bug.md](bug.md) | Known issues and the defect ledger |

---

## 5. License

This project is released under the **GNU General Public License v2.0 (GPL-2.0)**.

You may use, modify and redistribute it under the terms of GPL-2.0.

The full text is in [LICENSE](LICENSE).
