# Flashing and release gates

`scripts/flash-elish.sh` is the only flashing entry point. It runs dry-run by
default and only prints the `fastboot` commands; real writes need `--execute`
plus an existing image, a verified SHA256 and a `fastboot getvar
partition-size:<part>` capacity check.

| Partition | Only allowed operation | Prerequisite |
|---|---|---|
| `boot_b` | flash `u-boot.img` | SHA256 and size check |
| `esp` | flash `esp-csot.img` or `esp-boe.img` | panel confirmed, SHA256, size check |
| `linux` | flash `linux-rootfs-f2fs.img` | content and size checked, MANIFEST checked; overwrites data |
| `dtbo_b` | erase only, never flash | `--allow-dtbo-erase` + `--confirm-erase dtbo_b` at execution time |
| anything else | forbidden | `boot_a`, `super`, `system_b`, `userdata`, `vendor_boot`, `persist`, `modem`, … |

The flasher refuses any other erase, `flashall`, `format` and `wipe`, and appends
every executed step to `output/<date>/FLASH-LOG`, which
`scripts/audit-hygiene.sh` verifies. Slot switching is not a flash/erase and is a
deliberate manual step. The whitelist and the `dtbo_b` exception are recorded in
[decisions.md](decisions.md) as D-009; the boot-path background is D-019.

## First installation

This procedure replaces the Linux filesystem. For a working installation, skip to
[Updating an existing device](#updating-an-existing-device). A stock/Android-only
tablet first needs the separate manual recovery partitioning step
[below](#partition-a-new-installation-in-recovery-manual-step) to create `esp` and
`linux`; `scripts/flash-elish.sh` itself never repartitions and never touches
`userdata`. Before starting, back up all data, confirm the bootloader is unlocked
on `xiaomi-elish`, identify the panel from the Android/recovery `/proc/cmdline`
(CSOT `42_02_0a`, BOE `35_02_0b`) and establish a recovery path. If `esp` and
`linux` already exist with enough capacity, verify the
[partition layout](partitioning.md) and do not repartition. Do not repartition as
part of the fastboot flash. If any check fails or the panel is unknown, stop.

### Partition a new installation in recovery (manual step)

Create `esp` and `linux` in TWRP/OFRP recovery through ADB with a static aarch64
`parted` binary. This walkthrough is adapted from the downstream
[Lilageau/xiaomi-elish-fedora](https://github.com/Lilageau/xiaomi-elish-fedora)
installation guide (`docs/Installation-Guide.md`) for our `elish-archlinux` F2FS
layout. It is a manual recovery procedure, not part of `scripts/flash-elish.sh`.

> **Critical safety boundary:** back up all Android data first. Shrinking
> `userdata` truncates its filesystem and **wipes Android user data**; recovery
> **Format Data** is required afterwards. Never touch slot `a` or
> Android/system partitions (`boot_a`, `dtbo_a`, `super`/`system_a`/`vendor_a`/
> `product_a`, `modem`, `persist`, `efs`, etc.). Only resize the existing
> `userdata` partition and create `esp` + `linux` in the freed tail space.

**1. Boot into recovery and enable ADB.** Use an elish TWRP/OFRP image.
Temporary boot is recommended because it does not flash the recovery partition:

```bash
fastboot boot <your-recovery>.img
```

Alternatively boot an installed custom recovery, or enable USB debugging in
Android and run `adb reboot recovery`. Enable ADB/MTP in recovery if needed;
`adb devices` should show `<serial>  recovery`.

**2. Confirm the panel.** In the recovery ADB shell, inspect `/proc/cmdline`:

```bash
adb shell cat /proc/cmdline
```

Look at `msm_drm.dsi_display0=`: a value containing `42_02_0a` selects
`esp-csot.img`; `35_02_0b` selects `esp-boe.img`. If the panel is unknown, stop.

**3. Verify and push the repository's `parted` binary.** This repository
tracks `./parted-arm64` as its **sole whitelisted tracked binary** (enforced by
`scripts/audit-hygiene.sh`): a statically linked aarch64 GNU Parted 3.8 binary
for Android 21 (NDK r28c), 1,704,672 bytes, SHA-256
`01f78cae475222fd96cf556eaf38b8c4fc7016138cabd2bbd6cf1cf6fca54609`. It is part
of the repository checkout at the repository root (canonical repository:
[Magma-71453/xiaomi-mipad5pro-archlinuxarm](https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm));
take it directly from there, verify it, and push it to recovery (on the host,
requires `adb`):

```bash
sha256sum parted-arm64
# expect: 01f78cae475222fd96cf556eaf38b8c4fc7016138cabd2bbd6cf1cf6fca54609
file parted-arm64
# expect: ELF 64-bit LSB executable, ARM aarch64, version 1 (SYSV), statically linked, for Android 21, built by NDK r28c (13676358), stripped
adb push parted-arm64 /tmp/parted
adb shell chmod 755 /tmp/parted
adb shell /tmp/parted --version
```

`adb shell /tmp/parted --version` should report `parted (GNU parted) 3.8`. Do
not push or run the binary if either the hash or the `file` result does not
match.

**4. Read the partition table.** Open a recovery shell and print the existing
GPT table; confirm `/dev/block/sda` is the tablet's internal UFS disk and
unmount `data` first if recovery mounted it. If `parted` warns that a partition
is in use, stop, unmount it, and retry.

```bash
adb shell
/tmp/parted -s /dev/block/sda unit GiB print
```

Find the `userdata` row and record its partition number, start and end. The next
example (`34`, `11.0GiB` to `117.0GiB`) is illustrative only — use the values from
your device's `print` output.

**5. Compute whole-MiB/GiB boundaries and create the partitions.** Use whole
MiB/GiB endpoints so new partitions stay aligned to the 4096-byte logical sectors
of the tablet (parted's default 1 MiB alignment). Keep enough space for Android
`userdata`; the downstream guide splits the old `userdata` extent in half:
`new_end = start + (end − start) ÷ 2`, creates a 512 MiB `esp`, and gives the
remaining space to `linux`.

- **`esp`** must be at least 384 MiB (402,653,184 bytes) for our 384 MiB FAT32
  4096-byte-sector `esp-{csot,boe}.img`; **512 MiB** is recommended to leave
  room for later loader/initramfs growth.
- **`linux`** must be at least 8 GiB (8,589,934,592 bytes) for the default
  `linux-rootfs-f2fs.img`; allocate the rest of the disk (`100%`) so first boot
  has room to auto-resize F2FS to the full partition. An exactly-8-GiB partition
  leaves no room to grow.

Using the illustrative half-split example:

```bash
# Shrinking prompts for confirmation; omit -s here and type Yes
/tmp/parted /dev/block/sda unit GiB resizepart 34 64.0GiB
/tmp/parted -s /dev/block/sda unit GiB mkpart esp fat32 64.0GiB 64.5GiB
/tmp/parted -s /dev/block/sda unit GiB mkpart linux ext4 64.5GiB 100%
```

`mkpart` only creates partition entries; it does not format them. `flash-elish.sh`
writes the raw ESP and F2FS images later. `ext4` is only the Linux-filesystem
type hint for the GPT entry named `linux`; the actual root filesystem is F2FS
and must not be formatted on the device.

**6. Set the ESP flag, verify names/sizes/alignment, then format data.** Find
the new `esp` partition number from `print` (for example `35`; use your output):

```bash
/tmp/parted -s /dev/block/sda unit GiB print
/tmp/parted -s /dev/block/sda set 35 esp on
# If the Name column is not exactly esp / linux, fix it (numbers from print):
/tmp/parted -s /dev/block/sda name 35 esp
/tmp/parted -s /dev/block/sda name 36 linux
/tmp/parted -s /dev/block/sda unit GiB print
```

Confirm: `userdata` is smaller; the new `esp` partition is named `esp` and has
the `esp` flag; the new `linux` partition is named `linux` and is at least 8 GiB;
starts/ends are whole MiB/GiB values (optionally check
`/tmp/parted -s /dev/block/sda align-check optimal <number>` for each new
partition); and slot `a` partitions were untouched. Then, in recovery, **Wipe →
Format Data** and confirm with `yes`: shrinking `userdata` corrupts its
filesystem, and this rebuilds it while erasing Android user data. Exit the adb
shell and reboot to the bootloader:

```bash
exit
adb reboot bootloader
```

### Prepare the release on the host

Run in Bash at the checkout root. Set `D` to the exact release directory. A local
full build has `boot/`, `kernel/`, `gnome-rootfs/`, `MANIFEST` and `SHA256SUMS`.
For a CI download, extract **both** `elish-flashable-boot-<DATE>` and
`elish-flashable-rootfs-<DATE>` from the **same successful full-image run** into
one empty `D`, preserving their relative paths. The standalone
`elish-boot-<DATE>` artifact is not a complete install. Never flash a `.tar.zst`,
a compressed `.img.zst`, a `.part` file or a bare kernel `Image`.

```bash
D=output/YYYYMMDD      # replace with the exact local release or extraction directory
```

For CI only, verify the downloaded files *before* decompressing, then verify the
raw image against its supplied sidecar. `SHA256SUMS.release` covers both
archives’ contents, not the decompressed image. Do not generate new expected
hashes from a failing download.

```bash
(cd "$D" && sha256sum -c SHA256SUMS.release && sha256sum -c SHA256SUMS && cd gnome-rootfs &&
  zstd -d linux-rootfs-f2fs.img.zst && sha256sum -c linux-rootfs-f2fs.img.sha256)
```

For a local build check `(cd "$D" && sha256sum -c SHA256SUMS)` and the raw
sidecar in `gnome-rootfs/`. For **either** delivery, compare both ESPs with the
staged kernel, DTBs and initramfs files and check the partition mapping:

```bash
bash scripts/verify-boot-payload.sh --release-dir "$D" --manifest "$D/MANIFEST"
```

For either source, probe the raw filesystem on the host. Use the expected byte
count from that build (8 GiB by default), not the observed file size. A clean
fsck checks metadata, not file contents; it does not replace digest verification
or the build’s payload checks.

```bash
bash scripts/check-f2fs-image.sh --expect-bytes 8589934592 --expect-label linux \
  --require-sectorsize 4096 --probe "$D/gnome-rootfs/linux-rootfs-f2fs.img"
```

### Flash the release

**Before the erase:** in bootloader fastboot, `fastboot devices` must list only
the intended tablet. Read `fastboot getvar partition-size:<part>` for each of
`boot_b`, `esp` and `linux`; compare each capacity with its selected image’s byte
count. In particular, `esp` must be at least 402,653,184 bytes and `linux` at
least the raw rootfs image size (8,589,934,592 bytes for the default 8 GiB
image). Stop if any partition is missing or too small. The script checks each
target immediately before its write, **after** the requested erase; the dry-run
does not query the device.

```bash
read -r -p 'Confirmed panel (csot or boe): ' panel
args=(--release-dir "$D" --manifest "$D/MANIFEST" --panel "$panel"
      --erase dtbo_b --allow-dtbo-erase)
bash scripts/flash-elish.sh "${args[@]}" --dry-run
```

Proceed only if the preview has the correct panel, three verified digests, one
`dtbo_b` erase and exactly three writes (`boot_b`, `esp`, `linux`). With
authorization for this first install, execute the same plan once, in the same
shell:

```bash
bash scripts/flash-elish.sh "${args[@]}" --execute --confirm-erase dtbo_b
```

`--confirm-erase` is only required in a non-interactive run; with a terminal the
script asks you to type `dtbo_b`.

**Stop on any failure.** Keep the host transcript and `FLASH-LOG`; earlier writes
may already have succeeded. For a verified raw f2fs image, `Invalid sparse file
format at header magic` alone is not a failed write: fastboot can split a raw
image for transfer. Treat it as harmless only if every chunk is sent and written
with `OKAY` and the flash command exits successfully. A missing chunk, `FAILED`
or nonzero status is not success. Do not repeat the erase or flash to diagnose a
slot, reboot or filesystem error.

Use a known-good USB data cable and port before flashing. If a partition write
succeeds and the next command errors or behaves oddly, suspect the cable/link
first and keep the output; do not read it as a slot or device limitation, and do
not repeat the writes to diagnose it.

**Select the boot slot separately.** The target for Linux is `b`; the write to
`boot_b` does not make it active. Check `fastboot getvar current-slot`. If a
change is needed, select the slot with separate authorization:
`fastboot set_active <slot>` (or `fastboot --set-active=<slot>`) from the
bootloader, or `/usr/local/bin/qbootctl -s 0|1` from Linux (see
[Back to Android](#back-to-android)). Verify `b` before authorizing a reboot. If
the slot is unknown or selection fails, stop without rebooting and keep the
output. In the [Dec 12 CSOT run](device-verification.md#boot-chain-acceptance-csot-unit-2026-12-12),
the `dtbo_b` erase and all three flashes succeeded. The next command in the
chain, `fastboot set_active b`, failed at the host, so `fastboot reboot` never
ran; the maintainer restarted the unit by hand and it booted Linux from slot
`b`. The failure was a host-side USB cable/link fault, not a device limitation:
slot `a`/`b` selection and reboots work normally on this tablet. The physical
restart is what was done at that moment, not a recovery procedure; the run
covers that unit and image only and is no evidence for BOE or another tablet.

## First boot

- **ESP menu, panel and fingerprint selection:** `loader/loader.conf` uses
  `timeout 3`, defaults to `arch-elish-<panel>.conf`, and disables editing.
  Each panel image carries only its own original three entries:
  `arch-elish-<panel>.conf` (standard), `arch-elish-<panel>-debug.conf`
  (cmdline-gated `elish.debug=1`) and `arch-elish-<panel>-fallback.conf`
  (fallback initramfs); there are no cross-panel or Goodix/FPC duplicate
  menu entries. All three entries use the panel's FPC device tree by default
  (`sm8250-xiaomi-elish-<panel>-fpc.dtb`, confirmed on the CSOT FPC unit);
  build with `--fp-variant goodix` to switch those same three entries to the
  Goodix device tree instead. Pick the ESP image matching the panel marker
  from `/proc/cmdline` (`42_02_0a` -> `esp-csot.img`, `35_02_0b` ->
  `esp-boe.img`); if the wrong panel was flashed, reflash the matching ESP
  image.
- **First-boot F2FS auto-resize:** the initramfs `elish-f2fs-resize` hook waits
  for `/dev/disk/by-partlabel/linux`, runs an offline `fsck.f2fs` gate, and only
  if it passes runs `resize.f2fs -f -F` to grow the filesystem to the full
  `linux` partition; the log is `/tmp/resize.log`, persisted as
  `/var/log/resize.log`. If the gate fails, the boot stops without mounting root
  read-write (see below).
- **First-boot keyring:** `elish-pacman-keyring.service` initializes the pacman
  keyring, populates Arch Linux keys, adds and locally signs the drzee key, and
  writes `/etc/pacman.d/gnupg/.elish-initialized`. After first boot, confirm the
  marker exists (`ls -l /etc/pacman.d/gnupg/.elish-initialized`) and check
  `systemctl status elish-pacman-keyring --no-pager` (the oneshot may show
  inactive after success; the retry timer also stops once the marker exists).
- **Desktop and credentials:** GDM auto-login starts GNOME on Wayland after GDM
  is active. Change the default `elish`/`root` passwords immediately after first
  boot, before enabling remote access (see the README system notes).

## ESP images

`esp-csot.img` and `esp-boe.img` are 384 MiB FAT32 images with 4096-byte logical
sectors. They carry `EFI/BOOT/BOOTAA64.EFI` (`systemd-boot`), `loader/loader.conf`
(`default arch-elish-<panel>.conf`, `timeout 3`, `editor no`), six loader entries —
normal Daily, Debug Mode and fallback-initramfs per panel — using the shared
Daily cmdline from `scripts/lib/boot-cmdline` (D-020; with
`nowatchdog workqueue.watchdog_thresh=0`), debug entries adding
`elish.debug=1 ignore_loglevel irqchip.gicv3_pseudo_nmi=1
workqueue.watchdog_thresh=30 sysrq_always_enabled systemd.debug-shell=1` plus
`console=ttyGS0,115200` — `/vmlinuz-linux-elish`, both initramfs images and the
panel DTBs. The boot payload verifier checks the image’s BPB (4096-byte sectors,
FAT32); a 512-byte-sector image is unreadable by U-Boot on this device. The
`esp` partition must exist with GPT type `esp` and label `esp` (see
[partitioning.md](partitioning.md)).

## Updating an existing device

Do not repartition, erase `dtbo_b` or reflash `linux` for maintenance.

- **Kernel or initramfs:** verify `findmnt --mountpoint /boot` shows the actual ESP before
  installing the intended `linux-elish` package with `sudo pacman -U linux-elish*.pkg.tar.zst`
  on the tablet (the glob also picks up `linux-elish-headers`; `*.pkg.tar.*` would hand the
  `.sha256` sidecars to pacman and abort the transaction). `linux-elish` ships
  `80-elish-boot-kernel.hook`, which copies the packaged `/usr/lib/modules/<krel>/vmlinuz`
  to `/boot/vmlinuz-linux-elish` — the file systemd-boot actually starts — before
  `90-mkinitcpio-install` regenerates the initramfs from it (bug.md B-195). Verify the
  hook line in `/var/log/pacman.log`, the mtime of `/boot/vmlinuz-linux-elish`, both
  initramfs images, and `uname -r` after a separately authorised reboot. No `boot_b`
  write is involved; see [kernel-update.md](kernel-update.md) for hook ordering,
  external-module rebuilds and rollback.
- **Loader entry, cmdline or configuration:** update only the affected files after
  approval. Verify content, ownership, mode and the running version; restart only the
  affected service when needed. Do not overwrite the whole ESP for a text-file change.
  To change the default cmdline baked into new images, edit `scripts/lib/boot-cmdline`
  (or build with `ELISH_BOOT_LOGLEVEL` / `ELISH_BOOT_QUIET`, D-020).
- **U-Boot itself:** only if a bootloader update is specifically required and authorized,
  preview `bash scripts/flash-elish.sh --boot "$D/boot/u-boot.img" --manifest "$D/MANIFEST" --dry-run`.
  Verify digest, capacity and a single `boot_b` target; never use `--release-dir` for
  this operation, as it also selects `esp` and `linux`.

## First boot stops at `[FSCK] … [Fail]`

First boot grows f2fs only after an offline check passes. Preserve the console output
and resize log (`/tmp/resize.log`, persisted as `/var/log/resize.log` when available).
`Unreachable nat entries [Fail]` may indicate a truncated image or interrupted write
(B-173); a resize failure after successful fsck is a different fault. Do not force a
mount, resize or repeat flash. Recheck the raw size, sidecar, host fsck probe and flash
transcript first, and use the established recovery path rather than guessing a slot.

## Back to Android

Confirm Android is intact on slot `a`. On this layout `a` uses its own `dtbo_a`; do not
restore `dtbo_b` or rewrite Android. From Linux the installed aarch64 slot selector is
`/usr/local/bin/qbootctl` (`0` = `a` = Android, `1` = `b` = Linux; here
`sudo /usr/local/bin/qbootctl -s 0` selects Android, while `-s 1` selects Linux).
From the bootloader use `fastboot set_active a` (or `fastboot --set-active=a`).
Check the result and verify the selected slot before a separately authorized reboot. If
you cannot establish the slot, stop.

### One-click OS switcher (`elish-os-switch`)

Installed systems include a touch-friendly **OS Switcher (Android / Linux)**
(`org.elish.OsSwitcher.desktop`, `/usr/local/bin/elish-os-switch-app`) and a CLI
backend (`/usr/local/bin/elish-os-switch`) that switch the ABL active slot without
writing any partition:

```bash
sudo /usr/local/bin/elish-os-switch status          # show active slot and slot flags
sudo /usr/local/bin/elish-os-switch android         # switch to slot 0 (_a = Android) and reboot
sudo /usr/local/bin/elish-os-switch linux           # switch to slot 1 (_b = Linux) and reboot
sudo /usr/local/bin/elish-os-switch android --no-reboot
sudo /usr/local/bin/elish-os-switch android --dry-run
```

Safety gates before any reboot is scheduled:

- requires root and refuses to switch if the target slot is not marked bootable
  (`qbootctl -b`);
- latches slot `_b` (`qbootctl -m 1`) successful when switching from Linux to
  Android so ABL does not consume its retry counter (B-192);
- runs `qbootctl -s <slot>` and re-reads `qbootctl -a`, aborting without rebooting
  if the active slot did not change to the expected suffix.

Restart method (`--method`, default `watchdog`): mainline `qcom-wdt` on this board
does not service non-panic restarts in `qcom_wdt_restart` (`bite_on_panic` is
false) and `msm-restart` binds no device, so Linux `reboot` falls back to PSCI
`SYSTEM_RESET`, which can power the tablet off instead of warm-booting (B-226).
The default `watchdog` method schedules `elish-wdt-reset` in a detached
transient systemd unit (`sleep 3`, `sync`, best-effort root remount read-only,
then a `qcom,kpss-wdt` MMIO hardware bite) that resets the SoC directly into ABL
without PSCI. Pass `--method systemd` to use normal `systemctl reboot` on units
where PSCI warm reboot works.

To go back to Linux from stock unrooted Android, reboot to the bootloader and
run `fastboot set_active b` followed by `fastboot reboot`. From rooted Android,
running an Android-compatible `qbootctl -s 1` with root works as well (stock
MIUI SELinux denies unrooted shell access to the boot-control HAL and `misc`).
