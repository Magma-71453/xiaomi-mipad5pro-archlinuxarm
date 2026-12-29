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
3. `bash scripts/build-kernel.sh` — kernel `Image`, `Image.gz`, four panel/fingerprint DTBs (CSOT/BOE × Goodix/FPC), `modules.tar.zst`, headers archive.
4. `PKG_BACKEND=chroot bash scripts/build-kernel-pkg.sh` — the `linux-elish` and `linux-elish-headers` packages.
5. `bash scripts/build-uboot.sh` — `u-boot.img` with the elish patches and the landscape console.
6. `build-local-pkgs.sh` / `build-hexagonrpcd.sh` / `build-schedplace.sh` / `build-qbootctl.sh` — device binaries (including the audio volume-curve and fingerprint package rebuilds), after which `sudo … bash scripts/build-rootfs.sh …` assembles the GNOME rootfs, the initramfs and both ESP images (it calls `make-esp-image.sh`).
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

- `fastboot` installed on the host (`android-tools`), `adb` for the Recovery partitioning step, and a USB link that stays up;
- the tablet in bootloader / fastboot mode, visible in `fastboot devices`;
- the partition layout prepared and checked: a stock/Android-only tablet first needs `esp` (at least 384 MiB) and `linux` (at least 8 GiB) created manually in Recovery (see below); an existing install only needs the layout checked;
- Android intact on slot `a`;
- TWRP or OFRP recovery available for a first installation, and a recovery path prepared (see below).

`scripts/flash-elish.sh` is the only flashing entry point. It writes only `boot_b` (U-Boot), `esp` and `linux`, and erases `dtbo_b` once under the `--allow-dtbo-erase` + `--confirm-erase dtbo_b` gate; it refuses `flashall`, `wipe`, `format`, `userdata` and every other partition. **It never repartitions and never touches Android's `userdata`.** Preparing partitions on a stock tablet is a separate manual Recovery step that shrinks and reformats `userdata` (erasing Android user data — **back up everything first**); skip that step when `esp` and `linux` already exist with enough capacity.

### Partitioning a new tablet (manual Recovery step)

This walkthrough is adapted from the downstream [Lilageau/xiaomi-elish-fedora](https://github.com/Lilageau/xiaomi-elish-fedora) installation guide (`docs/Installation-Guide.md`) for our `elish-archlinux` F2FS layout; it runs in TWRP/OFRP Recovery through ADB, **not** in `scripts/flash-elish.sh`.

> **Critical safety boundary:** back up all Android data first. Shrinking `userdata` truncates its filesystem and **wipes Android user data**; recovery **Format Data** is mandatory afterwards. Never touch slot `a` or Android/system partitions (`boot_a`, `dtbo_a`, `super`/`system_a`/`vendor_a`/`product_a`, `modem`, `persist`, `efs`, etc.). Only resize the existing `userdata` partition and create `esp` + `linux` in the freed tail space.

1. **Boot into Recovery and enable ADB.** Use an elish TWRP/OFRP recovery image; temporary boot is recommended because it does not flash recovery: `fastboot boot <your-recovery>.img`. Alternatively boot an installed recovery, or enable USB debugging in Android and run `adb reboot recovery`. Enable ADB/MTP in Recovery if needed; `adb devices` should show `<serial>  recovery`.

2. **Confirm the panel.** In the Recovery ADB shell run:
   ```bash
   adb shell cat /proc/cmdline
   ```
   A `msm_drm.dsi_display0=` value containing `42_02_0a` selects `esp-csot.img`; `35_02_0b` selects `esp-boe.img`. Stop if the panel is unknown.

3. **Verify and push the repository's `parted` binary (on the host, with `adb`).** This repository tracks `./parted-arm64` as its **sole whitelisted tracked binary** (enforced by `scripts/audit-hygiene.sh`): a statically linked aarch64 GNU Parted 3.8 binary for Android 21 (NDK r28c), 1,704,672 bytes, SHA-256 `01f78cae475222fd96cf556eaf38b8c4fc7016138cabd2bbd6cf1cf6fca54609`. It ships at the repository checkout root (canonical repository: [Magma-71453/xiaomi-mipad5pro-archlinuxarm](https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm)); take it directly from there, verify it and push it to Recovery:
   ```bash
   sha256sum parted-arm64
   # expected: 01f78cae475222fd96cf556eaf38b8c4fc7016138cabd2bbd6cf1cf6fca54609
   file parted-arm64
   # expected: ELF 64-bit LSB executable, ARM aarch64, version 1 (SYSV), statically linked, for Android 21, built by NDK r28c (13676358), stripped
   adb push parted-arm64 /tmp/parted
   adb shell chmod 755 /tmp/parted
   adb shell /tmp/parted --version
   ```
   `adb shell /tmp/parted --version` should report `parted (GNU parted) 3.8`; stop if either the hash or `file` result does not match.

4. **Inspect the partition table.** Open `adb shell` in Recovery and run:
   ```bash
   /tmp/parted -s /dev/block/sda unit GiB print
   ```
   Confirm `/dev/block/sda` is the internal tablet disk and unmount `data` if Recovery mounted it (if `parted` warns the partition is in use, stop, unmount and retry). Record the `userdata` row's partition number, start and end. The example below (`34`, `11.0GiB` to `117.0GiB`) is illustrative only; use your device's own `print` output.

5. **Resize `userdata` and create `esp` + `linux`.** Use whole MiB/GiB boundaries for the device's 4096-byte logical sectors (parted's default 1 MiB alignment). Keep enough space for Android and split as in the downstream guide: `new_end = start + (end − start) ÷ 2`, then give 512 MiB to `esp` and the rest to `linux`.
   - **`esp`** must be at least 384 MiB (402,653,184 bytes) for our 384 MiB FAT32 4096-byte-sector `esp-csot.img` / `esp-boe.img`; **512 MiB** is recommended to leave room for future loader/initramfs growth.
   - **`linux`** must be at least 8 GiB (8,589,934,592 bytes) for the default `linux-rootfs-f2fs.img`; allocate the remaining disk (`100%`) because first boot grows F2FS to the full `linux` partition after its fsck gate. An exactly-8-GiB partition leaves no room to grow.
   ```bash
   # Shrinking prompts for confirmation; omit -s here and type Yes
   /tmp/parted /dev/block/sda unit GiB resizepart 34 64.0GiB
   /tmp/parted -s /dev/block/sda unit GiB mkpart esp fat32 64.0GiB 64.5GiB
   /tmp/parted -s /dev/block/sda unit GiB mkpart linux ext4 64.5GiB 100%
   ```
   `mkpart` creates partition entries only and does not format them; the raw ESP/F2FS images are written later by `flash-elish.sh`. `ext4` is only the GPT Linux-filesystem type hint for the entry named `linux`; our root filesystem is F2FS and must not be formatted on the device.

6. **Set the ESP flag, verify, then format data.** Find the new `esp` partition number from `print` (example `35`; use your output):
   ```bash
   /tmp/parted -s /dev/block/sda unit GiB print
   /tmp/parted -s /dev/block/sda set 35 esp on
   # If Name is not exactly esp / linux, fix it with the numbers from print:
   /tmp/parted -s /dev/block/sda name 35 esp
   /tmp/parted -s /dev/block/sda name 36 linux
   /tmp/parted -s /dev/block/sda unit GiB print
   ```
   Confirm `userdata` is smaller, `esp` is named `esp` with the `esp` flag, `linux` is named `linux` and at least 8 GiB, boundaries are whole MiB/GiB values (optionally `parted ... align-check optimal <number>`), and slot `a` partitions were untouched. Still in Recovery, use **Wipe → Format Data** and confirm `yes` (resizing corrupts the `userdata` filesystem; this rebuilds it and erases Android user data). Exit the shell and reboot to bootloader:
   ```bash
   exit
   adb reboot bootloader
   ```

Full details and safety notes are in [docs/flash-guide.md](docs/flash-guide.md); partition expectations are in [docs/partitioning.md](docs/partitioning.md).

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

A first installation overwrites the `linux` partition and erases `dtbo_b`; `scripts/flash-elish.sh` itself does not repartition and never touches Android's `userdata`. Run the manual Recovery partitioning step above first on a stock tablet; if `esp` and `linux` already exist, verify the layout before flashing. Back up anything important first.

### Running the flash

A first installation has to erase `dtbo_b` first: Android's dtbo overlay keeps the panel DTB from taking effect. Do this **once**, as its own invocation, with both confirmations:

```bash
args=(--release-dir "$D" --manifest "$D/MANIFEST" --panel "$panel" \
      --erase dtbo_b --allow-dtbo-erase)
bash scripts/flash-elish.sh "${args[@]}" --dry-run
bash scripts/flash-elish.sh "${args[@]}" --execute --confirm-erase dtbo_b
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

**Settle the recovery path before flashing too:** Android stays intact on slot `a`. To go back, do not re-flash — use `sudo /usr/local/bin/qbootctl -s 0` (or `fastboot set_active a` from the bootloader), check the slot again, and reboot only with separate authorisation. If the slot or the Android state is unclear, stop. For a one-click switch from the running GNOME desktop use the `OS Switcher` app or `sudo /usr/local/bin/elish-os-switch android`, which verifies the slot readback and uses a hardware watchdog reset to avoid the PSCI poweroff issue (B-226; see [Back to Android](docs/flash-guide.md#back-to-android)).

> `scripts/flash-elish.sh` is the only flash entry point that carries the full gates: it is dry-run by default, writes only with an explicit `--execute`, and touches only `boot_b`, `esp` and `linux` plus the gated `dtbo_b` erase. The bare `fastboot flash` sequence printed in the release notes writes the same partitions but **drops** the image digests, the capacity check and the erase confirmation, so it will not stop when something is wrong.

### First boot

- **ESP menu, panel and fingerprint:** `loader/loader.conf` uses `timeout 3` and defaults to `arch-elish-<panel>.conf`. Each panel image carries only its own original three entries: standard (`arch-elish-<panel>.conf`), Debug Mode (`arch-elish-<panel>-debug.conf`, cmdline-gated `elish.debug=1`) and fallback-initramfs (`arch-elish-<panel>-fallback.conf`); there are no cross-panel or Goodix/FPC duplicate menu entries. All three entries use the panel's FPC device tree by default (`sm8250-xiaomi-elish-<panel>-fpc.dtb`); build with `--fp-variant goodix` to switch those same three entries to the Goodix device tree. If the wrong panel image was flashed, reflash the matching `esp-<panel>.img`.
- **F2FS auto-resize:** the initramfs `elish-f2fs-resize` hook runs an offline `fsck.f2fs` gate, then grows the root filesystem to the full `linux` partition with `resize.f2fs -f -F`; logs go to `/tmp/resize.log` and persist as `/var/log/resize.log`. If the gate fails, boot stops without mounting root read-write; see [docs/flash-guide.md](docs/flash-guide.md) for recovery.
- **First-boot keyring:** `elish-pacman-keyring.service` initializes pacman’s keyring (Arch Linux keys plus the drzee key) and writes `/etc/pacman.d/gnupg/.elish-initialized`. Confirm the marker and `systemctl status elish-pacman-keyring --no-pager` after first boot; a successful oneshot may show inactive, and the retry timer stops once the marker exists.
- **Desktop and credentials:** GDM auto-login starts GNOME 51.2 on Wayland; change the default `elish` / `root` passwords immediately as noted in section 3.

### An existing Linux install

If the tablet already runs this project, do not re-flash the whole image.

**Recommended update (online, `[elish]` repository + system upgrade):**

```bash
curl -fsSL https://raw.githubusercontent.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/main/update.sh | bash
```

The script verifies `/boot` is mounted, prompts interactively whether to overwrite existing migrated elish config files (and sync `[elish]` plus the repository key in `/etc/pacman.conf`), installs newly packaged elish components without clobbering opt-in choices (`elish-speaker-dsp` / `mesa-turnip-git`), and runs `pacman -Syu`. Reboot afterwards.

**Offline kernel update:** confirm the ESP is mounted at `/boot` (`findmnt --mountpoint /boot`) and install the packages:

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

Every other maintenance action updates the affected files only — never repartition and never overwrite the whole `linux` partition. Do not re-flash the rootfs to maintain an existing device.

---

## 3. System notes

- GDM auto-login user: `elish`.
- The `elish` user has passwordless sudo.
- GNOME 51.2 on a Wayland session.
- Both a CSOT and a BOE ESP image are built; **only CSOT was tested on hardware**, the BOE chain is still pending.
- Kernel, device binaries and firmware are specific to `xiaomi-elish`; the 2026-12-20 speech/audio and fingerprint port is host-verified. Fingerprint support is verified usable (FPC path device-verified: 37/37 enrollment, `verify-match`); audio volume increase was reported by the user and the full audio checklist remains pending.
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
| [docs/audio.md](docs/audio.md) | Speaker/microphone kernel patches, UCM gain, compressor and volume curve |
| [docs/fingerprint.md](docs/fingerprint.md) | Goodix/FPC fingerprint kernel, packages, firmware and test procedure |
| [docs/gps.md](docs/gps.md) | Airoha AG3335 GPS kernel/UART, firmware handling, service and GeoClue integration |
| [docs/decisions.md](docs/decisions.md) | Technical decisions and their reasoning |
| [bug.md](bug.md) | Known issues and the defect ledger |

---

## 5. License

This project is released under the **GNU General Public License v2.0 (GPL-2.0)**.

You may use, modify and redistribute it under the terms of GPL-2.0.

The full text is in [LICENSE](LICENSE).
