# Fingerprint (Goodix GF3626 and FPC QSEE)

The local kernel, rootfs and package set carry the arch4elish fingerprint
stack adapted to the local 7.3.8 kernel and Arch rootfs. The unit under test
is confirmed **FPC** (`HWID 0x1811`, using its own `fpcenu` TA); the
**Goodix GF3626** variant stays available in the same kernel and boot images.
The FPC path was device-verified on 2026-12-20 with `linux-elish 7.3.8-15` and
`libfprint 1.94.100-18`: a 37-stage enrollment completed and persisted, and
`fprintd-verify elish` returned `verify-match`. Goodix device testing remains
pending.

## What was ported

### Kernel (`configs/kernel/patches/0022`–`0025`)

| Patch | Content |
|---|---|
| `0022-qcom-qseecom-tee-driver.patch` | QSEECOM TEE driver (`drivers/tee/qseecom/`), `qcom_scm` listener/app commands, `mdt_loader` helpers, `include/uapi/linux/tee.h` support; rebased Kconfig hunk to 7.3.8. |
| `0023-goodix-fp-spi-driver.patch` | Goodix GF3626 SPI driver + binding (`goodix,gf3626`), elish DTSI `fingerprint` node on TLMM 23/125, `vreg_l10a_3p0`, `firmware-name = "gfenu"`. |
| `0024-fp-debug.patch` | Runtime `qseecom_listener_whitelist` diagnostic parameter (default `false`) and listener logs. |
| `0025-elish-fpc-qsee-hw.patch` | FPC power/reset/IRQ interface (`fpc_qsee_hw.c`), `xiaomi,elish-fpc-qsee` binding, `sm8250-xiaomi-elish-fpc.dtsi`, and the two `-fpc` DTBs; disables the `/fingerprint` Goodix node and uses `vreg_l4c_1p8`, `firmware-name = "fpcenu"`, and `interrupts = <23 IRQ_TYPE_EDGE_BOTH>` so press (rising) and lift (falling) both notify (B-212). |

`configs/kernel/fragments/94-fingerprint-fpc.config` enables and
`configs/kernel/config-requirements` (plus `packages/local/linux-elish/PKGBUILD`
`prepare()`) asserts:

- `CONFIG_QCOM_TZMEM_MODE_SHMBRIDGE=y` (and not `MODE_GENERIC`)
- `CONFIG_QCOM_QSEECOM=y`
- `CONFIG_TEE_QSEECOM=y`
- `CONFIG_INPUT_GOODIX_FP_SPI=y`
- `CONFIG_FPC_QSEE_HW=y`

Four DTBs are built and shipped by `linux-elish` in `/boot/dtbs/qcom/`:
`sm8250-xiaomi-elish-{csot,boe}.dtb` (Goodix GF3626) and
`sm8250-xiaomi-elish-{csot,boe}-fpc.dtb` (FPC QSEE). The FPC DTB keeps the
Goodix node with `status = "disabled"` and does not power the Goodix rail.

### Userspace packages

| Package | Version | Notes |
|---|---|---|
| `qsee-supplicant` | `0.1.1-1` | Upstream v0.1.1 + `qsee-supplicant-rpmb-gatekeeper.patch`; installs `qsee-supplicant`, `qsee-app-loader@.service` and `qsee-supplicant.service` into `/usr/lib/systemd/system`. |
| `libfprint` | `1.94.100-18` | Local rebuild of `wrobelda/libfprint` branch `goodix-qsee` (commit `430e24e538…`) with the reference `0001`–`0003` patches plus local `0004-goodix-qsee-transport-include-proto.patch` (upstream HEAD calls `goodix_qsee_parse_response_status` without including `goodix-qsee-proto.h`), local `0005-fpcqsee-wait-hardening.patch` (slice polling and `irq_count` re-read, direct `WAKEUP_SETUP → CAPTURE(wait=1)` acquisition, capture-probe confirmation of finger lift in both directions; B-212), and local `0006-fpcqsee-always-on.patch` (`dev_class->temp_hot_seconds = -1`, matching upstream FPC/Goodix drivers so the generic 3-minute thermal model no longer disables the device in mid-enrollment or lock-screen verification; B-213). The `fpcqsee-fprintd` wrapper retries a transient `qsee-app-loader@fpcenu` restart up to 10 × 1 s before continuing (B-214). Replaces drzee `libfprint` in place and provides `libfprint-2.so=2-64`. Builds with `-flto=auto` stripped from `CFLAGS`/`LDFLAGS` because its hardware-free `--wrap` TA tests lose symbol interception under GCC LTO. Installs `/usr/libexec/fpcqsee-fprintd` and `fprintd.service.d/{fpcqsee,device-policy}.conf`. |
| `fprintd` | repo package | Added to `configs/rootfs/packages.list`; activated on demand over D-Bus (`net.reactivated.Fprint`). |

Rootfs overlay files:

- `configs/rootfs/usr/lib/udev/rules.d/60-goodix-qsee.rules`: starts
  `qsee-app-loader@<firmware_name>.service` for the `goodix_fp` misc device.
- `configs/rootfs/usr/lib/udev/rules.d/61-fpc-qsee.rules`: starts
  `qsee-app-loader@fpcenu.service` for the `fpc_qsee_hw` platform device.
- `configs/rootfs/etc/pam.d/gdm-fingerprint`: separate PAM stack
  (`auth required pam_fprintd.so`), never merged into `gdm-password`.
- `configs/rootfs/etc/polkit-1/rules.d/50-elish-fprint.rules`: allows the
  local `elish` user to manage `net.reactivated.fprint.device.*` from local
  and SSH sessions.
- `configs/rootfs/etc/pacman.conf`: `libfprint` is pinned in local
  `IgnorePkg` (the repository-enabled builder removes that line together
  with the other locally rebuilt packages).

`qsee-app-loader@fpcenu.service` has `Wants=qsee-supplicant.service`; the
`fpcqsee-fprintd` wrapper restarts that loader when `fpc_qsee_hw` reports
`firmware_name=fpcenu` (retrying up to 10 times, 1 s apart, when the restart
hits a transient `errno=22`) and then runs `/usr/lib/fprintd --no-timeout`.
`fprintd.service` is started on demand through its D-Bus system service.

## Firmware (not committed)

The `fpcenu` trusted application (`fpcenu.mdt`, `fpcenu.b00`–`fpcenu.b07`)
and the Goodix `gfenu` files are proprietary firmware. They must **never**
be tracked in Git. Extract `fpcenu.*` from the device's `modem_a` or
`modem_b` partition (for example with `7z l`/`7z x -so` read-only under
`image/`), verify the reference SHA-256 values from arch4elish's
`firmware/sm8250-xiaomi-elish` package:

| File | SHA-256 |
|---|---|
| `fpcenu.mdt` | `97da6a8405464128996889465c2fa8384202d490c13aac2c9640694f5e901bb0` |
| `fpcenu.b00` | `3359efb092317977d61c75eed83e7b94692a20032e2a822597e77943c5371e35` |
| `fpcenu.b01` | `8e3a144ec4b287b8cd06fcca887cacf7bc557b70db70de34c9e86e7ba3df8fc6` |
| `fpcenu.b02` | `23544065b6db72d1d012857a686eb105940fd993345255a4dab32dff6665bd0e` |
| `fpcenu.b03` | `a8589c015ef5b05086296fa208e98482592e1817de8aa4d3aadcd61db15d26a6` |
| `fpcenu.b04` | `488a507bde0b5fb08b2822f52d3d2f60c5f8b90d6f579cd580c26c938db27b9c` |
| `fpcenu.b05` | `0dab6fd08e2bee74e273ee4f799688d8cef5fd66c9e5cdd56e36717edd227770` |
| `fpcenu.b06` | `1558e7edd2aa093f2dcbeb426cf0e676e226a9fa41ac63105a2f44f4790f9acf` |
| `fpcenu.b07` | `b782b68e81bb5853ff5de4011867bb19f9e8a68632dd31cffc6a665272fac246` |

The reference table is a cross-check, not a hard pin: on this unit
`fpcenu.b01` and `fpcenu.mdt` differ from arch4elish's reference
(`fpcenu.mdt` `5d227ee6bc8692ac5b4179642a3dfe247d90c4ad2fad5e21ee52217efe466b89`,
`fpcenu.b01` `f1bea5192fa5c5484af06873bc91c33eab6f59d7258236c5024e2b4ccdccc234`;
the other seven files match, and `modem_a`/`modem_b` agree). Use the
firmware extracted from the unit's own modem partition so the TA matches
the device. Extract `gfenu.mdt`/`gfenu.b00`–`b07` the same way as well: the
Goodix fallback entry needs them in `/usr/lib/firmware/` too.

Place both sets in the ignored firmware staging tree
`.build/firmware/elish-rootfs/usr/lib/firmware/` (so `build-rootfs.sh
--firmware ...` installs them) or copy to `/usr/lib/firmware/` on an
existing device.

## Boot entries and variant selection

`scripts/make-esp-image.sh` builds `esp-csot.img` and `esp-boe.img`. Each image
contains only its own panel's original three entries, so the boot menu stays
clean:

- `arch-elish-<panel>.conf` — "Arch Linux elish (<panel> panel)" (standard);
- `arch-elish-<panel>-debug.conf` — debug mode (`elish.debug=1`);
- `arch-elish-<panel>-fallback.conf` — fallback initramfs.

By default all three entries use the panel's FPC device tree
(`/dtbs/qcom/sm8250-xiaomi-elish-<panel>-fpc.dtb`), matching the verified FPC
unit. `--fp-variant goodix` switches those same three entries to the Goodix
device tree; both variants' DTBs stay in the `linux-elish` package, but no
duplicate menu entries are generated. For an existing device, keep only the
three `arch-elish-<panel>{,-debug,-fallback}.conf` files in
`/boot/loader/entries`, set `loader.conf` default to `arch-elish-<panel>.conf`,
and point their `devicetree` lines at the panel's DTB.

## Verification and testing

Host-side checks:

- `scripts/build-kernel.sh`: all 27 patches apply at `--fuzz=0` to a fresh
  7.3.8 extraction (patchset
  `62f0dfeae0259e12baa9e4ebef9463b146f63a846d016fa65d660abfc3f456a3`);
  four DTBs build; the 28 `config-requirements` hold; checkpatch is 28
  findings, 28 baselined, 0 new, 0 stale; binding/DTB schema gates are run
  with baselines.
- `scripts/build-local-pkgs.sh`: `linux-elish`/`linux-elish-headers`
  7.3.8-15 (four DTBs; FPC DTB `interrupts = <0x17 0x03>`),
  `libfprint 1.94.100-18` (5 tests OK, 1 skipped `fpi-assembling`, 0 failed;
  local `0005`/`0006` patches; LTO stripped for `--wrap`),
  `qsee-supplicant 0.1.1-1` and the audio volume-curve packages build in the
  aarch64 chroot and pass `check-package-quality.sh`/namcap; all 10 local
  cache entries are fresh after the final rebuild.
- Host regression: `TMPDIR=/tmp bash tests/run.sh` -> `9 step(s), 0 failed`;
  the static guard checks the dual-edge FPC DTS property, `0005`
  capture-probe lift confirmation, `0006` `temp_hot_seconds = -1` and the
  retrying `fpcqsee-fprintd` wrapper (B-212–B-214).
- DTB gates: `--dt-binding-check` rc 0 for the touched
  `input/goodix-fingerprint.yaml` and `input/xiaomi,elish-fpc-qsee.yaml`
  bindings (scoped with `DT_SCHEMA_FILES`); `--dtbs-check` is recorded in
  `docs/device-verification.md`.

Device verification (2026-12-20, CSOT FPC unit):

- Booted `linux-elish 7.3.8-15` (`#1 SMP PREEMPT Sun Dec 20 19:02:37 CST
  2026`), with `fpc_qsee_hw` bound, `firmware_name = "fpcenu"` and the FPC
  DTB IRQ flags `0x17 0x03` (`IRQ_TYPE_EDGE_BOTH`).
- `qsee-supplicant.service`, `qsee-app-loader@fpcenu.service` and
  `fprintd.service` active; `fpcqsee-fprintd` retried a transient loader
  `stage=acquire errno=22` restart and then brought fprintd up cleanly.
- Enrollment completed all 37 stages (`Enroll result=0 remaining=0`,
  `enroll_cb: result enroll-completed`) and saved `left-index-finger`
  (`fprintd-list elish`); the print metadata and TA database live under
  `/var/lib/fprint/`.
- `fprintd-verify elish` returned `Verify result: verify-match (done)`
  (exit 0) with `Identify status=0 matched=1`; fprintd logged
  `Not updating temperature model, device can run continuously!` and
  `fpc finger-lost wait: capture probe confirms finger gone`, with no
  `Device disabled to prevent overheating` after the fixes.
- An earlier test enrollment saved successfully but did not match on
  verify; it was backed up to `/root/fprint-backup-20261220-202914` on the
  device and cleared before the working enrollment.
- A cold-boot first enrollment attempt with `libfprint 1.94.100-17` once
  hit TA `0xe9c2813f` at BIO_ENROLL before reopening succeeded;
  `1.94.100-18` adds capture-probe confirmation of `cmd1 > 0` to prevent a
  false lift, and final verification passed, but a fresh cold-boot
  enrollment retest remains recommended.

On the device after reboot into the FPC CSOT entry:

```sh
uname -r
ls /boot/dtbs/qcom/sm8250-xiaomi-elish-*fpc.dtb
sudo dmesg | grep -Ei 'qseecom|fpc_qsee|goodix_fp|tee' | tail -40
systemctl status qsee-supplicant.service qsee-app-loader@fpcenu.service fprintd.service --no-pager
fprintd-list elish
fprintd-enroll elish
fprintd-verify elish
```

Expected: `fpc_qsee_hw` binds the `xiaomi,elish-fpc-qsee` node, the udev
rule starts `qsee-app-loader@fpcenu.service` (and `qsee-supplicant`),
`fprintd-list elish` lists enrolled fingers, and enrollment/verification
succeed. For a Goodix unit, boot the `arch-elish-<panel>.conf` entry instead
and check `/sys/bus/spi/devices/.../firmware_name` = `gfenu`; the udev rule
starts `qsee-app-loader@gfenu.service`.

If the FPC TA needs the experimental whitelist listener response, test
`echo 1 | sudo tee /sys/module/qcom_scm/parameters/qseecom_listener_whitelist`
(default `0`). Do not persist it unless the device evidence requires it.

## Status

- Host kernel build, config checks, checkpatch, DTB binding gates, package
  builds, namcap and host regression: passed 2026-12-20; details in
  `docs/device-verification.md` and `bug.md` (B-211–B-214).
- FPC device path: **verified 2026-12-20** with `linux-elish 7.3.8-15` +
  `libfprint 1.94.100-18` -- 37/37 enrollment saved and `fprintd-verify`
  `verify-match`; no temperature-model disable; debug dropin removed.
- Goodix variant: **pending user test** (keep both DTBs in the kernel package;
  rebuild the ESP with `--fp-variant goodix` if the unit is Goodix; no extra
  menu entries are generated).
- Fresh cold-boot first-enrollment and Goodix tests remain the open follow-ups.
