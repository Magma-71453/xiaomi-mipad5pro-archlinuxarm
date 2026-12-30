# ElisSwitch (MIUI / Android OS Switcher)

`ElisSwitch.apk` is the companion Android/MIUI app for one-tap switching from MIUI
(slot `_a`, slot 0) back to Arch Linux GNOME (slot `_b`, slot 1) on the Xiaomi Mi
Pad 5 Pro (`elish`). Inside Linux the counterpart tool is `/usr/local/bin/elish-os-switch`
(packaged in `elish-system-tweaks`).

## Security and integrity pins

- Prebuilt APK: `packages/android/os-switch/ElisSwitch.apk`
  - Package name: `org.elish.osswitch` (label `双系统切换`)
  - Version: `1.1` (`versionCode=2`)
  - SHA-256: `187aaedaa7c7e95b6b7ba9826a61e9c8241d3c41b0cf54483e42f878c0261745`
- `scripts/audit-hygiene.sh` allows **only** this exact repository-relative path
  **and** this exact SHA-256 digest. Any byte modification or any other `.apk`
  fails the hygiene audit. `tests/test-android-switcher.py` and
  `tests/test-hygiene.sh` guard this contract offline.
- Embedded `assets/bootctl`: official `bootctl` binary extracted from Magisk v28.1.
  - SHA-256: `36b977ecf13424091f3c8c6bb47e98bd318d7908e2070e417efe81a6460cdef6`
  - Source APK: Magisk v28.1 official release
    `https://github.com/topjohnwu/Magisk/releases/download/v28.1/Magisk-v28.1.apk`
  - Magisk v28.1 APK SHA-256:
    `8bfd3346b3da5814f82eff6f1b1b5fedd0ad585f39a25709b23eb54aac45691d`
- Safety checks in `MainActivity.java`: uses `bootctl` only (never `qbootctl` on
  Android), requires Magisk root (`su`), sets active slot `1` and reads back the
  suffix; it only reboots when `get-suffix 1` ends with `_b`. No hardcoded
  passwords, tokens or Wi-Fi credentials are present.

## Installing on MIUI

1. On a computer (or using MIUI's file manager on-device) install the APK:
   ```sh
   adb install -r packages/android/os-switch/ElisSwitch.apk
   ```
2. If MIUI prompts for "USB installation" / USB install permission, approve it on
   the device (MIUI may require a Xiaomi account and an inserted SIM for USB install).
   If installing from a local file manager, allow installing unknown apps for that
   file manager.
3. Open `双系统切换` (`org.elish.osswitch`), tap `检测 Magisk root 权限状态` and grant
   root access in Magisk when prompted.
4. Tap `一键切换到 Arch Linux (b 槽)` to set slot `_b` active and reboot into Linux.

### Signature mismatch on reinstall

The prebuilt APK is signed with a dedicated self-signed key. If an older copy on
MIUI was signed with a different key, Android refuses an in-place upgrade with a
signature mismatch error. Uninstall the old app first, then install:

```sh
adb uninstall org.elish.osswitch
adb install packages/android/os-switch/ElisSwitch.apk
```

## Reproducible build from source (`build.py`)

Prerequisites: JDK 11+ (`javac`, `keytool`), Android SDK `build-tools` (`aapt2`, `d8`,
`zipalign`) and platform `android-34` `android.jar` (`--sdk` or `ANDROID_SDK_ROOT`),
and a local copy of official `Magisk-v28.1.apk` (`--magisk-apk`) matching the SHA-256
above. `build.py` extracts and hash-verifies `assets/bootctl`, compiles Java
sources, runs d8, links resources with aapt2, zipaligns, signs with a fixed debug
keystore password (`android`) and normalizes zip timestamps for reproducible output.

```sh
python3 packages/android/os-switch/build.py \
  --sdk /path/to/android-sdk \
  --magisk-apk /path/to/Magisk-v28.1.apk \
  --out packages/android/os-switch/ElisSwitch.apk
```

Note: passing a custom `--keystore` produces a different signature; then uninstall
any previously installed copy before reinstalling, and update the pinned SHA-256 in
`scripts/audit-hygiene.sh`, `tests/test-android-switcher.py` and `README.md` only
through a reviewed PR.
