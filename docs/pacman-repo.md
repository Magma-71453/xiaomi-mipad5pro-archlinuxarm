# Self-hosted pacman repository

This document describes the signed `[elish]` pacman repository published by
`.github/workflows/publish-pacman.yml` to the moving GitHub Release tag
`pacman-latest`. The repository is built from ordinary pacman packages with
`repo-add`, signed with the elish repository GPG key, verified fail-closed before
publication, and consumed by the image through a local key at
`/etc/pacman.d/elish-repo.key`. No key or passphrase is committed here.

## Published packages

The repository publishes twenty-three packages:

| Package | Source | Notes |
|---|---|---|
| `linux-elish` | `packages/local/linux-elish` | `7.3.8-30` kernel (`0001`–`0037`, incl. `sc8551_cp_manager` `.shutdown` hook, B-229, `nt36523_ts` shutdown `event_wq` UAF fix, B-230, and `ov13b10` power-on reset/retry fix, B-231 — all **device-verified CSOT 2026-12-29**; `7.3.8-30` local, pending CI publish), modules, DTBs, EFI-stub `vmlinuz`; owns `/boot/vmlinuz-linux-elish` through the boot-kernel hook (B-195) |
| `linux-elish-headers` | `packages/local/linux-elish` | `7.3.8-30` aarch64 headers and Kbuild helpers |
| `libssc` | `packages/local/libssc` | Qualcomm sensor library with error-propagation fix |
| `iio-sensor-proxy` | `packages/local/iio-sensor-proxy` | sensor daemon with claim-race fix |
| `libgtop` | `packages/local/libgtop` | arm64 CPU model name fix for the GNOME About page |
| `elish-charge-control` | `packages/local/elish-charge-control` | `1.0.0-2` charging pause/limit service and GTK4 app, config, systemd unit, D-Bus policy and desktop entry; keeps the original runtime paths and depends explicitly on `glib2` |
| `qsee-supplicant` | `packages/local/qsee-supplicant` | `0.1.1-1` QSEE trusted-application loader and listener supplicant with RPMB/Gatekeeper support for the FPC TA |
| `libfprint` | `packages/local/libfprint` | `1.94.100-19` local rebuild replacing the drzee `libfprint`; Goodix GF3626 and elish FPC QSEE backends, local `0005` wait/capture, `0006` always-on thermal and `0007` factory-set-gid fixes plus retrying fprintd wrapper (B-212–B-214), provides `libfprint-2.so=2-64`, fprintd wrapper and device-policy drop-ins |
| `elish-speaker-compressor` | `packages/local/elish-speaker-compressor` | `0.1.0-1` LADSPA compressor/limiter and WirePlumber speaker-sink filter rule |
| `elish-speaker-dsp` | `packages/local/elish-speaker-dsp` | `0.1.0-1` opt-in Audio X speaker DSP LADSPA plugin, live CLI and GTK4/Libadwaita app (`Speaker DSP` / `扬声器音效`); conflicts with and provides `elish-speaker-compressor` (no `replaces`), carries `.opt-in` so default images stay on the compressor |
| `pipewire-pulse` | `packages/local/pipewire-pulse` | `1:1.6.12-4` pulse protocol/tunnel modules with the piecewise quadratic volume mapping |
| `wireplumber` | `packages/local/wireplumber` | `0.5.21-3` mixer-api module with the piecewise quadratic volume mapping |
| `libpulse` | `packages/local/libpulse` | `17.0+r134+g77d25a1e6-5` client library with the piecewise quadratic volume mapping |
| `elish-airoha-gnss` | `packages/local/elish-airoha-gnss` | `1.0.0-3` Airoha AG3335 GNSS power/firmware helper, firmware images, GeoClue drop-in and NMEA service; installs `/usr/bin/elish-airoha-gnss`, `/usr/lib/firmware/airoha/`, `/etc/geoclue/conf.d/50-airoha-gps.conf`, systemd unit plus auto-provision pre-start, sleep hook, on-demand idle power-off and install enable hook |
| `elish-display-color` | `packages/local/elish-display-color` | `1.0.0-5` stock HyperOS 1 display color calibration, ICC/LUT profiles, `elish-hdr` wrapper, CLI and GTK4 GUI |
| `libcamera` | `packages/local/libcamera` | `0.7.2-11` local split rebuild with OV13B10/OV8856 helpers, GPU SoftISP + 17×13 EEPROM LSC, silent anti-shake Contrast-AF and `0006`/`0007` Top-K fast contrast-AF patches, `configuration.yaml`, tuning YAMLs and `82-elish-camera-hw.rules` |
| `libcamera-ipa` | `packages/local/libcamera` | `0.7.2-11` signed IPA companion package for `libcamera` |
| `elish-camera-bridge` | `packages/local/elish-camera-bridge` | `1.0.0-4` on-demand auto-rotating PipeWire/libcamera → `v4l2loopback` bridge with serialized camera switching and `EBUSY` retry recovery (B-226; device-verified CSOT 2026-12-29), plus `v4l2loopback` load/modprobe/WirePlumber hide configs |
| `elish-camera` | `packages/local/elish-camera` | `1.0.0-3` GTK4/Libadwaita + native `libcamera` 13 MP/8 MP touch camera app with EXIF and flash, plus `elish-cam-vid` destructor fix and `elish-camera-af.json` |
| `elish-system-tweaks` | `packages/local/elish-system-tweaks` | `1.0.0-3` `elish-autorotate` service/script (DPMS + SLPI batching + lock-stop), `elish-pcie-aspm.conf` (`powersupersave`), BLE low-latency defaults, and zero-conflict `/usr/local/share/glycin-loaders/2+/conf.d/glycin-jxl.conf` `glycin-jxl` CPU 0 / `nice -n 10` guard (B-228; device-verified CSOT 2026-12-29) |
| `gnome-control-center` | `packages/local/gnome-control-center` | `51.2.1-7` default local Settings rebuild (Wi-Fi hotspot/USB-net/SMB toggles + credential edit, `ap0` filter, Power charge-control group, hidden Printers & standalone charge icon, quick-tiles/USB-notify and fingerprint/password panels, `malcontent` backend dependency) plus `elish-set-password` and sudoers |
| `gnome-keybindings` | `packages/local/gnome-control-center` | `51.2.1-7` keybindings sub-package built from the same local `gnome-control-center` source |
| `mesa-turnip-git` | `packages/local/mesa-turnip-git` | opt-in Turnip snapshot; `provides=('vulkan-freedreno')`, `conflicts=('vulkan-freedreno')` ([gpu-turnip.md](gpu-turnip.md)) |

`mesa-turnip-git` carries `.opt-in`: the default image still ships the
repository `vulkan-freedreno` package, while the published repository contains
`mesa-turnip-git` for devices that explicitly switch to Turnip.

GitHub Releases and Actions artifacts reject or rewrite `:` in asset names. A pacman epoch puts `:` into makepkg's archive
filename (for example `pipewire-pulse-1:1.6.12-4-aarch64.pkg.tar.zst`).
`publish-pacman-repo.sh` publishes such packages with `:` replaced by `.`
(`pipewire-pulse-1.1.6.12-4-aarch64.pkg.tar.zst`); `.PKGINFO` and
`elish.db.tar.gz` keep the epoch version `1:1.6.12-4` and pacman
installs the normalized filename (B-216).

### Local-package packaging rules

- `scripts/build-local-pkgs.sh` copies every file under a package directory
  except `.opt-in` into the aarch64 chroot, not only `PKGBUILD` and patches.
  `scripts/lib/local-pkg-digest.sh` hashes the same non-`.opt-in` set into
  `.build/local-pkgs/.source-<name>`, so editing a service, app, config, unit
  or desktop entry invalidates the cached package.
- A package in `[elish]` must use `arch=('aarch64')` so its asset name
  (`-aarch64.pkg.tar.zst`) matches workflow globs and publication checks. Keep
  the default local list (17 package directories: `libssc`, `iio-sensor-proxy`, `libgtop`,
  `elish-charge-control`, `qsee-supplicant`, `libfprint`,
  `elish-speaker-compressor`, `pipewire-pulse`, `wireplumber`, `libpulse`,
  `elish-airoha-gnss`, `elish-display-color`, `libcamera`,
  `elish-camera-bridge`, `elish-camera`, `elish-system-tweaks`, `gnome-control-center`),
  the rootfs inventory in `scripts/build-rootfs.sh`,
  `.github/workflows/publish-pacman.yml` (`LOCAL_PKGS`/`ALL_PKGS`, path maps,
  reuse lists and the twenty-three-package database check),
  `.github/workflows/build-full-image.yml`, tests and docs in sync when adding
  or removing a package.
- `elish-charge-control` deliberately keeps its former overlay paths
  (`/usr/local/bin`, `/etc/systemd/system`, `/etc/dbus-1/system.d`,
  `/usr/share/applications`, `/etc/elish-charge-control.conf`), so namcap
  reports non-standard-path warnings; warnings are allowed, `E:` lines are
  not. Keep `depends=('python' 'python-gobject' 'glib2' 'gtk4' 'libadwaita')`:
  in a clean CI chroot `namcap -i` reports the GLib/Gio imports as an `E:`
  without explicit `glib2`, even when `python-gobject` is listed and a local
  host has it installed. The backend uses `GLib.unix_signal_add`, not
  `GLibUnix.signal_add`, which Ubuntu 24.04's PyGObject lacks.

## Repository layout

`scripts/publish-pacman-repo.sh` writes a static HTTPS-servable tree under
`<out>/aarch64/`:

| Path | Meaning |
|---|---|
| `elish.db.tar.gz` | package database (real file) |
| `elish.files.tar.gz` | file-list database (real file) |
| `elish.db`, `elish.files` | symlinks to the real databases, created by `repo-add` |
| `*.pkg.tar.zst` | the twenty-three published packages |
| `*.pkg.tar.zst.sig` | detached package signatures (signed or verified during publish) |
| `elish.db.tar.gz.sig`, `elish.files.tar.gz.sig` | database signatures from `repo-add -s` |
| `elish.db.sig`, `elish.files.sig` | symlinks to the real database signatures when signed |
| `REPO-INFO` | audit record: repo name, UTC date, packages, signature sha256s and signing state |

Example invocation with mandatory fail-closed signing:

```bash
bash scripts/publish-pacman-repo.sh \
  --pkgdir .build/pacman-stage \
  --out .build/pacman-repo \
  --repo elish \
  --sign-key <40-hex-fingerprint> \
  --require-signed
```

`--require-signed` rejects a run without `--sign-key` (exit non-zero). When
`--sign-key` is given, each package in `--pkgdir` is either signed (using
`--pinentry-mode loopback` with the passphrase file when supplied) or, if a
pre-signed package `.sig` was reused from `pacman-latest`, verified against the
package; a missing or invalid signature
fails closed. The databases are signed with `repo-add -s -k <fingerprint>`, and
every package, database and files signature is verified with `gpg --batch
--verify` before the script succeeds. For a passphrase-protected key, pass
`--gpg-passphrase-file <file>`; never put a passphrase on the command line.
Without `--require-signed`, omitting `--sign-key` produces an unsigned local
test tree with `signed=no` in `REPO-INFO` and a warning.

`REPO-INFO` is plain `key=value` text, for example:

```text
repo=elish
generated_utc=20261220
signed=yes
sign_key=<40-hex-fingerprint>
package=<sha256> linux-elish-7.3.8-15-aarch64.pkg.tar.zst
package=<sha256> linux-elish-headers-7.3.8-15-aarch64.pkg.tar.zst
package=<sha256> libssc-0.4.4-4-aarch64.pkg.tar.zst
package=<sha256> iio-sensor-proxy-3.9-3-aarch64.pkg.tar.zst
package=<sha256> libgtop-2.41.4-2-aarch64.pkg.tar.zst
package=<sha256> elish-charge-control-1.0.0-2-aarch64.pkg.tar.zst
package=<sha256> qsee-supplicant-0.1.1-1-aarch64.pkg.tar.zst
package=<sha256> libfprint-1.94.100-18-aarch64.pkg.tar.zst
package=<sha256> elish-speaker-compressor-0.1.0-1-aarch64.pkg.tar.zst
package=<sha256> pipewire-pulse-1.1.6.12-4-aarch64.pkg.tar.zst
package=<sha256> wireplumber-0.5.21-3-aarch64.pkg.tar.zst
package=<sha256> libpulse-17.0+r134+g77d25a1e6-5-aarch64.pkg.tar.zst
package=<sha256> mesa-turnip-git-27.0.0devel.42859b98-1-aarch64.pkg.tar.zst
package_sig=<sha256> linux-elish-7.3.8-15-aarch64.pkg.tar.zst.sig
package_sig=<sha256> linux-elish-headers-7.3.8-15-aarch64.pkg.tar.zst.sig
package_sig=<sha256> libssc-0.4.4-4-aarch64.pkg.tar.zst.sig
package_sig=<sha256> iio-sensor-proxy-3.9-3-aarch64.pkg.tar.zst.sig
package_sig=<sha256> libgtop-2.41.4-2-aarch64.pkg.tar.zst.sig
package_sig=<sha256> elish-charge-control-1.0.0-2-aarch64.pkg.tar.zst.sig
package_sig=<sha256> qsee-supplicant-0.1.1-1-aarch64.pkg.tar.zst.sig
package_sig=<sha256> libfprint-1.94.100-18-aarch64.pkg.tar.zst.sig
package_sig=<sha256> elish-speaker-compressor-0.1.0-1-aarch64.pkg.tar.zst.sig
package_sig=<sha256> pipewire-pulse-1.1.6.12-4-aarch64.pkg.tar.zst.sig
package_sig=<sha256> wireplumber-0.5.21-3-aarch64.pkg.tar.zst.sig
package_sig=<sha256> libpulse-17.0+r134+g77d25a1e6-5-aarch64.pkg.tar.zst.sig
package_sig=<sha256> mesa-turnip-git-27.0.0devel.42859b98-1-aarch64.pkg.tar.zst.sig
```

Database filenames never carry a date. Clients use one fixed `Server` URL, and
the moving release tag `pacman-latest` replaces the assets on every publish; the
publish date lives in `REPO-INFO` and the release record instead. This keeps the
client configuration stable and avoids a growing set of dated database names
that pacman would never request. The trade-off is that the moving tag has no
implicit history: keep the rollback artifact described below.

## Client entry and Server URL

The build injects the `[elish]` section into the assembled image's
`/etc/pacman.conf` immediately **before `[core]`**, so packages from the local
repository resolve before the upstream `[core]`, `[extra]` and `[forge]`
databases:

```ini
[elish]
SigLevel = Required DatabaseOptional
Server = https://github.com/<owner>/<repo>/releases/download/pacman-latest
```

`ELISH_PKG_REPO_SERVER` supplies an exact flat `Server` URL (for example the
GitHub Release download URL above, with no `/aarch64` component).
`ELISH_PKG_REPO_URL` remains supported for a tree served under a base path: the
script appends `/aarch64` to produce `<base>/aarch64`. The publish workflow uses
the flat Release layout, where pacman appends `/elish.db` and the other asset
names directly to the Release download URL.

`ELISH_ENABLE_REPO` controls injection (default `auto`):

- `ELISH_ENABLE_REPO=0` leaves the image's `pacman.conf` untouched: no `[elish]`
  section is inserted and the `IgnorePkg` line below is not removed.
- `ELISH_ENABLE_REPO=1` forces `[elish]` injection; with no explicit server
  variable it uses the default flat Release server.
- `auto` enables `[elish]` when `ELISH_PKG_REPO_SERVER` or `ELISH_PKG_REPO_URL` is
  set, or, with neither set, when `/etc/pacman.d/elish-repo.key` is staged in the
  tree. Builds without the public key or an explicit URL stay drzee-only and
  cannot fail on an unreachable or untrusted repository.
- When `[elish]` is enabled, the builder removes only the local-package line
  `IgnorePkg = libssc iio-sensor-proxy libgtop libfprint pipewire-pulse wireplumber libpulse` from the built image's
  `pacman.conf`, so updates can come from `[elish]`. The static
  `configs/rootfs/etc/pacman.conf` is untouched, and the kernel guards
  (`IgnorePkg = linux ...`, `IgnorePkg = linux-mainline ...`) and all `NoExtract`
  entries stay intact.

A static host serving `<out>/` at `https://<host>/elish-pacman/` can still be
used with `ELISH_PKG_REPO_URL=https://<host>/elish-pacman`, producing
`Server = https://<host>/elish-pacman/aarch64`.

## Signing and trust chain

### Keys on the client

`/etc/pacman.d/elish-repo.key` is the public key of the repository. The keyring
script generated by `scripts/build-rootfs.sh`
(`/usr/local/libexec/elish-init-pacman-keyring`) adds and locally signs it in
two extra steps, only when the key file exists:

```text
pacman-key --add /etc/pacman.d/elish-repo.key
pacman-key --lsign-key <fingerprint>
```

`install_keyring_setup()` auto-detects the 40-hex fingerprint from the staged
public key when `ELISH_REPO_KEY_FPR` is unset (using
`gpg --show-keys --with-colons`); an explicit `ELISH_REPO_KEY_FPR` overrides the
auto-detection and must be a 40-hex fingerprint. If no key file is staged, the
step is skipped and the script prints why.

### Signing during publish

`.github/workflows/publish-pacman.yml` requires three repository secrets:

| Secret | Required | Purpose |
|---|---|---|
| `ELISH_GPG_PRIVATE_KEY` | yes | ASCII-armored private signing key; imported into an ephemeral `GNUPGHOME="$RUNNER_TEMP/elish-gnupg"` (mode 700) |
| `ELISH_GPG_KEY_FPR` | yes | 40-hex fingerprint; preflight asserts the imported secret key matches it and, when present, that `configs/rootfs/etc/pacman.d/elish-repo.key` matches it too |
| `ELISH_GPG_PASSPHRASE` | no | optional passphrase; written with mode 600 to `$RUNNER_TEMP/gpg-passphrase` and passed only as `--gpg-passphrase-file` (never on argv, never echoed) |

The preflight is fail-closed and runs immediately after checkout and parameter
resolution: a missing key, missing fingerprint, malformed fingerprint, failed
import, or mismatched public key stops the run before any build or upload. The
ephemeral `gpg.conf` enables `pinentry-mode loopback`, `gpg-agent.conf` enables
`allow-loopback-pinentry`, and an `if: always()` cleanup step kills the agent
and deletes the GPG home and passphrase file.

`--sign-key <fpr>` runs `repo-add -s -k <fpr>`, producing the signed database
files and their `.sig` files. Package `.pkg.tar.zst.sig` files either come from
the build (detached signature created by `publish-pacman-repo.sh`) or are copied
from the verified reused package and re-verified before publishing. `REPO-INFO`
records `signed=yes`, `sign_key=<fpr>`, one `package=` line per package and one
`package_sig=` line per signature. Unsigned publishing is a local-testing path
only and records `signed=no`.

### Trust-chain trade-off

| Client `SigLevel` | Database signature | Package signature | Use |
|---|---|---|---|
| `Required DatabaseOptional` (image default) | optional | required | production: signed packages plus the locally trusted key |
| `Optional TrustAll` | optional | none checked | local verification only; never ship this on a device |

The trust chain is: repository GPG key -> public key at
`/etc/pacman.d/elish-repo.key` -> `pacman-key --add` -> `pacman-key --lsign-key`
-> pacman verifies the database and packages. With the image default
(`Required DatabaseOptional`) a package without a valid signature is refused;
the unsigned local default is therefore only suitable for local verification
with the relaxed `Optional TrustAll` setting. The repository key is created
outside this repository (for example in a protected CI secret) and its public
half is staged as `configs/rootfs/etc/pacman.d/elish-repo.key`; no key is
created or committed here.

## Client configuration

### Recommended update command

On an existing `xiaomi-elish` tablet, run:

```bash
curl -fsSL https://raw.githubusercontent.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/main/update.sh | bash
```

`update.sh` checks that `/boot` is mounted, asks interactively whether to overwrite existing migrated elish config files (and sync `[elish]` plus the repository key in `/etc/pacman.conf` while removing obsolete `ov13b10.yaml`/`ov8856.yaml` `NoExtract` entries and the local `IgnorePkg` line), passes targeted `--overwrite` flags only when approved, preserves opt-in choices (`elish-speaker-dsp` / `mesa-turnip-git`), and runs `pacman -Syu --needed`.

### Manual configuration

Add the repository on the device or a root host before `[core]`:

```ini
# /etc/pacman.conf
[elish]
SigLevel = Required DatabaseOptional
Server = https://github.com/<owner>/<repo>/releases/download/pacman-latest
```

For a local unsigned test repository, point at a local path and relax the
signature policy only for that test:

```ini
[elish]
SigLevel = Optional TrustAll
Server = file:///path/to/.build/pacman-repo/aarch64
```

Then import and locally sign the repository key and refresh the databases
(these commands need root; the unprivileged local verification of this change
does not run them):

```bash
sudo cp elish-repo.key /etc/pacman.d/elish-repo.key
sudo pacman-key --add /etc/pacman.d/elish-repo.key
sudo pacman-key --lsign-key <fingerprint>
sudo pacman -Sy
pacman -Si linux-elish libssc iio-sensor-proxy libgtop elish-charge-control \
  qsee-supplicant libfprint elish-speaker-compressor pipewire-pulse wireplumber libpulse \
  elish-airoha-gnss
sudo pacman -S linux-elish linux-elish-headers libssc iio-sensor-proxy libgtop \
  elish-charge-control qsee-supplicant libfprint elish-speaker-compressor \
  pipewire-pulse wireplumber libpulse elish-airoha-gnss
# opt-in Turnip snapshot (replaces the repository vulkan-freedreno package):
sudo pacman -S mesa-turnip-git
```

## Publishing

Local pre-publication check (offline GPG test in `tests/test-pacman-repo.sh`
covers the fail-closed signing paths):

```bash
bash scripts/check-package-quality.sh --pkg <pkg> --pkg <headers-pkg> --require-namcap
bash scripts/publish-pacman-repo.sh --pkgdir <dir> --out .build/pacman-repo \
  --repo elish --sign-key <fpr> --require-signed
bsdtar -tf .build/pacman-repo/aarch64/elish.db.tar.gz | grep 'linux-elish'
cat .build/pacman-repo/aarch64/REPO-INFO
```

`scripts/check-package-quality.sh` accepts `--allow-missing-namcap` where
namcap is unavailable; the GitHub workflow prepares the aarch64 chroot with
`namcap` and requires it (`--require-namcap`) for the kernel and local packages.

`.github/workflows/publish-pacman.yml` triggers:

1. `push` on `main` when a path under `configs/kernel/**`, `configs/makepkg/**`,
   `packages/local/**`, the listed build/quality/publish scripts (including the
   transitive `scripts/check-kernel-headers.sh`, `scripts/chroot-dev.sh`,
   `scripts/build-rootfs.sh` and `scripts/lib/elf-arch.sh`) or
   `.github/workflows/publish-pacman.yml` changes; and
2. `workflow_dispatch` with `scope` (`auto`, `all`, `kernel`, `local-pkgs`,
   `mesa-turnip-git`; default `auto`), `output_date` and `jobs` (default `4`).

The workflow checks out full history (`fetch-depth: 0`). On `push` it diffs the
whole pushed range `github.event.before..HEAD` (fetching the base commit if
needed; an all-zero or unavailable `before` forces a full rebuild) so a
multi-commit push cannot skip an earlier package change. On `workflow_dispatch`
(or when no push base exists) it falls back to `HEAD~1` when available. It then
computes three build groups:

| Group | Packages |
|---|---|
| `BUILD_KERNEL` | `linux-elish`, `linux-elish-headers` |
| `BUILD_LOCAL_PKGS` | `libssc`, `iio-sensor-proxy`, `libgtop`, `elish-charge-control`, `qsee-supplicant`, `libfprint`, `elish-speaker-compressor`, `elish-speaker-dsp`, `pipewire-pulse`, `wireplumber`, `libpulse`, `elish-airoha-gnss`, `elish-display-color`, `libcamera`, `libcamera-ipa`, `elish-camera-bridge`, `elish-camera`, `elish-system-tweaks` |
| `BUILD_TURNIP` | `mesa-turnip-git` |

All three groups rebuild when `scope=all`, when `pacman-latest` does not exist
yet, or when a global build file changes (`configs/makepkg/**`,
`scripts/make-aarch64-chroot.sh`, `scripts/chroot-dev.sh`,
`scripts/build-rootfs.sh`, `scripts/publish-pacman-repo.sh`,
`scripts/lib/local-pkg-digest.sh`, `.github/workflows/publish-pacman.yml`), or
when the package-quality gate changes (`scripts/check-package-quality.sh`,
`scripts/lib/namcap-allowlist.txt`). The kernel group also maps
`configs/kernel/**`, `packages/local/linux-elish/**`, `scripts/build-kernel.sh`,
`scripts/build-kernel-pkg.sh`, `scripts/check-kernel-config.sh`,
`scripts/check-kernel-headers.sh`, `scripts/check-kernel-patches.sh`,
`scripts/check-kernel-quality.sh` and `scripts/lib/elf-arch.sh`; the local and
Turnip groups map their `packages/local/<name>/**` and
`scripts/build-local-pkgs.sh`.
Otherwise a `workflow_dispatch` with `scope=kernel|local-pkgs|mesa-turnip-git`
enables only that group, while `push` or `scope=auto` maps changed paths to the
affected groups (falling back to all groups if the base diff is unavailable). A
group with `BUILD_*=false` downloads its matching `.pkg.tar.zst` and
`.pkg.tar.zst.sig` assets from `pacman-latest` into `$STAGE_DIR` and verifies
each with `gpg --batch --status-fd 1 --verify`, requiring a `VALIDSIG`
fingerprint matching `ELISH_GPG_KEY_FPR` (this rejects a valid signature from a
second key in a multi-key bundle); if any expected asset or signature is missing
or fails verification, the group automatically flips to rebuild and its partial
downloads are deleted.

Each built group uses the same scripts and flags as `build-boot.yml` /
`docs/rebuild.md`: `scripts/build-kernel.sh` with `KERNEL_W=1`,
`scripts/check-kernel-patches.sh`, `scripts/check-kernel-quality.sh`
(`--checkpatch`, `--dt-binding-check`, `--w1-log`, `--dtbs-check`) with the
baseline files under `configs/kernel/`, `scripts/build-rootfs.sh --resolve-only`
plus `scripts/make-aarch64-chroot.sh`, `scripts/build-kernel-pkg.sh`,
`scripts/build-local-pkgs.sh` and `scripts/check-package-quality.sh`
(`--require-namcap`). The workflow then runs `publish-pacman-repo.sh` with
`--sign-key`, `--require-signed` and (when the passphrase secret is set)
`--gpg-passphrase-file`, verifies all package entries in `elish.db.tar.gz` (seven in the original publication; twenty-three in the current set)
and verifies every package and database/files signature with `gpg --batch
--status-fd 1 --verify`, requiring a `VALIDSIG` fingerprint matching
`ELISH_GPG_KEY_FPR`. It uploads a 90-day rollback artifact
`elish-pacman-repo-<date>`, copies the repository files with `cp -L` into a
staging directory (dereferencing `elish.db`, `elish.db.sig`, `elish.files`,
`elish.files.sig` into regular files), uploads them to `pacman-latest` with
`--clobber`, prunes stale remote assets and verifies the remote asset list
matches the staging directory.

Example manual run:

```bash
gh workflow run publish-pacman.yml -f scope=auto
gh run list --workflow=publish-pacman.yml --limit 1
gh run watch <run-id> --exit-status
```

A maintainer with write access starts and approves the run; configuring a
protected GitHub environment with required reviewers on this workflow is
recommended.

## Rollback

The moving Release tag has no automatic history: every publish replaces its
assets and prunes stale package filenames. To roll back:

1. Download the previous Actions artifact `elish-pacman-repo-<date>`
   (retained for 90 days) or re-run the workflow from the previous commit/tag,
   then republish that tree; verify its `REPO-INFO` package and signature
   sha256 values first.
2. Or restore a locally saved `<out>/aarch64/` tree and upload it to the
   `pacman-latest` release, or point `Server` at a pinned copy of the old tree.
3. On a client, remove or comment out the `[elish]` section to stop updates, or
   reinstall cached previous packages with `pacman -U` after verifying their
   checksums.

Never mix packages from different `REPO-INFO` records: each file records the
exact package and signature sha256 set of that publish.

## Verification status

Offline host checks cover `bash -n` on the scripts, signed and tampered
signature paths in `tests/test-pacman-repo.sh`, the `[elish]` `pacman.conf`
transformation (placement before `[core]`, selective `IgnorePkg` removal), and
the workflow/test parity gates.

The live GitHub Actions publication was verified on 2026-12-19 for that
seven-package set: `ci` run 50503882363 passed; `publish-pacman` run
50503882472 (36m34s) passed the kernel patch/DTB gates, built and signed the
then-seven packages, verified every
package and database signature and uploaded the repository to `pacman-latest`
(`REPO-INFO` `signed=yes`, seven package entries including
`elish-charge-control-1.0.0-2-aarch64.pkg.tar.zst` sha256
`c5d6c8b5fd924f9ccb02767efdb69fefeeba41ec87d2f31088c55aa264114475` and its
`.sig`). `build-full-image` run 50503924206 passed both jobs and uploaded
`elish-flashable-boot-20261219` and `elish-flashable-rootfs-20261219` (plus
the internal boot stage). The first clean publish attempt also exposed and
fixed patch `0013`'s duplicate baseline `CHARGING_ENABLE_CMD` hunk and the
stale dtbs baseline `max-temp-decidegrees` entries; see
[rebuild.md](rebuild.md) and [findings/kernel.md](findings/kernel.md).

An on-device `pacman -Sy`/install from that Release has not been executed and
the tablet was not modified. ThinLTO kernel fresh full-flash verification
subsequently passed on CSOT on 2026-12-29 (`linux-elish 7.3.8-29`,
`build-full-image` run `52511087652`; [decisions.md](decisions.md), D-023).

On 2026-12-20 the local pipeline was extended to the thirteen-package set
(kernel 7.3.8-15 with four DTBs, plus the fingerprint and audio volume-curve
local packages) and the kernel and FPC packages were installed on the device
(FPC enrollment + verify verified 2026-12-20). Live publication then succeeded
in `publish-pacman` run `50636900682` (42m06s; signed `REPO-INFO`
with 13 packages): `linux-elish`/headers `7.3.8-15`, `libssc 0.4.4-4`,
`libfprint 1.94.100-18`, `pipewire-pulse-1.1.6.12-4` (epoch colon normalized
to `.` for GitHub assets, B-216), `qsee-supplicant 0.1.1-1`,
`elish-speaker-compressor 0.1.0-1` and the remaining local packages. `ci`
run `50637797119` passed; `build-full-image` run `50637815270` (commit
`19fd7b7`) passed both jobs and uploaded `elish-flashable-boot-20261220` and
`elish-flashable-rootfs-20261220` with the three-entry ESP menu (B-217). An
on-device `pacman -Sy`/install from the published Release has not been
executed; device updates used `pacman -U`.

On 2026-12-21 the repository set was extended to fifteen packages with the
opt-in `elish-speaker-dsp` (`0.1.0-1`, Audio X LADSPA plugin + CLI +
GTK4/Libadwaita app, mutually exclusive with `elish-speaker-compressor` via
`conflicts`/`provides` and no `replaces`, carrying `.opt-in`), alongside
`linux-elish`/headers `7.3.8-19` (B-221). The first `publish-pacman` run on
this set built and signed all packages but failed the hardcoded 14-package
verification check (B-223); the count and documentation were updated to 15
and the rerun is pending.

The repository set subsequently expanded to twenty-one packages (adding
`elish-display-color`, `libcamera`, `libcamera-ipa`, `elish-camera-bridge`,
`elish-camera` and `elish-system-tweaks`). On 2026-12-30 the set grew to
twenty-three packages with default `gnome-control-center` and its
`gnome-keybindings` split package. Commit `a561b29` (2026-12-29) passed
all three workflows: `ci` (`52511049912`), `publish-pacman` (`52511049869`,
`pacman-latest` `generated_utc=20261229`, `signed=yes`, 21 signed packages /
51 assets, incl. `linux-elish`/`linux-elish-headers 7.3.8-29`,
`elish-camera-bridge 1.0.0-4`, and `elish-system-tweaks 1.0.0-3`), and
`build-full-image` (`52511087652`, fresh full-flash verified on CSOT on
2026-12-29 with 2 consecutive warm reboots; see
[device-verification.md](device-verification.md)). Deterministic
`fetch_git_archive` pinning (B-227) is host-verified. Local follow-up:
`linux-elish`/`linux-elish-headers 7.3.8-30` (`0037`/B-231, `ov13b10`
power-on reset & probe retry) is device-verified on CSOT across 3 consecutive
reboots (2026-12-29); CI publication is pending.
