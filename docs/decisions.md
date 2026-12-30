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
| D-020 | Diagnostic boot cmdline: `loglevel=7`, no `quiet`, read from one shared `scripts/lib/boot-cmdline` | `scripts/lib/boot-cmdline`, the three boot generators |
| D-021 | Boot critical path: BT address/autoconnect units are timer-triggered, systemd-boot menu timeout is 3 s for manual Debug Mode selection (amended 2026-12-18; originally 1 s), U-Boot `BOOTDELAY=0`, and `alsa-restore`/`archlinux-keyring-wkd-sync` are masked | `elish-bt-*.timer`, `scripts/make-esp-image.sh`, `configs/uboot/elish.config`, `scripts/build-rootfs.sh` |
| D-022 | Kernel basis moves to `elish-7.3.8` (mainline v7.3.8 + fork sm8250-7.3.0 delta); HDR helper uses the atomic commit passed to `atomic_begin` | `scripts/build-kernel.sh`, `packages/local/linux-elish/PKGBUILD`, `configs/kernel/patches/0006` |
| D-023 | SM8250 compile profile (`configs/makepkg/90-elish.conf`, ThinLTO fragment, `KCFLAGS=-mtune=cortex-a77`) and the GPG-signed fifteen-package `[elish]` pacman repository on `pacman-latest` | `configs/makepkg/90-elish.conf`, `configs/kernel/fragments/95-elish-thinlto.config`, `scripts/build-kernel.sh`, `.github/workflows/publish-pacman.yml`, `scripts/publish-pacman-repo.sh` |
| D-024 | Airoha AG3335 GNSS on QUP0 SE5 with a panel-independent DT, `drivers/misc` power driver, packaged firmware, GeoClue NMEA Unix socket and automatic BROM provisioning | `configs/kernel/patches/0026`–`0027`, `packages/local/elish-airoha-gnss`, `docs/gps.md` |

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

**Status:** active; the cmdline string below is historical and was superseded
by D-020 (the 192 MiB ceiling and PARTLABEL pinning still hold).

**Context.** Measured 2026-10-24: `boot_b` is 393,216 × 512 B = 192 MiB. An image
larger than that can never be flashed, and a `root=/dev/sdX` style cmdline breaks
as soon as Android renumbers partitions.

**Decision.** The boot image builder enforces the 192 MiB ceiling. The kernel
cmdline is:

```
quiet rootwait root=PARTLABEL=linux console=tty0 loglevel=4 systemd.gpt_auto=no cma=256M
```

That string is the historical D-013 cmdline; D-020 replaced it with
`loglevel=7`, no `quiet`, and the shared `scripts/lib/boot-cmdline` source.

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

## D-020: diagnostic boot cmdline (`loglevel=7`, no `quiet`) from one shared file

**Status:** active (diagnostic profile). Supersedes the cmdline string quoted in
D-013; the rest of D-013 still holds.

**Context.** The boot cmdline was `quiet ... loglevel=4` and copied into three
places: `scripts/make-esp-image.sh`, `scripts/make-bootimg.py` and
`scripts/build-uboot.sh` (`--cmdline "quiet"`). The U-Boot image and the ESP
entries already disagreed (`rootfstype=f2fs` was only on the ESP), and `quiet`
with `loglevel=4` hides the early kernel messages needed to time and diagnose
the U-Boot -> systemd-boot -> systemd chain.

**Decision.** `scripts/lib/boot-cmdline` is the single source: plain KEY=VALUE
lines sourced by bash and parsed by `make-bootimg.py`:

```
ELISH_BOOT_LOGLEVEL="${ELISH_BOOT_LOGLEVEL:-7}"
ELISH_BOOT_QUIET="${ELISH_BOOT_QUIET:-0}"
CMDLINE="rootwait root=PARTLABEL=linux rootfstype=f2fs console=tty0 loglevel=${ELISH_BOOT_LOGLEVEL} systemd.gpt_auto=no cma=256M"
```

The defaults are the diagnostic profile (`7` / `0`). Pre-set
`ELISH_BOOT_LOGLEVEL` and `ELISH_BOOT_QUIET` in the environment override the
file defaults in both the bash helper and `make-bootimg.py` (unset or empty
keeps the defaults). All three generators emit exactly the resolved string.
The previous `rootwait`, `root=`,
`console=`, `systemd.gpt_auto=no` and `cma=256M` parameters are kept;
`rootfstype=f2fs` (previously only on the ESP) is now in all three.

**Consequences.** The console and journal are verbose during boot; capture
timing evidence before it rotates (docs/device-verification.md, "Boot timing
evidence"). The cmdline lives in the ESP loader entries and in the boot image
header, so changing it means rebuilding both `esp-{csot,boe}.img` and
`u-boot.img` and re-running the three generators. **Rollback:** edit the
defaults in `scripts/lib/boot-cmdline` to `ELISH_BOOT_LOGLEVEL=4` and
`ELISH_BOOT_QUIET=1` (which prefixes `quiet `), or build with
`ELISH_BOOT_LOGLEVEL=4 ELISH_BOOT_QUIET=1` in the environment, since the
shared helper and `make-bootimg.py` both honour those overrides. Rebuild the
ESP and `u-boot.img`, and verify the three generators still produce the same
string.

## D-021: boot critical path (output/20261214 image, measured 2026-12-15)

**Status:** active. Measurements from the second (steady-state) boot of
`output/20261214` on 2026-12-15: `systemd-analyze` printed 23.845 s total
(firmware 4.758 s + loader 3.182 s + kernel 3.690 s + userspace 12.213 s;
the components sum to 23.843 s, the 0.002 s difference is component rounding
in the printed total), `graphical.target @12.212 s`.

**Decision.** Keep the boot chain short:

- `elish-bt-mac` (3.18 s, waits hci0 then writes the BD_ADDR) and
  `elish-bt-autoconnect` (5.07 s settle/retry) are triggered by
  `elish-bt-*.timer` (`OnBootSec=2s`) instead of `WantedBy=multi-user.target`;
  they no longer delay multi-user/graphical.target and still finish before the
  login session needs Bluetooth. The autoconnect helper exits before the 5 s
  settle when `trusted_devices` is empty.
- `scripts/make-esp-image.sh` wrote `timeout 1` (was 3) in the ESP
  `loader/loader.conf`; any key press still stopped the countdown and opened the
  menu (panel choice, fallback entry). Amended 2026-12-18: Debug Mode entries
  require manual selection, so it now writes `timeout 3` again (see amendment
  below).
- U-Boot `CONFIG_BOOTDELAY=0` is set explicitly in `configs/uboot/elish.config`.
  `board/qualcomm/qcom-phone.env` already contains `bootdelay=0`, so there
  was no U-Boot countdown to remove and the measured firmware time stayed at
  4.77 s (U-Boot init + EFI bootmgr); the ESP systemd-boot menu is the
  boot-time selection point.
- `alsa-restore.service` / `alsa-state.service` are masked: restoring a saved
  `asound.state` took 6.9 s and fails on read-only controls; UCM2 via PipeWire
  configures the card at session start. `archlinux-keyring-wkd-sync.timer`
  (1 min 46 s after the first boot) is masked too: keyring updates arrive with
  the `archlinux-keyring` package.

**Not changed:** the 3.69 s kernel time is initramfs boot only on a steady-state
boot (the 15 s first-boot kernel time was the B-173 f2fs fsck+resize, skipped
when the filesystem already fills `PARTLABEL=linux`).

**Amendment (2026-12-18).** Dual-entry Debug Mode (`92-debug-observability.config`
plus `elish.debug=1` boot entries) requires manual selection in the systemd-boot
menu. `scripts/make-esp-image.sh` therefore writes `timeout 3` in
`loader/loader.conf` (reverting the D-021 1 s timeout) and six entries per ESP:
normal, debug and fallback for CSOT and BOE. The default remains the panel daily
entry; debug entries add `elish.debug=1 ignore_loglevel
irqchip.gicv3_pseudo_nmi=1 workqueue.watchdog_thresh=30 sysrq_always_enabled
systemd.debug-shell=1 console=ttyGS0,115200 console=tty0`. The remaining D-021
measures (BT timers, U-Boot `BOOTDELAY=0`, masked services) are unchanged.

**Amendment (2026-12-20).** The four-DTB speaker/fingerprint port ships
CSOT/BOE Goodix and FPC DTBs. After the FPC unit was verified, the ESP menu
was reduced back to the original three entries per panel image (standard,
debug and fallback only; no cross-panel or Goodix/FPC duplicate entries).
The entries are `arch-elish-<panel>.conf`, `-debug.conf` and `-fallback.conf`;
`--fp-variant fpc|goodix` chooses which fingerprint DTB those three entries
boot, with FPC as the default. The publication set is now thirteen packages
(adds qsee-supplicant, libfprint, elish-speaker-compressor, pipewire-pulse,
wireplumber, libpulse); lists, path maps and docs carry that set. The
2026-12-21 opt-in audio addition extends the set to fifteen packages with
`elish-speaker-dsp`. The 2026-12-30 daily UX addition promotes default
`gnome-control-center` (plus its `gnome-keybindings` split package) into the
published set, bringing the current repository package count to twenty-three.

## D-022: kernel basis 7.3.8 and HDR helper state

**Status:** active (local build/package gates and CSOT 7.3.8 device checks
verified 2026-12-15; a tester confirmed basic BOE panel usability on hardware
on 2026-12-30; GitHub source release upload remains pending).

**Decision.** Move `linux-elish` from `sm8250-7.3.0` to `elish-7.3.8`:
mainline v7.3.8 + the fork `sm8250-7.3.0` device delta (cumulative
`patch-7.3.8.xz` applied with `--fuzz=0`, `qcom_smbx.c` merged by hand;
`docs/kernel-7.3.8-review.md`, `docs/findings/kernel.md`). The original seven
local patches (`0001`–`0007`) carried over with checkpatch cleanups on
`0001`/`0007` and `0006` fixed so the HDR helper uses
the atomic commit passed to `atomic_begin` instead of the `crtc_state->state`
pointer that `swap_state()` clears (B-200), reserves the LM-paired DSPP blocks
unconditionally, and reads the current connector states instead of only the
commit's new connector states (B-201; device-verified with kprobes). Two camera
orientation patches (`0008` and `0009`, B-204) were then added on 7.3.8,
bringing the local series to nine patches (`0001`–`0009`). The source mirror tarball
(`.build/dl/linux-elish-7.3.8.tar.gz`) and the `PKGBUILD`/`build-kernel.sh`
defaults (`KERNEL_TAG=elish-7.3.8`, `CFG_REL_NAME=7.3.8`, `_tag=elish-7.3.8`)
carry its sha512; publishing the GitHub mirror release asset is deferred, so
clean CI clones cannot fetch the tarball yet. Rollback keeps the 7.3.0
artifacts in `.build/rollback-7.3.0/kernel`. After the B-201 fix the full
release was rebuilt into `output/20261215`; the device was updated in place
with the fixed `linux-elish` package (no rootfs reflash).

## D-023: SM8250 compile profile and the signed `[elish]` pacman repository

**Status:** active (local compile/config gates verified; the signed seven-package
Release publication was verified on 2026-12-19 in `publish-pacman` run
50503882472 and `build-full-image` run 50503924206; the 2026-12-20 set expands the repository to fifteen packages
(`linux-elish`, `linux-elish-headers`, `libssc`, `iio-sensor-proxy`,
`libgtop`, `elish-charge-control`, `qsee-supplicant`, `libfprint`,
`elish-speaker-compressor`, `elish-speaker-dsp`, `pipewire-pulse`, `wireplumber`, `libpulse`,
opt-in `mesa-turnip-git`); ThinLTO kernel device verification is still
pending a fresh full-flash test).

**Context.** The tablet's SM8250 SoC combines four Cortex-A77 and four
Cortex-A55 cores (ARMv8.2-A). Generic aarch64 packages and a generic kernel
leave performance on the table, while the self-hosted `[elish]` repository still
carried only the two kernel packages, unsigned databases and a manual-only
publish path. Updating a device in place needs a trusted, signed apt-style
pacman source for every locally built package and a way to publish incremental
changes safely.

**Decision.**

- **Shared makepkg profile.** `configs/makepkg/90-elish.conf` sets
  `CFLAGS="-march=armv8.2-a+fp16+rcpc+dotprod+crypto -mtune=cortex-a77 -O2
  -pipe -fno-plt -fexceptions -Wp,-D_FORTIFY_SOURCE=3 -Wformat
  -Werror=format-security -fstack-clash-protection -fno-omit-frame-pointer
  -mno-omit-leaf-frame-pointer"`, matching `CXXFLAGS` with
  `-Wp,-D_GLIBCXX_ASSERTIONS`, `LDFLAGS` with `-Wl,-z,relro,-z,now` and
  `-Wl,-z,pack-relative-relocs`, `LTOFLAGS="-flto=auto"` and zstd compression.
  Both `scripts/make-aarch64-chroot.sh` and `scripts/build-local-pkgs.sh` sync
  it to `$CHROOT/etc/makepkg.conf.d/90-elish.conf` (mode 0644), so new and
  reused chroots build with identical flags; `scripts/lib/local-pkg-digest.sh`
  includes the profile in the local-package source digest when present.
  `packages/local/mesa-turnip-git/PKGBUILD` promotes `-O2` to `-O3`.
- **Kernel profile.** `configs/kernel/fragments/95-elish-thinlto.config` sets
  `CONFIG_LTO_CLANG_THIN=y` (`# CONFIG_LTO_NONE is not set`), asserted in
  `configs/kernel/config-requirements`. `scripts/build-kernel.sh` and
  `packages/local/linux-elish/PKGBUILD` pass
  `KCFLAGS="${ELISH_KCFLAGS:--mtune=cortex-a77}"` to the kernel build.
  **ThinLTO kernel device verification is pending a fresh full-flash test.**
- **Signed fifteen-package repository.** The `[elish]` repository publishes
  `linux-elish`, `linux-elish-headers`, `libssc`, `iio-sensor-proxy`,
  `libgtop`, `elish-charge-control`, `qsee-supplicant`, `libfprint`,
  `elish-speaker-compressor`, `elish-speaker-dsp`, `pipewire-pulse`, `wireplumber`, `libpulse` and
  opt-in `mesa-turnip-git` to the moving GitHub Release tag `pacman-latest`. `scripts/publish-pacman-repo.sh` requires `--sign-key` with
  `--require-signed`, signs or re-verifies every package, signs the databases
  with `repo-add -s`, verifies every `.sig` fail-closed, records `signed=yes`
  and signature sha256s in `REPO-INFO`, and accepts a mode-600 passphrase file
  via `--gpg-passphrase-file` (never on argv). The client entry uses the flat
  Release `Server` via `ELISH_PKG_REPO_SERVER` (or `${ELISH_PKG_REPO_URL}/aarch64`),
  is inserted immediately before `[core]`, removes only
  `IgnorePkg = libssc iio-sensor-proxy libgtop libfprint pipewire-pulse wireplumber libpulse` from the image, and is controlled
  by `ELISH_ENABLE_REPO` (default `auto`; auto default server only when
  `/etc/pacman.d/elish-repo.key` is staged).
- **Incremental publishing.** `.github/workflows/publish-pacman.yml` runs on
  `push` to `main` (filtered paths) and `workflow_dispatch` (`scope=auto|all|kernel|local-pkgs|mesa-turnip-git`).
  A fail-closed GPG preflight requires the `ELISH_GPG_PRIVATE_KEY` and
  `ELISH_GPG_KEY_FPR` secrets (optional `ELISH_GPG_PASSPHRASE`), verifies the
  secret key and any staged `configs/rootfs/etc/pacman.d/elish-repo.key`, and
  cleans the ephemeral GNUPGHOME in an `if: always()` step. Unchanged groups
  reuse packages from `pacman-latest` only after `gpg --batch --verify`; any
  missing asset or bad signature flips that group back to a rebuild.
- **Packaging and CI gates (2026-12-19).** `elish-charge-control` is a
  default standalone local package built from every non-`.opt-in` file in its
  package directory and installed by `build-rootfs.sh`; its six payload files
  keep the old `/usr/local/bin` and `/etc` paths and
  `backup=('etc/elish-charge-control.conf')`. The local-package source digest
  covers all non-`.opt-in` files, the rootfs inventory and publish/full-image
  workflow lists carry the current package list (seven at the 2026-12-19 checkpoint; fifteen
  with the 2026-12-20 FPC/audio additions and the 2026-12-21 opt-in `elish-speaker-dsp`), and `publish-pacman.yml` verifies every
  database entry and signature. Clean-chroot namcap requires explicit `glib2`
  in the charge-control `depends`; the D-Bus service uses portable
  `GLib.unix_signal_add` (Ubuntu 24.04 runner lacks
  `GLibUnix.signal_add`). Kernel CI gates also require patch `0013` to leave
  the pinned baseline `CHARGING_ENABLE_CMD` ordering untouched and
  `dtbs-check-baseline.txt` to use the current 500 (0.1 °C unit)
  `max-temp-decidegrees` byte encoding (`\xf4`). These fixes produced the
  first verified seven-package signed publish (2026-12-19; now fifteen packages
  including the FPC/audio additions and opt-in `elish-speaker-dsp`); on-device repository install remains
  untested.

**Consequences.** Kernel and local-package artifacts are tuned for SM8250 and
checked for consistent flags across host/CI. The repository is signed end to end
and safe to enable on devices once the public key is staged; `pacman-latest`
remains a moving tag with a 90-day Actions rollback artifact and pruning of
stale assets. A failed preflight, verification or quality gate stops before
upload. Because ThinLTO changes the kernel image globally, it must be validated
with a fresh full-flash boot, audio/display/suspend checks before the profile is
considered device-verified. On-device `pacman -Sy`/install from `pacman-latest`
was not performed in the 2026-12-19 verification.


## D-024: Airoha AG3335 GNSS (QUP0 SE5) and GeoClue NMEA socket

**Status:** implemented, host-verified and device-verified 2026-12-21 on
`linux-elish 7.3.8-18` (PM8150 GPIO3 clock applied automatically, daemon and
NMEA socket active at boot; GeoClue consumes the socket when GNOME Location
Services are enabled). Package 1.0.0-2 adds the pinned vendor firmware,
GeoClue drop-in, service enablement and automatic BROM provisioning.

**Context.** The Wi-Fi elish has no MPSS baseband or SDX55 modem. LineageOS
device files and downstream DTS identify an Airoha AG3335 on QUP0 SE5
(`uart5`/0x994000): four-wire UART GPIO12–15, GPIO46 LDO, GPIO158 chip
enable, and proprietary firmware loaded by the vendor anld stack. The mainline
sm8250 tree has no `uart5` node and no Airoha power driver; GeoClue 2.8.2
supports `[network-nmea] nmea-socket` and `/etc/geoclue/conf.d/`.

**Decision.**

- Add `uart5: serial@994000`, `qup_uart5_default` and
  `serial1 = &uart5` so the receiver is `/dev/ttyHS1`; keep Bluetooth on
  `uart6`/`ttyHS0`. Enable the GPS DT in
  `sm8250-xiaomi-elish-common.dtsi` so all four elish DTBs (CSOT/BOE x
  Goodix/FPC) carry it; CSOT and BOE remain separate three-entry ESP images.
- Provide `/dev/airoha_gps` through a mainline-style driver in
  `drivers/misc/airoha_gps.c`, not `drivers/gnss/`: `drivers/Makefile`
  descends into `drivers/gnss/` only for `CONFIG_GNSS=y`, while elish uses
  `CONFIG_GNSS=m` (B-219). Keep the vendor ioctl numbers (0xc0ad/0xc0ae/
  0xc0af) so probe/download tools share one interface; GPIO46/GPIO158 follow
  the downstream active-high sequence. Apply `gps_clk_default` on PM8150
  GPIO3 (`function = "func1"`, `output-low`, `bias-disable`,
  `power-source = <0>`) through `pinctrl-0` on the `airoha-gps` node; without
  that clock the GNSS firmware jumps but stays silent (B-220).
- Ship `elish-airoha-gnss` as a default local package: `--daemon` opens
  `/dev/ttyHS1` at 921600, sends `$PAIR382,1*2E` (sleep-lock wake) and
  `$PAIR002*38` (GNSS subsystem power-on), validates/filters standard NMEA and
  serves `/run/elish-airoha-gnss/nmea.sock`;
  `--probe` and `--no-write` are non-destructive diagnostics;
  `--provision` requires `--confirm-write` before any nonvolatile GNSS
  flash write. Configure GeoClue's `[network-nmea]` drop-in and enable the
  service with a suspend/resume hook.
- Never commit Airoha firmware or vendor blobs to git. The package build
  fetches the five AG3335 images from the pinned public vendor mirror
  (`web1n/proprietary_vendor_xiaomi_elish` commit
  `c4163907a263f4568b62ba1412f719b501cf7dab`) with SHA-256 verification in
  PKGBUILD and installs them under `/usr/lib/firmware/airoha/`; the package
  also owns the GeoClue drop-in and enables the unit. `--ensure-firmware`
  auto-provisions only a receiver confirmed in BROM, while manual
  `--provision` keeps the explicit `--confirm-write` gate.

**Consequences.** GPS becomes panel- and fingerprint-independent for all elish
variants, Bluetooth on `ttyHS0` is untouched, and fresh images or a
`pacman -S elish-airoha-gnss` install carry the firmware, GeoClue drop-in and
service enablement without manual steps. The current device's `super`
partition is LVM-backed so `vendor_a` cannot be used as a firmware source;
the package fetches the pinned mirror instead and the blobs remain untracked
in git.
