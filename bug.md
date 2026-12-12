# Defect ledger

This is the only defect ledger for the repository. Entries are numbered `B-nnn`
ascending; each records symptom, root cause, fix and verification, and separates
historical evidence from current retests. The pre-GNOME desktop generation
(niri, tablet-shell, wvkbd, seatd) is archived below as a summary; its full text
stays in git history.

**Current state:** the GNOME image has passed real-device acceptance — GDM →
GNOME 51.2, touch keyboard, audio, auto-rotation, Wi-Fi/BT with derived MACs,
suspend/resume, tmpfs logging with `fstrim` masked, first-boot keyring, colour-mode
switching, camera RAW frames. Commands and results are in
[docs/device-verification.md](docs/device-verification.md). Host-side bootstrap
verification and the regression suite do not replace a device retest.

## Status vocabulary

| Marker | Meaning |
|---|---|
| Device evidence (historical) | measured on real hardware for an older image; does not prove the current image |
| Config in tree | code or configuration exists and can be statically checked; not a device result |
| Host verified | current host command and output exist; no device involved |
| Pending device verification | not executed on device; must not be written as fixed-and-accepted |

## Historical pre-GNOME archive summary

The earlier desktop generation used niri with wvkbd and a tablet-shell session on
seatd. Those components, their session plumbing and their input/OSK workarounds
are gone; keeping them as instructions would be wrong. All records from that era
(`B-001`–`B-148`, highest `B-148`) are preserved in git history and are summarised
here only so numbers stay traceable.

| Range | Topic | Why it is archived |
|---|---|---|
| `B-001`–`B-021` | early bring-up: boot image, panel selection, GPU firmware, first rootfs | superseded by the current U-Boot/ESP chain and the `linux-elish` package |
| `B-022` | DTB padding between kernel and DTB rejected by ABL | still binding, kept in full below (D-018) |
| `B-023`–`B-028` | niri/wayland session, seatd, tablet-shell startup | desktop removed |
| `B-029` | `systemd.gpt_auto=no` needed for dbus-broker | still binding, kept in full below |
| `B-030`–`B-048` | wvkbd OSK, niri output rotation, touch mapping | desktop removed; GNOME uses its own OSK |
| `B-049` | Bluetooth needs the full BT/HID config fragment | still binding, kept in full below |
| `B-050`–`B-096` | BT/Wi-Fi addressing, networking, power key | condensed into B-033/B-047/B-051/B-097 below |
| `B-098`–`B-148` | ABL boot-image size limits, initramfs/busybox, rootfs archive gates | superseded by D-019 unless listed below |

The only pre-GNOME records that still constrain the current tree are `B-022`,
`B-029` and `B-049`; each is kept in full below. Nothing in this table is an
instruction to restore a removed desktop.

## Active records

### B-022 — padding between the kernel and the DTB makes ABL refuse the image

**Status:** fixed; contract enforced by the builder and the tests (D-018).

- Symptom: ABL answers `Failed to load/authenticate boot image: Load Error` and
  the device falls back to fastboot, with no kernel output.
- Root cause: the boot image kernel segment contained page-alignment padding
  between `Image.gz` and the appended DTB. The vendor image is a plain
  concatenation (`cat Image.gz dtb`) with `append_dtb=true`.
- Fix: `scripts/make-bootimg.py` concatenates kernel and DTBs with no padding and
  reports the whole payload as `kernel_size`; `--verify` rejects an image whose
  byte after the gzip stream is not FDT magic. `build-uboot.sh` packs
  `u-boot-nodtb.bin.gz` by the same rule.
- Verification: `tests/test-bootimg.sh` (part of `tests/run.sh`) builds a padded
  variant and asserts the verifier and the error text both fail it.

### B-029 — `systemd-gpt-auto-generator` breaks dbus-broker's mount namespace

**Status:** fixed by the kernel cmdline; contract enforced by the loader entries.

- Symptom: `dbus-broker` fails to start or loses its namespace; services that
  need the bus do not activate.
- Root cause: without `systemd.gpt_auto=no`, systemd creates a `boot.automount`
  for the Android ESP partition; the failing automount tears down the broker's
  mount namespace.
- Fix: the cmdline carries `systemd.gpt_auto=no` (see `make-bootimg.py`
  `DEFAULT_CMDLINE` and the `options` line of every `systemd-boot` entry). `/boot`
  is mounted explicitly from `PARTLABEL=esp` in `configs/rootfs/etc/fstab`.
- Verification: the cmdline is asserted by the boot-image tests; the ESP loader
  entries are asserted by the ESP test. Device retest with the U-Boot chain is
  pending.

### B-033 — Wi-Fi missing after reboot: all-zero MAC

**Status:** device verified (cold-boot window fixed by B-163).

- Symptom: `wlp1s0` cannot be brought up; `ip link` shows an all-zero address.
- Root cause: `ath11k` hands the interface a zero address before the driver has
  a valid one, and NetworkManager then refuses the device.
- Fix: `wlp-mac.service` writes a serial-derived address before NetworkManager
  starts; `wlp-mac.timer` retries idempotently for the cold-boot window;
  `usr/local/bin/elish-wlan-mac` performs the write.
- Verification: device pass — non-zero address, NM usable without manual
  intervention.

### B-034 — speakers play the left channel only

**Status:** device verified 2026-12-05; repo misplacement corrected by B-159.

- Symptom: all eight CS35L41 amps emit the left channel, the right channel is
  silent.
- Root cause: the RX selector is not a slot index; the codec channel map was not
  set per left/right group by the machine driver.
- Fix: left group slot 0, right group slot 2 in the merged
  `configs/kernel/patches/0001-sm8250-per-codec-tdm-slots.patch`; `right_slot=2`
  is the default and is asserted by `build-kernel.sh`.
- Verification: after playing two seconds of stereo, i2c1 amps read back
  `00000102` and i2c3 amps `00000100` — the historically correct values.

### B-036 — speaker volume too low

**Status:** device verified by listening; gain figures not quantified.

- Symptom: maximum volume is quiet; manual gain is overwritten once a stream
  starts, and software amplification distorts.
- Root cause: UCM reset the previous gain (822/18) when enabling the device.
- Fix: eight amps at `Digital=865` (+6.00 dB) and `Analog=20` (+20.5 dB upper
  bound), `PCM Source DSP`, `DSP1 Preload`, DRE and the 4 ms soft ramp, in
  `configs/rootfs/usr/share/alsa/ucm2/Xiaomi/elish/HiFi.conf`. The protection
  path and calibration are preserved; B-174 explains why 865 rather than the
  historical `913` (+12 dB, which clipped above roughly 63% of the slider).
- Verification: listening confirmed working; `0x6000` reads back `0x00008184`
  (field +48 = ALSA 865). Acoustic metrics remain unquantified.

### B-049 — Bluetooth adapter appears but half its features are unusable

**Status:** fixed by the config fragment; device verified for adapter, pairing
and reconnection.

- Symptom: `bluetoothd` logs `kernel lacks bnep-protocol support`; headsets have
  no microphone, tethering and OBEX fail, some gamepads do not work.
- Root cause: the upstream postmarketOS config disables RFCOMM, BNEP and the
  Microsoft/AOSP extensions.
- Fix: `configs/kernel/fragments/60-bluetooth-full.config` re-enables RFCOMM,
  BNEP, `MSFTEXT` and `AOSPEXT`; the fragment is merged in filename order.
- Verification: device pass — controller published with a derived BD_ADDR,
  peripherals pair and reconnect. Individual profiles are not exhaustively
  retested.

### B-059 — repository/device drift loses fixes on rebuild

**Status:** resolved; rootfs is the source of truth.

- Symptom: a rebuilt image lost the right-channel fix and other local changes.
- Root cause: repository, device and documentation disagreed; the fix existed
  only on the device and in an older local tree.
- Fix: every hardware disposition (UCM, modprobe parameters, kernel patches,
  services) lives in `configs/`; `modprobe.d/50-snd-soc-sm8250.conf` carries
  `right_slot=2`; the 74-file overlay was compared file by file with the device.
- Verification: overlay comparison passed (B-163); only two build-time files
  (`packages.list`, `locale.gen.wanted`) are absent on the device, and
  `resolv.conf`/`locale.conf` are runtime/device-specific.

### B-131 — microphone capture is all zeros

**Status:** device verified — recording works.

- Symptom: capture returns silence; playback and capture may collide.
- Root cause: ADC1/ADC4 were never powered on, and the shared front-end
  conflicted with playback.
- Fix: ADC1/ADC4 switches plus an independent MultiMedia2 front-end exposed as
  PCM capture device 1; `patches/0002-sm8250-xiaomi-elish-wcd938x-capture.patch`.
- Verification: device pass with `arecord`; acoustic quality not quantified.

### B-132 — PipeWire microphone noise floor

**Status:** device verified; noise floor not quantified.

- Symptom: loud hiss on the microphone.
- Root cause: the default 24-bit path does not match this capture device.
- Fix: force S16LE for the microphone source only, in
  `etc/wireplumber/wireplumber.conf.d/61-elish-mic-format.conf`. Playback stays
  untouched.
- Verification: device pass by recording and listening.

### B-160 — sensor stack and CAMSS RAW chain on the new image

**Status:** device verified 2026-12-05 (accelerometer and ambient light work;
front and rear cameras deliver RAW frames; continuous capture no longer reboots).

- Sensor chain: physical sensor → SLPI `sensor_process` → QRTR/QMI service 400 →
  libssc → iio-sensor-proxy → GNOME.
- Fix: serve the vendor hexagonfs (pinned commit `51e9ac8`, ~28 MB, 289 files,
  fetched by `scripts/fetch-hexagonfs.sh`) from `hexagonrpcd`, then override its
  registry with this device's `/persist` data; registry files are indexed by
  msm-id/board-id, so copying another device's copy fails.
- The package provides only a static unit without a D-Bus activation file, so the
  builder creates the `multi-user.target.wants` link explicitly; otherwise GNOME
  never sees a sensor. A drop-in adds `Restart=on-failure`.
- Camera chain: rear OV13B10 (CSIPHY1 → CSID1 → VFE1 RDI0 → `/dev/video3`), front
  OV8856 (csiphy4 → `/dev/video0`). The depth sensor is disabled **and** both
  endpoints are detached — disabling the node alone leaves the unbound remote
  blocking CAMSS async completion (`0004-elish-depth-detach.patch`).
- Verification: `HasAccelerometer=true`, `HasAmbientLight=true`, ~3 Hz samples at
  ≈ 9.9 m/s², four-way rotation matching touch; front 3280×2464 = 10,131,968 B,
  rear 4208×3120 = 16,423,680 B, repeated captures without a reboot.
- Boundaries: no autofocus, no application-level capture. `EPIPE` has two causes —
  the sensor pad is `SGRBG10_1X10` (not `SGBRG10_1X10`) and the video node needs
  `--set-fmt-video=pixelformat=pgAA`. Tearing down a live pipeline with
  `media-ctl` triggers a CAMSS use-after-free and an immediate reboot; the helper
  refuses while busy.

### B-166 — Actions images lost setuid/setgid bits, so `sudo` was unusable

**Status:** fixed; host verified 2026-12-11, device retest pending a new image.

- Symptom: `sudo -n true` reports `/usr/bin/sudo must be owned by uid 0 and have
  the setuid bit set`; `sudo`, `su`, `passwd`, `pkexec`, `chsh`, `newgrp` are all
  0755 while directory setgid bits survive.
- Root cause: `normalize_rootfs_top_level()` ended with `chown -hR 0:0`, and
  `chown(2)` clears set-user-ID/set-group-ID even when the owner does not change.
  Unpacking was correct (`before restore: /usr/bin/sudo mode 4755`); the archive
  was already 0755.
- Fix: only rewrite entries whose uid/gid differ
  (`find ! -uid 0 -o ! -gid 0`); `scripts/lib/privileged-modes.awk` extracts
  entries carrying `s/S` from the `bsdtar -tvf` listings of bootstrap and package
  archives, and `restore_privileged_modes()` rebuilds them **after** `customise`,
  since a later `chown` would clear them again. `verify_privileged_modes()` checks
  sudo/su/passwd/pkexec, `unix_chkpwd` and `dbus-daemon-launch-helper` before
  packing, and `make_tarball` refuses an archive without `-rws ./usr/bin/sudo`.
- Verification: the first ordering attempt was caught by CI run 47663183701 at
  `verify_privileged_modes` (7 restored, still 0755), which located the `chown`;
  `tests/test-privileged-modes.sh` now exercises restore, verify-tree and
  verify-archive directly, including fail-closed cases.

### B-168 — right speaker silent: the TDM channel map landed in the wrong branch

**Status:** fixed; device verified for channel separation.

- Symptom: asymmetric output, right speakers silent; `dmesg` shows eight
  `ASoC: PRE_PMU: … Main AMP event failed: -110`.
- Evidence: `0x4820` (`CS35L41_SP_FRAME_RX_SLOT`) identical `00000100` on all eight
  amps; ftrace during playback shows `snd_soc_dai_set_channel_map` ×1 but
  `cs35l41_set_channels` ×0.
- Root cause: the new loop's context in
  `0001-sm8250-per-codec-tdm-slots.patch` matched `case PRIMARY_TDM_RX_0:` first,
  so `patch(1)` applied it there with fuzz. The elish speaker dai-link's
  `cpu/sound-dai` is 56 = `TERTIARY_TDM_RX_0`, so the code never ran. Same class as
  B-159: the patch exists but is not on an executed path.
- Fix: regenerate `0001` against the real source so the loop sits inside
  `TERTIARY_TDM_RX_0`; left/right groups come from the amp I2C address
  (0x40/0x43 right, 0x41/0x42 left, same address on two buses); default
  `left_slot=0 right_slot=2`. `build-kernel.sh` asserts after patching that the
  channel map and the component sysclk are inside `TERTIARY_TDM_RX_0` and that
  the file contains exactly one `for_each_rtd_codec_dais` in that branch.
- Verification: device registers as above; the awk guard fails the build when the
  hunk is misplaced.

### B-172 — no Auto Rotate switch in the quick settings

**Status:** config in tree, host verified, device verified 2026-12-11.

- Symptom: GNOME Shell 51.2's own Auto Rotate item never appears on this device,
  so rotation can only be changed by an external command.
- Root cause: the built-in item is visible only when mutter reports
  `panel-orientation-managed`, which is derived from the seat's touch mode, which
  comes from `SW_TABLET_MODE`. The elish device tree has only `SW_LID` and keys,
  so mutter never manages the panel.
- Fix: `usr/share/gnome-shell/extensions/elish-autorotate@elish` adds the item,
  binding `checked` (inverted) to
  `org.gnome.settings-daemon.peripherals.touchscreen orientation-lock` — the same
  key the shell's own item uses, no second state. `visible` is the inverse of
  `SystemActions can-lock-orientation`, so the extension hides itself if a future
  kernel reports touch mode. The default-enabled state is a schema override
  (`99-elish-shell.gschema.override`), not system dconf: a system value masks user
  values and list keys do not merge, which would also block the user's other
  extensions. `elish-autorotate` follows the same key with
  `gsettings monitor`, keeps sampling while locked but writes no transform, and
  reads the initial value before its first transform.
- Verification: `tests/test-autorotate-toggle.sh` (step g) loads the real
  `extension.js` against stub shell modules: 26 assertions covering enable,
  click-to-toggle, external change and disable, plus the service's lock/unlock
  behaviour and `glib-compile-schemas --strict`. Device: the switch works after a
  cold boot. Pending: the translated label and the lock/unlock latency figure.

### B-173 — BOE devices stop at the f2fs check on first boot

**Status:** config in tree, host verified 2026-12-11, device retest pending.

- Symptom: `elish-init: resize: fsck_rc=1 resize_rc=skipped`,
  `[FSCK] Unreachable nat entries [Fail] [0x22200]`, then a fatal stop without
  mounting `linux`. The kernel and panel driver are already running, so this is
  not a panel fault.
- Root cause: the bytes on the partition are not a complete image (truncated
  download, short `zstd -d`, interrupted flash). `Unreachable nat entries` with
  `[ASSERT] … footer.ino[0x0]` means the node blocks are zero. The delivery chain
  had no check of the unpacked `.img`: the `.zst` digest cannot see a short
  extraction, `flash-elish.sh` only compared an existing sidecar, and
  `make-f2fs-image-root.sh` shipped without running fsck.
- Reference numbers from the same CI 8 GiB image on a healthy CSOT device:
  `fs_blocks=2097152 → partition_blocks=51259904`,
  `valid_node_count = 0x22280` (139,904), `Unreachable nat entries [Ok..] [0x0]`,
  `fsck_rc=0 resize_rc=0`. The failing device reported `[Fail] [0x22200]`: only
  128 of 139,904 nodes reachable.
- Fix: the first-boot gate is preserved verbatim by the `elish-f2fs-resize`
  initcpio hook (fail-closed, all `[FSCK] … [Fail]` rows printed, recovery
  instructions, `/tmp/resize.log` → `/var/log/resize.log`);
  `make-f2fs-image-root.sh` runs the same probe before replacing an image and
  writes the sidecar of the unpacked `.img` only on success; `RESIZE_TARGET`
  failures stop immediately; the 12/0 sector-size patch is the last superblock
  writer; `flash-elish.sh` refuses an image whose superblock is inconsistent,
  even in dry-run.
- Verification: `tests/test-f2fs-image.sh` (step h) passes a real image and
  rejects both a truncated file and a same-size file whose tail was never
  written, printing the same five `[Fail]` rows seen on the device. Device first
  boot with the U-Boot/ESP chain is pending.

### B-174 — hiss at high volume: digital gain at the +12 dB ceiling

**Status:** config in tree (`865`, +6.00 dB), host verified, device updated.

- Symptom: sandy, fuzzy output that worsens as the slider rises.
- Root cause: the eight amps were initialised at ALSA `913` = +12.00 dB, the
  maximum of `AMP_VOL_PCM`. The desktop slider does not touch that control — UCM
  uses bare `PlaybackVolume` names, so `amixer` cannot find them and the slider is
  software volume. PipeWire's curve is cubic (`gain ≈ 60·log10(slider)`), so at
  ~63% the software attenuation (−12 dB) is exactly cancelled by the digital
  gain, and full-scale material clips at the DAC.
- Fix: `Digital PCM Volume` 913 → 865 (+6.00 dB) on all eight amps; `Analog=20`,
  `PCM Source DSP`, `DSP1 Preload`, DRE, the 4 ms soft ramp, the microphone
  section and the K81 calibration are unchanged. Loudness arithmetic: 865 at
  100% is 0 + 6 + 20.5 = +26.5 dB, clean up to ~79% of the slider.
- Two numbering schemes, do not mix: `817`/`865`/`913` are ALSA control values
  (`0x331`/`0x361`/`0x391`); the `AMP_VOL_PCM` field in register `0x6000` is
  +48 (`0x30`, shifted left 3 → `0x180`, read back `0x8184`; 817 reads
  `0x8004`, 913 reads `0x8304`).
- Expected side effect: low-level material (peaks below −12 dBFS) is 6 dB quieter
  than before and no longer clips; not a regression.
- Verification: `static_checks()` asserts eight × 865, eight × Analog 20, eight ×
  DSP preload, eight × DRE, eight × `PCM Source DSP`, and that neither 913 nor 817
  appears in the UCM file; changing one amp turns the check red. Device readback:
  eight × 865, eight × 20, `0x6000 = 0x00008184`.

### B-175 — CS35L41 power-up/power-down handshake timeouts (open)

**Status:** open, monitored. The silence part is fixed in B-176; this entry keeps
the residual `-110` / `-42` noise.

- Symptom: `cs35l41 … Enable(0/1) failed: -110` and
  `Wake failed, re-enter hibernate: -42` in `dmesg`.
- Finding (2026-12-11): `Enable(1) failed: -110` alone is inherent noise — a boot
  with working audio also produced 24 of them — so it cannot explain silence. The
  mechanism behind permanent silence is B-176. `0x00400000` (`IRQ1_STATUS1` bit
  22) has no definition in `include/sound/cs35l41.h` and is not power-up evidence.
- Still unexplained: `Enable(0) failed: -110` on the power-down path (seen when
  WirePlumber restarts) and `-42` (`-ENOMSG`) from `cs35l41_exit_hibernate()`,
  which also occurred on a boot with working audio.
- Current device state (2026-12-12): eight `Enable(0) failed: -110` per boot,
  clustered between 00:52:38 and 00:52:46, i.e. in the `POST_PMD` power-down phase
  right after card probe and before the user session; `no backend DAIs enabled`
  once at the same moment; zero during playback; zero `Wake failed`. Not worse
  than the previous kernel.
- Rule: never re-introduce "clear `GLOBAL_EN` on timeout" (B-176 root cause 2).

### B-176 — speaker silence: the CS35L41 PLL reference clock was never configured

**Status:** device verified 2026-12-12. Fixed by giving the codec its component
sysclk in the `TERTIARY_TDM_RX_0` branch; the fix now lives in the merged
`0001-sm8250-per-codec-tdm-slots.patch` (the separate `0008` patch was removed in
the clean architecture).

- Symptom: playback is silent while `pcm0p` reports `RUNNING`,
  `TERT_TDM_RX_0 Audio Mixer MultiMedia1` is `on`, and all eight amps show
  `865 / 20 / DSP / DRE`; every amplifier's `0x2014` reads `0x00000000`.
- Root cause 1 (missing call): `TERTIARY_TDM_RX_0` called only
  `snd_soc_dai_set_sysclk()` (`cs35l41_dai_set_sysclk()` writes only
  `TST_FS_MON0/1`) and never `snd_soc_component_set_sysclk()`, which is what
  programs `PLL_CLK_CTRL`. `PLL_CLK_CTRL(0x2c04).REFCLK_FREQ` therefore stayed at
  `0` = 32.768 kHz instead of the 12.288 MHz TDM BCLK, the PLL never locked and
  the power-up handshake waited for `PUP_DONE` forever.
  Evidence: across 8 amps × 11 rounds of `PUP timed out`, `PLL_CLK_CTRL` was
  always `0x00000010` (`CLK_EN=1`, `CLK_SEL=SCLK`, `REFCLK_FREQ=0`) and never
  `0x00000670` (`0x33 << 5 | 0x10`; 12,288,000 maps to `0x33` in
  `cs35l41_pll_sysclk[]`). Reference implementation: `sof_cirrus_common.c` calls
  both setters for the same codec. Timing is not an issue: `__soc_pcm_prepare()`
  runs `snd_soc_pcm_dai_prepare()` (which starts the TDM BCLK) before
  `STREAM_START` triggers `PRE_PMU`/PUP, so configuring the PLL in `startup` is
  both early enough and late enough.
- Root cause 2 (regression, kept on record): the previous `0008` treated that
  *false* timeout as a fault — it ran `cs35l41_pup_drop_global_en()` after a
  timeout and, after four failed retries, left all eight amps at `GLOBAL_EN=0`.
  Device counts: `Enable(1) failed` 400, `PUP timed out` 88,
  `PUP retry failed after 4 attempts` 72, `PUP retry succeeded` 0,
  `PUP retry skipped` 0, reproduced across five minutes and still broken when
  replaying 180 ms–5 min later. Counter-evidence: a kernel without the
  clear-`GLOBAL_EN` behaviour had working audio with 24 `Enable(1) failed`
  occurrences (B-175). **No form of "clear `GLOBAL_EN` on timeout" may return.**
- Fix: in the single `for_each_rtd_codec_dais` loop of `TERTIARY_TDM_RX_0`, call
  `snd_soc_component_set_sysclk(codec_dai->component, CS35L41_CLKID_SCLK, 0,
  TDM_BCLK_RATE, SND_SOC_CLOCK_IN)` and tolerate `-ENOTSUPP` (non-CS35L41 codecs
  have no such callback). `build-kernel.sh` asserts that both the channel map and
  this call are inside `TERTIARY_TDM_RX_0` and that exactly one
  `for_each_rtd_codec_dais` exists there. `tests/run.sh` asserts the behavioural
  markers (`CS35L41_CLKID_SCLK`, `TDM_BCLK_RATE`, `sm8250.c`) and the absence of
  `drop_global_en`.
- Verification (host): patch applies cleanly after `0007`; `tests/run.sh` 9 steps,
  0 failed, including `ok cs35l41 component sysclk patch (B-176)`; a clean
  re-extract applied all seven patches and the new call landed in the TERTIARY
  branch.
- Verification (device, 2026-12-12, read-only collection on a live `elish`):

| Metric | Previous kernel | Fixed kernel |
|---|---|---|
| `Enable(1) failed: -110` | 400 | **0** |
| `PUP timed out` | 88 | **0** |
| `PUP retry failed after 4 attempts` | 72 | **0** (code no longer present) |
| `TDM component sysclk err` | path absent | **0** |
| 8 × `0x2c04` `PLL_CLK_CTRL` | `0x00000010` | **`0x00000670`** (8/8) |
| 8 × `0x6000` | `0x00008184` (865) | `0x00008184` (865) |
| Audio on cold boot without interaction | silent | **works immediately** |

  The kernel timestamp of the tested build matched the local `44e023d` build,
  ruling out a stale `boot_b`. The `0x10 → 0x670` transition is the direct causal
  evidence; the counter drop and the audible result agree with it. A single frame
  of `0x2014 = 1` during playback was not captured (no stream existed inside the
  sampling window) and is non-blocking.
- Rule for the future: check `0x2c04` before blaming gain, UCM or PipeWire; if it
  is `0x670` and there is still no sound, inspect `0x10018`/DSP MBOX next rather
  than reverting to the `GLOBAL_EN` hack.

### B-177 — rootfs chroot build detached host `/dev/shm` (desktop/EGL crash)

- Symptom (host, 2026-12-12): immediately after `scripts/build-rootfs.sh`
  finished its chroot `mkinitcpio` stage (`09:09:27`), systemd deactivated
  `...-.build-rootfs-tree-dev-shm.mount` (plus `-dev-pts`, `-dev-mqueue`,
  `-dev-hugepages`, `-proc`, `-sys`, `-dev`) and detached the host's `/dev/shm`
  mount. `/dev/shm` fell back to a `0755 root:root` directory on `devtmpfs` with
  ~4 MiB unusable space, breaking all Chromium/Wayland/EGL clients (`kitty`,
  `antigravity`, `quickshell`, `grim`) until host reboot.
- Root cause: `rootfs_run()` in `scripts/build-rootfs.sh` ran
  `mount --rbind /dev "$TREE/dev"` and `mount --rbind /proc "$TREE/proc"` inside
  the host's mount namespace, followed by `umount -l "${mounted[i]}"`. On
  systemd hosts `/dev` is a `shared` mount peer group (`shared:2`), so recursive
  bind mounts joined that peer group and lazy-unmounting propagated back to the
  host, detaching host `/dev/shm` and `/dev/pts`.
- Fix:
  - Rewrote `rootfs_run()` in `scripts/build-rootfs.sh` to execute inside an
    isolated private mount namespace (`unshare --mount --propagation private`),
    mounting a private `tmpfs` on `$TREE/dev` populated only with single-node
    bind mounts (`null zero full random urandom tty console ptmx`) + standard
    `/dev/{fd,stdin,stdout,stderr}` symlinks + fresh private `devpts`
    (`/dev/pts`), `tmpfs` (`/dev/shm`), `proc`, and empty `tmpfs` (`/sys`). The
    kernel reaps all chroot mounts atomically on exit with zero host-visible
    `.mount` units and zero `mount --rbind` / `umount -l`.
  - Added `--propagation private` and removed the redundant `umount -l` trap in
    `scripts/build-kernel-pkg.sh`'s `unshare` chroot path.
  - Added a static guard in `tests/run.sh` forbidding `mount --rbind` and
    `umount -l` anywhere under `scripts/`.
- Verification (host, 2026-12-12, after a full `build-rootfs.sh` + `mkinitcpio` +
  `make-esp-image.sh` + `make-f2fs-image-root.sh` + `collect-manifest.sh` run):
  - `findmnt -T /dev/shm` → `/dev/shm tmpfs tmpfs rw,nosuid,nodev,inode64,huge=advise,usrquota`
  - `df -h /dev/shm` → `tmpfs 16G 33M 16G 1% /dev/shm`
  - `stat -c '%a %U:%G %n' /dev/shm` → `1777 root:root /dev/shm`
  - `systemctl list-units --all --no-pager | grep build-rootfs-tree` → empty (0 leftover mount units)
  - `tests/run.sh` → `ok no unsafe mount --rbind or umount -l in scripts/ (B-177)`.

## Closed records kept for traceability

| ID | Subject | Outcome |
|---|---|---|
| B-097 | single `EVIOCGRAB` node cannot protect all power-key sources | logind `HandlePowerKey` policy; never inject `KEY_POWER` remotely |
| B-121 | charge power reported as half | sum every `type=Battery`; PM8150B excludes the charge pump |
| B-145 | `sload` corrupted large files (same size, broken ELF) | root/loop/`tar` path, fail-closed exits, per-file comparison |
| B-148 | rootfs lost libraries after first-boot resize, PID 1 exited | read-only pre-check before growing; no mount on failure |
| B-155 | package group ownership flattened to 0:0 | numeric owner/mode preserved through unpack, archive and image |
| B-156 | special-bit restore expression mis-built | `privileged-modes.awk`; superseded by B-166 ordering fix |
| B-157 | rootfs used the trimmed initramfs module set | full `modules.tar.zst` for rootfs, trimmed set only for the initramfs |
| B-158 | fakeroot stale stat truncated the archive while `zstd -t` passed | `.part` archive, `zstd -t` + `tar -tf` + entry-count cross-check |
| B-159 | right channel silent: fix applied in an unexecuted PRIMARY branch | loop moved to TERTIARY; same class as B-168 |
| B-162 | accelerometer enumerated but zero samples | SLPI/hexagonrpcd/libssc chain; claim race and udev matrix fixed |
| B-163 | Wi-Fi/BT addressing and distribution | serial-derived addresses, `cloned-mac-address=permanent`, scan randomisation |
| B-164 | GNOME About page shows a blank processor | local `libgtop` falls back to `lscpu --parse=cpu,modelname` |
| B-165 | Actions images failed the first-boot f2fs check | superseded by `mkinitcpio` hooks carrying the verified tools |
| B-167 | Actions images lacked `hexagonrpcd` | daemon built in CI and injected via the device overlay |
| B-169 | power-profile service startup and missing cpuset prerequisite | fixed in `elish-powerprofiles` and `schedplace` |
| B-170 | Mutter KMS thread had no realtime priority | `rtkit` added to the package list |
| B-171 | 120 Hz panel clock truncation and per-frame HDR logging | patch `0007`; log noise removed |
