# Updating the kernel on the tablet

The tablet boots the kernel from the ESP: U-Boot on `boot_b` starts
systemd-boot, which loads `/vmlinuz-linux-elish` and
`/initramfs-linux-elish{,-fallback}.img` from the ESP mounted at `/boot`.
`linux-elish` is a pacman package, so a kernel update is `pacman -U` plus the
libalpm hooks shipped by the package and by `mkinitcpio`; `boot_b` is never
reflashed for a kernel update. The build side of the same kernel is described
in [rebuild.md](rebuild.md), and the current device results in
[device-verification.md](device-verification.md).

## Update chain

`linux-elish` installs `/usr/lib/modules/<krel>/vmlinuz` (the EFI-stub
`Image`), `/usr/lib/modules/<krel>/pkgbase` (containing `linux-elish`), the
modules and `modules.*` files, and `/boot/dtbs/qcom/*.dtb`.
`linux-elish-headers` installs `/usr/lib/modules/<krel>/build` and the
`/usr/src/linux-elish` symlink. The package does **not** write
`/boot/vmlinuz-linux-elish`; one hook owns that copy (bug.md B-195).

libalpm runs post-transaction hooks in alphabetical filename order
(`alpm-hooks(5)`). In this tree the order is:

| Order | Hook | Action |
|---|---|---|
| 1 | `60-depmod.hook` (kmod) → `/usr/share/libalpm/scripts/depmod` | triggers on `usr/lib/modules/*/` (not its children); if the directory contains `modules.order` (the package ships it), runs `depmod <krel>` and regenerates `modules.dep`, `modules.alias`, `modules.symbols`, … |
| 2 | `80-elish-boot-kernel.hook` (linux-elish) → `/usr/lib/elish/elish-sync-boot-kernel` | triggers on `usr/lib/modules/*/vmlinuz`; copies `/usr/lib/modules/<krel>/vmlinuz` to `/boot/vmlinuz-linux-elish` (mode 0644). A missing source or unwritable `/boot` exits non-zero and says the tablet will keep booting the old kernel |
| 3 | `90-mkinitcpio-install.hook` (mkinitcpio) → `/usr/share/libalpm/scripts/mkinitcpio install` | triggers on the same `usr/lib/modules/*/vmlinuz`; reads `pkgbase`, then runs `mkinitcpio -p linux-elish`. The preset `/etc/mkinitcpio.d/linux-elish.preset` has `ALL_kver="/boot/vmlinuz-linux-elish"` and writes `/boot/initramfs-linux-elish.img` and `/boot/initramfs-linux-elish-fallback.img` |

The `80-` prefix is what keeps the ESP copy ahead of the initramfs hook:
`mkinitcpio` builds the initramfs from the new image only because the copy
has already landed (B-195). `depmod` runs first and only refreshes the module
index; it does not depend on the copy or the initramfs.

Out-of-tree modules are not owned by either package: they must be rebuilt
against the new headers after every kernel release change. Their `.ko` carries
`vermagic=<krel> SMP preempt mod_unload aarch64`; the kernel's
`check_modinfo()` compares that string with the running kernel's
`VERMAGIC_STRING` and rejects a mismatch with `-ENOEXEC` and the message
`<name>: version magic '<module>' should be '<kernel>'`
(`kernel/module/main.c`). `CONFIG_MODULE_FORCE_LOAD` is not set in the elish
config, so `modprobe --force` does not bypass the check. The rest of the
string (SMP, preempt, mod_unload, aarch64) is compared too, so a module built
against a different configuration is rejected even at the same `<krel>`.

## Upgrade procedure

Build the two packages from the same kernel build and keep them together:
`linux-elish-<krel>-<pkgrel>-aarch64.pkg.tar.zst` and
`linux-elish-headers-<krel>-<pkgrel>-aarch64.pkg.tar.zst`.

On the build host, before copying anything to the tablet:

```bash
# Host, build checkout: verify the headers archive before it is installed.
bash scripts/check-kernel-headers.sh --pkg \
    output/YYYYMMDD/kernel/linux-elish-headers-*.pkg.tar.zst
```

Status: verified in this checkout with
`bash scripts/check-kernel-headers.sh --pkg .build/local-pkgs/linux-elish-headers-7.3.0-1-aarch64.pkg.tar.zst`
(exit 0: aarch64 `fixdep` + `modpost`, package entries
`usr/lib/modules/7.3.0/build` and `usr/src/linux-elish`).

On the tablet, after copying both package files to a directory such as
`/tmp/elish-update/`:

```bash
# Tablet, root.
sudo pacman -U /tmp/elish-update/linux-elish-<krel>-<pkgrel>-aarch64.pkg.tar.zst \
               /tmp/elish-update/linux-elish-headers-<krel>-<pkgrel>-aarch64.pkg.tar.zst
```

Status: same-release `pacman -U` updates were verified on the CSOT tablet on
2026-12-14 (`7.3.0-1` reinstall, B-195) and 2026-12-15 (rebuilt `7.3.8-1`
packages for B-201 and B-204; see `docs/device-verification.md`): exit 0,
`80-elish-boot-kernel.hook` copied the image before the initramfs images were
written, and the tablet rebooted onto the new `Image` with 0 failed units. A
version-crossing `pacman -U` across kernel tags without reflashing is still
pending verification.

Confirm the files before rebooting:

```bash
# Tablet, not executed (pending verification).
pacman -Q linux-elish linux-elish-headers
sha256sum /usr/lib/modules/<krel>/vmlinuz /boot/vmlinuz-linux-elish
ls -l /boot/vmlinuz-linux-elish /boot/initramfs-linux-elish.img \
      /boot/initramfs-linux-elish-fallback.img
```

After a reboot, `uname -r` must equal the package's `<krel>`. The running
kernel is the only authority; `pacman -Q linux-elish` alone proves only that
the files are installed.

## Rebuilding external modules

On the tablet, against the installed headers (the device needs `make`,
`clang`, and the LLVM tools for `LLVM=1`):

```bash
# Tablet, not executed (pending verification on a device).
make -C /usr/lib/modules/$(uname -r)/build M=$PWD ARCH=arm64 LLVM=1 modules
sudo make -C /usr/lib/modules/$(uname -r)/build M=$PWD ARCH=arm64 LLVM=1 modules_install
sudo depmod -a "$(uname -r)"
```

The same compile can be exercised on the x86_64 build host without a device:

```bash
# Host, build checkout: verified, produces hello.ko.
bash tests/test-external-module.sh
```

Status: re-verified in this session (2026-12-15 local time) against
`output/20261214/kernel/linux-headers-7.3.8.tar.zst` (after the 7.3.8 rebase;
the earlier run used `linux-headers-7.3.0.tar.zst`), which the script selects
and extracts to a temp directory. The earlier check ran on the
`.build/linux-elish-prebuilt/headers` tree because `.build/kbuild/modinstall`
has no `build/` tree and at that time `output/` had no headers tarball. The
latest run built `hello.ko` for 7.3.8 and printed
`vermagic=7.3.8 SMP preempt mod_unload aarch64`. It copies the headers tree to
a temp directory and runs the aarch64 Kbuild helpers through
`qemu-aarch64-static` because this host has no binfmt_misc; without qemu or a
usable chroot it prints `SKIP: <reason>` and exits 0. The device-side module
build remains pending verification (also tracked in
docs/device-verification.md).

## IgnorePkg semantics

`configs/rootfs/etc/pacman.conf` contains:

```ini
IgnorePkg = libssc iio-sensor-proxy libgtop libfprint pipewire-pulse wireplumber libpulse
IgnorePkg = linux linux-headers linux-dtbs linux-docs
IgnorePkg = linux-mainline linux-mainline-headers linux-mainline-dtbs linux-mainline-docs
```

`pacman.conf(5)` defines `IgnorePkg` as: "Instructs pacman to ignore any
upgrades for this package when performing a `--sysupgrade`. Shell-style glob
patterns are allowed." In practice:

- It only skips upgrade candidates during `-Su`/`-Syu`. `pacman -U <file>` is
  not affected, and naming a package explicitly (`pacman -S <name>`) prompts
  `%s is in IgnorePkg/IgnoreGroup. Install anyway?` instead of being blocked,
  so the elish kernel update path above is unaffected.
- It does not remove, downgrade or hold back anything; it only omits the
  package from sysupgrade's transaction.
- The `linux` / `linux-mainline` entries keep upstream Arch/drzee kernels from
  being pulled in (for example by a package depending on `WIREGUARD-MODULE` or
  `KSMBD-MODULE`, which `linux-elish` provides). `linux-api-headers` is
  intentionally not ignored because the rest of the repository depends on it.
- `linux-elish` and `linux-elish-headers` are not in the configured
  core/extra/forge repositories, so `-Syu` never selects them; they change only
  through an explicit `pacman -U` of the local package files.
- `libssc`, `iio-sensor-proxy`, `libgtop`, `elish-charge-control`,
  `qsee-supplicant`, `libfprint`, `elish-speaker-compressor`, `pipewire-pulse`,
  `wireplumber`, `libpulse` and `elish-airoha-gnss` stay on the locally patched builds from
  `packages/local/` (the local `libfprint` replaces the drzee package of the
  same name).

Status: semantics quoted from `pacman.conf(5)` in
`.build/aarch64-chroot/usr/share/man/man5/pacman.conf.5.gz`; the directives
were read from `configs/rootfs/etc/pacman.conf`. No sysupgrade was run in this
change (not executed).

## Failure and rollback

Post-transaction hooks cannot abort the transaction: `alpm-hooks(5)` documents
`AbortOnFail` for `PreTransaction` only, so if `80-` or `90-` fails the package
files are already installed and the error is reported, not rolled back. Do not
reboot with a stale `/boot` payload. If `mkinitcpio` failed after the kernel
copy landed, fix the cause and rerun it against the new image; if the source
image or `/boot` went wrong, reinstall the previous packages below.

Keep a rollback path before upgrading:

- Copy the installed `linux-elish-*.pkg.tar.zst` and
  `linux-elish-headers-*.pkg.tar.zst` out of `/var/cache/pacman/pkg/` (pacman
  keeps old archives there only until the cache is cleaned) or from the previous
  build output.
- If an ESP-level restore is wanted, also back up
  `/boot/vmlinuz-linux-elish`, `/boot/initramfs-linux-elish.img` and
  `/boot/initramfs-linux-elish-fallback.img`; the hooks overwrite them in place.

Status: not executed (pending verification on the tablet).

Rollback from a bootable system reinstalls the previous pair; the same hooks
then restore the ESP copy, rebuild the initramfs from it and refresh `depmod`:

```bash
# Tablet, not executed (pending verification).
sudo pacman -U /var/cache/pacman/pkg/linux-elish-<oldkrel>-<oldpkgrel>-aarch64.pkg.tar.zst \
               /var/cache/pacman/pkg/linux-elish-headers-<oldkrel>-<oldpkgrel>-aarch64.pkg.tar.zst
```

Rebooting after the rollback needs separate authorisation (AGENTS.md §2.8).

If the new kernel image does not boot, the systemd-boot fallback entries
(`arch-elish-<panel>-fallback.conf`) still load `/vmlinuz-linux-elish` and only
switch to `/initramfs-linux-elish-fallback.img`; they cannot revert the kernel
image. There is no second kernel on the ESP. `boot_b` (U-Boot) is untouched by
kernel packages and a rootfs reflash is not a kernel rollback (AGENTS.md §2.6).
Recovery therefore depends on the rescue path prepared before the update:
Android remains on slot `a` (`sudo /usr/local/bin/qbootctl -s 0`, or `fastboot
set_active a`; separate authorisation per AGENTS.md §2.8 and README.md), and
the saved old package and backed-up ESP files can then be restored from a
working Linux environment.

Status: not executed (pending verification).

After a module-load failure on the new kernel, look for the vermagic error in
the kernel log (`journalctl -k` or `dmesg`) and rebuild the external module
against the running kernel's headers. `modprobe -f` is not a workaround because
force loading is disabled in this kernel config.

## Verification status

| Item | Status |
|---|---|
| `tests/test-external-module.sh` (host, headers tree → `hello.ko`, vermagic) | verified in this checkout: PASS on 7.3.0 and again on 2026-12-15 on 7.3.8, `vermagic=7.3.8 SMP preempt mod_unload aarch64` |
| `scripts/check-kernel-headers.sh --pkg .build/local-pkgs/linux-elish-headers-7.3.0-1-aarch64.pkg.tar.zst` | verified in this checkout: exit 0 |
| Hook scripts, preset and `pacman.conf` semantics | read from the packaged scripts/man pages in this checkout; hooks not re-run here |
| `pacman -U` of both packages (7.3.0-1 reinstall) | verified on device 2026-12-14, see docs/device-verification.md and bug.md B-195 |
| Version-crossing kernel update | not executed (pending verification on the tablet) |
| Device-side out-of-tree module build (`make -C /usr/lib/modules/...`) | not executed (pending verification on the tablet) |
| Module rollback (`pacman -U` old pair) and boot recovery | not executed (pending verification on the tablet) |
| Sysupgrade with `IgnorePkg` directives | not executed (semantics read from `pacman.conf(5)`) |
