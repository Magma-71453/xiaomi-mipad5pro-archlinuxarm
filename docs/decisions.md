# Decision register

Architecture decisions that constrain the build and flash tooling. Each entry
records the decision, the evidence behind it, and what it forbids. Earlier
numbers (D-001 to D-008) live in git history; only decisions that still bind the
current pipeline are kept here.

| ID | Decision | Enforced by |
|---|---|---|
| D-009 | One gated `erase dtbo_b` on first install; everything else is flash-only on `boot_b`, `esp`, `linux` | `scripts/flash-elish.sh`, `tests/test-flash-safety.sh` |
| D-010 | f2fs-first root probe with a fail-closed first-boot resize | `elish-f2fs-resize` initcpio hook, `scripts/make-f2fs-image-root.sh` |
| D-013 | `boot_b` is a 192 MiB partition and the kernel cmdline pins the rootfs by `PARTLABEL` | `scripts/make-bootimg.py`, `scripts/build-uboot.sh` |
| D-018 | The DTB follows the kernel with zero padding | `scripts/make-bootimg.py --verify`, `tests/test-bootimg.sh` |
| D-019 | Mainline U-Boot in `boot_b` boots a 4K-sector FAT32 ESP with `systemd-boot` and a pacman-packaged `linux-elish` | `scripts/build-uboot.sh`, `scripts/make-esp-image.sh`, `packages/local/linux-elish` |

## D-009: a single gated `erase dtbo_b`, and a strict flash whitelist

**Status:** active, user-authorised 2026-10-24, extended 2026-12-12 with the `esp`
target.

**Context.** The Android bootloader on this board applies the `dtbo_b` overlay on
top of the kernel device tree. A leftover Android overlay makes the Linux kernel
start with the wrong panel, touch and regulator nodes, which presents as a black
screen with backlight. The overlay has to be removed exactly once, before the
first Linux boot.

**Decision.** `dtbo_b` may only ever be *erased*, never flashed, and only when the
operator passes `--allow-dtbo-erase` and repeats the confirmation at execution
time (`--confirm-erase dtbo_b`). The flash whitelist is `boot_b`, `esp`, `linux`.
The `_a` slot, `super`, `system_b`, `userdata`, `vendor_boot`, `persist` and
`modem` are refused with exit code 2 before `fastboot` is invoked. `flashall`,
`format`, `wipe` and `oem` are refused unconditionally. Dry-run is the default;
real writes need `--execute` plus an existing image, a verified SHA256 and a
`fastboot getvar partition-size:<part>` capacity check.

**Consequences.** The overlay erase is auditable: every executed command is
appended to `output/<date>/FLASH-LOG` and `scripts/audit-hygiene.sh` verifies that
log. Slot switching (`fastboot set_active`) is a deliberate manual step, not part
of the flasher. Losing the overlay is harmless: Android regenerates `dtbo_a` on
its own slot and this project never restores `dtbo_b`.

## D-010: f2fs first, and a first-boot resize that fails closed

**Status:** active.

**Context.** `sload.f2fs` corrupted large files on a 16 GiB rootfs during this
project (same file size, destroyed ELF payload, B-145). Shipping a full-size
image is also wasteful: the `linux` partition differs between devices after
repartitioning.

**Decision.** Rootfs images are built by `mkfs.f2fs` + loop mount + `tar -x`
(`scripts/make-f2fs-image-root.sh`), never by `sload`. The shipped image is 8 GiB
by default and grows on first boot. Before mounting `linux`, the initramfs runs an
offline `fsck.f2fs --dry-run` and only calls `resize.f2fs -f -F` when every
`[FSCK]` row passes; on any failure it prints all failing rows and halts without
mounting, telling the operator to return to slot `a` (B-173). `elish.noresize=1`
skips the grow step for debugging only.

**Consequences.** A truncated or half-written image cannot boot into a broken
filesystem; it stops at the gate with a readable diagnosis. The gate parameters
must stay identical between `scripts/check-f2fs-image.sh --probe`, the host build
and the initcpio hook, otherwise the host "passes" an image the device rejects.
`/tmp/resize.log` is persisted to `/var/log/resize.log` after `switch_root`.

## D-013: `boot_b` is 192 MiB and the cmdline pins the rootfs by label

**Status:** active.

**Context.** Measured 2026-10-24: `boot_b` is 393,216 × 512 B = 192 MiB. An image
larger than that can never be flashed, and a `root=/dev/sdX` style cmdline breaks
as soon as Android renumbers partitions.

**Decision.** The boot image builder enforces the 192 MiB ceiling. The kernel
cmdline is:

```
quiet rootwait root=PARTLABEL=linux console=tty0 loglevel=4 systemd.gpt_auto=no cma=256M
```

`systemd.gpt_auto=no` keeps `systemd-gpt-auto-generator` from creating a
`boot.automount` for the Android ESP partition; the failing automount broke
dbus-broker's mount namespace (B-029). `cma=256M` is required by libcamera, since
the built-in pool is 32 MiB (B-161 history).

**Consequences.** U-Boot passes this cmdline through `systemd-boot` loader entries
that live on the ESP; changing it means rebuilding `esp-{csot,boe}.img`. `/boot`
is mounted explicitly from `PARTLABEL=esp` (`configs/rootfs/etc/fstab`), not
auto-discovered.

## D-018: the DTB follows the kernel with zero padding

**Status:** active.

**Context.** ABL refuses a boot image whose kernel segment has alignment padding
between the kernel payload and the appended DTB: real-device result
`Failed to load/authenticate boot image: Load Error` (B-022).

**Decision.** The kernel segment is exactly `cat Image.gz dtb`. No page alignment,
no NOP padding, no `second` stage. `scripts/make-bootimg.py --verify` rejects any
image whose byte after the gzip stream is not an FDT magic, and `build-uboot.sh`
packs `u-boot-nodtb.bin.gz` the same way.

**Consequences.** Both the legacy ABL path and the U-Boot path share one packing
rule; a future image format change has to update the verifier and
`tests/test-bootimg.sh` together.

## D-019: mainline U-Boot in `boot_b`, 4K FAT32 ESP, `systemd-boot`, packaged kernel

**Status:** active, first-boot path on the ESP is pending real-device
verification.

**Context.** Packing kernel + DTB + initramfs into a 192 MiB Android boot image
meant rebuilding and reflashing `boot_b` for every kernel, initramfs or cmdline
change, and the initramfs had to carry a hand-written `/init` plus a busybox
binary.

**Decision.** `boot_b` carries mainline U-Boot `v2026.10`
(`qcom_defconfig` + `board/qualcomm/qcom-phone.config` + `configs/uboot/elish.config`,
linked with GNU `ld.bfd` so `.bss` OVERLAY and `.efi_runtime_rel` stay intact). U-Boot's
EFI loader boots `systemd-boot` from a 384 MiB FAT32 ESP image with 4096-byte
logical sectors (`esp-csot.img` / `esp-boe.img`), flashed to the `esp` partition
and mounted at `/boot`. The kernel is a real pacman package, `linux-elish`
(`vmlinuz` = uncompressed `Image` with the EFI stub, modules, DTBs) with
`linux-elish-headers`; initramfs generation is `mkinitcpio` with the
`elish-firmware` and `elish-f2fs-resize` hooks, driven by
`/etc/mkinitcpio.d/linux-elish.preset`.

**Consequences.**

- Kernel and initramfs updates are `pacman -U` plus the `90-mkinitcpio-install`
  hook, not a `boot_b` reflash. The package therefore also owns the copy step:
  `80-elish-boot-kernel.hook` writes `/boot/vmlinuz-linux-elish` before the
  initramfs hook runs, because the file systemd-boot starts is the ESP copy and
  pacman would otherwise leave it at the previous kernel (B-195).
- The ESP must use 4096-byte sectors because UFS reports 4096-byte logical
  blocks; a 512-byte FAT32 image written to the partition is unreadable.
- `mkinitcpio` hooks must reproduce the B-173 fail-closed resize contract that the
  deleted busybox `/init` used to provide.
- No `autodetect` in `HOOKS`: offline host builds, GitHub Actions arm64 builds and
  on-device rebuilds must produce equivalent initramfs images.
- Packaging the kernel means pacman owns
  `/usr/lib/modules/<krel>/{vmlinuz,kernel,modules.*}` and
  `/boot/dtbs/qcom/*.dtb`, so the ESP builder copies those files instead of
  inventing a second layout.
