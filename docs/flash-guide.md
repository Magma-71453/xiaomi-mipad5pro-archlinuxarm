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

## Release order

| Step | Action | Criterion |
|---|---|---|
| 1 | Back up data, confirm the panel and the real `linux` capacity | CSOT (`42_02_0a`) and BOE (`35_02_0b`) cannot be mixed; capacity from `getvar` |
| 2 | Verify image content | critical ELF files match the archive/build tree; a passing fsck is necessary, not sufficient (B-145); the unpacked `.img` passes `check-f2fs-image.sh` |
| 3 | Verify the manifest | final `MANIFEST` / `SHA256SUMS` match the artefacts; recompute after replacing an image |
| 4 | Dry run, then confirm | only whitelisted operations, only with a recovery path ready |
| 5 | First-boot checks | GDM, keyring, network, audio, logging — see [device-verification.md](device-verification.md) |

```sh
bash scripts/flash-elish.sh --help
bash tests/run.sh                      # step count as printed; flash tests are mocks
```

## Artefacts and digests

A `*.tar.zst` rootfs archive cannot be flashed, and a `*.part` file is not a
deliverable. With GitHub Actions output, unpack `elish-flashable-boot-<DATE>` and
`elish-flashable-rootfs-<DATE>` into `output/<DATE>/`, check
`SHA256SUMS.release`, then decompress `linux-rootfs-f2fs.img.zst`. The `.img`
sidecar in the same directory is preferred automatically by the flasher.

**The unpacked image must be verified on its own.** A `.zst` digest cannot see
whether `zstd -d` finished (disk full, Ctrl-C, a filesystem limit), and
`fastboot` reports success for a short image. The device-side symptom is
`[FSCK] Unreachable nat entries [Fail]` (B-173):

```sh
zstd -d linux-rootfs-f2fs.img.zst
stat -c %s linux-rootfs-f2fs.img                   # CI default should be 8,589,934,592
sha256sum -c linux-rootfs-f2fs.img.sha256          # the unpacked .img, not the .zst
bash scripts/check-f2fs-image.sh --expect-bytes 8589934592 \
  --expect-label linux --require-sectorsize 4096 \
  --probe linux-rootfs-f2fs.img                    # expect check-f2fs-image: OK
```

Two numbers tell you at a glance whether extraction completed: the file size (CI
default `SIZE=8589934592`; a host-built full-capacity image differs) and the
superblock's `block_count × 4096`, which must fit inside the file. After flashing,
confirm `fastboot getvar partition-size:linux` is at least the image size.

The flasher always performs the static part of this check (superblock fits the
file) and refuses otherwise; `--probe` is the slower full fsck and is run manually
on the host.

## ESP images

`esp-csot.img` and `esp-boe.img` are 384 MiB FAT32 images with 4096-byte logical
sectors. They carry `EFI/BOOT/BOOTAA64.EFI` (`systemd-boot`), `loader/loader.conf`,
four loader entries, `/vmlinuz-linux-elish`, both initramfs images and the panel
DTBs. The flasher checks the image's BPB (`bytes_per_sector == 4096`, FAT32)
before writing, because a 512-byte-sector image is unreadable by U-Boot on this
device. The `esp` partition must exist with GPT type `esp` and label `esp`
(see [partitioning.md](partitioning.md)).

## Updating an existing device

Do not reflash `linux` to maintain a working system.

- **Kernel or initramfs:** `sudo pacman -U linux-elish-*.pkg.tar.zst` (plus
  `linux-elish-headers` if needed). The `90-mkinitcpio-install` hook regenerates
  `/boot/initramfs-linux-elish.img`; no `boot_b` write is involved.
- **U-Boot only:** `bash scripts/flash-elish.sh --boot output/<DATE>/boot/u-boot.img --execute`.
- **Boot loader entries or cmdline:** rebuild the ESP and reflash `esp`. The ESP
  is small; keep `/boot` free of duplicates so mounting it never hides files.
- Verify content, mode and the running version after syncing, then restart only
  the affected services.

## First boot stops at `[FSCK] … [Fail]`

The kernel, the panel driver and the console are running, so this is not a panel
fault and is unrelated to CSOT/BOE; the root filesystem on the partition is
incomplete.

```
elish-f2fs-resize: resize: fsck_rc=1 resize_rc=skipped
elish-f2fs-resize: resize: fsck reported N failing [FSCK] row(s):
elish-f2fs-resize: resize: Unreachable nat entries [Fail] [0x22200]
```

Reading it:

- `Unreachable nat entries [Fail]` plus other `[Fail]` rows: NAT records and the
  inode tree disagree, typically because only a prefix of the image was written
  (truncated download/extraction, interrupted flash). `[ASSERT] … footer.ino[0x0]`
  means those node blocks are all zero.
- Only `other corrupted bugs [Fail]`: the image itself failed fsck; reflash a
  previously bootable image.
- All rows `[Ok..]` but `resize.f2fs` failed: the image is fine and the grow step
  failed; reflash `linux`.

Recovery order: back to fastboot (`fastboot --set-active=a` for Android, or
re-enter the bootloader) → download again → `sha256sum -c
linux-rootfs-f2fs.img.sha256` on the unpacked `.img` → `check-f2fs-image.sh
--probe` passes → reflash `linux`. An incomplete image cannot be repaired by
reflashing it as-is.

Reference numbers from a healthy device with the same 8 GiB CI image:
`valid_node_count = 0x22280` (139,904) and `Unreachable nat entries [Ok..]
[0x0]`. The failing device reported `[Fail] [0x22200]`: only 128 of 139,904 nodes
were reachable, i.e. almost nothing had landed on the partition.

## Back to Android

```sh
sudo /usr/local/bin/qbootctl -s 0 && sudo systemctl reboot   # on the device, aarch64 qbootctl
fastboot --set-active=a && fastboot reboot                   # when Linux does not boot
```

Android does not need to be rewritten and `dtbo_b` is not restored: slot `a` uses
its own `dtbo_a`. Vendor dual-slot repair is out of scope.
