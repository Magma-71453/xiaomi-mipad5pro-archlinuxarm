# Arch Linux + GNOME on the Xiaomi Mi Pad 5 Pro

A tablet-first Arch Linux aarch64 image (GNOME 51 on Wayland, auto-login) for `xiaomi-elish`, SM8250 / Snapdragon 870, built from the drzee core/extra/forge repositories.

[English](English-README.md) | [Chinese](SChinese-README.md)

## Full local build

Everything runs on the checkout; nothing is downloaded prebuilt. A build produces
one U-Boot image, two ESP images, two kernel packages, a rootfs tarball and an
f2fs root filesystem image, all checksummed under `output/YYYYMMDD/`.

### Host prerequisites

Arch Linux x86_64 (or any Linux host with the same tools; GitHub Actions uses
`ubuntu-24.04-arm`):

| Purpose | Packages |
|---|---|
| Kernel build | `clang`, `lld`, `llvm`, `bc`, `cpio`, `perl`, `tar`, `zstd`, `curl`, `libarchive`, `flex`, `bison` |
| U-Boot build | `bison`, `flex`, `swig`, `python`, `python-setuptools`, `openssl`, `gnutls`, `util-linux` (`uuid-dev` on Debian) |
| ESP images | `dosfstools` (`mkfs.fat`, `fsck.fat`), `mtools` (`mcopy`, `mdir`) |
| Rootfs assembly | `qemu-aarch64-static` + binfmt_misc on x86_64, `fakeroot`, `gnupg`, `zstd`, `bsdtar`, `git` |

The scripts fetch what they are allowed to fetch themselves (`f2fs-tools`,
`dosfstools`, `mtools` fall back to `.build/tools/` when the host lacks them) and
fail with an explicit message when a mandatory tool is missing.

### Build order

```sh
export DATE=$(date +%Y%m%d)

# 1. Kernel: Image, Image.gz, both panel DTBs, modules.tar.zst, headers
OUT_DIR="$PWD/output/$DATE/kernel" \
MANIFEST="$PWD/output/$DATE/MANIFEST.kernel" \
  bash scripts/build-kernel.sh

# 2. linux-elish + linux-elish-headers pacman packages
bash scripts/build-kernel-pkg.sh \
  --kernel-out "$PWD/output/$DATE/kernel" \
  --modroot "$PWD/.build/kbuild/modinstall" \
  --out "$PWD/.build/local-pkgs" \
  --copy-to "$PWD/output/$DATE/kernel"

# 3. Mainline U-Boot v2026.10 -> output/YYYYMMDD/boot/u-boot.img
bash scripts/build-uboot.sh --out-dir "$PWD/output/$DATE/boot"

# 4. Locally patched packages and device binaries (aarch64 chroot)
sudo CHROOT="$PWD/.build/aarch64-chroot" OUT="$PWD/.build/local-pkgs" \
  bash scripts/build-local-pkgs.sh libssc iio-sensor-proxy libgtop
git clone https://github.com/linux-msm/hexagonrpc.git .build/hexagonrpc
sudo env HEXAGONRPC_SRC="$PWD/.build/hexagonrpc" ARM_CHROOT="$PWD/.build/aarch64-chroot" \
  HEXAGONRPCD_DIR="$PWD/.build/hexagonrpcd" bash scripts/build-hexagonrpcd.sh
sudo ARM_CHROOT="$PWD/.build/aarch64-chroot" SCHEDPLACE_BIN="$PWD/.build/schedplace/schedplace" \
  bash scripts/build-schedplace.sh
bash scripts/build-qbootctl.sh
bash scripts/make-device-overlay.sh --bin-dir .build/qbootctl

# 5. Firmware: small GPU tree for the initramfs, full tree for the rootfs
bash scripts/fetch-gpu-firmware.sh \
  --out .build/firmware/elish-gpu --rootfs-out .build/firmware/elish-rootfs

# 6. Rootfs: packages, overlay, linux-elish, mkinitcpio, then both ESP images
sudo env FAKEROOTKEY=1 \
  OUT_DIR="$PWD/output/$DATE/gnome-rootfs" \
  OUT_ROOT="$PWD/output/$DATE" \
  bash scripts/build-rootfs.sh \
    --kernel-pkg "$PWD/output/$DATE/kernel" \
    --firmware .build/firmware/elish-rootfs \
    --overlay .build/device-overlay \
    --tar-only

# 7. f2fs root filesystem image (8 GiB, grows on first boot)
sudo env OUT_DIR="$PWD/output/$DATE/gnome-rootfs" \
  bash scripts/make-f2fs-image-root.sh

# 8. Aggregate MANIFEST and SHA256SUMS
bash scripts/collect-manifest.sh --date "$DATE"
```

`sudo env VAR=...` (not `VAR=... sudo`) is deliberate: the variables have to
survive into the root-owned shell. `--kernel-pkg` installs the real
`linux-elish` package and registers it in the pacman database;
`build-rootfs.sh` then runs `mkinitcpio` and calls `make-esp-image.sh`. Prepare
`.build/aarch64-chroot` once as described in
[docs/rebuild.md](docs/rebuild.md); `--resolve-only` verifies the drzee signing
key and the dependency closure without building anything.

### Output layout

```
output/YYYYMMDD/
├── boot/
│   ├── u-boot.img            boot_b     mainline U-Boot, kernel-less
│   ├── esp-csot.img          esp        4K FAT32, systemd-boot + vmlinuz + initramfs + DTBs
│   ├── esp-boe.img           esp        same, BOE panel default
│   └── *.sha256
├── kernel/
│   ├── Image  Image.gz       vmlinuz / ABL payload
│   ├── dtbs/qcom/sm8250-xiaomi-elish-{csot,boe}.dtb
│   ├── modules.tar.zst       full module tree
│   ├── linux-elish-*.pkg.tar.zst         pacman package (vmlinuz + modules + DTBs)
│   ├── linux-elish-headers-*.pkg.tar.zst headers
│   ├── config-<krel>         resolved kernel config
│   └── MANIFEST.kernel
├── gnome-rootfs/
│   ├── ArchLinux-aarch64-elish-gnome-rootfs.tar.zst   not flashable
│   ├── linux-rootfs-f2fs.img                          linux     flashable
│   ├── linux-rootfs-f2fs.img.sha256                   digest of the unpacked .img
│   └── MANIFEST.rootfs
├── MANIFEST                  aggregate, one line per artefact and target partition
├── SHA256SUMS
└── FLASH-LOG                 written by scripts/flash-elish.sh
```

`.build/` is an ignored cache (sources, chroot, tool packages); `output/` is
never committed. The `.img` digest is a sidecar of the unpacked image, not of a
`.zst` archive.

## Flashing guide (starting after unlocking the bootloader)

You need an unlocked bootloader, `fastboot`, and — only for the repartition step
— a recovery or Android shell on the device. The device is repartitioned once;
later updates only reflash `linux` (or push a new `linux-elish` package).

> [!WARNING]
> Step 2 destroys the Android `userdata` partition content. Back up photos and
> accounts first. The `_a` slot, `super`, `system_b`, `vendor_boot`, `persist`
> and `modem` are never written or erased.

### 1. Check the panel

Both panel variants exist and their kernels differ:

```sh
# on the device (Android or recovery shell)
cat /proc/cmdline
# CSOT  -> the panel fragment contains 42_02_0a
# BOE   -> the panel fragment contains 35_02_0b
```

Pick `esp-csot.img` for `42_02_0a`, `esp-boe.img` for `35_02_0b`. A wrong choice
shows up as backlight with a blank panel, not as a bootloader error.

### 2. Repartition UFS (`/dev/block/sda`), once

Run in a recovery shell on the device. The ESP needs 512 MiB; `linux` takes the
rest after `userdata` is shrunk.

```sh
parted /dev/block/sda
```

```
unit MiB
print                      # note the exact userdata line: its start and size
```

Wipe Android user data first (`Format Data` in the recovery menu, or
`make_f2fs -f /dev/block/by-name/userdata`), *then* shrink it, because no
Android filesystem can be shrunk online:

```
resizepart <userdata-num> <new-end-MiB>     # new-end = start + desired size
mkpart esp fat32 <esp-start-MiB> <esp-start-MiB + 512>
set <esp-num> esp on
mkpart linux f2fs <linux-start-MiB> 100%
print                      # verify: esp 512 MiB with the esp flag, linux to the end
quit
```

Repeat `print` before `quit`; do not reuse numbers from this document, they come
from the device's own partition table. `linux` must be at least as large as the
image (8 GiB by default). Note that `systemd.gpt_auto=no` is on the kernel
cmdline, so the ESP is mounted explicitly from `PARTLABEL=esp` — the GPT `esp`
flag and the partition label both matter.

### 3. Flash

```sh
cd output/YYYYMMDD
sha256sum -c boot/u-boot.img.sha256 boot/esp-csot.img.sha256
sha256sum -c gnome-rootfs/linux-rootfs-f2fs.img.sha256   # the unpacked .img

fastboot devices
fastboot erase dtbo_b                     # first install only: removes the Android overlay
fastboot flash boot_b boot/u-boot.img
fastboot flash esp    boot/esp-csot.img   # or esp-boe.img for 35_02_0b
fastboot flash linux  gnome-rootfs/linux-rootfs-f2fs.img
fastboot set_active b
fastboot reboot
```

Or let the flasher do the same steps with preflight checks (dry-run by default,
`--execute` to write, SHA256 and `fastboot getvar partition-size:` verification
before each write):

```sh
bash scripts/flash-elish.sh --release-dir output/YYYYMMDD --panel csot                 # dry run
bash scripts/flash-elish.sh --release-dir output/YYYYMMDD --panel csot --execute
# first install only, and only after the dry run printed exactly this erase:
bash scripts/flash-elish.sh --release-dir output/YYYYMMDD --panel csot --execute \
  --allow-dtbo-erase --confirm-erase dtbo_b
```

First boot runs an offline f2fs check and only then grows the filesystem to the
partition end; the log is `/var/log/resize.log`. If it stops with
`[FSCK] ... [Fail]`, the image on the partition is incomplete — re-verify the
unpacked `.img` with `bash scripts/check-f2fs-image.sh --probe`, then reflash.

### 4. Back to Android

```sh
fastboot --set-active=a && fastboot reboot      # from a host
sudo qbootctl -s 0 && sudo systemctl reboot     # on the device, aarch64 qbootctl
```

`dtbo_b` is not restored: slot `a` uses its own `dtbo_a`.

Real-device evidence, per-topic commands and known defects live in
[docs/device-verification.md](docs/device-verification.md) and [bug.md](bug.md);
build internals in [docs/rebuild.md](docs/rebuild.md) and [docs/decisions.md](docs/decisions.md).
