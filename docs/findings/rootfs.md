# Rootfs: verified resolution and offline assembly

Assembled from a signature-verified bootstrap plus the dependency closure. No
existing device desktop is copied.

| Stage | Behaviour | Source of truth |
|---|---|---|
| Trust | bootstrap download, public key and signature check (including the fingerprint) | `scripts/build-rootfs.sh` |
| Database/closure | core/extra/forge; direct packages in `packages.list` go to the resolver | `configs/rootfs/packages.list` |
| Assembly | unpack bootstrap and dependencies, record the pacman database | same script |
| Customisation | overlay, users, systemd, dconf, modules/firmware, `linux-elish` package, local patched packages | `configs/rootfs/`, `packages/local/` |
| initramfs | `depmod` + `mkinitcpio -p linux-elish` with the `elish-firmware` and `elish-f2fs-resize` hooks | `configs/rootfs/etc/mkinitcpio.d/`, `usr/lib/initcpio/` |
| ESP | `/boot` contents staged, then `make-esp-image.sh` produces `esp-{csot,boe}.img`; `/boot` is left empty | same script, `scripts/make-esp-image.sh` |
| First boot | `elish-pacman-keyring.service` | same script |
| Artefacts | archive → `.part` gate → f2fs → manifest and hashes | same script, `make-f2fs-image-root.sh` |

`--resolve-only` returns after resolution and therefore cannot cover package
scripts, GDM, udev or acoustics.

The kernel is installed as a real package (`--kernel-pkg`), so
`/var/lib/pacman/local` records `linux-elish` and `linux-elish-headers`. That is
what makes later `pacman -U` updates and `mkinitcpio` hooks work on the device;
copying modules by hand is no longer part of the flow.

Default local packages under `packages/local/` are real pacman packages too:
`libssc`, `iio-sensor-proxy`, `libgtop` and `elish-charge-control` are built
in the aarch64 chroot and installed against the default inventory checked by
`build-rootfs.sh`. `elish-charge-control` keeps its former overlay paths
(`/usr/local/bin`, `/etc/systemd/system`, `/etc/dbus-1/system.d`,
`/usr/share/applications`, `/etc/elish-charge-control.conf`) and is no longer
duplicated under `configs/rootfs`; its package payload files are covered by
the local source digest, and `backup=` protects the config file on upgrades.

`dosfstools` is in `packages.list` because the image must be able to inspect a FAT
ESP (`fsck.fat`) and because `systemd`/`bootctl` expect FAT tooling on a system that
mounts `/boot` as vfat. `mkinitcpio` is in `packages.list` for the same reason: it
is the initramfs generator for the packaged kernel, not an optional extra.

## pacman 7 sandbox

The target image enables pacman 7's download sandbox and does **not** set
`DisableSandbox`. The kernel provides `CONFIG_SECURITY_LANDLOCK=y` through
`configs/kernel/fragments/80-landlock-sandbox.config`, and `CONFIG_LSM` already
includes `landlock`. A host or chroot building the image must have Landlock in its
own kernel; a failure there is a host problem, not a reason to weaken the image.

## Host re-check

```sh
grep -E 'bootstrap package records|signature verified|SUMMARY' .build/rootfs/.state/build.log
grep SUMMARY .build/rootfs/.state/resolve.log
bash tests/run.sh
```

Historical record: bootstrap 144,127,187 B, SHA256 `3631c82e…f8ac10` (`latest`
rolls); 126 bootstrap package records, 451 packages pending, 0 of 52 direct
packages missing. Rerun after any source update — these numbers are not current
evidence.

## First-boot keyring

```sh
systemctl status elish-pacman-keyring --no-pager
journalctl -b -u elish-pacman-keyring --no-pager
sudo test -f /etc/pacman.d/gnupg/.elish-initialized
sudo pacman-key --finger 9B2C213B21883BB65CE2FB900CF25682E6BA0751
```

Expect a successful unit, the marker and the correct fingerprint. A successful
oneshot may be inactive afterwards. Never disable signature checking to work
around a failure. The full contract is in [rebuild](../rebuild.md); repository
versus device drift is bug.md B-059.

## Ownership, modes and growth

Archives and images preserve the packages' numeric UID/GID and mode; nothing is
flattened to `root:root` (B-155 / B-156). Setuid and setgid bits are restored after
ownership normalisation (B-166). Old all-`0:0` archives must be rebuilt.
xattrs/ACLs and file capabilities are still not preserved.

| Item | Current value |
|---|---|
| Default image size | `SIZE=8G` (8,589,934,592 B), `RESIZE_TARGET` empty |
| First boot | offline fsck must pass, then `resize.f2fs -f -F` to the real `linux` capacity; no mount on failure |
| Explicit full capacity | set `SIZE` and `RESIZE_TARGET` to a verified capacity |

Host loop check (2026-12-04): an 8 GiB image (`block_count=2097152`) attached to a
64 GiB loop logged `checking f2fs before growing from 2097152 to 16777216 blocks`,
`fsck_rc=0`, `resize_rc=0`, ending at 16,777,216 blocks (68,719,476,736 B). That is
host evidence; the device resize path now runs through the initcpio hook and was
not separately captured with the U-Boot chain.

## Ownership audit (2026-12-15 rootfs image)

Audit of `output/20261215/gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst`
against its embedded pacman local database (712 packages) on 2026-12-17: 136,331
of 141,523 tar entries are package-owned. The 5,192 unowned entries are pacman
local DB metadata (2,859), generated MIME database output (1,084), generated
CA-trust output (686), firmware and hexagonfs (330), static `configs/rootfs`
overlay (112), generated systemd links/masks (66), device overlay (7), generated
dconf databases (2), the tar root entry (1), 44 other generated caches, symlinks,
backups and empty runtime/state directories, and one stray empty directory
`/usr/lib/installed-tests/libssc/` (bug.md B-207). No unmanaged binaries or
libraries were found. Six DB file entries are intentional removals: four
`/boot/dtbs/...` entries pruned by `prune_boot` and two systemd firstboot wants
links removed by `apply_systemd`. The stray directory was fixed in
`scripts/build-rootfs.sh` for the next build; this image was not rebuilt.
