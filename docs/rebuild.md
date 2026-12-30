# Rebuilding the full image

The rootfs is assembled offline from a signature-verified bootstrap of the drzee
unofficial Arch Linux aarch64 port (core/extra/forge) plus the dependency closure.
No existing device desktop is copied.

| Item | Value |
|---|---|
| Package source | `https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64` |
| Bootstrap | `…/arch/tarballs/os/aarch64/archlinux-bootstrap-latest-aarch64.tar.zst` (`latest` rolls, hash not pinned) |
| Signing fingerprint | `9B2C213B21883BB65CE2FB900CF25682E6BA0751` |
| Installed image signature policy | `Required DatabaseOptional` (optional database signature is not "signatures off") |
| Direct package list | `configs/rootfs/packages.list`; dependencies go to the resolver |

Never mix the Arch Linux ARM official repositories or another port.

## Build on GitHub Actions

In a fork with Actions enabled, choose **Actions → build-full-image → Run workflow**
and select the revision to build. For a first run leave `reuse_boot_run_id` empty;
keep `jobs=4` and `f2fs_size=8589934592`. `output_date` defaults to the UTC date.
`ci` tests the host scripts; `build-boot` alone does **not** produce an installable system.
The boot job compiles on native `ubuntu-26.04-arm`; the rootfs job starts on a separate
`ubuntu-24.04-arm` host and consumes the first job's artifact, not its build directory.
To reuse a boot stage later, pass its full-image `reuse_boot_run_id` (and
optional `reuse_boot_date` when the artifact came from a different UTC date);
Job 2 verifies `boot-stage.inputs`, `kernel/elish-patchset` and `u-boot.inputs`
so cross-commit and cross-date reuse is allowed whenever boot inputs still
match (unrelated edits under `docs/`, `configs/rootfs/` or non-kernel local
packages leave the digest unchanged).

Download **both** `elish-flashable-boot-<DATE>` and `elish-flashable-rootfs-<DATE>`
from the successful run. Follow [the flash guide](flash-guide.md#first-installation) to
verify them together. A green workflow verifies files; it does not test a tablet.

GitHub Release assets have a 2 GiB per-file limit (Actions artifacts do not).
When preparing a Release, pass the opt-in boolean input
`split_for_release: true` to `build-full-image` (default `false`; permissions
remain `contents: read`). It runs `scripts/split-release-assets.sh --split` on
`gnome-rootfs/linux-rootfs-f2fs.img.zst` and
`gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst`, splitting any file
≥ 2 GiB into `1500M` `<name>.partNN` chunks with `SHA256SUMS.parts`,
`SHA256SUMS.full`, and any companion `.img.sha256` sidecar, and uploads them as
`elish-release-parts-<DATE>`. Reassemble and verify with
`bash scripts/split-release-assets.sh --join --parts-dir <dir> --out-dir <out>`
(or `sha256sum -c SHA256SUMS.parts`, `cat <file>.part* > <file>`, and
`sha256sum -c SHA256SUMS.full`), then decompress `linux-rootfs-f2fs.img.zst` and
check `linux-rootfs-f2fs.img.sha256`.

## Clean host build

Use a Linux host with network access, sudo, working mount namespaces, Landlock
(for pacman), loop devices and kernel f2fs support. A restricted container is not
a substitute. Allow tens of GiB for `.build/` and `output/`, plus room for an
8 GiB probe copy on **disk** (normally `/var/tmp`). No tablet, fastboot or
GitHub publishing credentials are needed. The commands below build a local
release tree without publishing or flashing it. They were checked against the
scripts, not run end to end on fresh Arch and Ubuntu installations.

### Install the host tools

Use the block for **one** distribution. Arch Linux x86_64:

```bash
sudo pacman -Syu --needed base-devel git curl ca-certificates clang lld llvm bc dtc pahole \
  libelf openssl ncurses rsync swig python python-setuptools gnutls util-linux \
  libarchive cpio zstd gnupg systemd kmod e2fsprogs f2fs-tools dosfstools mtools file \
  qemu-user-static qemu-user-static-binfmt aarch64-linux-gnu-binutils
sudo systemctl restart systemd-binfmt
```

Ubuntu 26.04 (native arm64 or x86_64). CI compiles on `ubuntu-26.04-arm`
for pahole ≥1.26; `ubuntu-24.04-arm` runs the rootfs job only. Stock 24.04
pahole 1.25 is not the full-build toolchain:

```bash
sudo apt-get update
sudo apt-get install --no-install-recommends build-essential git curl ca-certificates \
  bc clang lld llvm flex bison pahole pkg-config device-tree-compiler libelf-dev libfdt-dev libssl-dev \
  libncurses-dev swig python3-dev python3-pip python3-setuptools libgnutls28-dev uuid-dev \
  openssl perl rsync patch file libarchive-tools cpio zstd gnupg systemd kmod \
  util-linux e2fsprogs f2fs-tools dosfstools mtools liblz4-1 yamllint
sudo /usr/bin/python3 -m pip install --break-system-packages --no-cache-dir dtschema
dpkg --compare-versions "$(pahole --version | sed 's/^v//')" ge 1.26
if [ "$(uname -m)" = x86_64 ]; then
  sudo apt-get install qemu-user qemu-user-binfmt binutils-aarch64-linux-gnu
  sudo systemctl restart systemd-binfmt
fi
```

### Set up the checkout and chroot

Run these and the remaining blocks **in the same Bash shell** as an ordinary
user. If already in the chosen checkout, skip `git clone` and `cd`. Use scripts
and docs from the same revision; do not borrow a helper from another branch.
Start with an unused date directory (no stale images or kernel releases).

```bash
set -euo pipefail
git clone https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm.git
cd xiaomi-mipad5pro-archlinuxarm
git rev-parse HEAD
B="$PWD/.build"; CHROOT="$B/aarch64-chroot"
DATE=$(date -u +%Y%m%d); O="$PWD/output/$DATE"; JOBS=4
test ! -e "$O" || { echo "Choose an unused output date" >&2; exit 1; }
mkdir -p "$B" "$O"
export PATH="$(dirname "$(readlink -f "$(command -v clang)")"):$PATH"
for cmd in clang ld.lld llvm-ar llvm-nm llvm-objcopy llvm-strip llvm-objdump llvm-readelf \
           bc dtc pahole rsync depmod ld.bfd bsdtar cpio mkfs.fat mcopy mkfs.f2fs fsck.f2fs; do
  command -v "$cmd"
done
if [ "$(uname -m)" = x86_64 ]; then
  command -v aarch64-linux-gnu-ld.bfd
  if ! command -v qemu-aarch64-static; then
    # New Ubuntu packages call the static emulator qemu-aarch64.
    emulator=$(command -v qemu-aarch64)
    file -Lb "$emulator" | grep -E 'statically linked|static-pie linked'
    mkdir -p "$B/tools/qemu/usr/bin"
    ln -s "$emulator" "$B/tools/qemu/usr/bin/qemu-aarch64-static"
  fi
  grep -x enabled /proc/sys/fs/binfmt_misc/qemu-aarch64
  grep '^flags:.*F' /proc/sys/fs/binfmt_misc/qemu-aarch64
fi
sudo modprobe f2fs || grep -w f2fs /proc/filesystems
sudo losetup -f
df -h . /var/tmp

bash scripts/build-rootfs.sh --resolve-only
sudo bash scripts/make-aarch64-chroot.sh --chroot "$CHROOT" --packages \
  'base-devel namcap meson ninja patchelf glib2 glib2-devel libqmi protobuf protobuf-c libqrtr-glib libgudev libgusb openssl pixman python-gobject dbus avahi libpulse libpipewire lua libsndfile libx11 libxcb libasyncns systemd-libs polkit systemd intltool gobject-introspection libxml2 gettext perl-xml-parser'
sudo chroot "$CHROOT" /usr/bin/bash -c 'test -x /usr/bin/makepkg'
```

The `--packages` list is required for a full build, not just convenience:
`build-local-pkgs.sh` runs `meson`/`ninja` inside this chroot and dies with
`meson: command not found` when the chroot only carries `base-devel` (seen on
2026-12-14; re-running `make-aarch64-chroot.sh` with the list above adds the
missing packages to an existing chroot without rebuilding it).

When a `--packages` list names `systemd`,
`scripts/make-aarch64-chroot.sh` also adds `systemd-sysvcompat` to the same
`pacman -Sy` transaction: the drzee bootstrap's `systemd-sysvcompat` dependency
pins `systemd=<exact version>`, so a rolling repository bump of `systemd`
(`262.2` -> `262.3`) would otherwise fail with
`installing systemd (262.3-1) breaks dependency 'systemd=262.2' required by
systemd-sysvcompat`.

`configs/makepkg/90-elish.conf` is the shared SM8250 makepkg compile profile:
`CFLAGS`/`CXXFLAGS` target `-march=armv8.2-a+fp16+rcpc+dotprod+crypto
-mtune=cortex-a77 -O2`, with `-flto=auto` and zstd packaging. Both
`scripts/make-aarch64-chroot.sh` and `scripts/build-local-pkgs.sh` sync it to
`$CHROOT/etc/makepkg.conf.d/90-elish.conf` (mode 0644), so new and reused
chroots build with the same flags; `mesa-turnip-git` promotes `-O2` to `-O3` in
its PKGBUILD. When the file exists, `scripts/lib/local-pkg-digest.sh` includes it
in the local-package source digest, so changing the profile invalidates cached
local packages instead of silently reusing old-flag builds.

`build-local-pkgs.sh` copies every file in each package directory except
`.opt-in` into the chroot, so a package can ship scripts, units, config and
desktop payload beside `PKGBUILD` (`elish-charge-control` has six payload
files). `scripts/lib/local-pkg-digest.sh` hashes the same non-`.opt-in` file
set into `.build/local-pkgs/.source-<name>`; editing any payload invalidates
the cached package and `check-local-pkgs-cache.sh` rejects a stale cache. The
default local list is `libssc`, `iio-sensor-proxy`, `libgtop`,
`elish-charge-control`, `qsee-supplicant`, `libfprint`,
`elish-speaker-compressor`, `pipewire-pulse`, `wireplumber`, `libpulse`,
`elish-airoha-gnss`, `elish-display-color`;
`build-rootfs.sh` verifies that inventory and no longer reads charge-control
files from the overlay. An `[elish]` package must use
`arch=('aarch64')` (not `any`) to match workflow asset names.
`elish-charge-control` keeps its former `/usr/local` and `/etc` paths (namcap
warnings are allowed) and lists `glib2` explicitly because a clean CI
`namcap -i` reports the GLib/Gio imports as an `E:` without it; its service
uses portable `GLib.unix_signal_add`, not `GLibUnix.signal_add` (Ubuntu 24.04
PyGObject lacks the latter).

`--resolve-only` verifies the bootstrap signature and the signing key above,
then resolves the package list; it does **not** produce a rootfs. The helper
unpacks that bootstrap and installs build dependencies in a private mount
namespace. The verified bootstrap is a trust boundary: its temporary **build chroot**
uses `SigLevel = Never` for dependency installation. The installed image instead
uses `Required DatabaseOptional`; do not weaken that policy. On x86_64 the chroot doubles as the
sysroot for target-native Kbuild helpers; create it **before** the kernel, not
at the later packaging step used by native arm64 CI. A QEMU binary on `PATH`
alone does not register binfmt for chroot subprocesses.

### Build the kernel, bootloader and packages

```bash
HEADERS_SYSROOT="$CHROOT" OUT_DIR="$O/kernel" MANIFEST="$O/MANIFEST.kernel" \
  JOBS="$JOBS" bash scripts/build-kernel.sh
headers=("$O/kernel"/linux-headers-*.tar.zst)
test "${#headers[@]}" -eq 1 && test -s "${headers[0]}" || exit 1
PKG_BACKEND=chroot bash scripts/build-kernel-pkg.sh --kernel-out "$O/kernel" --modroot "$B/kbuild/modinstall" \
  --headers-tar "${headers[0]}" --out "$B/local-pkgs" --copy-to "$O/kernel"
kpkgs=("$O/kernel"/linux-elish-[0-9]*-aarch64.pkg.tar.zst "$O/kernel"/linux-elish-headers-[0-9]*-aarch64.pkg.tar.zst)
test "${#kpkgs[@]}" -eq 2 || exit 1
bash scripts/check-package-quality.sh --pkg "${kpkgs[0]}" --pkg "${kpkgs[1]}" --require-namcap
JOBS="$JOBS" bash scripts/build-uboot.sh --out-dir "$O/boot" --manifest "$O/MANIFEST.boot"
```

The explicit chroot backend uses aarch64 makepkg on both hosts.
Both workflows and local builds use the SHA512-checked kernel archive
`elish-7.3.8` (mainline v7.3.8 + fork device delta; default `KERNEL_TAG` in
`scripts/build-kernel.sh`, source publication pending) and SHA256-checked
U-Boot `v2026.10`. The kernel
uses `LLVM=1` (arm64 LLVM minimum 17.0.1); U-Boot needs **GNU ld.bfd**, even
when cross-compiled by clang. Install native `bc`, `dtc`, `pahole` and `rsync`
(`headers_install` needs it). Do not assume any `.build/tools` cache exists.
If an upstream drops a pinned archive, provide the identical archive under
`.build/dl/` or set the script's source URL to a trusted mirror of the same
bytes. Do not change the expected digest to silence a mismatch. Host LLVM,
makepkg, the drzee `latest` bootstrap and repository versions are not locked;
matching sources and gates do **not** promise byte-identical releases.

`scripts/build-kernel.sh` runs `scripts/check-kernel-config.sh` against
`configs/kernel/config-requirements` in its config stage, so a symbol silently
dropped by `olddefconfig` fails the kernel build instead of surfacing at boot.
The fragments include `configs/kernel/fragments/95-elish-thinlto.config`
(`CONFIG_LTO_CLANG_THIN=y`), which `config-requirements` asserts; **ThinLTO
kernel device verification is pending a fresh full-flash test** (D-023).
On constrained local build hosts (~8 GiB RAM without swap), ThinLTO linking
combined with `pahole` BTF generation can exceed 7 GiB RSS and trigger the OOM
killer; local-only constrained builds may temporarily disable
`CONFIG_DEBUG_INFO_BTF` / `CONFIG_DEBUG_INFO_BTF_MODULES` locally (never
commit that override or disable BTF in CI/release builds).
`ELISH_KCFLAGS` (default `-mtune=cortex-a77`) is passed as `KCFLAGS` by both
`scripts/build-kernel.sh` and `packages/local/linux-elish/PKGBUILD`; override
it in the environment for a different SM8250 tuning. The same assertion can be
run by hand after a build:

```bash
bash scripts/check-kernel-config.sh --config "$B/kbuild/obj/.config" \
  --requirements configs/kernel/config-requirements
```

`scripts/check-package-quality.sh` reads each package's `.PKGINFO` and asserts
non-empty `pkgdesc`, `url` and `license`, runs a built-in `aarch64` ELF
`e_machine` scan (streaming via `bsdtar` into `python3` from
`scripts/lib/elf-arch.sh`, skipping `usr/lib/firmware/` and `lib/firmware/`;
this runs even when `--allow-missing-namcap` is passed), then runs namcap and
fails on any non-allowlisted `E:` line (warnings are printed). Pass one `--pkg` per file (or
`--pkg-dir "$O/kernel"`). CI and local builds run the same script and arguments:
it checks `namcap` on the host `PATH` first, and falls back to
`$CHROOT/usr/bin/namcap` only when the host is native `aarch64`. On an x86_64
host without `namcap` installed locally (Ubuntu x86_64, or Arch x86_64 before
installing host `namcap`), pass `--allow-missing-namcap` instead of
`--require-namcap`: the metadata assertions still run and the skip reason is
printed.

`scripts/check-kernel-quality.sh` holds the kernel patch gates. `--checkpatch`
runs `scripts/checkpatch.pl --strict --no-signoff` in patch mode on every patch
under `configs/kernel/patches`; any ERROR fails unconditionally, and every
WARNING must be listed with a reason in `configs/kernel/checkpatch-baseline.txt`
or the gate fails. `--dt-binding-check` runs `make dt_binding_check` only when
the series touches devicetree bindings and prints a skip reason otherwise.
`--w1-log FILE` inspects a `KERNEL_W=1` build log for warnings in the files
the series touches (`configs/kernel/w1-baseline.txt`), and `--dtbs-check`
runs `make CHECK_DTBS=1` limited to the four elish panel/fingerprint DTBs
(`sm8250-xiaomi-elish-{csot,boe,csot-fpc,boe-fpc}.dtb`). Current
dtbs_check warnings are recorded in `configs/kernel/dtbs-check-baseline.txt`:
known entries do not block, any new warning does, and once the baseline is
empty every warning blocks. CI runs the same commands (a host-only `ci.yml`
job runs `--checkpatch` without building a kernel); the wider-warning build is
the same `build-kernel.sh` invocation with `KERNEL_W=1` set, so the local
equivalent is:

```bash
bash scripts/check-kernel-quality.sh --checkpatch --tree "$B/kbuild/src/linux-elish-7.3.8"
bash scripts/check-kernel-quality.sh --dt-binding-check --tree "$B/kbuild/src/linux-elish-7.3.8" --obj "$B/kbuild/obj"
KERNEL_W=1 HEADERS_SYSROOT="$B/aarch64-chroot" OUT_DIR="$O/kernel" MANIFEST="$O/MANIFEST.kernel" \
  bash scripts/build-kernel.sh
bash scripts/check-kernel-quality.sh --w1-log "$B/kbuild/build.log"
bash scripts/check-kernel-quality.sh --dtbs-check --tree "$B/kbuild/src/linux-elish-7.3.8" --obj "$B/kbuild/obj"
```

Two baseline failures from the first clean seven-package CI publication
(2026-12-19) show what to check when changing patches or DTS:

- Verify the patch series against a freshly extracted pinned
  `.build/dl/linux-elish-7.3.8.tar.gz`, not only `.build/kbuild/src`.
  Patch `0013` originally repeated the baseline `CHARGING_ENABLE_CMD`
  ordering hunks in `qcom_smbx.c`, so 2 of 6 hunks failed on pristine CI
  source. The duplicate hunks were removed, `tests/run.sh` now rejects
  `CHARGING_ENABLE_CMD` in `0013`, and the series applies with
  `patch --fuzz=0`. The current 27-patch series (speaker `0017`–`0021`, fingerprint
  `0022`–`0025`, Airoha GPS `0026`–`0027`) was re-verified on a fresh 7.3.8
  extraction with patchset `62f0dfeae0259e12baa9e4ebef9463b146f63a846d016fa65d660abfc3f456a3`; patch `0026` lives
  under `drivers/misc` because `CONFIG_GNSS=m` leaves `drivers/gnss/`
  out of the built-in graph (B-219).
- `configs/kernel/dtbs-check-baseline.txt` stores exact DTS byte strings.
  Patch `0013` changed `max-temp-decidegrees` from 480 to 500
  (`b'\x00\x00\x01\xe0'` to `b'\x00\x00\x01\xf4'`) in the panel DTBs;
  both `cp-manager` baseline entries had to change in the same commit. The
  four-DTB build is checked with `--dt-binding-check` (the script passes the
  touched YAML files through `DT_SCHEMA_FILES`) and `--dtbs-check`; on
  2026-12-20 with a local `dtschema` install both passed (binding check rc 0;
  80 findings all baselined, 0 new, 0 stale, 20 per DTB including the two FPC
  variants). `tests/run.sh` does not run the schema checks, so CI
  `publish-pacman`/`build-full-image` remain the mandatory gate when
  `python-dtschema` is absent from the host.

### Build device binaries and fetch firmware

```bash
sudo env CHROOT="$CHROOT" OUT="$B/local-pkgs" \
  bash scripts/build-local-pkgs.sh libssc iio-sensor-proxy libgtop elish-charge-control \
  qsee-supplicant libfprint elish-speaker-compressor pipewire-pulse wireplumber libpulse \
  elish-airoha-gnss elish-display-color
git clone https://github.com/linux-msm/hexagonrpc.git "$B/hexagonrpc"
sudo env HEXAGONRPC_SRC="$B/hexagonrpc" ARM_CHROOT="$CHROOT" \
  bash scripts/build-hexagonrpcd.sh
sudo env ARM_CHROOT="$CHROOT" bash scripts/build-schedplace.sh
ARM_CHROOT="$CHROOT" bash scripts/build-qbootctl.sh
bash scripts/make-device-overlay.sh --bin-dir "$B/qbootctl" --out "$B/device-overlay"

bash scripts/fetch-gpu-firmware.sh --out "$B/firmware/elish-gpu" \
  --rootfs-out "$B/firmware/elish-rootfs"
(cd "$B/firmware/elish-rootfs" && sha256sum --quiet -c ../elish-rootfs.SHA256SUMS)
```

`HEXAGONRPC_SRC` selects the clone instead of the `/tmp/hexagonrpc` default;
the builder archives `da7a3742ab8d5273a281b70ee11f16fb2cb6a690`, not the clone’s tip. Firmware is
not in Git and is not compiled: the helper verifies upstream blobs (linux-firmware
`20260916`, Xiaomi/elish firmware `51e9ac8`), writes the three GPU files to
`elish-gpu`, and stages GPU, DSP/hexagonfs, touch and audio files in the full
`elish-rootfs/usr/` tree. Pass **the full tree**, not the GPU directory, to the
next command. No separate hexagonfs download or extraction from a tablet is
needed for this path. A failed download or checksum is a stop condition.

### Assemble and verify the delivery

```bash
sudo env FAKEROOTKEY=1 OUT_DIR="$O/gnome-rootfs" OUT_ROOT="$O" \
  bash scripts/build-rootfs.sh --kernel-pkg "$O/kernel" --firmware "$B/firmware/elish-rootfs" \
    --overlay "$B/device-overlay" --tar-only
```

For release parity use **native f2fs-tools 1.17.0**: the recorded Arch host
probe used that version. Native arm64 CI extracts the exact target package
already downloaded for the rootfs. On x86_64, use the host package if it is
1.17.0; if Ubuntu provides only 1.16, build 1.17.0 natively first (below).
Never use an aarch64 package as an x86_64 host tool. Start with no stale
`.build/tools/f2fs-tools` directory. The loop builder searches this prefix
before the host PATH and adds its `usr/lib` to the library path.

```bash
T="$B/tools/f2fs-tools"
if [ "$(uname -m)" = aarch64 ]; then
  pkg="$B/pkg/f2fs-tools-1.17.0-1-aarch64.pkg.tar.zst"
  echo "57b6a54b3b53738b408b1d6903cf5d52665b42f47a8b2b4038cbcc7f277087f2  $pkg" | sha256sum -c -
  mkdir -p "$T"; bsdtar -xf "$pkg" -C "$T" usr/bin usr/lib
elif [ -f /etc/debian_version ] && ! fsck.f2fs -V 2>&1 | grep -E '^fsck.f2fs 1\.17\.0 '; then
  # Ubuntu x86_64 only, if the host version does not match.
  sudo apt-get install autoconf automake libtool pkg-config uuid-dev libblkid-dev liblz4-dev
  git clone --branch v1.17.0 --depth 1 https://git.kernel.org/pub/scm/linux/kernel/git/jaegeuk/f2fs-tools.git "$B/f2fs-tools-src"
  (cd "$B/f2fs-tools-src" && autoreconf -fi && ./configure --prefix=/usr --sbindir=/usr/bin &&
    make -j"$JOBS" && make DESTDIR="$T" install)
fi
for tool in mkfs.f2fs fsck.f2fs; do
  PATH="$T/usr/bin:$PATH" LD_LIBRARY_PATH="$T/usr/lib" "$tool" -V 2>&1 | grep -F "$tool 1.17.0 "
done
```

If the pinned drzee package has rolled away, the digest differs or the binaries
do not run against the host ABI, stop and use the verified matching toolchain;
do not skip the probe. The source-build fallback is not CI-tested.

```bash
sudo env OUT_DIR="$O/gnome-rootfs" SIZE=8589934592 PROBE_DIR=/var/tmp \
  bash scripts/make-f2fs-image-root.sh
(cd "$O/gnome-rootfs" && sha256sum -c linux-rootfs-f2fs.img.sha256)
bash scripts/collect-manifest.sh --date "$DATE"
(cd "$O" && sha256sum -c SHA256SUMS)
bash scripts/verify-boot-payload.sh --release-dir "$O" --manifest "$O/MANIFEST"
```

Pass variables **inside** `sudo env`. `FAKEROOTKEY=1` skips the fakeroot wrapper;
it cannot substitute for root. Rootfs assembly installs the kernel packages and
runs mkinitcpio for both presets before building the two panel ESPs. `--tar-only`
leaves a verified `.tar.zst` (not flashable); never substitute `--with-sload`.
The loop builder writes `linux-rootfs-f2fs.img` only after its 4K-sector,
label and fsck checks pass. Stop if any check fails. The final `SHA256SUMS`
uses paths relative to `output/$DATE`; the image sidecar covers the **raw**
bytes. Full-image CI instead compresses the image, retains the raw digest and
records `.img.zst` in its aggregate inventory. Unpack **both** full-image CI
artifacts (`elish-flashable-boot-YYYYMMDD` and `elish-flashable-rootfs-YYYYMMDD`
from the same run) into the same date directory, preserving relative paths.
Unlike a local raw build, verify the downloaded tree in this order:

```bash
(cd "$O" && sha256sum -c SHA256SUMS.release && sha256sum -c SHA256SUMS)
(cd "$O/gnome-rootfs" && zstd -d linux-rootfs-f2fs.img.zst && sha256sum -c linux-rootfs-f2fs.img.sha256)
```

`build-release.sh` packages existing rootfs/ESP outputs; it is not a clean-clone
rootfs builder and publishes by default. The commands above do not invoke it.

## Modules must stay separate

| Consumer | Input | Why |
|---|---|---|
| rootfs | the full `modules.tar.zst` from the kernel build, or the module tree inside the `linux-elish` package | touch, Bluetooth, audio and sensor drivers live here |
| initramfs | `MODULES=` in `mkinitcpio.conf.d/elish.conf` (panel, msm, ufs_qcom) plus the three files the `elish-firmware` hook whitelists | early display and UFS only; `nt36523_ts` and `qcom_q6v5_pas` deliberately wait for `switch_root` because they request firmware at probe time (bug.md B-179) |

Using the trimmed set for the rootfs removes touch, Bluetooth and audio entirely
(bug.md B-157). A directory that passes a structure check is not proof that the
drivers are complete.

## Kernel headers and their Kbuild helpers

`linux-elish-headers` is an aarch64 package whose `scripts/` helpers run **on the
device** when an out-of-tree module is built against
`/usr/src/linux-elish`. A helper built for the build host installs without any
complaint and only fails there (`cannot execute binary file: Exec format
error`), so the architecture is gated at both ends:

- native aarch64 host: `scripts/build-kernel.sh` ships the helpers the kernel
  build itself produced, after checking their ELF machine;
- x86_64 host: it rebuilds `scripts/basic/fixdep`, `scripts/mod/modpost` and
  (when the kernel build produced one) `scripts/genksyms/genksyms` statically
  with `clang --target=aarch64-linux-gnu` from `HEADERS_SYSROOT` (default
  `.build/aarch64-chroot`, the chroot above; it needs
  `usr/lib/gcc/aarch64-*/<ver>/crtbeginT.o`, i.e. `base-devel`). Missing
  sysroot stops the build before compiling instead of exporting host binaries;
- `scripts/build-kernel-pkg.sh` re-reads the ELF machine of the staged headers
  tree and refuses to package a non-aarch64 helper, whichever tar it was given.
  The same check runs again in `scripts/build-rootfs.sh` on the tree that
  actually landed in the image, so a reused boot artifact (the full-image workflow
  downloads packages from its boot-stage job) cannot ship a build-host helper;
  it also refuses a headers tree whose kernelrelease differs from the installed
  kernel.

Check the delivered archive and split package from the same build:

```bash
bash scripts/check-kernel-headers.sh --tar "${headers[0]}"
bash scripts/check-kernel-headers.sh --pkg "$O"/kernel/linux-elish-headers-*.pkg.tar.zst
```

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

`linux-elish` ships `80-elish-boot-kernel.hook`, which copies the packaged
`/usr/lib/modules/<krel>/vmlinuz` to `/boot/vmlinuz-linux-elish` — the file
systemd-boot starts from the ESP and the one `mkinitcpio` reads. It sorts before
the standard `90-mkinitcpio-install` hook, so the initramfs is regenerated from
the new image instead of the one the ESP already held (bug.md B-195); a mounted
`/boot` without a `loader/` directory is reported as an unmounted ESP.

The preset lives in `configs/rootfs/etc/mkinitcpio.d/linux-elish.preset`:

| Item | Value |
|---|---|
| `ALL_kver` | `/boot/vmlinuz-linux-elish` (written by `80-elish-boot-kernel.hook`) |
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

## f2fs release gate

The image that is published must be the image that was gated. Before staging any
asset, `scripts/build-release.sh` runs `scripts/check-f2fs-image.sh
--expect-label linux --require-sectorsize 4096 --probe` on it and exits non-zero
on failure: wrong label, 512-byte instead of 4096-byte sectors, a truncated file,
or a first-boot `fsck.f2fs` report with `[Fail]` rows. A host without `fsck.f2fs`
is refused rather than shipping an image it cannot check.

A tree that only carries `linux-rootfs-f2fs.img.zst` is gated by decompressing it
first, because a checksum of the compressed file cannot prove the unpacked bytes
(B-173). The companion `.sha256` describes the unpacked image; if it disagrees
with the decompressed bytes the release stops, and the published sidecar is
written from the gated digest rather than copied. `--gate-image IMG` runs the same
gate on an existing raw or `.zst` image and prints the unpacked digest, so an
artifact can be re-checked without a rebuild.

A rootfs archive without any image beside it stops the release too: the archive
cannot be flashed, so publishing it alone would offer no installable rootfs.

## Boot payload gate

`scripts/verify-boot-payload.sh` is the one fail-closed check of the bytes that
boot, shared by `scripts/build-release.sh` and both workflows:

```sh
scripts/verify-boot-payload.sh --release-dir output/YYYYMMDD
scripts/verify-boot-payload.sh --release-dir output/YYYYMMDD \
    --manifest output/YYYYMMDD/MANIFEST --manifest-only
scripts/verify-boot-payload.sh --image boot/esp-csot.img --size-mib 384
```

It requires 4096-byte-sector FAT32 labelled `ELISH_ESP` whose BPB size matches
the file, `fsck.fat -n` clean, an AArch64 systemd-boot `BOOTAA64.EFI`, a
`loader.conf` default that is a panel daily entry (never the fallback or debug
entry), and per panel a normal, a debug and a fallback entry that name
`/vmlinuz-linux-elish`, the matching initramfs and device tree and
`root=PARTLABEL=linux rootfstype=f2fs`; the debug entry must set `elish.debug=1`,
`irqchip.gicv3_pseudo_nmi=1` and `console=ttyGS0,115200` and must not set
`nowatchdog`. With
`--release-dir`, the kernel, both device trees and both initramfs images inside
the ESP must be byte-identical to `kernel/` and `boot/`, `boot/u-boot.img` must
be a valid boot image with an empty ramdisk, and it must be the only `boot_b`
artifact. `scripts/make-esp-image.sh` runs the `--image` form on every image it
writes, so a build host cannot produce an ESP that the release would reject.

A boot-only date is possible but explicit: `--allow-missing-esp` accepts a tree
without ESP images (and refuses one that has them), while `--manifest-only`
checks the manifest mapping alone and therefore needs no ESP at all.

## First-boot keyring

`elish-pacman-keyring.service` runs on first boot: `pacman-key --init` →
`--populate archlinux` → `--add drzee.key` → `--lsign-key`, then writes
`/etc/pacman.d/gnupg/.elish-initialized` and orders itself before NetworkManager,
GDM and sshd. When `/etc/pacman.d/elish-repo.key` is staged, it also imports it
(and locally signs it when `ELISH_REPO_KEY_FPR` was set at build time, or
auto-detected from the key file when unset; see
[pacman-repo.md](pacman-repo.md) for optional `ELISH_PKG_REPO_URL` wiring). For
the `[elish]` client entry, `ELISH_PKG_REPO_SERVER` sets an exact flat `Server`
URL (for example the GitHub Release `pacman-latest` download URL) and
`ELISH_PKG_REPO_URL` appends `/aarch64` for a base-path static host.
`ELISH_ENABLE_REPO` defaults to `auto`: `0` leaves `pacman.conf` and `IgnorePkg`
untouched, `1` forces the entry, and `auto` enables it when explicit server
variables are set or `/etc/pacman.d/elish-repo.key` is staged (with no explicit
URL, the default flat Release server is used). When enabled,
`[elish]` is inserted immediately before `[core]` and only the
`IgnorePkg = libssc iio-sensor-proxy libgtop libfprint pipewire-pulse wireplumber libpulse` line is removed from the built
image, keeping the kernel `IgnorePkg` and `NoExtract` guards. A successful
oneshot may be inactive, so judge by the journal plus the marker, not by
`active` alone. On failure, fix the clock or the import root cause; never
disable signature checking.

## Local source builds

| Script | Purpose | Prerequisite |
|---|---|---|
| `scripts/build-kernel.sh` | patched kernel, DTBs, modules, headers, `Image` | LLVM toolchain |
| `scripts/build-kernel-pkg.sh` | `linux-elish` + `linux-elish-headers` packages | `makepkg` on the host, or the aarch64 chroot (the script re-executes itself under `sudo` and runs makepkg as an unprivileged `builder` account — `PKG_BACKEND=host|chroot` forces one) |
| `scripts/build-uboot.sh` | mainline U-Boot `v2026.10` → `u-boot.img` | `gcc` + `binutils` (GNU `ld.bfd`; cross builds also need `binutils-aarch64-linux-gnu`, which the script fetches on x86_64 — `ld.lld` is refused), `bison`, `flex`, `swig`, `python`, `openssl`, `gnutls`, `uuid` |
| `scripts/make-esp-image.sh` | 384 MiB 4K FAT32 ESP images with `systemd-boot` (`timeout 3`, D-021 amendment; each panel image has only the original 3 entries normal/debug/fallback, default `--fp-variant fpc` DTB; cmdline from `scripts/lib/boot-cmdline`, D-020) | `dosfstools`, `mtools` |
| `scripts/build-local-pkgs.sh` | `libssc` / `iio-sensor-proxy` / `libgtop` / `elish-charge-control` / `qsee-supplicant` / `libfprint` / `elish-speaker-compressor` / `pipewire-pulse` / `wireplumber` / `libpulse` / `elish-airoha-gnss` / `elish-display-color` (default); opt-in `mesa-turnip-git` when named explicitly ([gpu-turnip.md](gpu-turnip.md)) | `.build/aarch64-chroot` with the build dependencies listed above |
| `scripts/build-hexagonrpcd.sh` | sensor DSP FastRPC daemon (pinned commit) | aarch64 chroot, qemu binfmt on x86_64 |
| `scripts/build-schedplace.sh` | thread-placement daemon | aarch64 chroot |
| `scripts/build-qbootctl.sh` | A/B slot switch helper (pinned commit + sha256, `/usr/local/bin/qbootctl`) | aarch64 chroot with `meson`+`ninja` |
| `scripts/make-device-overlay.sh` | merges qbootctl, schedplace, hexagonrpcd into the `--overlay` tree | outputs above (`--bin-dir .build/qbootctl` is required) |
| `scripts/check-kernel-config.sh` | asserts resolved kernel symbols against `configs/kernel/config-requirements` after `olddefconfig` | merged `.config`, `configs/kernel/config-requirements` |
| `scripts/check-kernel-patches.sh` | proves the kernel tree carries the whole `configs/kernel/patches` series (static numbering, reverse-apply at fuzz 0) and records/compares its digest | a kernel tree, or a built artifact carrying `elish-patchset` |
| `scripts/check-kernel-quality.sh` | kernel patch and DTB gates (`--checkpatch`, `--w1-log`, `--dt-binding-check`, `--dtbs-check`) with baselines under `configs/kernel/` | kernel source tree; `dtschema` (PyPI on Ubuntu) + `yamllint` for DTB schema checks |
| `scripts/check-package-quality.sh` | asserts `.PKGINFO` metadata (`pkgdesc`, `url`, `license`) and runs `namcap` with `scripts/lib/namcap-allowlist.txt` | `bsdtar`; `namcap` on host `PATH` or native aarch64 chroot |
| `scripts/check-local-pkgs-cache.sh` | proves `.build/local-pkgs` was built from today's `packages/local` sources (every non-`.opt-in` file: PKGBUILD, patches, payload) | `packages/local`, the package cache |
| `scripts/publish-pacman-repo.sh` | builds the static `aarch64/` `[elish]` pacman repository database tree + `REPO-INFO` ([pacman-repo.md](pacman-repo.md)) | `repo-add`, `bsdtar`, `sha256sum` |
| `scripts/split-release-assets.sh` | splits deliverables ≥ 2 GiB into `1500M` GitHub-Release-ready parts with `SHA256SUMS.{parts,full}` (and `--join` verification); opt-in in CI via `split_for_release` | `split`, `sha256sum`, `python3` |
| `scripts/fetch-hexagonfs.sh` / `scripts/fetch-gpu-firmware.sh` | device firmware trees (pinned commits). `fetch-gpu-firmware.sh --rootfs-out DIR` also writes the complete hexagonfs, so `--firmware DIR` supplies it and `fetch-hexagonfs.sh` is only the fallback | `git`, `rsync`, `curl` |

The [full-image workflow](../.github/workflows/build-full-image.yml) splits these stages
between two native arm64 runners; the [boot-only workflow](../.github/workflows/build-boot.yml)
stops after kernel packages, U-Boot and the kernel/package quality gates (a boot-only
artifact has no ESP or rootfs). [ci.yml](../.github/workflows/ci.yml) runs `tests/run.sh`,
the host-only `checkpatch` gate and drzee resolution; `publish-pacman.yml`
(push on main path-filtered plus `workflow_dispatch` with `scope=auto|all|kernel|local-pkgs|mesa-turnip-git`)
builds the twenty-three-package `[elish]` repository (`linux-elish`,
`linux-elish-headers`, `libssc`, `iio-sensor-proxy`, `libgtop`,
`elish-charge-control`, `qsee-supplicant`, `libfprint`,
`elish-speaker-compressor`, `elish-speaker-dsp`, `pipewire-pulse`, `wireplumber`,
`libpulse`, `elish-airoha-gnss`, `elish-display-color`, `libcamera`,
`libcamera-ipa`, `elish-camera-bridge`, `elish-camera`, `elish-system-tweaks`,
`gnome-control-center`, `gnome-keybindings`, opt-in `mesa-turnip-git`) with the same `KERNEL_W=1` build and
`check-kernel-quality.sh` gates as `build-boot.yml`, verifies reused signed
packages fail-closed, signs and verifies every package/database with the GPG
preflight secrets, and publishes to the moving `pacman-latest` Release with a
90-day rollback artifact ([pacman-repo.md](pacman-repo.md)).

### Build provenance

`configs/kernel/patches/series` is the reviewed list of required kernel patches,
not generated from the checkout during a build. When adding or retiring a patch,
update both its file and the list in the same change. Local builds, standalone
source-package builds and Actions reject a missing, renamed or unlisted patch.

Two cached trees can make a build look successful while the code under test is not
there, so both are recorded and checked rather than assumed:

| Artefact | Record | Check |
|---|---|---|
| kernel source tree and `kernel/` artifacts | `kernel/elish-patchset`: series digest, one SHA256 per patch. Listed in `kernel/SHA256SUMS`, as a `MANIFEST.kernel` row and in the aggregate `MANIFEST`/`SHA256SUMS` (target `-`), so `collect-manifest.sh` both lists it and cross-checks its digest | `check-kernel-patches.sh --tree <src>` while building; `--expect kernel/elish-patchset` when an artifact is reused (`build-release.sh --skip-kernel`, CI `reuse_boot_run_id`) |
| Job 1 `boot-stage` artifact | `boot-stage.inputs`: deterministic digest of all repo inputs affecting Job 1 (`configs/kernel`, `configs/uboot`, `packages/local/linux-elish`, `90-elish.conf`, boot/gate scripts) | `scripts/lib/boot-stage-inputs.sh --write` in Job 1; `--verify` in Job 2 for cross-commit/cross-date `reuse_boot_run_id` + optional `reuse_boot_date` reuse |
| `.build/local-pkgs` | `.source-<name>`: `source` digest of all package files (PKGBUILD, patches, payload), `file` basename, `package` SHA256 of the bytes | `check-local-pkgs-cache.sh`; `build-rootfs.sh` rebuilds only the stale names and fails if the cache stays incomplete |

An artifact built before these records existed is refused once and has to be
rebuilt; that is the intended behaviour, not a regression.
