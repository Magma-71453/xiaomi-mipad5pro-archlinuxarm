# Partitions and images

Everything is addressed by partition label; no document treats `/dev/sdX` or a
historical block device as a stable interface. The flash whitelist does not grant
permission to change the partition table.

| Object | Purpose | Notes |
|---|---|---|
| `boot_b` | mainline U-Boot `v2026.10` | the only boot write target; `boot_a` untouched (D-013, D-019) |
| `esp` | 512 MiB FAT32, 4K sectors, mounted at `/boot` | holds `systemd-boot`, `vmlinuz-linux-elish`, initramfs images, panel DTBs |
| `linux` | independent f2fs rootfs | mounted via `PARTLABEL=linux`; `/dev/disk/by-partlabel/linux`, with a sysfs `PARTNAME` scan as fallback |
| `dtbo_b` | removes the Android overlay | gated erase only, never flash (D-009) |
| `_a` slot | original Android system | never written, erased or repartitioned |

Slot convention: 0 = `a` = Android, 1 = `b` = Linux. Slot switching and reboots
are not performed by the flasher.

## Sizes

| Item | Default | Notes |
|---|---|---|
| ESP partition | 512 MiB | FAT32 with GPT type `esp`, label `esp` |
| ESP image | 384 MiB | `esp-{csot,boe}.img`, built by `make-esp-image.sh`, `mkfs.fat -F 32 -S 4096` |
| root/loop image | 8 GiB (8,589,934,592 B) | `make-f2fs-image-root.sh` default; `RESIZE_TARGET` empty, no host pre-grow |
| first boot | grows to the end of `linux` | only after the offline fsck gate passes; `resize.f2fs -f -F` |
| explicit full capacity | set `SIZE` and `RESIZE_TARGET` to a verified value | read interactively; never assume a historical 195 GiB |

f2fs uses 4096-byte blocks, matching the target partition. The ESP must use
4096-byte logical sectors (`-S 4096`) because UFS reports 4096-byte logical blocks
on this device; a 512-byte FAT32 image is unreadable at boot. The image is smaller
than the partition on purpose: it is flashed as-is, and a smaller image leaves room
for a later `systemd-boot` or initramfs growth without repartitioning.

## `/boot` and `systemd.gpt_auto=no`

The kernel cmdline carries `systemd.gpt_auto=no` (B-029): without it,
`systemd-gpt-auto-generator` builds a `boot.automount` for the Android ESP
partition and the failing automount breaks dbus-broker's mount namespace. The
consequence is that `/boot` must be mounted explicitly, from the partition label:

```
PARTLABEL=esp  /boot  vfat  rw,relatime,fmask=0077,dmask=0077,codepage=437,iocharset=ascii,shortname=mixed,utf8,errors=remount-ro,nofail  0 2
```

The rootfs image therefore ships an **empty** `/boot` directory. Files are copied
in only through `pacman` + `mkinitcpio` at run time and through the ESP image at
build time; leaving duplicates in the rootfs archive would hide them behind the
mount.

## Size acceptance

`fastboot getvar partition-size:linux` must be compared with the image size on the
spot; never copy sample values from a document.

| Check | Pass condition |
|---|---|
| Label | it is `linux`, not a guessed block device |
| Capacity | image ≤ partition; filesystem block count matches the partition |
| Data | critical ELF files match the archive/build tree; fsck passing is only necessary |
| Manifest | final hashes and byte counts are in `MANIFEST` / `SHA256SUMS` |

First-boot resize log: `/tmp/resize.log`, persisted to `/var/log/resize.log`. A
failing fsck is fail-closed: `linux` is not mounted and the operator returns to
fastboot to boot Android.

The whitelist and release order are in [flash-guide.md](flash-guide.md); the
decisions are D-009, D-013 and D-019 in [decisions.md](decisions.md). Historical
layout investigations do not widen the whitelist.
