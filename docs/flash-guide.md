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
[Updating an existing device](#updating-an-existing-device). Before starting, back up
your data, confirm the unlocked device is `xiaomi-elish`, identify the panel from the
Android cmdline (CSOT `42_02_0a`, BOE `35_02_0b`) and establish a recovery path.
Verify the [partition layout](partitioning.md) on this device; do not repartition as
part of the flash. If any check fails or the panel is unknown, stop.

**Prepare the release on the host.** Run in Bash at the checkout root. Set `D` to the
exact release directory. A local full build has `boot/`, `kernel/`, `gnome-rootfs/`,
`MANIFEST` and `SHA256SUMS`. For a CI download, extract **both**
`elish-flashable-boot-<DATE>` and `elish-flashable-rootfs-<DATE>` from the **same
successful full-image run** into one empty `D`, preserving their relative paths.
The standalone `elish-boot-<DATE>` artifact is not a complete install. Never flash a
`.tar.zst`, a compressed `.img.zst`, a `.part` file or a bare kernel `Image`.

```bash
D=output/YYYYMMDD      # replace with the exact local release or extraction directory
```

For CI only, verify the downloaded files *before* decompressing, then verify the raw
image against its supplied sidecar. `SHA256SUMS.release` covers both archives’ contents,
not the decompressed image. Do not generate new expected hashes from a failing download.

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

For either source, probe the raw filesystem on the host. Use the expected byte count from that build (8 GiB by
default), not the observed file size. A clean fsck checks metadata, not file contents;
it does not replace digest verification or the build’s payload checks.

```bash
bash scripts/check-f2fs-image.sh --expect-bytes 8589934592 --expect-label linux \
  --require-sectorsize 4096 --probe "$D/gnome-rootfs/linux-rootfs-f2fs.img"
```

**Before the erase:** in bootloader fastboot, `fastboot devices` must list only the
intended tablet. Read `fastboot getvar partition-size:<part>` for each of `boot_b`,
`esp` and `linux`; compare each capacity with its selected image’s byte count. Stop if
any is missing or too small. The script checks each target immediately before its
write, **after** the requested erase; the dry-run does not query the device.

```bash
read -r -p 'Confirmed panel (csot or boe): ' panel
args=(--release-dir "$D" --manifest "$D/MANIFEST" --panel "$panel"
      --erase dtbo_b --allow-dtbo-erase)
bash scripts/flash-elish.sh "${args[@]}" --dry-run
```

Proceed only if the preview has the correct panel, three verified digests, one
`dtbo_b` erase and exactly three writes (`boot_b`, `esp`, `linux`). With authorization
for this first install, execute the same plan once, in the same shell:

```bash
bash scripts/flash-elish.sh "${args[@]}" --execute --confirm-erase dtbo_b
```

**Stop on any failure.** Keep the host transcript and `FLASH-LOG`; earlier writes may
already have succeeded. For a verified raw f2fs image, `Invalid sparse file format at
header magic` alone is not a failed write: fastboot can split a raw image for transfer.
Treat it as harmless only if every chunk is sent and written with `OKAY` and the flash
command exits successfully. A missing chunk, `FAILED` or nonzero status is not success.
Do not repeat the erase or flash to diagnose a slot, reboot or filesystem error.

Use a known-good USB data cable and port before flashing. If a partition write succeeds
and the next command errors or behaves oddly, suspect the cable/link first and keep the
output; do not read it as a slot or device limitation, and do not repeat the writes to
diagnose it.

**Select the boot slot separately.** The target for Linux is `b`; the write to `boot_b`
does not make it active. Check `fastboot getvar current-slot`. If a change is needed,
select the slot with separate authorization: `fastboot set_active <slot>` (or
`fastboot --set-active=<slot>`) from the bootloader, or `/usr/local/bin/qbootctl -s 0|1`
from Linux (see [Back to Android](#back-to-android)). Verify `b` before authorizing a
reboot. If the slot is unknown or selection fails, stop without rebooting and keep the
output. In the [Dec 12 CSOT run](device-verification.md#boot-chain-acceptance-csot-unit-2026-12-12),
the `dtbo_b` erase and all three flashes succeeded. The next command in the chain,
`fastboot set_active b`, failed at the host, so `fastboot reboot` never ran; the
maintainer restarted the unit by hand and it booted Linux from slot `b`. The failure
was a host-side USB cable/link fault, not a device limitation: slot `a`/`b` selection
and reboots work normally on this tablet. The physical restart is what was done at that
moment, not a recovery procedure; the run covers that unit and image only and is no
evidence for BOE or another tablet.

## ESP images

`esp-csot.img` and `esp-boe.img` are 384 MiB FAT32 images with 4096-byte logical
sectors. They carry `EFI/BOOT/BOOTAA64.EFI` (`systemd-boot`), `loader/loader.conf`
(`timeout 3`, D-021 amendment 2026-12-18), six loader entries — normal, debug
and fallback per panel, using the shared daily cmdline from
`scripts/lib/boot-cmdline` (D-020) plus `-debug` entries with
`elish.debug=1 irqchip.gicv3_pseudo_nmi=1 console=ttyGS0,115200` —
`/vmlinuz-linux-elish`, both initramfs images and the panel DTBs. The boot
payload verifier checks the image’s BPB
(4096-byte sectors, FAT32); a 512-byte-sector image is unreadable by U-Boot on
this device. The `esp` partition must exist with GPT type `esp` and label `esp`
(see [partitioning.md](partitioning.md)).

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
`/usr/local/bin/qbootctl` (`sudo /usr/local/bin/qbootctl -s 0` selects Android on this
layout). From the bootloader use `fastboot set_active a` (or `fastboot --set-active=a`).
Check the result and verify the selected slot before a separately authorized reboot. If
you cannot establish the slot, stop.
