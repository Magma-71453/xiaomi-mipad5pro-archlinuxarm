# Boot: panels, U-Boot, ESP and fault layering

Backlight without a desktop is not necessarily a GPU failure. Work down the layers
in order: U-Boot → ESP → kernel → initramfs → rootfs → PID 1 → GDM.

| Layer | Handling | Source of truth |
|---|---|---|
| Panel | CSOT (`42_02_0a`, default) vs BOE (`35_02_0b`); the DTB lives on the ESP, not in `boot_b` | `scripts/make-esp-image.sh` loader entries |
| U-Boot | mainline `v2026.10`, `qcom_defconfig` + `board/qualcomm/qcom-phone.config` + `configs/uboot/elish.config` (linked with GNU `ld.bfd`); EFI loader scans the ESP | `scripts/build-uboot.sh` |
| ESP | 4K-sector FAT32, 384 MiB image on a 512 MiB partition, mounted `/boot` | `scripts/make-esp-image.sh`, `configs/rootfs/etc/fstab` |
| `systemd-boot` | `loader.conf` (`timeout 3`, default `arch-elish-<panel>.conf`) + 3 entries per panel image (normal/debug/fallback for that panel only; default FPC DTB, `--fp-variant goodix` switches the same three entries), four DTBs under `/dtbs/qcom/`, `systemd.gpt_auto=no cma=256M` | ESP image |
| kernel | `linux-elish` package: `vmlinuz` is the uncompressed `Image` (EFI stub) | `packages/local/linux-elish` |
| initramfs | `mkinitcpio` with `elish-firmware` and `elish-f2fs-resize`; no `autodetect` | `configs/rootfs/etc/mkinitcpio.d/linux-elish.preset` |
| rootfs | f2fs on `PARTLABEL=linux`; offline fsck gate then resize | `elish-f2fs-resize` hook |
| data | identical file size does not mean intact (B-145) | `scripts/build-rootfs.sh`, `make-f2fs-image-root.sh` |
| desktop | GDM + `graphical.target` | `scripts/build-rootfs.sh` (`apply_systemd`) |

The initramfs needs the GPU firmware (`a650_gmu.bin`, `a650_sqe.fw`, `a650_zap.mbn`):
without it `request_firmware` returns -2 and DRM never starts (bug.md B-058
history). The small GPU tree goes into the initramfs; the full device firmware tree
goes into the rootfs. Never mix them.

`boot_b` holds U-Boot only, so a kernel or initramfs change never requires
reflashing it — but a change to the *panel default*, the cmdline or the loader
entries requires rebuilding and reflashing the ESP. The ESP image is deliberately
smaller than the partition so a later initramfs growth does not force a
repartition.

## Device diagnostics

```sh
uname -a
bootctl status
findmnt /boot
lsinitcpio /boot/initramfs-linux-elish.img | grep -E 'fsck.f2fs|resize.f2fs|a650'
systemctl status gdm --no-pager
journalctl -b -p err --no-pager
journalctl -b -u gdm --no-pager
```

| Symptom | Check first |
|---|---|
| Nothing on screen, no U-Boot output | `boot_b` content, `dtbo_b` overlay, `fastboot getvar partition-size:boot_b` |
| U-Boot runs, no menu | ESP partition missing the `esp` flag, wrong sector size (`-S 4096`), `BOOTAA64.EFI` absent |
| Menu appears, kernel does not start | loader entry `devicetree` path, panel mismatch, `vmlinuz-linux-elish` present |
| Kernel starts, root mount fails | label, capacity, superblock; never touch partitions outside the whitelist |
| PID 1 exits | dynamic libraries versus archive consistency (B-145 / B-148) |
| System reachable but no desktop | GDM, Wayland, GPU firmware; do not restore the old session |

Never make a forced remote reboot or suspend the first diagnostic step. See
[flash-guide](../flash-guide.md), [decisions](../decisions.md) and
[gnome-desktop](../gnome-desktop.md).
