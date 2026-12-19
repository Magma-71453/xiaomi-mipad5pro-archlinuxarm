# Turnip (freedreno Vulkan) local package

The image ships the distribution `mesa` and `vulkan-freedreno` packages. For
testing a newer Adreno 650 Vulkan driver without replacing the whole GL/EGL
stack, `packages/local/mesa-turnip-git/PKGBUILD` builds only
`/usr/lib/libvulkan_freedreno.so` and
`/usr/share/vulkan/icd.d/freedreno_icd.aarch64.json` from a fixed Mesa main
commit. It declares `provides=('vulkan-freedreno')` and
`conflicts=('vulkan-freedreno')`, so the repository split package is replaced
while `mesa` (GL/EGL/GBM) stays installed.

## 1. Pinned source

- Commit: `42859b98440e52b55bc8e48e1d68b70a21e33fd0` (Mesa main, 2026-12-14)
  with `VERSION` = `27.0.0-devel`.
- Archive: `https://gitlab.freedesktop.org/mesa/mesa/-/archive/42859b98440e52b55bc8e48e1d68b70a21e33fd0/mesa-42859b98440e52b55bc8e48e1d68b70a21e33fd0.tar.gz`
  (HTTP 200 checked when the pin was added).
- `sha256sums=('SKIP')`: integrity rests on the commit id, not a checksum.

To move to a newer snapshot, update `_commit` and `pkgver` in the PKGBUILD,
then confirm the archive URL and rerun the build. `pkgver` cannot contain a
hyphen, which is why `27.0.0-devel` is written `27.0.0devel.<shortsha>`.

## 2. Build on the host

Runs on x86_64 with the aarch64 chroot; the script downloads the archive into
the chroot and runs `makepkg` there:

```sh
sudo bash scripts/build-local-pkgs.sh mesa-turnip-git
```

Output: `.build/local-pkgs/mesa-turnip-git-27.0.0devel.42859b98-1-aarch64.pkg.tar.zst`
(2668827 B, sha256
`61a7690284c09d089f1d59ddcf27b64e999035c7cb71f3a9dfde82925d88bddb`)
plus `.source-mesa-turnip-git` provenance (source sha256
`5d202ed44a95859ea19092cf946c0c68f0f2407e9ab50ecdf043f3520a563475`).
The opt-in Turnip build does not change the default package list (`libssc iio-sensor-proxy libgtop elish-charge-control`).
The aarch64 chroot needs the PKGBUILD's `makedepends`: `meson ninja
python-mako python-yaml python-packaging libdrm libdisplay-info wayland
wayland-protocols vulkan-headers glslang spirv-tools` (plus `expat`, `zlib`
and the base-devel toolchain).

The directory carries a `.opt-in` marker: `scripts/check-local-pkgs-cache.sh`
and `scripts/build-rootfs.sh` skip it, so the default image does not install
Turnip and a missing Turnip build never makes the local-package cache stale.
Build and install it only when the tablet is meant to run this snapshot.

**Build verified (host, 2026-12-15):** configured and built in the aarch64
chroot; package sha256 `61a76902…`, containing
`/usr/lib/libvulkan_freedreno.so` and
`/usr/share/vulkan/icd.d/freedreno_icd.aarch64.json`.

## 3. Install on the device

Copy the `.pkg.tar.zst` to the device, then:

```sh
sudo pacman -U /path/to/mesa-turnip-git-27.0.0devel.42859b98-1-aarch64.pkg.tar.zst
```

Pacman asks to remove the conflicting `vulkan-freedreno` package; confirm it.
Do not use `--overwrite`: the local package owns the same two paths as the
removed split package.

## 4. Verify

```sh
pacman -Qo /usr/lib/libvulkan_freedreno.so
pacman -Qo /usr/share/vulkan/icd.d/freedreno_icd.aarch64.json
vulkaninfo --summary
```

Both `pacman -Qo` queries should report `mesa-turnip-git`. In
`vulkaninfo --summary`, `GPU0` is expected to show an Adreno 650 device
(`deviceName` containing `Adreno` and `650`, `vendorID = 0x5143`) with
`driverName = Turnip` and `driverInfo` naming the Mesa snapshot. `vulkaninfo`
comes from `vulkan-tools`; if it is not installed, note that the GNOME image
does not ship it and install it only for testing.

If the driver is not listed, point the loader at the ICD explicitly:

```sh
VK_DRIVER_FILES=/usr/share/vulkan/icd.d/freedreno_icd.aarch64.json vulkaninfo --summary
```

**Device verified (CSOT, 2026-12-15):** after removing `vulkan-freedreno`
and `pacman -U` of the package (plus `vulkan-tools` from extra),
`vulkaninfo --summary` reports `GPU0`: `deviceName = Turnip Adreno (TM) 650`,
`driverID = DRIVER_ID_MESA_TURNIP`, `driverName = turnip Mesa driver`,
`driverInfo = Mesa 27.0.0-devel`, `apiVersion = 1.3.370`. GDM and the
Wayland session stayed up with 0 failed units; Vulkan rendering and
suspend/resume with Turnip were not separately exercised.

## 5. Roll back to the repository driver

```sh
sudo pacman -R mesa-turnip-git
sudo pacman -S vulkan-freedreno
```

Then repeat the `pacman -Qo` checks (they should report `vulkan-freedreno`)
and `vulkaninfo --summary`. Removal must happen first: while
`mesa-turnip-git` is installed it conflicts with `vulkan-freedreno`.

## 6. Risks

- The package is a Mesa main snapshot, not a release. It is tied to the
  pinned commit and to the `libdrm`/loader/kernel interfaces of that date; if
  Mesa main requires a newer `libdrm` or another library than the image
  provides, the driver fails to load and the package must be rebuilt against
  current dependencies or re-pinned.
- Only the Vulkan driver is shipped; GL/EGL stay on the repository `mesa`
  package. Their versions can diverge after `pacman -Syu`. The driver does not
  link `libgallium`, but a distro Mesa upgrade may still change shared
  assumptions; re-test and rebuild after Mesa or `libdrm` updates.
- `pacman -Syu` does not upgrade `mesa-turnip-git` (the name is not in the
  repository). It also does not pull `vulkan-freedreno` while this package
  provides it, so the snapshot stays until it is rebuilt or removed.
- Turnip requires the Adreno firmware loaded by the kernel; a missing
  firmware file or a kernel without the a6xx/msm support shows up as a loader
  failure unrelated to the package itself.
