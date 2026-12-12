# Rebuilding the rootfs

The rootfs is assembled offline from a signature-verified bootstrap of the drzee
unofficial Arch Linux aarch64 port (core/extra/forge) plus the dependency closure.
No existing device desktop is copied.

| Item | Value |
|---|---|
| Package source | `https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64` |
| Bootstrap | `…/arch/tarballs/os/aarch64/archlinux-bootstrap-latest-aarch64.tar.zst` (`latest` rolls, hash not pinned) |
| Signing fingerprint | `9B2C213B21883BB65CE2FB900CF25682E6BA0751` |
| Signature policy | `Required DatabaseOptional` (optional database signature is not "signatures off") |
| Direct package list | `configs/rootfs/packages.list`; dependencies go to the resolver |

Never mix the Arch Linux ARM official repositories or another port.

## Pipeline

```sh
bash scripts/build-rootfs.sh --resolve-only     # verify and resolve only
bash scripts/build-rootfs.sh --help
bash tests/run.sh

# full assembly, identical to .github/workflows/build-full-image.yml
sudo env FAKEROOTKEY=1 \
  OUT_DIR="$PWD/output/$DATE/gnome-rootfs" \
  OUT_ROOT="$PWD/output/$DATE" \
  bash scripts/build-rootfs.sh \
    --kernel-pkg "$PWD/output/$DATE/kernel" \
    --firmware .build/firmware/elish-rootfs \
    --overlay .build/device-overlay \
    --tar-only
```

`sudo env VAR=…` rather than `VAR=… sudo`: the variables must reach the root shell.
`OUT_DIR` is the per-date artefact directory; pointing it at the checkout is a
mistake the scripts do not repair.

Stages: unpack bootstrap → install the closure (including `rtkit`, `mkinitcpio`
and `dosfstools` from `packages.list`) → apply the `configs/rootfs` overlay →
generate user, systemd links, dconf database and keyring unit → install the
`linux-elish` and `linux-elish-headers` packages, GPU firmware, hexagonfs and
local patched packages → run `mkinitcpio` for `linux-elish` → build
`esp-{csot,boe}.img` → archive everything behind the `.part` gate (`--tar-only`
skips the legacy `sload` path). `make-f2fs-image-root.sh` then produces the
flashable f2fs image.

### Build chroot for local packages

The local patched packages and the aarch64 device binaries are built inside an
aarch64 chroot so CI and the local host run the same commands. Create it once from
the bootstrap:

```sh
CHROOT="$PWD/.build/aarch64-chroot"
BASE_TAR="$PWD/.build/dl/drzee/archlinux-bootstrap-latest-aarch64.tar.zst"
sudo mkdir -p "$CHROOT" .build/local-pkgs
if bsdtar -tf "$BASE_TAR" | grep -qxE '(\./)?usr/bin/bash'; then
  sudo bsdtar -xpf "$BASE_TAR" -C "$CHROOT" --numeric-owner
else
  sudo bsdtar -xpf "$BASE_TAR" -C "$CHROOT" --numeric-owner --strip-components=1
fi
sudo cp /etc/resolv.conf "$CHROOT/etc/resolv.conf"
sudo tee "$CHROOT/etc/pacman.conf" >/dev/null <<'EOF'
[options]
Architecture = aarch64
ParallelDownloads = 5
SigLevel = Never
[core]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64
[extra]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64
[forge]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64
EOF
# base-devel: makepkg/gcc/make; meson+ninja: qbootctl and hexagonrpcd; the rest
# are the build dependencies of libssc, iio-sensor-proxy and libgtop.
sudo unshare --mount --propagation private bash -eu -s -- "$CHROOT" <<'GUEST'
chroot_dir=$1
mount --bind /dev "$chroot_dir/dev"
mkdir -p "$chroot_dir/proc"
mount -t proc proc "$chroot_dir/proc"
chroot "$chroot_dir" pacman -Sy --noconfirm --needed \
  base-devel meson ninja glib2 glib2-devel libqmi protobuf protobuf-c \
  libqrtr-glib libgudev polkit systemd intltool gobject-introspection \
  libxml2 gettext perl-xml-parser
GUEST
test -x "$CHROOT/usr/bin/makepkg" || { echo "makepkg missing from the chroot" >&2; exit 1; }
```

The host kernel must provide Landlock: pacman 7 runs its download sandbox, and
the target image deliberately has no `DisableSandbox`. On an x86_64 host, enable
`qemu-aarch64` binfmt_misc first; a native aarch64 host needs no emulation.

```sh
git clone https://github.com/linux-msm/hexagonrpc.git .build/hexagonrpc
sudo CHROOT="$CHROOT" OUT="$PWD/.build/local-pkgs" \
  bash scripts/build-local-pkgs.sh libssc iio-sensor-proxy libgtop
sudo env HEXAGONRPC_SRC="$PWD/.build/hexagonrpc" ARM_CHROOT="$CHROOT" \
  HEXAGONRPCD_DIR="$PWD/.build/hexagonrpcd" bash scripts/build-hexagonrpcd.sh
sudo env ARM_CHROOT="$CHROOT" SCHEDPLACE_BIN="$PWD/.build/schedplace/schedplace" \
  bash scripts/build-schedplace.sh
ARM_CHROOT="$CHROOT" bash scripts/build-qbootctl.sh
bash scripts/make-device-overlay.sh --bin-dir .build/qbootctl
```

`.build/local-pkgs/` is installed automatically unless `--skip-local-pkgs` is
given; the overlay is passed with `--overlay`.

## Modules must stay separate

| Consumer | Input | Why |
|---|---|---|
| rootfs | the full `modules.tar.zst` from the kernel build, or the module tree inside the `linux-elish` package | touch, Bluetooth, audio and sensor drivers live here |
| initramfs | the curated early set selected by the `elish-firmware` hook plus `MODULES=` in `mkinitcpio.conf.d/elish.conf` | only early display, touch, UFS and mount support |

Using the trimmed set for the rootfs removes touch, Bluetooth and audio entirely
(bug.md B-157). A directory that passes a structure check is not proof that the
drivers are complete.

## Archive release gate

`sload.f2fs` has corrupted large files, and a long fakeroot session can hand back
a stale `stat` for a reused inode, causing a directory to be read as a file and the
tar stream to be truncated — while `zstd -t` still passes. The archive is therefore
written to `.part` and only renamed when every check succeeds:

1. the packing pipeline returns 0, otherwise the `.part` is deleted;
2. `zstd -t` returns 0;
3. `tar -tf` returns 0 with no unexpected EOF;
4. the tar entry count equals the `find` count of the tree (mismatches list the
   differing paths).

A `.part` file is never a deliverable and must not be used to build the f2fs image.
The gate is recorded as B-158.

## Ownership and modes

Numeric UID/GID and mode from inside the packages pass unchanged through unpack,
archive and root/loop extraction (`--numeric-owner --same-owner`); there is no
recursive `chown -R 0:0`. Flattening the GID breaks helpers such as
`dbus-daemon-launch-helper`, which then cannot be executed as the `messagebus`
user, taking privileged D-Bus activation and on-demand sensor services with it
(bug.md B-155/B-156). Setuid/setgid bits are restored after ownership
normalisation, never before, because `chown(2)` clears them (B-166).

Limits: xattrs/ACLs are still skipped, and file capabilities are not preserved in
the image.

## initramfs

`linux-elish` packaging triggers the standard `90-mkinitcpio-install` hook, which
runs with the preset from `configs/rootfs/etc/mkinitcpio.d/linux-elish.preset`:

| Item | Value |
|---|---|
| `ALL_kver` | `/boot/vmlinuz-linux-elish` |
| Presets | `default` and `fallback` |
| Images | `/boot/initramfs-linux-elish.img`, `/boot/initramfs-linux-elish-fallback.img` |
| Hooks | `base udev elish-firmware elish-f2fs-resize block filesystems` (no `autodetect`, so host, CI and device builds match) |

`elish-firmware` adds the GPU firmware (`a650_gmu.bin`, `a650_sqe.fw`, the elish
`a650_zap.mbn`); `elish-f2fs-resize` carries the whole B-173 fail-closed contract
(offline fsck, all failing rows printed, `resize.f2fs -f -F` only on success,
`/tmp/resize.log` → `/var/log/resize.log`, `elish.noresize=1` bypass for
debugging).

## Artefacts

| Artefact | Location |
|---|---|
| Rootfs archive | `output/YYYYMMDD/gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst` |
| f2fs image | same directory, `linux-rootfs-f2fs.img` (+ `.sha256` of the unpacked image) |
| ESP images | `output/YYYYMMDD/boot/esp-csot.img`, `esp-boe.img` (+ `.sha256`) |
| Kernel packages | `output/YYYYMMDD/kernel/linux-elish-*.pkg.tar.zst` |
| Manifests | `OUT_ROOT/MANIFEST.rootfs`, then `collect-manifest.sh --date …` refreshes `MANIFEST` and `SHA256SUMS` |

The archive cannot be flashed. The image is rebuilt through root/loop/`tar`
(`scripts/make-f2fs-image-root.sh`; default 8 GiB, grows on first boot) and must
be re-gated and re-manifested afterwards. `collect-manifest.sh` refuses fragments
whose digests are stale.

## First-boot keyring

`elish-pacman-keyring.service` runs on first boot: `pacman-key --init` →
`--populate archlinux` → `--add drzee.key` → `--lsign-key`, then writes
`/etc/pacman.d/gnupg/.elish-initialized` and orders itself before NetworkManager,
GDM and sshd. A successful oneshot may be inactive, so judge by the journal plus
the marker, not by `active` alone. On failure, fix the clock or the import root
cause; never disable signature checking.

## Local source builds

| Script | Purpose | Prerequisite |
|---|---|---|
| `scripts/build-kernel.sh` | patched kernel, DTBs, modules, headers, `Image` | LLVM toolchain |
| `scripts/build-kernel-pkg.sh` | `linux-elish` + `linux-elish-headers` packages | `makepkg` (host or chroot) |
| `scripts/build-uboot.sh` | mainline U-Boot `v2026.10` → `u-boot.img` | `bison`, `flex`, `swig`, `python`, `openssl`, `gnutls`, `uuid` |
| `scripts/make-esp-image.sh` | 384 MiB 4K FAT32 ESP images with `systemd-boot` | `dosfstools`, `mtools` |
| `scripts/build-local-pkgs.sh` | libssc / iio-sensor-proxy / libgtop | `.build/aarch64-chroot` |
| `scripts/build-hexagonrpcd.sh` | sensor DSP FastRPC daemon (pinned commit) | aarch64 chroot, qemu binfmt on x86_64 |
| `scripts/build-schedplace.sh` | thread-placement daemon | aarch64 chroot |
| `scripts/build-qbootctl.sh` | A/B slot switch helper (pinned commit + sha256, `/usr/local/bin/qbootctl`) | aarch64 chroot with `meson`+`ninja` |
| `scripts/make-device-overlay.sh` | merges qbootctl, schedplace, hexagonrpcd into the `--overlay` tree | outputs above (`--bin-dir .build/qbootctl` is required) |
| `scripts/fetch-hexagonfs.sh` / `fetch-gpu-firmware.sh` | device/DSP firmware trees (pinned commits) | `git`, `rsync`, `curl` |

`.github/workflows/build-full-image.yml` runs exactly this chain and asserts that
`libssc`, `iio-sensor-proxy`, `libgtop`, `hexagonrpcd`, `schedplace`, `qbootctl`,
`rtkit` and `linux-elish` all made it into the tree. Any divergence between the
workflow and the local commands is a defect (see AGENTS.md §9).
