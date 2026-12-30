# AGENTS.md — operating manual for the GNOME branch

## 1. Purpose and architecture

Build an Arch Linux aarch64 + GNOME tablet system for the Xiaomi Mi Pad 5 Pro
(`xiaomi-elish`, SM8250 / Snapdragon 870). The kernel contract (`configs/kernel`:
baseline config, `0001`–`0037`, fragments) is carried over and extended from `main`;
the user space is rewritten as **drzee core/extra/forge → GNOME → GDM on Wayland
with auto-login as `elish`**.

Boot chain (D-019):

```
boot_b      mainline U-Boot v2026.10   (no kernel, no initramfs)
   │  EFI loader
   ▼
esp         4K-sector FAT32, mounted /boot, 384 MiB image, systemd-boot
   │  loader/entries/arch-elish-{csot,boe}{,-debug,-fallback}.conf → vmlinuz-linux-elish + initramfs
   ▼
mkinitcpio  hooks elish-firmware → elish-f2fs-resize → block → filesystems
   │  fsck gate → resize.f2fs → switch_root  (B-173 contract)
   ▼
linux (f2fs)  systemd → GDM (Wayland) → GNOME 51.2, auto-login
```

The kernel is a pacman package: `linux-elish` (`/usr/lib/modules/<krel>/vmlinuz`
= uncompressed `Image` with the EFI stub, modules, `/boot/dtbs/qcom/*.dtb`) plus
`linux-elish-headers`. Kernel or initramfs updates are `pacman -U` plus the
standard `90-mkinitcpio-install` hook, not a `boot_b` reflash.

The device has passed real-device acceptance: GDM→GNOME 51.2, touch keyboard,
audio, auto-rotation, Wi-Fi/BT with derived MACs, suspend/resume, tmpfs logging
with `fstrim` masked, first-boot keyring, colour-mode switching. Commands and
results are in [docs/device-verification.md](docs/device-verification.md). Host
regression never replaces a device retest.

niri, tablet-shell and wvkbd are removed; FEX-Emu and Waydroid are not shipped.
Old desktop notes in `docs/` and `bug.md` are history, not instructions to
restore them.

## 2. Hard constraints

1. **Flash only `boot_b`, `esp`, `linux`; `dtbo_b` is erase-only.** The first
   installation must remove the Android overlay, but only through the
   `--allow-dtbo-erase` gate in `scripts/flash-elish.sh`, which also requires the
   `--confirm-erase dtbo_b` token at execution time. The `_a` slot and every other
   partition are never written, erased or reformatted; `flashall`, `wipe` and
   `format` are refused (D-009).
2. Deliverables go to `output/YYYYMMDD/` only, with `MANIFEST` and checksums.
   `.build/` is an ignored cache/intermediate tree. Keep parameters and source
   provenance.
3. Never track binaries, firmware, images, download caches or credential files,
   except the two narrow SHA-pinned whitelisted artifacts enforced by
   `scripts/audit-hygiene.sh`: repository-root `parted-arm64` and
   `packages/android/os-switch/ElisSwitch.apk` (pinned by exact path and SHA-256;
   contains Java DEX and the hash-pinned official Magisk `bootctl` asset only).
4. **`bug.md` is the only defect ledger.** Number entries `B-nnn` ascending and
   record symptom, root cause, fix and verification, distinguishing historical
   evidence from current retests. Do not create a second issue file.
5. Commit in independent, reviewable steps once authorised, each stating what,
   why and how it was verified. When a task forbids commits, deliver a diff only.
6. **Never reflash the rootfs to maintain an existing device.** The repository is
   the source of truth; after approval sync only the affected files, verify
   content, mode, ownership and the actually running version, then restart the
   relevant services. A full image flash is for first installation only.
7. Never write real IPs, SSIDs, passwords or proxy settings. Documentation uses
   `<device-ip>`, `<wifi-ssid>`, `<redacted>`; real values stay in the local
   environment or an ignored private file. Never pass a PSK on a command line.
8. Do not touch the device, switch slots or reboot without authorisation. Without
   `DEV_HOST`, do not guess an address.

## 3. Directory layout and the rootfs source of truth

| Path | Purpose |
|---|---|
| `configs/kernel/` | baseline config, `patches/0001`–`0037` (`0005` publishes stock Display P3 + 500 cd/m² EDID; `0012` fixes fastrpc reusable-CMA SCM assignment and warm reboot, B-208/B-205; `0013` enables the SC8551 fast-charge path with thermal/OCP/suspend safety and SMB5 static ICL control, B-209; `0014` adds charge pause and 50/80/90 % limit controls, charge_hold and suspend hold; `0015` adds simulated-bypass SMB5 current regulation for holds, charge_bypass/bypass_icl and suspend/gauge fail-safe; `0016` exposes BQ27Z561 instantaneous Current() as battery/current_now and AverageCurrent() as current_avg through dual_fuel_gauge; `0017`–`0021` adapt the arch4elish CS35L41 PUP-timeout diagnostics/PDN/hibernate/FE-BE bitwidth/S32_LE speaker fixes (the reference drop-GLOBAL_EN retry is not ported); `0022`–`0025` add QSEECOM TEE, Goodix GF3626 and FPC QSEE support; host-verified 2026-12-20, fingerprint support verified usable (FPC path device-verified 2026-12-20: enrollment + verify-match, B-212–B-214; Goodix GF3626 tester-confirmed usable 2026-12-30); `0026`–`0027` add the Airoha AG3335 GNSS power driver, `uart5`/`qup_uart5_default`, PM8150 GPIO3 `gps_clk_default` and elish GPS DT wiring (device-verified 2026-12-21 on 7.3.8-18, B-218–B-220, docs/gps.md); `0028` fixes DPU CTM S3.15 sign conversion and row-major PCC transpose; `0029` adds NT36523 Page `0x10` `cabc_mode` sysfs; `0030` defaults `hdr_curve=4` with `hdr_use_gc` override and `hdr_pcc=0` — **HDR accepted on CSOT, GNOME 51.2, `7.3.8-23`, 2026-12-23**, docs/hdr.md, docs/display-color.md; `0031`–`0032` add CN3927E VCM + EEPROM camera DT wiring, B-224; `0033` adds stock 60 Hz VFP mode alongside preferred 120 Hz for NT36523 CSOT/BOE with TDDI `Page 0x2A reg 0x23` touch sync (`0x0c`=60 Hz / `0x0d`=120 Hz, user-accepted on CSOT `7.3.8-27`); `0034` eliminates 1 Hz offline dual-gauge polling in `sc8551_cp_manager` via `power_supply` notifier + 30 s idle backoff — **device-verified on `7.3.8-26`/`7.3.8-27`, 2026-12-23**, B-225; `0035` adds `sc8551_cp_manager` `.shutdown` hook via shared `sc8551_cpm_quiesce()`, `linux-elish 7.3.8-28` — **device-verified CSOT 2026-12-29**, B-229; `0036` fixes `nt36523_ts` shutdown `event_wq` UAF panic via `shutting_down` + `xchg()`, `linux-elish 7.3.8-29` — **device-verified CSOT 2026-12-29**, B-230; `0037` asserts `ov13b10` reset (`GPIOD_OUT_HIGH`) around regulator enable and retries `identify_module` up to 3x, `linux-elish 7.3.8-30` — **device-verified CSOT 2026-12-29**, B-231), `fragments/` (including `91-camera-support.config`, whose camera M3 symbols with `0010`–`0011` passed device tests T1–T3/T5–T7 on CSOT 2026-12-17 with T4 VCM probe inconclusive; `92-debug-observability.config` for cmdline-gated Debug Mode; `95-elish-thinlto.config` fresh full-flash device-verified on CSOT 2026-12-29 (`build-full-image` run `52511087652`, `linux-elish 7.3.8-29`, 2 consecutive warm reboots; earlier package-update Debug + Daily Mode check 2026-12-18); `96-gps-airoha.config` enables `CONFIG_AIROHA_GPS=y`), `config-requirements`, quality baselines |
| `configs/makepkg/90-elish.conf` | SM8250 makepkg compile profile (`-march=armv8.2-a+fp16+rcpc+dotprod+crypto -mtune=cortex-a77`, LTO), synced into the aarch64 chroot as `/etc/makepkg.conf.d/90-elish.conf` by `make-aarch64-chroot.sh` and `build-local-pkgs.sh` |
| `configs/uboot/elish.config` | U-Boot delta merged on top of `qcom_defconfig` + `board/qualcomm/qcom-phone.config` (linked with GNU `ld.bfd`, never `ld.lld`) |
| `configs/rootfs/packages.list` | explicit package list; dependencies go to the resolver |
| `configs/rootfs/{etc,usr,home}/` | rootfs overlay source of truth |
| `configs/rootfs/etc/mkinitcpio.d/linux-elish.preset`, `usr/lib/initcpio/{install,hooks}/` | initramfs generation |
| `packages/local/` | locally patched packages: default `libssc`, `iio-sensor-proxy`, `libgtop`, `elish-charge-control`, `qsee-supplicant`, `libfprint`, `elish-speaker-compressor`, `pipewire-pulse`, `wireplumber`, `libpulse`, `elish-airoha-gnss`, `elish-display-color`, `libcamera` (+ `libcamera-ipa`), `elish-camera-bridge` (`1.0.0-4`, serialized switching & `EBUSY` retry, device-verified CSOT 2026-12-29, B-226), `elish-camera`, `elish-system-tweaks` (`1.0.0-4`, daily UX Wi-Fi/hotspot/SMB/extensions/OS-switcher bundle; also adds zero-conflict `glycin-jxl` CPU 0 / `nice -n 10` guard without wall-clock `timeout`, device-verified CSOT 2026-12-29, B-228), the `linux-elish` PKGBUILD (`7.3.8-30`, with prebuilt `v4l2loopback 0.15.4`) default `gnome-control-center` (`51.2.1-7`, also builds `gnome-keybindings` sub-package), default `gnome-control-center` (`51.2.1-7`, also builds `gnome-keybindings` sub-package), and opt-in `mesa-turnip-git` (deterministic `fetch_git_archive`, host-verified, B-227) |
| `parted-arm64` | whitelisted tracked ELF binary: static aarch64 GNU Parted 3.8 for manual Recovery partitioning (SHA-256 `01f78cae475222fd96cf556eaf38b8c4fc7016138cabd2bbd6cf1cf6fca54609`); enforced by `scripts/audit-hygiene.sh` ELF and status gates |
| `packages/android/os-switch/ElisSwitch.apk` | sole whitelisted tracked APK (ElisSwitch 1.1 MIUI->Linux switcher; SHA-256 `187aaedaa7c7e95b6b7ba9826a61e9c8241d3c41b0cf54483e42f878c0261745`, `bootctl` SHA-256 `36b977ec...0cdef6`); exact path+hash allowlist in `scripts/audit-hygiene.sh`, guarded by `tests/test-hygiene.sh` and `tests/test-android-switcher.py` |
| `perf/schedplace/` | thread-placement daemon |
| `scripts/`, `scripts/lib/` | build, resolve, verify, flash tooling |
| `tests/run.sh` | host regression entry point |
| `output/YYYYMMDD/` | deliverables, manifests, `FLASH-LOG`; never committed |
| `.build/` | packages, rootfs tree, kernel tree, logs; ignored |
| `docs/` | topic and background documents; re-check live sources on conflict |
| `bug.md` | sole defect ledger |

**`configs/rootfs` is the source of truth; the device's `/etc` is a copy.** The
keyring unit, users/groups, systemd symlinks, the `mkinitcpio` preset and the
compiled dconf database are produced by the builder, so they may not exist as
static overlay files. A change must cover the generator and the final tree —
editing `.build/rootfs/tree` or the device alone does not count as committed.
When copying an overlay, check owner and mode so package files are not clobbered.

## 4. Build chain

Only `https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64` (core/extra/forge);
never mix the Arch Linux ARM official repositories or another port. The bootstrap
is `…/arch/tarballs/os/aarch64/archlinux-bootstrap-latest-aarch64.tar.zst`
(historical record: 144,127,187 B, SHA256
`3631c82e15fe7bbd3472f4e383bb19e14a88c87b40c10e968fd1c452f5f8ac10`; `latest`
rolls, so that hash cannot be pinned forever).

| Stage | Script and check |
|---|---|
| resolve | `build-rootfs.sh --resolve-only`: verify the drzee key, resolve the closure (historical: 126 bootstrap records, 451 pending packages, 0 of 52 explicit packages missing); rerun for current evidence |
| keyring | fingerprint `9B2C213B21883BB65CE2FB900CF25682E6BA0751`; `elish-pacman-keyring.service` runs init/populate/add/lsign and writes the `/etc/pacman.d/gnupg/.elish-initialized` marker |
| kernel | `build-kernel.sh` → `Image`, `Image.gz`, four panel/fingerprint DTBs, `modules.tar.zst`, headers, `config-<krel>`; `config-requirements` asserted by `check-kernel-config.sh`; `95-elish-thinlto.config` enables ThinLTO (fresh full-flash device-verified on CSOT 2026-12-29 via `build-full-image` run `52511087652`, `linux-elish 7.3.8-29`, 2 consecutive warm reboots; earlier 7.3.8-2 package-update Debug + Daily Mode check 2026-12-18, B-205/B-208); `ELISH_KCFLAGS` defaults to `-mtune=cortex-a77`; patch/DTB gates in `check-kernel-quality.sh` |
| kernel packages | `build-kernel-pkg.sh` → `linux-elish` and `linux-elish-headers`; stages the boot-kernel hook and asserts both files are in the package; metadata + namcap checked by `check-package-quality.sh` |
| boot kernel copy | `80-elish-boot-kernel.hook` + `usr/lib/elish/elish-sync-boot-kernel` (shipped in `linux-elish`) copy `/usr/lib/modules/<krel>/vmlinuz` to `/boot/vmlinuz-linux-elish` before `90-mkinitcpio-install` regenerates the initramfs — the bootloader starts the ESP copy, so nothing else may own that write (B-195) |
| U-Boot | `build-uboot.sh` → `u-boot.img` (pinned `v2026.10`, no-padding DTB, D-018) |
| local packages | `build-local-pkgs.sh` (`libssc`, `iio-sensor-proxy`, `libgtop`, `elish-charge-control`, `qsee-supplicant`, `libfprint`, `elish-speaker-compressor`, `pipewire-pulse`, `wireplumber`, `libpulse`, `elish-airoha-gnss`, `elish-display-color`, `libcamera`, `elish-camera-bridge`, `elish-camera`, `elish-system-tweaks`, `gnome-control-center`; opt-in `elish-speaker-dsp` and `mesa-turnip-git` carry `.opt-in` and are skipped by default) inside `.build/aarch64-chroot` with the extended build dependencies with `configs/makepkg/90-elish.conf`; extracts built `libssc`/`libcamera` into the chroot for downstream builds and records digests in `.build/local-pkgs/.source-<name>` |
| pacman repo | GPG-signed 23-package `[elish]` repository (`linux-elish`, `linux-elish-headers`, `libssc`, `iio-sensor-proxy`, `libgtop`, `elish-charge-control`, `qsee-supplicant`, `libfprint`, `elish-speaker-compressor`, `elish-speaker-dsp`, `pipewire-pulse`, `wireplumber`, `libpulse`, `elish-airoha-gnss`, `elish-display-color`, `libcamera`, `libcamera-ipa`, `elish-camera-bridge`, `elish-camera`, `elish-system-tweaks`, `gnome-control-center`, `gnome-keybindings`, opt-in `mesa-turnip-git`) via `publish-pacman.yml` + `publish-pacman-repo.sh` (`--sign-key`, `--require-signed`, ephemeral GNUPGHOME); flat `ELISH_PKG_REPO_SERVER` entry before `[core]`, incremental `push`/`workflow_dispatch` with fail-closed verified reuse; end-user update via repository-root `update.sh` ([docs/pacman-repo.md](docs/pacman-repo.md)) |
| rootfs | `build-rootfs.sh --kernel-pkg <dir> --firmware <dir> --overlay <dir> --tar-only`: bootstrap, closure, overlay, users, systemd, dconf, keyring, kernel package, firmware, hexagonfs; then `mkinitcpio -p linux-elish` and `make-esp-image.sh` |
| root image | `make-f2fs-image-root.sh`: root/loop/`tar` rebuild, default 8 GiB, host-side fsck gate |
| manifest | `collect-manifest.sh --date YYYYMMDD`; refuses stale module fragments |
| release | `build-release.sh` orchestrates the steps above and does not build the rootfs again |

Run rootfs assembly as `sudo env FAKEROOTKEY=1 OUT_DIR=… OUT_ROOT=… bash
scripts/build-rootfs.sh …`. `FAKEROOTKEY=1` skips the automatic fakeroot wrapper;
it cannot be used outside root to pretend to be root. `OUT_DIR` must point at the
date directory, not the checkout.

### Full image, one pass (local)

This sequence produced a complete delivery on 2026-12-14 (kernel, both
packages, U-Boot, GNOME rootfs, two 384 MiB ESP images, an 8 GiB f2fs image,
`MANIFEST` + 14-entry `SHA256SUMS`, `verify-boot-payload.sh` green):

```sh
DATE=$(date -u +%Y%m%d); O=output/$DATE; B=.build; CHROOT=$B/aarch64-chroot
bash scripts/build-rootfs.sh --resolve-only
sudo bash scripts/make-aarch64-chroot.sh --chroot "$CHROOT" --packages \
  'base-devel namcap meson ninja glib2 glib2-devel libqmi protobuf protobuf-c libqrtr-glib \
   libgudev polkit systemd intltool gobject-introspection libxml2 gettext perl-xml-parser'
HEADERS_SYSROOT="$CHROOT" OUT_DIR="$O/kernel" MANIFEST="$O/MANIFEST.kernel" bash scripts/build-kernel.sh
PKG_BACKEND=chroot bash scripts/build-kernel-pkg.sh --kernel-out "$O/kernel" \
  --modroot "$B/kbuild/modinstall" --headers-tar "$O"/kernel/linux-headers-*.tar.zst \
  --out "$B/local-pkgs" --copy-to "$O/kernel"
bash scripts/build-uboot.sh --out-dir "$O/boot" --manifest "$O/MANIFEST.boot"
sudo env CHROOT="$CHROOT" OUT="$B/local-pkgs" bash scripts/build-local-pkgs.sh libssc iio-sensor-proxy libgtop elish-charge-control
git clone https://github.com/linux-msm/hexagonrpc.git "$B/hexagonrpc"   # once
sudo env HEXAGONRPC_SRC="$B/hexagonrpc" ARM_CHROOT="$CHROOT" bash scripts/build-hexagonrpcd.sh
sudo env ARM_CHROOT="$CHROOT" bash scripts/build-schedplace.sh
ARM_CHROOT="$CHROOT" bash scripts/build-qbootctl.sh
bash scripts/make-device-overlay.sh --bin-dir "$B/qbootctl" --out "$B/device-overlay"
bash scripts/fetch-gpu-firmware.sh --out "$B/firmware/elish-gpu" --rootfs-out "$B/firmware/elish-rootfs"
sudo env FAKEROOTKEY=1 OUT_DIR="$O/gnome-rootfs" OUT_ROOT="$O" bash scripts/build-rootfs.sh \
  --kernel-pkg "$O/kernel" --firmware "$B/firmware/elish-rootfs" --overlay "$B/device-overlay" --tar-only
sudo env OUT_DIR="$O/gnome-rootfs" SIZE=8589934592 PROBE_DIR=/var/tmp bash scripts/make-f2fs-image-root.sh
bash scripts/collect-manifest.sh --date "$DATE"
(cd "$O" && sha256sum -c SHA256SUMS)
bash scripts/verify-boot-payload.sh --release-dir "$O" --manifest "$O/MANIFEST"
```

Prerequisites are not optional: `build-local-pkgs.sh` dies without
`.build/aarch64-chroot` on **both** architectures, and the chroot must carry the
package list above (`base-devel` alone fails at `meson: command not found`).
QEMU binfmt is x86_64-only. `build-release.sh --no-publish` is the short path
only when the rootfs and ESP already exist — it verifies them, it does not build
them.

**f2fs traps.** `sload` once corrupted large files; a non-zero exit is never
ignorable and a passing fsck of metadata does not prove file content. The image
is small by default and grows on first boot, but only after the same fsck gate the
device uses passes (`check-f2fs-image.sh --probe`). Failure is fail-closed: the
old image is kept and no sidecar is written. The sidecar covers the unpacked
`.img`, not the `.zst` (B-173). After rebuilding, update the fragment digest and
size, then rerun `collect-manifest.sh`.

## 5. GNOME, GDM, dconf and the on-screen keyboard

| Source of truth | Convention |
|---|---|
| `packages.list` | shell/session, GDM, control centre, Nautilus, portals, PipeWire/WirePlumber, `mkinitcpio`, `dosfstools` |
| `etc/gdm/custom.conf` | `WaylandEnable=true`, `AutomaticLoginEnable=true`, `AutomaticLogin=elish` |
| `etc/dconf/profile/user`, `db/local.d/00-elish` | local DB enables `screen-keyboard-enabled`; `dconf update` at build time |
| `home/elish/.config/monitors.xml` | default GNOME display scale **166%** (`1.6666666269302368`, `1536×960` logical on `2560×1600@120`); `elish-hdr` and `elish-display-color hdr` preserve current scale and transform |
| `usr/share/gnome-shell/extensions/elish-autorotate@elish` (rootfs), `usr/share/glib-2.0/schemas/99-elish-shell.gschema.override` (shipped by `elish-system-tweaks` with the default extension list) | the quick-settings Auto Rotate switch writes only `orientation-lock`; the default-on state is a schema override, never system dconf |
| builder user section | default `elish`, groups wheel/audio/video/input/render; re-check GDM/home when changing `ELISH_USER` |

Target GNOME 51.2 (current resolution: shell `1:51.2-1`, GDM/mutter `51.2-1`,
session `51.0-1`; the rolling repository is not version-pinned). The OSK is the
built-in GNOME one: `dconf true` does not prove a working touch keyboard, so it
must be exercised by tapping an input field in a real user session — never via
legacy IPC or an external keyboard.

## 6. Audio, MAC addresses and hardware maintenance

| Area | Files and constraints |
|---|---|
| UCM2 | `usr/share/alsa/ucm2/Xiaomi/elish/HiFi.conf`: 8 amps `Digital=800` / `Analog=20`, DSP + DRE, with `elish-speaker-compressor` (threshold −15 dB, ceiling −2 dB) and the quadratic PipeWire/WirePlumber/libpulse volume curve; B-036 protection must not be raised or removed. B-174's historical `865` (+6 dB) is superseded by B-210 (host-verified 2026-12-20; playback/capture device-verified 2026-12-21 in B-221; later user feedback received; acoustic and suspend/power checks remain open) |
| Kernel patches | 37 patches `0001`–`0037` (`0001`–`0002` audio, `0017`–`0021` CS35L41 PUP-diag/PDN/hibernate/bitwidth/S32_LE speaker fixes, `0022`–`0025` QSEECOM TEE + Goodix GF3626 + FPC QSEE fingerprint support; host-verified 2026-12-20 with four DTBs, fingerprint support verified usable (FPC path device-verified 2026-12-20: enrollment + verify-match, B-212–B-214; Goodix GF3626 tester-confirmed usable 2026-12-30); `0026`–`0027` Airoha AG3335 GNSS power driver + `uart5`/`airoha-gps`/PM8150 clock DT wiring (B-218–B-220, docs/gps.md; on-demand power-off `elish-airoha-gnss 1.0.0-3` releases `cx` to `off-0`, B-225); `0003`/`0004`/`0008`–`0011`/`0031`–`0032` camera (B-224); `0005`–`0007` + `0028`–`0030` + `0033` display/CABC/HDR/60Hz — stock P3 + 500 cd/m² EDID, CTM S3.15 + row-major PCC fix, `hdr_curve=4`/`hdr_use_gc`/`hdr_pcc=0` **HDR accepted on CSOT, GNOME 51.2, `7.3.8-23`, 2026-12-23**, `0033` adds 60 Hz VFP mode + TDDI `Page 0x2A reg 0x23` touch sync (`7.3.8-27`) + `elish-display-color 1.0.0-4` defaults `CABC=ui`; `0012` fastrpc CMA/XPU + reboot fix — 7.3.8-2 passed Debug Mode, two warm reboots (B-205 fixed) and Standard Daily Mode stress on CSOT 2026-12-18, B-208; `0013` SC8551 fast charge + thermal/OCP/suspend safety + SMB5 ICL override, B-209, device-verified on 7.3.8-8; `0014` charge pause/limit controls with 2-point limit hysteresis and suspend hold; `0015` simulated-bypass SMB5 current regulation for charge holds; `0016` BQ27Z561 Current()/AverageCurrent() split for responsive battery current; `0034` idle offline `sc8551_cp_manager` skips 1 Hz dual-gauge polling via `power_supply` notifier + 30 s backoff, B-225; `0035` adds `sc8551_cp_manager` `.shutdown` hook via `sc8551_cpm_quiesce()`, `linux-elish 7.3.8-28` — **device-verified CSOT 2026-12-29**, B-229; `0036` fixes `nt36523_ts` shutdown `event_wq` UAF panic via `shutting_down` + `xchg()`, `linux-elish 7.3.8-29` — **device-verified CSOT 2026-12-29**, B-230; `0037` asserts `ov13b10` reset (`GPIOD_OUT_HIGH`) around regulator enable and retries `identify_module` up to 3x, `linux-elish 7.3.8-30` — **device-verified CSOT 2026-12-29**, B-231); the merged `0001` sets the TDM channel map **and** the CS35L41 component sysclk in a single `for_each_rtd_codec_dais` loop inside `TERTIARY_TDM_RX_0`, with `right_slot=1` (DT `sound-name-prefix` L/R, `rx_mask=0x03`) and `TDM_BCLK_RATE` 12.288 MHz (B-176/B-221) |
| Microphone | ADC1/ADC4 switches, separate MultiMedia2 FE (B-131/B-132); `61-elish-mic-format.conf` forces S16LE for the mic source only |
| TDM | `0001` and UCM are one contract; preserve B-034/B-059 right-channel behaviour; `0002` adds WCD938x capture |
| Wi-Fi | `etc/NetworkManager/conf.d/10-mac-random.conf`: `cloned-mac-address=permanent` (the interface's own serial-derived address) + scan randomisation; `stable-ssid` is retired because it depended on a per-install `secret_key` and never covered connections created in GNOME |
| BT | `elish-bt-mac.timer` / `elish-bt-autoconnect.timer` (`OnBootSec=2s`, D-021 / B-199), `elish-bt-mac`, `elish-bt-autoconnect`, `usr/local/bin/elish-mac-address`; addresses derive from device identity, never hardcoded |
| Logging | `etc/log2ram.conf`, `log2ram.service`, `journald.conf.d/10-log2ram.conf`; check `/var/hdd.log` before lowering `SIZE` |
| Fast charge | kernel drivers from `93-charging-fast.config` + patch `0013` (device-verified on 7.3.8-8, CSOT 2026-12-19): `dual_fuel_gauge` exposes `/sys/class/power_supply/battery`; `sc8551-cp-manager` drives both pumps over TCPM PPS with 50 °C throttle, 55 °C hard cutoff (SMB5 static 1.5 A fallback locked until <50 °C), 80 % topoff/re-arm, PPS current re-assertion, idle-pump restart and suspend/remove pump-off; `qcom_smbx` disables AICL and latches software ICL for SMB5; legacy `elish-fastcharge` script/service removed (B-209). Booting with the charger already connected can leave TCPM non-PD/fixed 5 V until replug — retained platform behavior, not a defect. User pause/50/80/90 % limit: patches `0014`/`0015` + standalone `elish-charge-control` package in the `[elish]` repository: system service `elish-charge-control.service` (`org.elish.ChargeControl`, config `/etc/elish-charge-control.conf`, debugfs `charge_limit`/`charge_paused`/`charge_hold`/`charge_bypass`/`bypass_icl`) + GTK app `elish-charge-control-app` (top-right Apply; Chinese/English UI follows locale; hold uses SMB5 simulated bypass to keep pack current near zero while suspend/gauge failure suspend input; manual suspend holds charging off while a policy is set) + patch `0016` (BQ27Z561 Current() as `battery/current_now`, AverageCurrent() as `battery/current_avg`). Device-verified on 7.3.8-13: natural limit 80 and pause simulated bypass, release/disable/re-enable, 13 s suspend/resume, D-Bus `Bypass`/`BypassIcl`, GNOME 51.2 en/zh window titles (Denial touch Apply on 7.3.8-9) |
| Rotation/DSP | iio-sensor-proxy + `81-libssc-xiaomi-elish.rules`; `libssc 0.4.4-5` adds opt-in `SSC_BATCH_PERIOD_US` / `SSC_NO_WAKEUP`; `elish-autorotate` dynamically globs `card*-DSI-1/dpms`, stops `ssccli` on screen-off or `orientation-lock=true`, and requests `333000` us batching (B-225); `elish-pcie-aspm.conf` sets PCIe ASPM `powersupersave` (B-225; `usb_2` untouched); `hexagonrpcd-sdsp.service` is configuration only — the daemon is built by `build-hexagonrpcd.sh` and injected through the device overlay |

`elish-wifi-setup` reads the SSID interactively and uses `nmcli --ask` for the
PSK; never turn the password into an argument. A per-profile MAC setting
overrides the global default, so driver, scan and association layers are verified
separately. Real MACs, acoustic measurements and charge rates are unverified
unless a dated record says otherwise.

## 7. Verification and delivery evidence

Remote parity (same scripts, same gates — a workflow that diverges is a defect):

```sh
gh workflow run build-full-image.yml -f output_date=$(date -u +%Y%m%d)
gh run list --workflow=build-full-image.yml --limit 1
gh run watch <run-id> --exit-status        # 35-40 min: build-boot, then build-rootfs-and-image
```

Job 1 uploads `elish-flashable-boot-<date>` plus the internal
`elish-boot-stage-<date>`; job 2 uploads `elish-flashable-rootfs-<date>`. Unpack
both delivery artifacts into one date directory, then `sha256sum -c
SHA256SUMS.release`, `sha256sum -c SHA256SUMS`, `zstd -d` the f2fs image and
check its sidecar (it covers the unpacked `.img`, B-173). Flashing is
`scripts/flash-elish.sh` (`boot_b`/`esp`/`linux`, one gated `dtbo_b` erase) and
needs separate authorisation; see README section 2 and
[docs/flash-guide.md](docs/flash-guide.md).

Host side:

```sh
bash tests/run.sh
bash scripts/build-rootfs.sh --help
bash scripts/build-rootfs.sh --resolve-only
git status --porcelain
git diff --stat
```

`tests/run.sh` must print `9 step(s), 0 failed`. Steps (a)–(g) cover boot image
build/verify, flash safety, hygiene, static checks, ESP + initcpio behaviour and
the fail-closed boot payload verifier (`scripts/verify-boot-payload.sh`: ESP
contents vs the release tree and the `boot_b` MANIFEST mapping; both run inside
step (d)), setuid/setgid and archive gates, the Auto Rotate switch and
`elish-autorotate`, and the f2fs first-boot gate, plus a drzee resolver step and the
charge-control service/D-Bus/UI-wiring checks (`tests/test-charge-control.sh`,
94 checks) and local-package source-digest invalidation
(`tests/test-local-pkgs-cache.sh`, 43 checks); GPS host/protocol tests are in `tests/test-gps-airoha.sh`.
`--resolve-only`
touches the rolling package source and builds no image. Always say whether an
output is from this run or historical.

Device side — undergone items are listed in
[docs/device-verification.md](docs/device-verification.md); the following are
retests and fill-ins, run on the device console once approved and reachable:

```sh
systemctl status gdm elish-pacman-keyring NetworkManager wlp-mac --no-pager
journalctl -b -u gdm -u elish-pacman-keyring --no-pager
loginctl list-sessions
systemctl is-enabled fstrim.timer
findmnt /var/log
findmnt /boot
bootctl status
systemctl status log2ram elish-bt-mac.timer elish-bt-mac --no-pager
systemctl status elish-charge-control --no-pager
elish-charge-control --status
nmcli device status
ip link show wlp1s0
bluetoothctl list
aplay -l
arecord -l
```

Expect GDM active and a real Wayland graphical session; keyring success in the
journal plus the marker (a successful oneshot may be inactive); `fstrim.timer`
masked; `/var/log` on tmpfs; `/boot` mounted from `PARTLABEL=esp`; `bootctl`
showing the `linux-elish` entries. In the GNOME session run `wpctl status`,
`gsettings get org.gnome.desktop.a11y.applications screen-keyboard-enabled`, and
test touch OSK, recording/playback and rotation by hand. Save before/after
screenshots for device UI changes with the same scene, viewport and theme; if no
device photo exists, say so instead of substituting a config diff.

## 8. Lessons from `main` that still apply

- `dtbo_b` must be erased but must stay gated; boot-panel DTB, modules and
  initramfs firmware must match.
- Keep `fstrim.timer` masked; a historical `D`-state trim could block reboots.
  Suspend/resume is device-verified; re-test after any power-policy change.
- BT with a zero BD_ADDR: `hci0` is not a BlueZ controller. Check the mgmt index
  and the derived address; separate hidp, L2CAP and peripheral state instead of
  blaming an error string.
- Dual battery: read every `type=Battery` and sum; the PM8150B value excludes the
  charge pump. Boot-with-charger may leave TCPM non-PD until replug (not a
  defect). The `dual_fuel_gauge` `battery` node already sums both packs and
  reports the higher pack temperature; never claim fast charge from a
  `current_max` write.
- UCM and the kernel are an audio contract; generic desktop settings can override
  gain, FE and S16LE. Historical acoustic results do not carry over to a new image.
- A bare `local/` entry in `.git/info/exclude` hides `usr/local` at any depth; it
  must be anchored as `/local/`. When a file is missing from `git status`, check
  `git check-ignore -v` and `git ls-files`.
- A remote may run fish and the account name may change; verify the live shell
  instead of assuming. Automation should feed scripts through `ssh … bash -s` so
  fish never parses Bash syntax.
- Services must call `/usr/local/bin` tools by absolute path. After syncing,
  verify hash, mode, mtime and the running version; `a && b && c` can abort
  before `install` ever runs.
- Never close the only remote Wi-Fi/BT path; the GNOME network menu can drop SSH
  just as well. Prepare a fallback or on-site recovery, and do not reuse old input
  coordinates.
- `qbootctl` slot 0 = `a` = Android, 1 = `b` = Linux. Use the `linux-msm` GitHub
  mirror when GitLab downloads fail. Slot switching and reboots need separate
  authorisation.
- The default `elish` account has passwordless sudo and a public default
  password: change it on first boot. Do not carry old polkit/session failures
  over as conclusions about the new desktop.

### Packaging, kernel-baseline and CI traps (2026-12-19)

- `elish-charge-control` is a standalone default local package in the `[elish]`
  repository, not a copy from `configs/rootfs`. Its six payload files keep the
  old paths (`/usr/local/bin`, `/etc/systemd/system`, `/etc/dbus-1/system.d`,
  `/usr/share/applications`, `/etc/elish-charge-control.conf` with `backup=`);
  `configs/rootfs` must not duplicate them. Use `arch=('aarch64')` so workflow
  asset names (`-aarch64.pkg.tar.zst`) and publication checks match.
- Local packages copy and checksum every file under `packages/local/<name>`
  except `.opt-in` (PKGBUILD, patches and payload), so editing the service,
  app, unit, config or desktop entry invalidates `.build/local-pkgs`. Keep the
  default list/count in lockstep across `build-local-pkgs.sh`, the
  `build-rootfs.sh` inventory, `.github/workflows/publish-pacman.yml` (21
  packages, path maps, reuse and verification), `build-full-image.yml`, tests
  and docs.
- Clean-chroot namcap needs explicit `glib2` in `elish-charge-control`
  `depends` for `gi.repository.GLib`/`Gio`; a local host with `python-gobject`
  can report it implicitly satisfied and hide the `E:`. Keep
  `depends=('python' 'python-gobject' 'glib2' 'gtk4' 'libadwaita')`;
  `tests/test-charge-control.sh` asserts the dependency.
- `libfprint` strips `-flto=auto` in `build()` because its hardware-free TA
  tests use `ld --wrap`; GCC LTO internalizes those wrapped calls before the
  linker can intercept them. Other local packages keep the shared profile's
  LTO flag.
- `pipewire-pulse` rewrites its two rebuilt module RUNPATHs to the stock
  `/usr/lib/pipewire-0.3` with `patchelf` (keep `patchelf` in `makedepends`, the
  chroot package lists and docs): copying Meson build outputs without
  `meson install` leaves the padded build-tree RUNPATH (`:XX`). The
  split-package `/usr/bin/pipewire-pulse -> pipewire` symlink is the only
  namcap allowlist entry for that package.
- Uncommon SPDX licenses (`BSD-2-Clause`, `MIT`) need a shipped
  `/usr/share/licenses/<pkg>/LICENSE`; otherwise namcap raises `E:` despite
  valid metadata.
- PyGObject portability: use `GLib.unix_signal_add`, not
  `GLibUnix.signal_add`. Ubuntu 24.04 lacks the latter on `GLibUnix`, so the
  service raised `AttributeError` and the D-Bus checks failed there; the
  charge-control backend and tests use the portable API. The separate
  `configs/rootfs/usr/local/bin/elish-powerprofiles` still contains
  `GLibUnix.signal_add` used to ship in `configs/rootfs/usr/local/bin/elish-powerprofiles`;
  it is now migrated to `GLib.unix_signal_add` and packaged in
  `elish-system-tweaks` (`1.0.0-4`) so `update.sh` delivers it to existing devices.
- Local `libfprint` fpcqsee carries `0005-fpcqsee-wait-hardening.patch` (capture-loop and lift-wait fixes, B-212), `0006-fpcqsee-always-on.patch` (`temp_hot_seconds = -1`, matching upstream FPC/Goodix drivers, B-213) and a retrying `fpcqsee-fprintd` loader wrapper (B-214), plus `0007-fpcqsee-factory-set-gid.patch` (`libfprint 1.94.100-19`, FPC factory group-id `route 11 cmd 10` fix; keeps the original `.tar` source pin and `-flto` removal). `tests/run.sh` guards the wrapper/checksums; keep the wrapper checksum and PKGBUILD `sha256sums` in sync when editing them.
- Kernel patches must be verified on a freshly extracted pinned
  `elish-7.3.8` tarball, not only `.build/kbuild/src`: patch `0013` duplicated
  the baseline `CHARGING_ENABLE_CMD` ordering hunks, so 2/6 hunks failed on
  pristine CI source. `0013` now leaves baseline ordering untouched and
  `tests/run.sh` rejects `CHARGING_ENABLE_CMD` in it; the then-16-patch
  series applied with `--fuzz=0` (patchset
  `269768cff644b3c21c91ca96097ae8adb34460cd5cc172d2f6b19020dbd3aab6`).
  The current 27-patch series (with B-221 `0001` right_slot=1/DT-prefix fix and `0019` INT_BOOST hunk) was re-verified on a fresh 7.3.8 extraction on 2026-12-21 (`--fuzz=0`, patchset `69dba24b8293b29d0f021543f43bc6a9d2daf7b430f3584f867d724814f1aa11`); checkpatch is 28
  findings, 28 baselined, 0 new, 0 stale; dt-binding check passes and dtbs_check is 80 findings, 80 baselined (0 new, 0 stale); Image sha256 `3174a99b4f5aa27912df38ed0bd5be7a59e07f2ee4b73082014c4292c96814dc`.
- `configs/kernel/dtbs-check-baseline.txt` stores exact DTS byte warnings.
  Patch `0013` changed `max-temp-decidegrees` 480 -> 500
  (`b'\x00\x00\x01\xe0'` -> `b'\x00\x00\x01\xf4'`) in the panel DTBs.
  The 2026-12-20 four-DTB run with a local `dtschema` install passed
  `--dt-binding-check` (only touched YAML via `DT_SCHEMA_FILES`) and
  `--dtbs-check` with 80 findings all baselined (20 per DTB), 0 new, 0 stale.
  Refresh the baseline with any DTS or DTB-set change and rely on CI
  `--dtbs-check` when `python-dtschema` is absent locally.

### Remote push and Actions failure traps (2026-12-21)

The 2026-12-21 push that published opt-in `elish-speaker-dsp` plus the B-221
speaker fix exposed two remote-only failures. Both were fixed and the final
commit `7414e32` passed all three workflows: `ci` run `50750687672`,
`publish-pacman` run `50750687746` (signed `REPO-INFO` `generated_utc=20261221`,
`signed=yes`, 15 package entries including
`elish-speaker-dsp-0.1.0-1-aarch64.pkg.tar.zst` and
`linux-elish-7.3.8-19-aarch64.pkg.tar.zst`) and `build-full-image` run
`50750723776` (both jobs; artifacts `elish-flashable-boot-20261221`,
`elish-flashable-rootfs-20261221`, `elish-boot-stage-20261221`).

- **Rolling drzee `systemd` vs bootstrap `systemd-sysvcompat` pin (B-222).**
  After the first push, `publish-pacman` and `build-full-image` job 2 failed
  in the chroot setup with
  `installing systemd (262.3-1) breaks dependency 'systemd=262.2' required by systemd-sysvcompat`.
  The drzee bootstrap carried `systemd-262.2-1` / `systemd-sysvcompat-262.2-1`
  while the rolling `core.db` had moved to `262.3-1`; the workflow package lists
  named `systemd` but not `systemd-sysvcompat`. `scripts/make-aarch64-chroot.sh`
  now appends `systemd-sysvcompat` whenever `systemd` is requested so pacman
  upgrades both in one transaction. If a fresh CI chroot fails on a split
  package version pin, treat it as rolling-repo drift, reproduce with
  `sudo bash scripts/chroot-dev.sh .build/aarch64-chroot -- pacman -Sy --print --noconfirm --needed systemd`
  versus adding `systemd-sysvcompat`, and fix the shared chroot script rather
  than pinning stale packages or skipping the step.
- **Hardcoded `[elish]` repository package count (B-223).** After the chroot
  fix, `publish-pacman` built and signed everything but failed in
  `Verify signed repository tree` with
  `expected 14 packages in .../.build/pacman-repo/aarch64, found 15`.
  Adding `elish-speaker-dsp` to `LOCAL_PKGS`/`ALL_PKGS`, path maps, reuse lists
  and build/stage lists left `[ "${#repo_pkgs[@]}" -eq 14 ]` and the literal
  assertion in `tests/test-charge-control.sh` at 14. When adding or removing
  any package published in `[elish]` (including `.opt-in` packages such as
  `elish-speaker-dsp` that are excluded from the default rootfs), update the
  package count and lists in lockstep across
  `.github/workflows/publish-pacman.yml` (`LOCAL_PKGS`, `ALL_PKGS`, path maps,
  `verify_and_reuse`, `build-local-pkgs.sh` arguments, staging names,
  `Verify signed repository tree` count/error and header comment),
  `tests/test-charge-control.sh`, `docs/pacman-repo.md`, `docs/rebuild.md`,
  `docs/decisions.md` and this file. Before pushing, grep for stale counts
  (`eq 14`, `fourteen`, `thirteen`, `13 packages`) and run the host tests.
- **Workflow trigger and rerun rules.** `ci` runs on every push to `main`;
  `publish-pacman` runs on path-filtered pushes (global build files such as
  `scripts/make-aarch64-chroot.sh` and `.github/workflows/publish-pacman.yml`
  force all groups to rebuild) and on `workflow_dispatch`; `build-full-image`
  only runs on `workflow_dispatch` or `v*` tags, so after pushing a fix it must
  be dispatched explicitly
  (`gh workflow run build-full-image.yml -f output_date=$(date -u +%Y%m%d) -f jobs=4`).
  A green `ci` run does not prove the publish or image workflows passed; check
  all three. `publish-pacman` uses `concurrency: publish-pacman` with
  `cancel-in-progress: false`, so do not cancel an in-progress publish. Any new
  commit invalidates `reuse_boot_run_id` from an earlier run because
  `build-full-image` checks `boot-stage.commit` against `HEAD`; dispatch a
  fresh full run after a fix commit. Before reporting success, inspect the
  `pacman-latest` release assets and `REPO-INFO` package entries and confirm
  the expected `build-full-image` artifacts exist.

### Pre-push gates, split packages and CI monitoring rules (2026-12-23)

The 2026-12-23 push (`ff6ddaa` -> `be7c43a`, final green runs: `ci`
`51414073778`, `build-full-image` `51405275059`, `publish-pacman`
`51414073773` with 21 signed packages in `pacman-latest`) exposed both
skipped existing checks and missing general rules:

- **Run all local CI-parity gates before pushing.** Whenever kernel patches,
  DTS files or local packages change, run every applicable host gate before
  pushing instead of waiting for Actions:
  1. `scripts/check-kernel-quality.sh --checkpatch --tree <src>` after adding
     or editing any kernel patch (every patch must carry a `---` separator and
     wrapped commit lines <= 75 chars).
  2. Refresh `configs/kernel/dtbs-check-baseline.txt` on any DTS change
     (new nodes also shift downstream phandle byte values).
  3. Run `scripts/check-package-quality.sh --require-namcap` inside the full
     build chroot across **all** newly added or modified packages (including
     `linux-elish-headers` whenever chroot build dependencies change, because
     newly installed chroot packages such as `python-ply` make `namcap` resolve
     additional imports in exported Kbuild scripts).
- **Split local packages (`pkgname=(...)`) are tracked per `pkgname`, not per
  directory.** Any directory under `packages/local/<dir>` that builds multiple
  packages (e.g. `libcamera` + `libcamera-ipa`) must emit a `.source-<pkgname>`
  provenance record for every non-debug output, be enumerated via
  `local_pkg_names` in `check-local-pkgs-cache.sh` and `build-rootfs.sh`, and
  match exact `%NAME%` in `/var/lib/pacman/local/*/desc` when replacing old
  entries (never prefix-glob `<name>-*`, which collides with `<name>-ipa-*`).
- **Avoid unstable upstream dynamic archive URLs.** When an upstream forge CDN
  serves non-deterministic or mis-compressed `/-/archive/` tarballs (as
  `gitlab.freedesktop.org` did for `iio-sensor-proxy` and `wireplumber`), do
  not chase drifting tarball hashes: fetch via shallow `git clone --depth 1`,
  assert the exact commit SHA, and generate a deterministic
  `git archive --format=tar`; audit sibling packages from the same host in the
  same pass.
- **Eliminate async races in host tests.** Any test that triggers an async
  reload or signal handler (e.g. `SIGHUP` in `tests/test-charge-control.sh`)
  must poll until **every** expected output field reflects the new state, not
  only the first file written.
- **Monitor Actions with live watches, not fixed timers.** Always watch running
  workflows with background `gh run watch <id> --exit-status` so failures wake
  immediately; never use fixed `sleep` or long periodic timers. If an older
  in-progress run on a superseded commit is guaranteed to fail a known gate and
  blocks a concurrency queue (`publish-pacman`), cancel that superseded run
  immediately after pushing the fix.

## 9. Documentation, verification discipline and commits

Body text is English. `SChinese-README.md` is the sole Chinese mirror of
`English-README.md`; `README.md` is a relative symlink to `English-README.md`.
`docs/` holds topic and historical material, `AGENTS.md` is this manual, and
`bug.md` is the single defect ledger. Keep headings at three levels or fewer.
State where a command runs, its prerequisites and the expected result; mark
anything not executed as pending verification.

Two rules are mandatory for every change:

1. **Local verification before commit.** Every new feature or behavioural change
   must pass the host regression suite and a local build — and a real-device check
   where the change affects boot, display, audio, input, power or networking —
   before it is committed.
2. **Local and GitHub Actions parity.** Every commit must be verified to behave
   identically for a local direct build and for the GitHub Actions workflows:
   same scripts, same configs, same package lists, same verification gates. A
   workflow that diverges from the local command sequence is a defect.

Delivery checklist: scope of changed files, Markdown fences and links, no
secrets or real addresses, `--help` text matching the implementation, artefact
names, and explicit "not verified on device" markers. Documentation tasks must
not modify configuration, `bug.md` or the device. A task's commit authorisation
and write boundary take precedence over the general staged-commit convention.
