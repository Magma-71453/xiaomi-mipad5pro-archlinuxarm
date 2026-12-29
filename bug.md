# Defect ledger

This is the only defect ledger for the repository. Entries are numbered `B-nnn`
ascending; each records symptom, root cause, fix and verification, and separates
historical evidence from current retests. The pre-GNOME desktop generation
(niri, tablet-shell, wvkbd, seatd) is archived below as a summary; its full text
stays in git history.

**Current state:** the GNOME image has passed real-device acceptance — GDM →
GNOME 51.2, touch keyboard, audio, auto-rotation, Wi-Fi/BT with derived MACs,
suspend/resume, tmpfs logging with `fstrim` masked, first-boot keyring, colour-mode
switching, camera RAW frames. The `7.3.8-2` kernel package (12 patches
including `0012`) passed Debug Mode, two consecutive warm reboots (B-205
fixed) and Standard Daily Mode stress on the CSOT unit on 2026-12-18
(B-208). The packaged-kernel boot chain (U-Boot →
`systemd-boot` → ESP → `linux-elish`) completed on hardware for the first time on
2026-12-12 on the CSOT unit, including the first-boot resize; that check is one
unit, one panel and one image, and BOE remains untested. Commands and results are
in [docs/device-verification.md](docs/device-verification.md); entries below that
post-date the CSOT check are host-verified only and say so. Host-side bootstrap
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
- Fix (historical; updated by B-221): left group slot 0, right group slot 1 in
  the merged `configs/kernel/patches/0001-sm8250-per-codec-tdm-slots.patch`;
  `right_slot=1` is the default and is asserted by `build-kernel.sh`.
- Verification: after playing two seconds of stereo, left/right amps read back
  `00000100` / `00000101` (slot 0/1) — see B-221.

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
  `right_slot=1` (B-221); the 74-file overlay was compared file by file with the device.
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
  `TERTIARY_TDM_RX_0`; left/right groups now come from the DT `sound-name-prefix`
  (B-221 corrected this from the broken I2C address parser); default
  `left_slot=0 right_slot=1`. `build-kernel.sh` asserts after patching that the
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
- Still unexplained -> source-audited (2026-12-16, `sound/soc/codecs/cs35l41-lib.c`):
  - `Enable(0) failed: -110` (`-ETIMEDOUT`): all 8 amps use `CS35L41_INT_BOOST`
    (`cirrus,boost-type = <0>`). During DAPM `POST_PMD`, `cs35l41_global_enable(0)`
    clears `GLOBAL_EN` and polls `CS35L41_PDN_DONE_MASK` for 100 ms; when
    `q6afe-dai` stops the `TERTIARY_TDM_RX_0` BCLK before the soft ramp-down
    finishes (e.g. WirePlumber restart), the PLL loses its reference and
    `PDN_DONE` times out.
  - `Wake failed, re-enter hibernate: -42` (`-ENOMSG`): on runtime resume,
    `cs35l41_exit_hibernate()` sends `CSPL_MBOX_CMD_OUT_OF_HIBERNATE` and checks
    `CS35L41_DSP_MBOX_2 == CSPL_MBOX_STS_PAUSED`. If an amp misses the initial
    wake across the 8-amp I2C buses, `cs35l41_set_cspl_mbox_cmd()` returns
    `-ENOMSG`, the 5-cycle retry loop re-arms `WAKESRC_CTL` + `PWRMGT_CTL=0x3`,
    and the next cycle recovers without hitting `"Timed out waking device"`.
  - Keep stock hibernate behaviour unless power draw and suspend/resume are
    re-verified on hardware (see `docs/audio.md`).
- Current device state (2026-12-12): eight `Enable(0) failed: -110` per boot,
  clustered between 00:52:38 and 00:52:46, i.e. in the `POST_PMD` power-down phase
  right after card probe and before the user session; `no backend DAIs enabled`
  once at the same moment; zero during playback; zero `Wake failed`. Not worse
  than the previous kernel.
- Device observation (CSOT, 2026-12-17, 7.3.8): before playback
  `Enable(0) failed = 8`, `Enable(1) failed = 0`, `Wake failed = 0`. A 2 s
  48 kHz 440 Hz stereo tone played through PipeWire 1.6.12 to the speaker sink
  (`pw-play`, rc=0, elapsed 2.242 s); after playback the counts were unchanged
  (8/0/0) with no new cs35l41 errors. Audible output is not verifiable remotely.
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

### B-178 — stuck at the first logo, repeatedly, after flashing the ESP (cause not established)

- Symptom (device, CSOT unit, reported 2026-12-12): after flashing
  `esp-csot.img` and rebooting, the tablet sat at the **first logo and came back to
  it again and again** instead of reaching a menu or a console. No tty ever
  appeared. The bootloader was then entered manually to recover.
- What is **not** known, and must not be invented later: no serial capture, no
  loader-menu screenshot, no `pstore` dump and no hash of the `u-boot.img`/ESP that
  was on the device at that moment. The exact stage that looped — U-Boot itself,
  the EFI loader scanning the ESP, the kernel, the initramfs hook or PID 1 — is
  therefore **not established**, and no single cause may be asserted for it.
- What changed between that attempt and the success on the same machine (a bundle,
  applied together, so **not** a bisect):
  1. `board/qualcomm/qcom-phone.config` merged under `qcom_defconfig` in
     `scripts/build-uboot.sh` (the phone config carries the SM8250 phone
     environment the tablet needs).
  2. `CONFIG_TEXT_BASE` and the console settings pinned in
     `configs/uboot/elish.config`, so the load address matches the kernel contract
     and U-Boot has a working pre-console path.
  3. GNU `ld.bfd` enforced instead of whatever the compiler defaulted to (B-184):
     `.bss` `OVERLAY` and `.efi_runtime_rel` must survive the link.
- Inference, explicitly labelled as such: any of the three could break the boot
  this way. The strongest in-tree statement is written in
  `configs/uboot/elish.config` itself: without `CONFIG_TEXT_BASE=0x80000000` the
  ARM64 text offset wraps and "Qualcomm ABL crashes/reboots before U-Boot
  executes" — a reset loop at the very first screen; the same file pins
  `CONFIG_PANIC_HANG` because without it U-Boot "silently reboots" instead of
  showing an error, which is also the shape observed. A fragmented `.bss`
  (`ld.lld`) or a missing `qcom-phone.config` could produce a comparable early
  failure. The later success on the same unit proves the bundle works; it does not
  prove which member fixed it.
- Also consistent with the observation, and closed on their own evidence: the
  B-173 hook stopping the boot (B-180 removed one way the gate itself misbehaved),
  and the premature probes of B-179 — but a failed probe makes a device unusable,
  it does not reboot the unit, so B-179 is not a candidate for the loop.
- What the next occurrence needs, so a future entry can name the stage instead of
  the symptom: a serial console (or a photo at the moment it resets), the
  `u-boot.img` sha256 and ESP sha256 that are on the device, `elish.noresize=1` on
  the kernel command line to take the resize hook out, and `/sys/fs/pstore` read
  after the device finally stops.
- **Status:** resolved by the bundled U-Boot changes above and confirmed by the
  2026-12-12 CSOT acceptance; the cause is inference, not a bisect, and this entry
  must stay open in the "cause not established" sense. Do not attach a single fix
  to it.

### B-179 — the initramfs probes touch and remoteproc before the firmware tree exists

- Symptom (device, reported before the 2026-12-12 build): an image whose early
  `MODULES=` carried `nt36523_ts` and `qcom_q6v5_pas` came up with the touch
  panel reporting `fw_ver=0` (no touch input) and with `adsp`, `cdsp` and `slpi`
  not started; reloading the modules after boot brought them up. The only record
  in the repository is the drop-in comment rewritten with this fix; no captured
  serial or `dmesg` transcript of that boot exists here.
- Root cause: `MODULES=` in
  [configs/rootfs/etc/mkinitcpio.conf.d/elish.conf](configs/rootfs/etc/mkinitcpio.conf.d/elish.conf)
  forces the module, and its dependencies, into the initramfs, where udev
  coldplug loads them before `switch_root`. Both drivers request firmware inside
  `probe()`: `nt36523_ts` wants
  `novatek/nt36523-{csot,boe}.bin`, `qcom_q6v5_pas` wants
  `qcom/sm8250/xiaomi/elish/{adsp,cdsp,slpi}.mbn`. That tree lives on the root
  filesystem under `/usr/lib/firmware`; the initramfs carries only the GPU
  firmware from the `elish-firmware` hook. The request therefore fails with
  `-ENOENT`, the probe returns an error before the root is mounted, and nothing
  retries the probe once the firmware is readable, so the devices stay dead.
- Fix (working tree, not committed): trim the early set to what the initramfs
  actually needs — `panel-novatek-nt36523 msm ufs_qcom`. `nt36523_ts`,
  `qcom_q6v5_pas` and `spi-geni-qcom` (which only served the touch controller
  bus) load from the real root after `switch_root`, when `/usr/lib/firmware` is
  mounted. The panel and GPU drivers stay early because the display must come up
  before the root is mounted.
- Verification:
  - Rootfs completeness (host, 2026-12-12): the packaged tree still ships
    `usr/lib/modules/7.2.0/kernel/drivers/input/touchscreen/nt36523/nt36523_ts.ko.zst`
    and `…/remoteproc/qcom_q6v5_pas.ko.zst`, plus
    `usr/lib/firmware/novatek/nt36523-{csot,boe}.bin` and
    `usr/lib/firmware/qcom/sm8250/xiaomi/elish/{adsp,cdsp,slpi}.mbn` — the
    drivers are deferred, not removed.
  - Initramfs contents (host, 2026-12-12 11:34 build):
    `lsinitcpio -l output/20261212/boot/initramfs-linux-elish.img` lists 409
    entries, including `panel-novatek-nt36523.ko.zst`, `msm`, `ufs_qcom`,
    `fsck.f2fs`, `resize.f2fs`, and no `nt36523_ts.ko` and no
    `qcom_q6v5_pas.ko`.
  - Device (2026-12-12, CSOT): pen and touch digitizers enumerated, touch usable
    by hand, panel firmware `0x1A`, `adsp`/`cdsp`/`slpi` running — see
    [docs/device-verification.md](docs/device-verification.md).
  - Guard: `tests/test-esp-and-initcpio.sh` rejects an active
    `nt36523_ts`/`qcom_q6v5_pas` in the drop-in. Host, 2026-12-12 (after the
    `fsck.fat` stdin fix): `timeout 300 bash tests/test-esp-and-initcpio.sh <
    /dev/null` → rc 0, `== test-esp-and-initcpio: 111 checks, all passed ==`,
    including `PASS nt36523_ts and qcom_q6v5_pas wait for switch_root (no -ENOENT
    firmware probe)`.
- **Status:** fixed in the working tree, device-confirmed on the 2026-12-12 CSOT
  image; the pre-fix failure itself was never captured as a log.

### B-180 — the resize hook calls `tr`, which the initramfs busybox does not ship

- Symptom: with the pre-fix install hook the first-boot resize is a silent no-op. The
  root filesystem stays at the image size (2,097,152 blocks = 8 GiB) on the
  ~195 GiB `linux` partition, the B-173 fsck gate is never evaluated, and nothing
  in the log says so: the hook prints `resize: no f2fs signature on <dev>,
  skipping` and the boot continues. The 8 GiB root is invisible until the disk
  fills. This symptom is reproduced on the host against the delivered image
  (below); it is not a captured device log.
- Root cause: `elish_f2fs_blocks()` in
  [configs/rootfs/usr/lib/initcpio/hooks/elish-f2fs-resize](configs/rootfs/usr/lib/initcpio/hooks/elish-f2fs-resize)
  reads the f2fs magic as `od -An -tx4 -j1024 -N4 "$1" | tr -d ' \n'` (lines
  105 and 107) and treats anything other than `f2f52010` as "not f2fs". drzee's
  `mkinitcpio-busybox` compiles neither `od` nor `tr`, and the install hook's
  applet loop only covered `awk od sync`, so the initramfs shipped a real `od`
  but no `tr` at all. The pipeline produced no output, `magic` was empty, the
  signature test failed and the hook took its "skip" branch — a silent no-op
  instead of the fail-closed behaviour the same file documents.
- Evidence that the applet is absent: `qemu-aarch64-static -L . ./usr/bin/busybox
  --list` on the busybox extracted from the delivered initramfs prints 147
  applets and `tr` and `od` are **not** among them, while `awk` and `sync` are.
  In the same image `usr/bin/awk` and `usr/bin/sync` are symlinks to `busybox`,
  while `usr/bin/tr` (68,048 B) and `usr/bin/od` (133,616 B) are real aarch64 ELF
  binaries — the install hook only adds a real binary when `busybox --list`
  lacks the applet, so exactly those two were the missing ones.
- Fix (working tree, not committed): add `tr` to the applet loop in
  [configs/rootfs/usr/lib/initcpio/install/elish-f2fs-resize](configs/rootfs/usr/lib/initcpio/install/elish-f2fs-resize),
  so a real `tr` is installed when the applet is missing and `awk`/`sync` stay
  busybox symlinks (no coreutils/gawk libraries pulled in).
- Verification:
  - Host reproduction of the defect (2026-12-12): running the two-line magic test
    from the hook against the delivered `linux-rootfs-f2fs.img` with `tr` absent
    from `PATH` prints `tr: not found` and then
    `no f2fs signature (magic='')`, i.e. the hook's skip branch; with `tr`
    present the same test prints `f2fs detected, blocks=2097152` — exactly the
    block count the device then grew from.
  - Device (2026-12-12, CSOT): the first boot grew f2fs from 2,097,152 to
    51,250,944 blocks (8 GiB → ≈195.5 GiB) with `fsck_rc=0` and `resize_rc=0`,
    i.e. the gate ran and wrote, and the boot continued.
  - Guard: `tests/test-esp-and-initcpio.sh` asserts the `tr` applet check. Host,
    2026-12-12: the same 111-check run prints `PASS the install hook checks tr
    applet/binary (found: tr)`.
  - Image/source ordering: the drop-in and the install hook have mtime
    `11:31:36`, the image `output/20261212/boot/initramfs-linux-elish.img` was
    built at `11:34:25`, so the delivered image contains the fix;
    `lsinitcpio -l` lists 409 entries including `usr/bin/tr`, and the extracted
    `usr/bin/tr` is an aarch64 ELF binary, not a dangling applet symlink.
- **Status:** fixed and device-confirmed on the 2026-12-12 CSOT image. The
  linking of that device run to this build is inferred from the recorded kernel
  `7.2.0` and the build directory, not from a sha256 comparison on the device.

### B-181 — the release f2fs gate could publish without the 4096-byte contract, and skipped a `.zst`-only tree entirely

- Symptom: the release gate ran the raw image through
  `check-f2fs-image.sh --expect-label linux --probe` but **without**
  `--require-sectorsize 4096`, so the f2fs superblock 12/0 contract was never
  compared with the partition. With no `fsck.f2fs` on the host it fell back to a
  superblock-only check, logged "only the superblock check ran" and **continued
  to publish**. A `.zst`-only release tree — the normal CI shape, because the raw
  file is deleted after compression — was not gated at all: it logged
  "decompress it first" and staged the `.zst` plus any pre-existing `.sha256`
  verbatim. The only 4096-byte assertion that did run in the release script was
  the ESP FAT BPB, which is a different filesystem's contract.
- Root cause: the release path duplicated a weaker copy of the CI gate instead of
  running it, and treated a missing `fsck.f2fs` as a reason to lower the check
  rather than to stop.
- Fix (working tree, not committed): the release gate is now the CI gate —
  `check-f2fs-image.sh --expect-label linux --require-sectorsize 4096 --probe`.
  A missing `fsck.f2fs` is fatal. A `.zst`-only tree is decompressed into
  `--probe-dir` and gated; its `.img.sha256` must match the unpacked bytes or the
  release stops; the published sidecar is written from the gated digest instead
  of being copied. A rootfs archive with no `img`/`img.zst` is refused. New
  `scripts/build-release.sh --gate-image IMG|IMG.zst` runs only that gate and
  prints the unpacked sha256.
- Verification (host, 2026-12-12): `bash tests/test-f2fs-image.sh` → 16 pass, 0
  fail, 0 skip, including five new release-gate fixtures (raw image accepted and
  digest printed; 512-byte-sector image rejected; `.img.zst` decompressed and
  accepted; foreign `.sha256` rejected; truncated `.zst` rejected). `bash -n` on
  every changed script and `--help` ranges re-checked. Manual: a non-f2fs file and
  a fake `.zst` both return rc 1 with the reason named and the probe temp removed.
- Not run: the global suite by the author, a full `build-release.sh` (needs
  kernel and U-Boot), any 8 GiB image, any device. `output/` untouched.
- **Status:** fixed, host-verified.

### B-182 — the rootfs build defaulted to `sload.f2fs` and a 16 GiB image

- Symptom: `scripts/build-rootfs.sh` produced the root image with `sload.f2fs` by
  default. `sload` is exactly the tool that corrupted large files with an
  identical size and a broken ELF (B-145), and its output cannot be gated the way
  the loop/`tar` path can. The default image size was 16 GiB while
  `make-f2fs-image-root.sh` and D-010 use 8 GiB, so the two producers disagreed.
- Fix (working tree, not committed): `SLOAD_IMAGE=0` is the default — archive,
  boot assets and ESP only, never `sload`; `--with-sload` is the explicit legacy
  opt-in; `--tar-only` stays accepted as a no-op so existing CI and docs keep
  working; `IMG_SIZE` default is 8 GiB.
- Verification (host, 2026-12-12): `build-rootfs.sh --help` matches the new
  options, `bash -n` clean, and the static policy check in `tests/run.sh` asserts
  `SLOAD_IMAGE=0`, the `--with-sload` arm, the help text and the absence of
  `default 16G`.
- **Status:** fixed, host-verified; no image was built by this change.

### B-183 — `linux-elish-headers` could ship build-host Kbuild helpers

- Symptom: `linux-elish-headers` declares `arch = aarch64`, yet the package can
  contain x86-64 `scripts/basic/fixdep` and `scripts/mod/modpost`. It installs
  cleanly and only fails later, on the device, at the first out-of-tree module
  build with `cannot execute binary file: Exec format error` — a packaging defect
  that looks like a kernel or toolchain defect.
- Root cause: `install_headers_tools()` in `scripts/build-kernel.sh` ended with
  `WARN: no aarch64 GCC sysroot …; Kbuild helpers are build-host executables`
  and returned 0 when `$HEADERS_SYSROOT` (default `.build/aarch64-chroot`) had no
  `usr/lib/gcc/aarch64-*/<ver>/crtbeginT.o`, leaving the kernel build's own
  host-arch helpers in the exported headers tree; on a native aarch64 host it
  returned before any check at all. `scripts/build-kernel-pkg.sh` staged
  `<kernel-out>/headers` or `--headers-tar` without looking at the ELF machine,
  so `makepkg` satisfied `arch=('aarch64')` with `CARCH=aarch64` and produced the
  wrong-arch package. Nothing compared helper architecture with the target, and a
  build host cannot notice by running the binary.
- Fix (working tree, not committed):
  - new `scripts/lib/elf-arch.sh`: `elf_arch <file>` prints
    `aarch64`/`x86-64`/`unknown` from the ELF `e_machine` using `od` only; it is
    covered by the `scripts/lib/*.sh` `bash -n` static check.
  - new `scripts/check-kernel-headers.sh` (`--headers`/`--root`/`--tar`/`--pkg`,
    `--krel`): one gate proving a headers tree is aarch64-usable — kernelrelease
    against the directory and `--krel`, `Makefile` plus non-empty `Module.symvers`,
    mandatory fixdep+modpost, every present helper aarch64, and for `--pkg` also
    `pkgname`, `arch=aarch64`, `usr/lib/modules/<krel>/build`, `usr/src/linux-elish`.
  - `scripts/build-kernel.sh`: `prepare_headers_tools()` runs at the top of
    `main()`, before `--rebuild` deletes `$OBJ_DIR` and before fetch/compile, and
    dies when a cross host has no aarch64 GCC sysroot; the export runs the new
    gate on the staging root; `--help` documents the requirement.
  - `scripts/build-kernel-pkg.sh`: the same gate on the staged headers tree before
    `makepkg`.
  - `scripts/build-rootfs.sh` (kernel-package stages only): re-checks the tree that
    actually landed in the image, including one from a reused boot artifact, and
    passes `--krel "$krel"` so the gate also fails when the headers tree's
    `include/config/kernel.release` disagrees with the kernelrelease of the
    `linux-elish` package installed into the same tree.
  - `tests/test-kernel-headers.sh` (21 checks, fixtures only, no compiler),
    registered in the static-check loop and the `--help` list; `docs/rebuild.md`
    gains the "Kernel headers and their Kbuild helpers" section.
- Verification (host x86_64, 2026-12-12, scratch dirs under `/tmp`; `output/*`
  mtimes unchanged):
  1. Before the fix, `HEADERS_SYSROOT=/tmp/does-not-exist bash
     scripts/build-kernel.sh --headers-only` returned **rc 0** and its
     `linux-headers-7.2.0.tar.zst` carried `scripts/mod/modpost` as
     "ELF 64-bit LSB pie executable, x86-64, dynamically linked".
  2. After the fix the same command returns rc 1 with `ERROR: no aarch64 GCC
     sysroot under /tmp/does-not-exist …` and creates no `$OUT_DIR`.
  3. `--rebuild` with that sysroot returns rc 1 and a sentinel file in
     `$BUILD_DIR/obj` survives — the preflight precedes the clean.
  4. With the real sysroot the export returns rc 0 and both helpers are "ARM
     aarch64, statically linked"; fixdep BuildID `9b001a81…` matches the shipped
     `output/20261212` package and modpost is byte-identical across two runs.
  5. A simulated native aarch64 host (`uname` shim) fed the x86-64 helpers tree
     is rejected as well, so the native path no longer trusts the tree.
  6. `build-kernel-pkg.sh` with the x86-64 headers tar returns rc 1 before
     `makepkg`; with a tree missing fixdep it returns rc 1 `headers tree is
     missing scripts/basic/fixdep`.
  7. The delivered `output/20261212/kernel/linux-headers-7.2.0.tar.zst` passes
     the gate: both packages build (30,658,082 B / 11,785,402 B), the packaged
     `scripts/mod/modpost` is aarch64 static, `.PKGINFO` says `arch = aarch64`.
  8. `bash -n` clean for every `scripts/*.sh` and `scripts/lib/*.sh`.
- Not verified: the device-side consequence — a real `make -C
  /usr/lib/modules/7.2.0/build M=<module> modules` with the fixed package on
  hardware — was not run; no kernel was compiled in this slice, only the headers
  export from an existing object tree. The gate itself is covered by
  `tests/test-kernel-headers.sh` (21 checks, fixtures), but the author did not run
  the global suite.
- **Status:** fixed in the working tree, host-verified; device unverified.

### B-190 — packaging `linux-elish` in the Actions chroot could not work

- Symptom: on a host without a host `makepkg` (the GitHub runner case) the chroot
  packaging backend failed in three layers, each hiding the next:
  1. it created `$CHROOT/mnt/…` as the runner user below a root-owned bootstrap →
     `EACCES`;
  2. `unshare --map-root-user` then ran `makepkg` as (mapped) root, and makepkg
     refuses root (`rc 10`);
  3. past that, the staged prebuilt tree carried host absolute symlinks
     (`Image`, DTBs) that dangle inside the chroot, so the package staged
     wrong/empty payload files.
- Root cause: the backend was chosen implicitly and incrementally (mount here,
  unshare there, symlink the tree) with no single decision point, so each fix
  exposed the next defect instead of replacing the approach.
- Fix (working tree, not committed): the backend is chosen once, before anything
  is written. Non-root without a host `makepkg` → the script re-executes itself as
  `sudo env ELISH_KPKG_ROOT=1 PKG_BACKEND=chroot …`; as root it copies the staging
  tree, `Image`, both DTBs, the module tree and the headers tree into
  `$CHROOT/tmp/elish-kpkg`, runs a guest script through `scripts/chroot-dev.sh`
  (build-2's private `/dev`, no host bind), creates `builder` once, `chown -R
  builder`, runs `su -s /bin/bash builder -c 'makepkg --force --nodeps --noconfirm
  --noprogressbar'`, installs the packages back out and `chown`s them to
  `$SUDO_UID:$SUDO_GID`. `PKG_BACKEND=auto|host|chroot`; root plus
  `PKG_BACKEND=host` dies with "makepkg refuses to run as root" instead of rc 10.
  No bind mount anywhere.
- Verification (host x86_64 with qemu binfmt, on a **copy** of the chroot at
  `/var/tmp`; the shared `.build/aarch64-chroot` was never modified and the copy
  was deleted):
  - chroot backend rc 0, 1 m 11 s; `linux-elish` 32,002,518 B and
    `linux-elish-headers` 13,790,981 B, all four output files uid 1000.
  - content identical to the host-makepkg build: `bsdtar -tf | sort` of both
    headers packages gives 10,908 entries and zero diff (the size difference is
    only makepkg's compression settings).
  - `scripts/check-kernel-headers.sh --pkg` on the chroot-built package: OK,
    helpers "aarch64 static fixdep + modpost".
  - after the run: nothing mounted under the chroot, `$CHROOT/tmp/elish-kpkg`
    gone; host backend unchanged (`PKG_BACKEND=auto` as a normal user still uses
    host makepkg, rc 0 in 12 s); negative: an x86-64 headers tar dies in the
    staging stage, before any `sudo`/`makepkg`.
- Not verified: no GitHub runner was executed, so the runner path (sudo, no host
  makepkg) is local evidence only; no device. The packaging step needs ≈130 MB
  free under the chroot path while it runs.
- **Status:** fixed, host-verified.

### B-184 — U-Boot could be linked with `ld.lld`, silently, and old objects could survive an input change

- Symptom, three parts, all in `scripts/build-uboot.sh`:
  1. `LD=` was only set when `ld.bfd` happened to exist; otherwise the compiler
     default was used. A U-Boot linked with `ld.lld` or `ld.gold` does not
     reproduce the `.bss` `OVERLAY` and `.efi_runtime_rel` sections that
     `configs/uboot/elish.config` depends on, so the image starts and then jumps
     into garbage. Nothing failed at build time — the defect is silent.
  2. `LD=$(ensure_aarch64_ld_bfd)` captured the fetch diagnostics as well, so
     `LD` could literally become `[build-uboot] fetch …\n/bin/…`.
  3. The build-tree cache key and the source stamp did not cover the patch set,
     so objects built from an older patch set could be reused, and a changed
     patch set could not be applied over an already-patched tree (a reverse
     probe assumed "reverse-applies cleanly ⇒ already applied", which is not
     proof and ran without `--fuzz=0`).
- Fix (working tree, not committed):
  - `gnu_ld_bfd <name>` resolves the linker, prints only the path on stdout and
    dies unless `--version` says "GNU ld"; `LD` is now pinned on the native
    gcc path, the native clang path and the cross path.
  - all diagnostics and `curl` progress go to stderr.
  - the source carries `.elish-uboot-patchset` and the image carries
    `u-boot.inputs` (`inputs_sha256` plus per-file SHA256 of the script, the
    config fragment, every `patches/*.patch` and the tag/tarball digest); a
    changed stamp restores pristine source from the verified tarball and
    re-applies once; a missing or different `u-boot.inputs` makes a reused
    artifact unacceptable.
  - every hunk applies with `patch -p1 --forward --batch --fuzz=0`; the reverse
    probe is gone. Both workflows add `gcc binutils` to `apt`, check `ld.bfd` and
    print its version, and compare `u-boot.inputs` in the one step where a
    reused artifact lands.
- Verification (host x86_64, 2026-12-12, isolated `.build/uboot-check`):
  - cold `--fetch` run: tarball re-downloaded and sha256-verified, pristine
    extract, patch applied once, "build ok in 70s (0 warnings)", image 704,512 B,
    sidecars `u-boot.img.sha256` and `u-boot.inputs`
    (`inputs_sha256=86296689926f…`).
  - gates printed `elf ok: .text=0x80000000 .bss=0x80142b30 (0x94d0)
    .efi_runtime_rel=0x1b0` and `arm64-header ok: text_offset=0x0
    image_size=0x2c2b30 flags=0xa magic=ARMd`.
  - negative: a fake `aarch64-linux-gnu-ld.bfd` reporting "LLD 20.0.0 (compatible
    with GNU linkers)" → rc 1, `ERROR: … is not GNU ld.bfd`.
  - stale stamp → "patch set changed … restoring pristine source", re-apply,
    14 s rebuild; equal stamp → "patch set already applied", nothing touched.
  - reuse gate: a one-line edit to a copy of `elish.config` changes the digest
    (recorded `f9fc2f5e…`, current `af0a35cf…`) and is rejected; a missing
    `u-boot.inputs` is rejected; unchanged inputs are accepted.
- Not verified: no GitHub runner was executed, and the native aarch64 branch
  (gcc + `ld.bfd`) cannot run on this x86_64 host — it is code-reviewed only.
  U-Boot images from identical inputs also differ byte-for-byte because U-Boot
  embeds a build timestamp, so compare inputs, not image hashes.
- **Status:** fixed in the working tree, host-verified; the linker-related boot
  loop itself (B-178) has no captured log, so this entry does not claim it as
  the confirmed cause.

### B-185 — the MANIFEST told the operator to flash the kernel over U-Boot

- Symptom: `collect-manifest.sh` mapped `kernel/Image`, `kernel/Image.gz`, both
  panel DTBs and `modules.tar.zst` to the flash targets `boot_b` and `linux`.
  Following the MANIFEST — which is the only artifact list an operator has —
  writes a `Image` over U-Boot in `boot_b`, i.e. the device stops booting.
- Root cause: the mapping was written when `boot_b` still held an ABL boot image
  (kernel + DTB + initramfs). Under D-019 `boot_b` carries mainline U-Boot only,
  so every kernel artifact is `embedded` and only `boot/u-boot.img` may target
  `boot_b`.
- Fix (working tree, not committed): `scripts/collect-manifest.sh` maps the
  kernel artifacts to `embedded`; the new `scripts/verify-boot-payload.sh` fails
  a release whose MANIFEST maps anything other than `boot/u-boot.img` to
  `boot_b`, contains a `dtbo`/`slot_a` row, maps an ESP image elsewhere, or lists
  a file that is absent. Both workflows and `build-release.sh` call it, the
  former right after `collect-manifest.sh --date`.
- Verification (host, 2026-12-12, read-only on `output/`):
  - the **existing** `output/20261212/MANIFEST` fails with `only boot/u-boot.img
    may target boot_b, got kernel/Image` — the delivered 2026-12-12 manifest
    still carries the old mapping and must be regenerated before a flash;
    nothing under `output/` was modified.
  - a corrected copy of the same 13 rows passes.
  - `tests/test-boot-payload.sh` 25/25, including three MANIFEST mis-mappings;
    the frozen suite prints `9 step(s), 0 failed`.
- **Status:** fixed, host-verified. The stale `output/20261212/MANIFEST` is a
  delivery blocker, not a device result: regenerate it, do not flash from it.

### B-186 — the ESP test stalled on `fsck.fat` reading the controlling terminal

- Symptom: `bash tests/run.sh` stopped mid-run with the shell in state `T` at
  `fsck.fat -n /tmp/.../esp-csot.img` and never finished; from a CI runner, whose
  stdin is not a terminal, the same suite passed. Independently observed here as
  a 5 minute cap being hit after the ESP stage.
- Root cause: on a volume with 4096-byte logical sectors `fsck.fat -n` still
  prompts, and the unredirected call in `tests/test-esp-and-initcpio.sh` read the
  controlling terminal and blocked on `SIGTTIN`. `scripts/make-esp-image.sh`
  redirects its own call, which is why the script alone never hung.
- Fix (working tree, not committed): every `fsck.fat` call in that test now has
  `< /dev/null`, with a comment saying why.
- Verification: with stdin on a real terminal (`timeout 300 bash
  tests/test-esp-and-initcpio.sh < /dev/tty`) the test returns 0 and prints
  `== test-esp-and-initcpio: 111 checks, all passed ==`; with `< /dev/null` the
  same run is rc 0, 111 checks, so the stall is gone and the count is stable.
- **Status:** fixed, host-verified. Same family as the `set -euo pipefail; … |
  grep -q` SIGPIPE trap: a test that blocks on a terminal turns a green suite
  into an abandoned one.

### B-187 — the `elish-firmware` hook copied the whole DSP runtime tree into the initramfs

- Symptom: both initramfs images (and every ESP carrying them) held the complete
  `qcom/sm8250/xiaomi/elish` runtime tree — `adsp.mbn`, `cdsp.mbn`, `slpi.mbn`,
  `venus.mbn`, the `*.jsn` files — because the hook globbed the directory. On the
  delivered artifact that is 34.77 MB raw / 15.58 MB gzip-9 of runtime payload per
  image, in both images and in each ESP: not a size failure (the 384 MiB ESP still
  held) but U-Boot read and flash time for firmware the initramfs never loads.
- Root cause: `configs/rootfs/usr/lib/initcpio/install/elish-firmware` iterated
  `for f in "$dir"/*` instead of listing what the initramfs needs.
- Fix (working tree, not committed): an explicit three-file whitelist —
  `qcom/a650_gmu.bin`, `qcom/a650_sqe.fw`,
  `qcom/sm8250/xiaomi/elish/a650_zap.mbn` — with a per-file warning when one is
  missing and an `ELISH_FIRMWARE_ROOT` override used only by tests. The firmware
  contribution drops to 87,476 B, i.e. ~18.1 MB images and ~31 MB less on the ESP.
- Verification (host, 2026-12-12): the hook is executed against fixtures in
  `tests/test-esp-and-initcpio.sh` Part 3 — whitelist enforced, `adsp`/`cdsp`/
  `slpi`/`venus` must stay out, a missing file is warned by name, and the size
  budget is compared with the real fetched tree. The drop-in and the hook are also
  asserted statically (`nt36523_ts`/`qcom_q6v5_pas` absent from `MODULES` and from
  the whitelist). A manual `lsinitcpio` of
  `output/20261212/boot/initramfs-linux-elish.img` before the fix showed
  `adsp.mbn`, `cdsp.mbn`, `slpi.mbn`, `venus.mbn` and the `.jsn` files, plus
  `panel-novatek-nt36523.ko` and `spi-geni-qcom.ko` but no `qcom_q6v5_pas.ko` and
  no `nt36523_ts.ko`; that image read is a manual check, not a test assertion.
  The full run prints `111 checks, all passed`.
- Not verified: no `mkinitcpio` run inside a real aarch64 rootfs by the author, no
  image rebuild, no device; the ESP-fit claim rests on the arithmetic above, not
  on a rebuild.
- **Status:** fixed, host-verified; the reduced image has not been built or flashed.

### B-188 — hexagonfs was installed twice, from two partial sources, and the wrong copy won

- Symptom: the sensor DSP stack could ship incomplete. `elish-qcom-rootfs` and
  `hexagonrpcd` need `socinfo/`, `sensors/config/`, `dsp/sdsp/` and
  `acdb/adsp_avs_config.acdb`; the build merged a second source into the first, so
  a `--firmware` tree holding only `sensors/` + `socinfo/` overwrote the complete
  fetched tree — and the completeness test was `[ -d ]`, so a 0-byte or empty
  directory passed. The stage order put the firmware copy last, which is what made
  the partial copy win.
- Root cause: `install_hexagonfs()` in `scripts/build-rootfs.sh` treated a second
  source as something to merge rather than to replace, checked directory
  existence instead of contents, and ran after `install_firmware()`.
- Fix (working tree, not committed): `hexagonfs_missing()` probes the consumer
  files (`socinfo/hw_platform` non-empty, `sensors/config/*.json`, `dsp/sdsp/*.so`,
  `acdb/adsp_avs_config.acdb`). A complete `--firmware` tree is used as-is with a
  provenance log and no second fetch; otherwise `scripts/fetch-hexagonfs.sh`
  (pinned commit) fills `$BUILD_ROOT/firmware/hexagonfs`; the target is then
  removed and copied wholesale, never merged; still incomplete is `die` with the
  missing items listed, not a warning. `install_firmware()` now runs before
  `install_hexagonfs()`, and `scripts/fetch-gpu-firmware.sh --rootfs-out` copies
  the complete hexagonfs (289 files / 28 MB) instead of `sensors/`+`socinfo/`.
- Verification (host, 2026-12-12): scratch harnesses over the real cached trees —
  complete tree reused without fetching; a stale partial copy replaced with no
  merge leftovers (289 files); GPU-only tree refused naming `adsp`/`cdsp`/`slpi`;
  empty files and empty directories now fail the probe; no source plus a failed
  fetch stops the build with the missing list; no `hexagonrpcd` in the tree means
  nothing is installed; stage order 19 < 20. `tests/test-esp-and-initcpio.sh`
  asserts the probe files, `dsp/sdsp/*.so`, the `die` line and the order
  statically — the full run prints `111 checks, all passed`.
- Not verified: no full rootfs image rebuild and no device; the 4K ESP fit after
  the change is arithmetic, not a build.
- **Status:** fixed, host-verified.

### B-189 — a `grep -q` pipeline made the host suite fail at random

- Symptom: `bash tests/run.sh` alternated between `9 step(s), 0 failed` and
  `9 step(s), 1 failed` with no file change in between. The failing clause was the
  D-010 policy check that reads `build-rootfs.sh --help`.
- Root cause: the check ran `bash build-rootfs.sh --help | grep -q -- '--with-sload'`
  under `set -uo pipefail`. `grep -q` exits at its first match, `build-rootfs.sh`
  then dies of `SIGPIPE`, and `pipefail` turns that into rc 141 for the pipeline —
  so the clause fails whenever grep wins the race. Reproduced here on five
  identical runs: `141 0 141 141 141`.
- Fix (working tree, not committed): capture `--help` once into a variable and
  grep the captured text without a pipe into `grep -q`:
  `grep -q -- '--with-sload' <<< "$brootfs_help"`. A here-string avoids the
  SIGPIPE entirely; the intermediate `printf '%s\n' "$brootfs_help" | grep -q`
  form is only *usually* safe — printf can still be writing when grep exits, and
  under `pipefail` that pipeline also returns 141, which in the negated clause
  (`! … 'default 16G'`) would flip a real 16 GiB help text into a PASS, a false
  negative instead of a flaky failure.
- Verification (host, 2026-12-12): the clause was run 60 times in a loop with 0
  failures; a negative fixture (a sibling copy whose help says `default 16G`)
  makes the check FAIL as it should; `bash -n` clean; and four full-suite runs
  print `9 step(s), 0 failed`, the last one against the here-string form.
- Note: the same trap had already bitten `scripts/make-aarch64-chroot.sh`, where it
  silently took the wrong `--strip-components` branch (that one reads the whole
  listing with `awk` now), and it appears in workflow steps as
  `ls -d …/src/linux-* | head -1` — `head` closes the pipe, `ls` dies of SIGPIPE
  and `pipefail` fails the step. Any `set -euo pipefail` script that pipes into a
  command that exits early is exposed.
- Related, not fixed by the above: `tests/run.sh` was rewritten in place while a
  suite was executing twice, which makes bash die on a half-read line even though
  the final file is valid. A frozen copy always ran green (`9 step(s), 0 failed`),
  so treat any edit of that file as needing a rerun, not as a content failure.
- **Status:** fixed, host-verified.

### B-191 — omitting the last required kernel patch still passed the input check

A copy containing only `0001` through `0006` passed the old static check: the
remaining filenames were contiguous, and their digest described that incomplete
set. Builds now compare the directory with the reviewed `patches/series` before
compiling, and the same check runs when packaging or reusing the kernel. The
host regression removes the final patch with the list intact, adds an unlisted
patch, and removes the list; all must fail. No device behaviour is changed.

### B-192 — every reboot consumed an ABL slot retry, then the tablet stopped booting

- Symptom: the tablet booted from slot `_b`, but each power cycle silently used
  up one Qualcomm ABL retry. Once the counter reached zero the bootloader
  condemned the slot and the device dropped into fastboot with no bootable slot
  left, so Linux could no longer start and nothing in the rootfs could repair it.
- Root cause: nothing in the boot chain ever marked the slot successful. ABL
  decrements `tries_remaining` on every boot **while the success bit is clear**;
  a set success bit is a latch and stops the accounting entirely. The repo only
  switched slots (`qbootctl -s`), which writes priority/active/retry but never
  the success bit.
- Fix: `elish-abl-mark-success.service` runs `/usr/local/bin/qbootctl -m 1` once
  per boot, after `local-fs.target` (a run that cannot mount its rootfs must not
  latch the slot as good), gated on `/dev/disk/by-partlabel/boot_b`. The slot is
  passed explicitly: `qbootctl` without an argument resolves the slot from
  `/proc/cmdline`, which this chain does not populate, and then falls back to the
  GPT active bit — that would mark the Android slot instead. The wrapper treats a
  failed read as an error rather than as "already successful".
- Verification (device, 2026-12-14): before the fix `boot_b` carried
  byte54=`0x2f` (retry 5, success 0) after the counter had already fallen from 7.
  `qbootctl -m 1` changed it to `0x6f` (retry 5, success 1) in both the primary
  and the backup GPT; a reboot left it at `0x6f` with the retry count unchanged.
  The enabled unit logs "slot _b is already marked successful" on later boots.

### B-193 — GNOME Settings showed the CSOT panel on a BOE tablet

- Symptom: "Settings → About → Model" read `xiaomi Xiaomi Mi Pad 5 Pro _CSOT_`
  on a unit whose panel is BOE, even though the running device tree correctly
  said BOE.
- Root cause: About takes `HardwareVendor`/`HardwareModel` from
  `org.freedesktop.hostname1`, which reads `/sys/class/dmi/id/product_name`.
  That string is produced by U-Boot's SMBIOS Type 1 table, and U-Boot builds that
  table from **its own control device tree** (`CONFIG_DEFAULT_DEVICE_TREE` is
  pinned to the CSOT DTS). The panel-specific device tree on the ESP only changes
  what the kernel gets, so the two channels disagree on a BOE unit. Confirmed on
  the device: `product_name` was "Xiaomi Mi Pad 5 Pro (CSOT)" while
  `/proc/device-tree/model` was the live entry's tree.
- Fix: `configs/uboot/patches/0002-elish-panel-neutral-smbios-model.patch` makes
  U-Boot's model string panel-neutral ("Mi Pad 5 Pro"); the panel stays visible
  where it is authoritative, in `/proc/device-tree/model` and the DTB filename.
- Verification (device, 2026-12-14): `product_name` = "Mi Pad 5 Pro",
  `sys_vendor` = "xiaomi", hostname1 `HardwareModel` = "Mi Pad 5 Pro", while
  `/proc/device-tree/model` still reports the CSOT tree of this unit. The
  firmware version now carries the build date (`2026.10-20261214`), so a flashed
  payload can be dated from the About page.

### B-194 — the UEFI boot menu rendered in portrait and volume-up did nothing

- Symptom: the systemd-boot menu was rotated 90° on the portrait panel, so it
  had to be read sideways; volume-down and power worked, volume-up did not.
- Root cause: U-Boot's `simple-framebuffer` node carried no `rot` property, so
  the framebuffer stayed portrait. systemd-boot draws its menu through
  `EFI_SIMPLE_TEXT_OUTPUT`, i.e. U-Boot's vidconsole, so rotating that console
  rotates the menu. Volume-up is a GPIO key on `pm8150_gpios` driven through
  `drivers/input/button_kbd.c`, which passes the button *state* where
  `input_add_keycode()` expects a *release* flag: the press is dropped and the
  release repeats the same keycode, so the key never reaches the console.
- Fix: `0003-elish-console-rotation.patch` adds `rot = <1>` to the framebuffer
  node and `CONFIG_CONSOLE_ROTATION=y` enables the rotated console.
  `0004-elish-volume-up-key.patch` makes that key work: the PMIC GPIO driver
  gains `set_flags` so `GPIOD_PULL_UP` reaches `DIG_PULL_CTL`, `button-gpio`
  requests its pin as a pulled-up input (an unpulled pad floats and an active-low
  key then reads as pressed from the first poll), and `button_kbd` passes
  `!state` so a press is a press.
- Verification (device, 2026-12-14): a photo of the menu shows landscape, upright
  text; after `0004`, volume-up and volume-down both move the selection and
  power activates the entry. Shipping `!state` alone (without the pull-up) made
  the tablet stop before Linux came up, because the floating pad asserted the key
  at boot — that is how the missing bias was found.
- Still open: the framebuffer itself stays portrait, so a *graphical* boot theme
  or splash (drawn with EFI GOP `Blt`) is not rotated. Only the text console —
  which is what systemd-boot uses for its menu — is.
- Tried and withdrawn (2026-12-14): a patch that reported the rotated geometry
  through `EFI_GRAPHICS_OUTPUT_PROTOCOL` and mapped all four `Blt` operations.
  The menu rendered correctly, but the tablet stopped before Linux came up, both
  with and without an `ExitBootServices` hook that restored the physical
  geometry first. A payload that sizes its read-back buffer from the published
  mode while passing `delta = 0` can overrun it, which is the leading
  explanation; confirming it needs the payload's own call sites and a serial
  console. Do not ship `efi_gop` rotation without that evidence.

### B-195 — `pacman -U` upgraded modules and DTBs but not the kernel the ESP boots

- Symptom: the documented kernel update (`pacman -U linux-elish-….pkg.tar.zst`)
  reported success, yet the tablet kept starting the previous kernel, and
  `mkinitcpio` regenerated the initramfs from that stale image because
  `ALL_kver=/boot/vmlinuz-linux-elish` still pointed at it.
- Root cause: the package owns only `/usr/lib/modules/<krel>/vmlinuz` and
  `/boot/dtbs/qcom/*.dtb` (`packages/local/linux-elish/PKGBUILD`), while
  systemd-boot starts `/vmlinuz-linux-elish` from the ESP mounted at `/boot`.
  Nothing in the package wrote that path: only the build host did
  (`scripts/build-rootfs.sh`, build_boot_assets). The decision record
  (docs/decisions.md, D-013) already described "pacman -U plus the initramfs
  hook"; the copy step was simply missing.
- Fix: `80-elish-boot-kernel.hook` + `usr/lib/elish/elish-sync-boot-kernel`
  ship in `linux-elish`; the hook triggers on `usr/lib/modules/*/vmlinuz` and
  copies it to `/boot/vmlinuz-linux-elish` in PostTransaction. The `80-` prefix
  keeps it ahead of `90-mkinitcpio-install`, so the initramfs is built from the
  new image. A missing source or an unwritable `/boot` exits non-zero and says
  the tablet will keep booting the old kernel; `/boot` that is a separate mount
  without `loader/` is reported as an unmounted ESP, while a plain directory (the
  image-assembly chroot) is accepted silently.
- Verification (host, 2026-12-14): the script's four branches exercised in a
  private mount namespace — copy into a loader-bearing `/boot` (mode 0644,
  content matches), warning for a mounted `/boot` without `loader/`, non-zero
  exit for a missing source, silent success for an unrelated trigger path.
  `bash -n PKGBUILD`, `bash -n elish-sync-boot-kernel`,
  `tests/run.sh` 9 step(s) 0 failed, `tests/test-build-parity.sh` 24 checks.
- Verification (device, CSOT, 2026-12-14): `pacman -U` of both packages exited
  0; `/var/log/pacman.log` shows `running '80-elish-boot-kernel.hook'…` followed by
  `elish-sync-boot-kernel: /usr/lib/modules/7.3.0/vmlinuz -> /boot/vmlinuz-linux-elish`
  at 18:11:05, with the two initramfs images rewritten at 18:11:18/18:11:30 — the
  copy lands before the initramfs hook, as designed. `/boot/vmlinuz-linux-elish`
  carries mtime 18:11:06 and the packaged digest, and the tablet rebooted 15 s
  later to 7.3.0 with 0 failed units and slot `_b` still marked successful.
- Still open: a release-crossing update (7.3.0 → later tag), where both the module
  directory and the booted image change name.

### B-196 — GPU thermal zone trips had no cooling device (`CONFIG_DEVFREQ_THERMAL` off)

- Symptom: the DTS describes `gpu-top-thermal` / `gpu-bottom-thermal` with a
  passive trip at 85 °C and `cooling-device = <&gpu>`, yet nothing throttled
  the GPU and the kernel logged `Couldn't register GPU cooling device`.
  `CONFIG_DEVFREQ_THERMAL` was not set in the resolved `.config`, so the header
  stub of `of_devfreq_cooling_register()` returned -EINVAL and
  `msm_gpu_devfreq.c` set `gpu->cooling = NULL` (the DTS needs no change: the
  gpu node already has `#cooling-cells = <2>` and an OPP table;
  `CONFIG_PM_DEVFREQ=y` was already on).
- Fix: `configs/kernel/fragments/90-devfreq-thermal.config` sets
  `CONFIG_DEVFREQ_THERMAL=y`; `configs/kernel/config-requirements` records the
  symbols that must be resolved (Landlock and devfreq thermal) and
  `scripts/check-kernel-config.sh` asserts them in `scripts/build-kernel.sh`'s
  config stage, so a fragment silently dropped by `olddefconfig` fails the build.
- Verification (host): `merge_config.sh` + `olddefconfig` on a scratch out-of-tree
  build resolves `CONFIG_DEVFREQ_THERMAL=y`; `check-kernel-config.sh` passes on
  the merged config and fails on a config where the symbol is missing.
- Verification (device, 2026-12-15, `output/20261214` image):
  `/sys/class/thermal/cooling_device3` is `devfreq-3d00000.gpu` (max_state 6)
  and `dmesg` has no "Couldn't register GPU cooling device". Writing 86000 to
  `gpu-top-thermal` `emul_temp` raised `cur_state` 0→1 and lowered devfreq
  `max_freq` 670→587 MHz; `emul_temp=0` restored `cur_state=0` and 670 MHz.

### B-197 — HDR tone map reprogrammed PCC and the 1024-entry GC LUT on every commit

- Symptom: with `hdr_curve` set and the DSI connector in BT.2020, every atomic
  commit (including a cursor or plane update) re-entered
  `_dpu_crtc_setup_cp_blocks()` and rebuilt PCC/GC for each mixer.
- Root cause: patch 0006 added an early-return guard
  `!color_mgmt_changed && !needs_modeset && !hdr`, so a true `hdr` bypassed the
  "nothing changed" return for as long as BT.2100 was active. Each pass
  `kzalloc_obj`'d a `struct dpu_hw_gc_lut`, filled 1024 entries per mixer,
  reprogrammed PCC/GC and freed it. Default `hdr_curve=0` kept SDR desktops out
  of the path.
- Fix (patch `0006-drm-msm-dpu-tone-map-pq-for-bt2020.patch`): `struct dpu_crtc`
  remembers `hdr_programmed` / `hdr_programmed_curve` and owns one
  `devm_kzalloc`'d `hdr_gc_lut`; the guard now returns unless colour management,
  a modeset, or the HDR/curve state changed. The LUT is refilled only when the
  curve changes and is passed to every mixer without a per-commit allocation.
  `dpu_crtc_disable()` clears the programmed state so a re-enable reprogrammes.
- Docs: the parameter is `/sys/module/msm/parameters/hdr_curve` (0 off, 1 PQ to
  SDR at 100 nit, 2 at 203 nit, 3 inverted, debug knob); `docs/hdr.md` and
  `docs/device-verification.md` used to name `hdr_tone_map`, which the patch
  never exposed. The device-verification row now records the correct name and is
  marked pending a device re-check.
- Verification (host): the patched `dpu_crtc.o` builds against the 7.3.0
  out-of-tree obj tree (LLVM=1, arm64); the reworked series reverses cleanly with
  fuzz 0 (`check-kernel-patches.sh --tree`). `checkpatch` reports no ERROR on the
  patch; the two remaining WARNINGs are in `configs/kernel/checkpatch-baseline.txt`
  with reasons.
- Verification (device, 2026-12-15, 7.3.0 `output/20261214` image):
  `/sys/module/msm/parameters/hdr_curve` exists (default 0; writing 1 then 0
  applied). Kprobe/ftrace on the HDR path showed `_dpu_crtc_setup_cp_blocks`
  is inlined into `dpu_crtc_atomic_begin`, and the helper always returned
  false because `crtc_state->state` is NULL after
  `drm_atomic_helper_swap_state()` (B-200): `dpu_setup_dspp_pcc` /
  `dpu_setup_dspp_gc` were never called (0 hits across transitions and
  window commits). Patch 0006 was then fixed for both B-200 and B-201; the
  fixed 7.3.8 kernel verifies the cache: `elish-hdr on` calls
  `dpu_setup_dspp_pcc`/`gc` with non-NULL cfg/lut (2 mixers), 108+134
  window/plane commits cause 0 additional calls, and `elish-hdr off` calls
  them with `cfg=0x0`/`lut=0x0`.

### B-198 — compile tasks were still placed on little cores by their parents

- Symptom: `make`, `cc1`, `clang`, `ld` and friends were supposed to be skipped
  by `schedplace`, yet a package build ran on the little-core cluster.
- Root cause: two paths bypassed a keep rule. (1) `background-pkg` matched
  `makepkg`, `paru`, `yay` and `pamac-manager` and put them in the
  `background` cpuset; children forked afterwards inherit the cgroup, so the
  compiler threads were already cpuset-limited when the scanner saw them.
  (2) `cluster = keep` returned without writing anything, so a thread that
  inherited a restricted affinity mask from a bound parent (for example a
  terminal placed on `big`) stayed restricted.
- Fix: `configs/perf/schedplace.conf` gets a top-most `[rule compile-keep]`
  (`cluster = keep`, process regex for make/ninja/cc1/lto1/ld/clang) and
  `background-pkg` no longer matches build drivers (`makepkg`, `paru`,
  `yay`, `pamac-manager`). In `perf/schedplace/lib/sp_apply.c` the keep
  branch now restores `topo->online` when the thread's current affinity is a
  proper subset of the online set (dry-run reports it without writing); cgroup
  and nice are still never touched. `perf/schedplace/tests/test_keep.c` covers
  the exemption, the restore, and that packaging still hits `background-pkg`.
- Verification (host): `make -C perf/schedplace test` → 7 suites, all passed
  (test_keep 117 checks); `schedplace --check-config --config
  configs/perf/schedplace.conf` → 17 rules, 16 enabled.
- Verification (device, 2026-12-15, `output/20261214` image): schedplace
  active; a copy of `sleep` started as `/tmp/cc1` under `taskset -c 0-3` was
  logged by the daemon as `rule=compile-keep profile=background cluster=keep
  old_mask=0-3 new_mask=0-7 result=applied` and `taskset -pc` then reported
  `0-7`; kgx terminal threads landed on `4-6`. A real `make -j` build was
  not exercised on the device.

### B-199 — boot critical path: Bluetooth units, boot menu and background restore

- Symptom (device, 2026-12-15 steady-state boot of `output/20261214`):
  `systemd-analyze` reported 23.845 s total (firmware 4.758 + loader 3.182 +
  kernel 3.690 + userspace 12.213), `graphical.target @12.212 s`. Critical
  chain: `sysinit @3.742 -> bluetooth @3.877 -> elish-bt-mac +3.177 ->
  elish-bt-autoconnect +5.067 -> multi-user/graphical @12.212`.
- Root cause: both Bluetooth units were `WantedBy=multi-user.target` oneshots;
  `elish-bt-autoconnect` slept the 5 s settle even with no trusted devices;
  systemd-boot waited the `timeout 3` menu countdown; U-Boot had
  `CONFIG_BOOTDELAY=1` (but `qcom-phone.env` already set `bootdelay=0`, so
  the firmware time did not change); `alsa-restore.service` spent 6.9 s restoring a 334 KB
  `asound.state` and failed on read-only controls; and
  `archlinux-keyring-wkd-sync.service` spent 1 min 46 s on a weekly persistent
  run in the first boot's background.
- Fix: `elish-bt-mac.timer` / `elish-bt-autoconnect.timer` (`OnBootSec=2s`)
  now trigger the services (no `[Install]` in the service units);
  `elish-bt-autoconnect` exits before the adapter wait/settle when there are no
  trusted devices; `scripts/make-esp-image.sh` writes `timeout 1`;
  `configs/uboot/elish.config` sets `CONFIG_BOOTDELAY=0` explicitly (no
  measurable gain, the default env already has `bootdelay=0`);
  `scripts/build-rootfs.sh` masks `alsa-restore.service`, `alsa-state.service`
  and `archlinux-keyring-wkd-sync.{timer,service}`. D-021 records the decision.
- Verification (host): `tests/run.sh` 9 step(s), 0 failed (loader.conf
  assertion updated to `timeout 1`); `tests/test-esp-and-initcpio.sh` passes.
- Verification (device, 2026-12-15, CSOT):
  - steady state before D-021: `systemd-analyze` 23.845 s total (firmware
    4.758 + loader 3.182 + kernel 3.690 + userspace 12.213),
    `graphical.target @12.212 s`; critical chain ran through
    `elish-bt-autoconnect` (5.067 s) and `elish-bt-mac` (3.177 s).
  - after D-021 (timers, loader `timeout 1`, masks): steady state 21.753 s
    (4.752 + 1.186 + 3.533 + 12.280), `graphical.target @6.375 s`; the next
    blocker was `systemd-backlight@backlight:ktz8866-backlight.service`
    (2.917 s before `sysinit.target`).
  - after the full `systemd-backlight@.service` override (Before=shutdown,
    After=multi-user): the service ran after multi-user at monotonic 25.99 s
    for 12 ms. The boot observed then was a first-after-flash boot (32.202 s,
    kernel 15.371 s = resize); a clean steady-state number with the override
    is pending the next reflash.
  - timers/services verified: `elish-bt-mac.timer`/`elish-bt-autoconnect.timer`
    active, `elish-bt-mac` configured `02:D4:E6:22:5C:D5`,
    `elish-bt-autoconnect` logged `no trusted devices, nothing to do`;
    `alsa-restore`, `alsa-state`, `archlinux-keyring-wkd-sync.{timer,service}`
    masked; ESP loader.conf `timeout 1`. First-boot keyring/flatpak still
    fail once before NTP fixes the RTC=1970 clock and succeed via their timers
    (markers written), no failed units afterwards.

### B-200 — HDR tone map never programmed: `crtc_state->state` is NULL in atomic_begin

- Symptom (device, 2026-12-15, 7.3.0 `output/20261214` image): kprobe/ftrace
  on the HDR path showed `dpu_setup_dspp_pcc` and `dpu_setup_dspp_gc` were
  never called; the `dev_dbg` "HDR tone map: curve ..." never printed; with
  `hdr_curve=1` and BT.2100 active, colour transitions and window commits
  produced zero PCC/GC programmings.
- Root cause: `dpu_crtc_hdr_tone_map_needed()` read `state->state` from the
  CRTC state to iterate connector states.
  `drm_atomic_helper_swap_state()` sets `new_crtc_state->state = NULL`
  before `commit_tail()`, so in `dpu_crtc_atomic_begin()` the pointer was
  always NULL (kprobe fetch-args: 111/111 commits `ss=0x0`). The HDR tone map
  was therefore never applied, and the B-197 cache was inert (its old
  "reprogram every commit" path could never trigger either).
- Fix (patch `0006-drm-msm-dpu-tone-map-pq-for-bt2020.patch`):
  `dpu_crtc_hdr_tone_map_needed(struct drm_crtc *crtc, struct drm_atomic_commit *state)`
  iterates `for_each_new_connector_in_state(state, ...)` with the atomic commit
  passed to `atomic_begin` and matches `conn_state->crtc` against `crtc`;
  `_dpu_crtc_setup_cp_blocks(crtc, state)` takes that commit (a NULL state
  returns false, for `drm_atomic_helper_disable_planes_on_crtc()`). The
  function's local CRTC state is renamed `crtc_state` so it no longer shadows
  the commit argument. The B-197 `hdr_programmed` / `hdr_programmed_curve`
  / `hdr_gc_lut` cache is kept; `dpu_crtc_disable()` still clears it.
- Verification (host): 7.3.8 kernel builds with the fixed patch (rebuild
  0 warnings), `check-kernel-patches.sh --tree` passes, checkpatch gate 12
  findings all baselined / 0 new, `tests/run.sh` 9 step(s), 0 failed.
- Verification (device, 7.3.8, fixed kernel): the helper sees the completed
  commit state: `elish-hdr on` logs "HDR tone map: curve 0 -> 1" and
  `dpu_setup_dspp_pcc`/`gc` are called with non-NULL cfg/lut (see B-201).

### B-201 — HDR tone map still never programmed: DPU never reserves DSPP blocks

- Symptom (device, 2026-12-15, 7.3.8 `output/20261214` image): after the B-200
  fix, dynamic debug prints "HDR tone map: curve 0 -> 1" when `elish-hdr on`
  switches to BT.2100 (and "1 -> 1" on the next commit), but kprobes on
  `dpu_setup_dspp_pcc` and `dpu_setup_dspp_gc` record 0 hits across 109
  `dpu_crtc_atomic_begin` commits. A kprobe fetch of
  `cstate->num_mixers` / `mixers[0].hw_dspp` shows `nmix=2 dspp=0x0` on every
  commit. `dpu_rm_reserve` is not called during `elish-hdr on/off`
  (`dpu_crtc_atomic_check` runs 1x, but `mode_changed`/`connectors_changed`/
  `color_mgmt_changed` are false).
- Root cause: `dpu_crtc_get_topology()` sets `topology.num_dspp =
  topology.num_lm` only when `crtc_state->ctm || crtc_state->gamma_lut`;
  `dpu_rm_reserve()` skips DSPP allocation when `!topology->num_dspp`, and
  `dpu_crtc_assign_resources()` leaves `mixers[i].hw_dspp` NULL when
  `num_dspp == 0`. `_dpu_crtc_setup_cp_blocks()` skips every mixer with
  `if (!dspp) continue`, and a connector colour-mode switch does not trigger
  resource reallocation, so `hw_dspp` stays NULL and PCC/GC are never written.
- Second root cause (found while fixing the first): even with a non-NULL
  `hw_dspp`, the B-200 helper iterated `for_each_new_connector_in_state()`;
  a plane-only commit carries no connector in its commit state, so the helper
  returned false on the first window update after the switch and disabled the
  tone map (message "curve 1 -> 1" = hdr true→false; `cfg=0x0`).
- Fix (patch 0006):
  1. `dpu_crtc_get_topology()` reserves the LM-paired DSPP blocks
     unconditionally (`topology.num_dspp = topology.num_lm`), so
     `mixers[i].hw_dspp` is populated at the initial modeset;
  2. `dpu_crtc_hdr_tone_map_needed()` reads the current connector states
     (`drm_connector_list_iter` over `connector->state`) instead of only the
     commit's new states, and `dpu_crtc.c` includes `drm_connector.h`.
- Status: FIXED & VERIFIED on device (2026-12-15). Kernel and `linux-elish`
  package rebuilt (Image sha256 `2bac3452…`, pkg sha256 `808af5c0…`,
  patchset `b2145b70…`) and installed with `pacman -U` (boot-kernel hook and
  mkinitcpio ran); device rebooted (0 failed units).
- Verification (device, 7.3.8, fixed kernel, kprobes on
  `dpu_setup_dspp_pcc cfg=%x1` / `dpu_setup_dspp_gc lut=%x1`):
  - `elish-hdr on` (hdr_curve=1): 2 pcc + 2 gc calls with non-NULL
    `cfg`/`lut` (2 mixers); dynamic debug "HDR tone map: curve 0 -> 1";
  - BT.2100 window activity (108 and 134 commits): 0 further pcc/gc calls;
  - `elish-hdr off`: 2 pcc + 2 gc calls with `cfg=0x0`/`lut=0x0`;
  - SDR activity after off: 0 calls; probes, dynamic debug, `hdr_curve` and
    colour mode restored.
- Host gates after the fix: `check-kernel-patches.sh` green, checkpatch 12
  baselined / 0 new, `W=1` `dpu_crtc.o` 0 warnings, `tests/run.sh` 9/0,
  package quality gate OK.

### B-202 — camera capture works but libcamera falls back to uncalibrated defaults

- Symptom (device, 2026-12-15, 7.3.8): `cam -l` lists both cameras and capture
  succeeds (rear OV13B10 4200x3120, front OV8856 3272x2464 PPM), but every
  libcamera run logs `Unable to get rectangle 2/1/0 on pad 0/0: Inappropriate
  ioctl for device` for `ov13b10 20-0010` and `ov8856 23-0010`, then defaults
  PixelArraySize/ActiveArea/crop; plus `Failed to create camera sensor helper
  for ov13b10/ov8856` and `No static properties`. The simple IPA falls back to
  `uncalibrated.yaml` and the front capture has a green/grey cast.
- Root cause: the kernel sensor drivers did not implement `get_selection`
  (V4L2_SEL_TGT_NATIVE_SIZE/CROP_BOUNDS/CROP_DEFAULT/CROP), no sensor-specific
  SoftISP tuning YAML existed under `/usr/share/libcamera/ipa/simple/`, and
  upstream libcamera 0.7.2 has no `CameraSensorHelper`/static-properties entry
  for these sensors; no EEPROM/calibration node exists in DT or driver.
- Partial fix in tree (2026-12-16):
  1. `configs/kernel/patches/0011-ov13b10-ov8856-get-selection.patch` adds
     `.get_selection` to `drivers/media/i2c/ov13b10.c` and `ov8856.c`
     (NATIVE_SIZE, CROP_BOUNDS, CROP_DEFAULT and per-mode CROP for both active
     and try states, derived from each mode's `0x3800..0x3814` registers).
  2. `configs/rootfs/usr/share/libcamera/ipa/simple/{ov13b10,ov8856}.yaml`
     supply sensor-specific SoftISP profiles setting OmniVision's 10-bit
     64-LSB hardware black-level pedestal (`blackLevel: 4096` in 16-bit scale)
     so SoftISP stops guessing BLC from dark histogram tails; protected from
     future `libcamera` collisions via `NoExtract` in
     `configs/rootfs/etc/pacman.conf`. CCM stays disabled until real
     ColorChecker measurements exist for these modules.
- Verification (host, 2026-12-16): full ThinLTO `KERNEL_W=1`
  `scripts/build-kernel.sh --rebuild` on `elish-7.3.8` succeeds (`Image`
  49,603,072 B `0849efbc…`, `patchset` `1c8ea5fa…`, 11 patches); `0011`
  reverses cleanly with fuzz 0 (`check-kernel-patches.sh`), passes
  `check-kernel-quality.sh --checkpatch` (12 baselined / 0 new / 0 stale) and
  `--w1-log` (0 warnings in patched files); `ov13b10.ko.zst` and
  `ov8856.ko.zst` are in `modules.tar.zst` with `ov13b10_get_selection` /
  `ov8856_get_selection` present via `llvm-nm`. Both YAML files parse cleanly
  with PyYAML, are world-readable (`0644`), and are covered by
  `scripts/build-rootfs.sh`'s tarball readability check.
- Verification (device, CSOT, 2026-12-17, kernel `7.3.8 #1` `0849efbc…`,
  package `586b9f48…`): 0 `Unable to get rectangle` ENOTTY warnings (baseline
  had rectangle 2/1/0 for both sensors), 0 `uncalibrated.yaml` fallbacks;
  libcamera 0.7.2 loaded `/usr/share/libcamera/ipa/simple/ov13b10.yaml` and
  `ov8856.yaml` (version 1, BlackLevel/Awb/Adjust/Agc). `cam -c1 -p` reported
  ov13b10 Location=1 (Back), Rotation=0, ColorFilterArrangement=1 (GRBG),
  PixelArraySize=4208x3120, PixelArrayActiveAreas=(16,16)/4208x3120;
  `cam -c2 -p` reported ov8856 Location=0 (Front), Rotation=180,
  ColorFilterArrangement=3 (BGGR), PixelArraySize=3280x2464,
  PixelArrayActiveAreas=(8,8)/3280x2464. Single-frame captures rc=0:
  rear PPM 4200x3120 (39,312,017 B, sha256 `6f5ccd36…`, exact full-frame
  mean 16.01, max 35, dark/covered) and front PPM 3272x2464 (24,186,641 B,
  sha256 `d9df3712…`, exact mean 29.05, max 255); remote and local hashes
  matched. Benign remaining warnings: `No static properties available` /
  `Failed to create camera sensor helper`, plus the new
  `Unsupported ancillary entity function 131074` (libcamera sees the
  `white:flash` ancillary entity; capture unaffected).
- Remaining (OPEN, M3): upstream/local `libcamera` `CameraSensorHelper`
  (`AnalogueGainLinear{ 1, 0, 0, 128 }` for both sensors, matching `0x3508`
  register scaling) and `camera_sensor_properties` (`unitCellSize = {1120,
  1120}`), plus real CCM/AWB calibration. The post-install warm-reboot
  black-screen hang (`B-205`, reproduced on a controlled same-slot restart
  and user-reported on an earlier repo kernel version) was fixed by `0012` on
  `7.3.8-2` and device-verified on 2026-12-18 (B-205/B-208). Read-only VCM
  probe on 2026-12-17 was
  inconclusive: `I2C_SLAVE` + SMBus `READ_BYTE` at `0x0c` on `i2c-20` during
  a 10-frame rear stream returned `ENXIO` while `vreg_l4p` (`regulator.34`,
  2.8 V) stayed disabled before/during/after; this does not prove the VCM is
  absent, and no DT/module changes were made.
- Evidence: `docs/camera-bringup.md` sections 7, 8 and 10.

### B-203 — camera flash LED is not exposed through the V4L2 flash class

- Symptom (device, 2026-12-15, 7.3.8): `/sys/class/leds/white:flash` exists
  with brightness/flash_brightness/flash_strobe/flash_timeout and a brightness
  write works (8 -> 0), but there is no V4L2 flash subdev/controls
  (`V4L2_CID_FLASH_*`), and neither sensor references the LED.
- Root cause: `# CONFIG_V4L2_FLASH_LED_CLASS is not set`; `leds-qcom-flash`
  only registers its `v4l2_flash` subdev (`v4l2_flash_init(dev, child_node,
  ...)`) when that class is enabled, and `camera_wide` (`ov13b10`) had no
  `flash-leds` phandle pointing to `pm8150l_flash`'s `led-0` child node, so
  `v4l2_async_register_subdev_sensor()` never bound the flash into `qcom-camss`.
- Earlier experiment (reverted 2026-12-15): enabling `CONFIG_V4L2_FLASH_LED_CLASS=y`
  alone left the flash subdev unbound with no devnode because the DT
  `flash-leds` link was missing.
- Fix in tree (2026-12-16):
  1. `configs/kernel/fragments/91-camera-support.config` enables
     `CONFIG_V4L2_FLASH_LED_CLASS=y` (and `CONFIG_VIDEO_DW9714=m` for future
     CN3927/DW9714 VCM probing), asserted in `configs/kernel/config-requirements`
     and `packages/local/linux-elish/PKGBUILD`. All dependencies
     (`VIDEO_DEV=y`, `LEDS_CLASS_FLASH=y`, `LEDS_QCOM_FLASH=y`) are built-in.
  2. `configs/kernel/patches/0010-elish-camera-flash-leds-link.patch` labels
     `rear_flash: led-0` under `&pm8150l_flash` and adds
     `flash-leds = <&rear_flash>;` to `camera_wide: camera@10` in
     `sm8250-xiaomi-elish-common.dtsi`. Verified in source that `ov13b10.c`
     calls `v4l2_async_register_subdev_sensor()`, `v4l2-fwnode.c` parses
     `flash-leds`, `v4l2-async.c` creates the ancillary media link, and
     `camss_subdev_notifier_complete()` skips `sd->host_priv == NULL` before
     registering `/dev/v4l-subdevN`.
- Verification (host, 2026-12-16): full ThinLTO `KERNEL_W=1`
  `scripts/build-kernel.sh --rebuild` on `elish-7.3.8` succeeds (`Image`
  49,603,072 B `0849efbc…`, `Image.gz` 16,188,801 B `5496500f…`,
  `modules.tar.zst` 15,390,051 B, `linux-headers-7.3.8.tar.zst` 13,548,047 B,
  `patchset` `1c8ea5fa…`, 11 patches); `check-kernel-config.sh` passes 5/5
  (`CONFIG_V4L2_FLASH_LED_CLASS=y`, `CONFIG_VIDEO_DW9714=m`,
  `CONFIG_LTO_CLANG_THIN=y`); `0010` passes `check-kernel-patches.sh` (fuzz 0),
  `build-kernel.sh` placement assertions, `check-kernel-quality.sh --checkpatch`
  (12 baselined / 0 new / 0 stale), and `--w1-log` (0 warnings in patched
  files); `System.map` and `llvm-nm .build/kbuild/obj/vmlinux` confirm
  `v4l2_flash_init` / `v4l2_flash_release` / `qcom_flash_led_probe` linked
  into ThinLTO `vmlinux`; `dw9714.ko.zst` (5,253 B, ARM64) is present in
  `modules.tar.zst`; `dtc` decompilation of both rebuilt CSOT and BOE DTBs
  confirms `ov13b10` `flash-leds = <0xdf>` matches `pm8150l_flash` `led-0`,
  and `dual-fuelgauge` `master-fuel-gauge` (`0x146` / `b'\x00\x00\x01F'`) and
  `slave-fuel-gauge` (`0x147` / `b'\x00\x00\x01G'`) match
  `configs/kernel/dtbs-check-baseline.txt` (live `dt-validate` remains pending
  CI because `python-dtschema` is absent on the host).
- Verification (device, CSOT, 2026-12-17, 00:26 boot, kernel `7.3.8 #1`
  `0849efbc…`): media graph has 41 entities (baseline 40 unique +
  `white:flash`). On that boot `white:flash` (subtype Flash) was entity 331
  with `/dev/v4l-subdev25`; `ov13b10` was entity 329 (`/dev/v4l-subdev24`)
  and `ov8856` entity 333 (`/dev/v4l-subdev26`). Entity IDs are not stable
  across boots: after the manual power-cycle at 01:02 CST the boot
  enumerated `ov13b10` as entity 331 and `white:flash` as entity 333, so
  identify the flash by name/subtype and link flags, not by a fixed entity
  number. `media-ctl -p` cannot render the padless ancillary link (reports
  0 pad / 0 link); `MEDIA_IOC_G_TOPOLOGY` on `/dev/media0` showed the
  ancillary link from the `ov13b10` source to the `white:flash` sink
  (entities 329 -> 331 on the 00:26 boot) with flags `0x20000003`
  `[ENABLED|IMMUTABLE|ANCILLARY]` (1 ancillary link). `v4l2-ctl -d
  /dev/v4l-subdev25 --list-ctrls` (00:26 boot) lists the full
  `V4L2_CID_FLASH_*` set (`led_mode`, `strobe_source`, `strobe`,
  `stop_strobe`, `strobe_status`, `strobe_timeout`, `intensity_flash_mode`
  12500–1500000, `intensity_torch_mode` 5000–200000 step 5000 default
  200000, `faults` 0x9e). Brief lowest-intensity torch test: setting
  `intensity_torch_mode=5000` + `led_mode=2` (Torch) gave `strobe_status=1`,
  `faults=0`, `/sys/class/leds/white:flash/brightness=2` (of 255, readback
  intensity 1568); switching `led_mode=0` (Off) returned brightness=0,
  `strobe_status=0`, `faults=0`. No faults.
- Status: fixed and device verified 2026-12-17 on CSOT (T2 on the 00:26
  boot). The post-install warm-reboot black-screen hang (`B-205`) reproduced
  on a controlled same-slot restart and user-reported on an earlier repo
  kernel was fixed on `7.3.8-2` by `0012` and device-verified on 2026-12-18
  (B-205/B-208).
- Evidence: `docs/camera-bringup.md` sections 7, 8 and 10,
  `docs/device-verification.md` (2026-12-17 section).

### B-204 — camera preview/photo orientation wrong in landscape UI

- Symptom (device, 2026-12-15, 7.3.8): in the default landscape UI, Snapshot
  51.0 showed the front camera as a portrait, sideways preview/photo; after
  changing the DT rotation to 180 the rear camera was upside down (laptop
  screen below the keyboard).
- Root cause: Snapshot 51.0 ignores `api.libcamera.rotation` and only follows
  PipeWire's `image-orientation` tag (GNOME Snapshot #364); libcamera derives
  that tag from the DT rotation via the sensor mounting orientation. With
  the upstream `rotation = <270>` both cameras got a rotate-90 tag and
  rendered portrait. The sensors also have opposite native output relative
  to landscape: OV8856 front is upside down (needs 180) while OV13B10 rear
  is already upright (needs 0). Applying 180 through sensor VFLIP is not
  usable for OV8856: vflip breaks its 3280x2464 mode and front streaming
  hangs at 1920x1080.
- Fix: kernel patch 0008 sets `rotation = <180>` for OV8856 and
  `rotation = <0>` for OV13B10 (depth hi556 stays 270); patch 0009 removes
  the V4L2_CID_HFLIP/VFLIP controls from both sensor drivers so libcamera
  leaves frames untouched and reports the mounting orientation as the
  PipeWire tag. PipeWire now exposes rotate-180 for front and rotate-0 for
  rear, matching Snapshot's preview and JPEG EXIF handling.
- Verification (device, CSOT, kernel 7.3.8 Image `90de99b2…`, package
  `5ecfe71c…`): sensor controls report `camera_sensor_rotation=180` (front)
  / `0` (rear) and no horizontal/vertical flip controls; PipeWire
  `api.libcamera.rotation` is front 180 / back 0; `gst pipewiresrc
  target-object=<serial>` reports `videotransform: 2 / rotate-180` for front
  and `0 / rotate-0` for rear; 1920x1080 captures succeed on both; Snapshot
  user check confirmed both previews correct and a rear photo saved as
  1920x1080 EXIF Orientation=1 with upright pixels. The deprecated
  `pipewiresrc path=` selector falls back to the default (front) node, which
  caused an earlier misdiagnosis.
- Remaining limitation: Snapshot/Aperture does not compensate for the
  display's current transform; rotating the screen to portrait or turning
  the tablet 180° leaves the camera in the default landscape logic (upstream
  GNOME Snapshot #364). Fixing that needs an application-side change.
- Source audit of OV8856 VFLIP (2026-12-16): elish uses 2-lane
  `lane_2_mode_3280x2464` (`0x3820=0x80`, `0x3821=0x46`), whereas mainline
  `ov8856_set_ctrl_vflip()` (from Intel 4-lane `3264x2448` modules) writes
  `0x376b`, `0x5001`, `0x502e` (ignoring intermediate `ret`) and sets
  `0x3820 |= BIT(6)|BIT(2)|BIT(1)` (`0xc6`), while also lacking
  `V4L2_CTRL_FLAG_MODIFY_LAYOUT` and Bayer-offset (`0x3813`) compensation. Keep
  `0009` until a minimal `0x3820` `BIT(1)|BIT(2)` + Bayer fix is tested on real
  hardware (`docs/camera-bringup.md` section 10.4).
- Evidence: `docs/camera-bringup.md` section 9, `docs/device-verification.md`
  camera section.

### B-205 — post-install warm-reboot hang at a black screen (fixed 2026-12-18)

**Status:** fixed and device-verified on 2026-12-18 (kernel `7.3.8-2`,
patch `0012`, B-208); the historical 2026-12-17 evidence is retained below.

- Symptom (device CSOT, 2026-12-17 CST): after `pacman -U` installed
  `linux-elish` + `linux-elish-headers` 7.3.8-1 (new Image `0849efbc…`, pkg
  `586b9f48…`; `80-elish-boot-kernel.hook` synced `/boot/vmlinuz-linux-elish`
  and mkinitcpio rebuilt both initramfs images), `sudo -n systemctl reboot` at
  00:14:22 CST left the tablet on a black screen with no network response for
  more than 10 min; a manual power-cycle was required. The new kernel then
  booted healthy at 00:26:26 (vmlinuz `0849efbc…`, initramfs `8d648111…`,
  DTBs csot `5fb94844…` / boe `3ffb8cef…`, 0 failed units) and device tests
  T1–T3 and T5–T7 passed; T4 was inconclusive.
- Controlled restart retest (device CSOT, same slot, new kernel): a second
  `sudo -n systemctl reboot` was issued at 00:48:52 CST from the healthy
  kernel boot. The tablet again stopped responding: 9/9 ICMP checks failed
  between 16:49:44Z and 16:57:59Z (at least 9m07s after the 00:48:52 CST
  reboot), with no TCP:22 connection attempts observed at the host. A manual
  power-cycle at 01:02:17 CST brought the device back; it booted healthy on
  the same 7.3.8 #1 kernel (vmlinuz `0849efbc…` at both
  `/usr/lib/modules/7.3.8/vmlinuz` and `/boot/vmlinuz-linux-elish`, 0 failed
  units, media graph enumerated).
- User report (relayed 2026-12-17): the same black-screen warm-reboot issue
  also occurs on an earlier kernel version from this repository; the exact
  version was not recorded. This is user-reported evidence, not a controlled
  test here, and means the hang is not proven to be caused by the new
  build/image.
- Current evidence:
  - First hang `journalctl -b -1` (5040 lines): pre-install kernel was
    `7.3.8 #1 SMP PREEMPT Tue Dec 15 19:44:48 UTC 2026`, an Actions
    `runner@…` Ubuntu clang 21.1.8 ThinLTO 9-patch build, not the saved
    rollback package. Shutdown ran 00:14:22–00:14:25, stopping sessions,
    GDM, iio, bluetooth, NetworkManager, wpa_supplicant and D-Bus; the last
    logged line was `Stopped Load Kernel Modules.` at 00:14:25. Logging is
    truncated when log2ram stops because `/var/log` is tmpfs, so the
    journal cannot distinguish a late-shutdown hang from a next-boot hang;
    there was no system-level `Reached target Shutdown`, no
    `systemd-shutdown`, no `reboot: Restarting`, and no panic/oops in the
    saved excerpts or current dmesg. The failed boot produced zero journal
    entries.
  - Controlled restart `journalctl -b -1` (6234 lines): starts on the new
    kernel `7.3.8 (magma@sandbox) (clang version 23.1.7, LLD 23.1.7) #1 SMP
    PREEMPT Wed Dec 16 23:10:52 CST 2026` and ends at 00:48:54 with orderly
    service stops (user services, GDM, bluetooth, NetworkManager,
    wpa_supplicant, D-Bus, sockets/units), then `Stopping Log2Ram...` and
    final saved lines `Stopped Load Kernel Modules.` and
    `Stopped Load/Save OS Random Seed.` (tail-80 redacted, 0 dropped
    network/SSID lines). No
    system-level Shutdown target, `systemd-shutdown`, `reboot: Restarting`,
    panic/oops or SPMI error appears in the saved tail. Same log2ram cutoff
    caveat: the journal cannot distinguish a late-shutdown hang from a
    next-boot hang.
  - `/sys/fs/pstore` is empty: ramoops is reserved at
    `0xb0000000..0xb03fffff` (4096 KiB) but logged 445 ramoops header-error
    messages (10 `uncorrectable error in header` + 435 `error in header, N`)
    at 0.104–0.121 s before registering `0x400000@0xb0000000, ecc: 16`; no
    recoverable crash console record survived the hard power-off.
  - `qbootctl -n 1` reported slot `_b` marked successful; read-only dump:
    `_b` Active 1, Successful 1, Bootable 1; `_a` Active 0, Successful 0,
    Bootable 1. Slot state is intact and slot `_a` was untouched.
  - Host package/config audit: the saved rollback pkg
    `.build/local-pkgs/linux-elish-7.3.8-1` (`5ecfe71c…`, vmlinuz
    `90de99b2…`, 47,833,600 B, clang 23.1.7, `#8 … Dec 15 16:28:18 CST`,
    `CONFIG_LTO_NONE=y`) is not the baseline `3d843c8a…` (50,061,824 B,
    Ubuntu clang 21.1.8 ThinLTO, matching `output/20261215` Image
    `8bdd5e4a…` in size/profile). Old rollback vs new config differs only
    in LTO/ThinLTO, `CONFIG_V4L2_FLASH_LED_CLASS=y` and
    `CONFIG_VIDEO_DW9714=m`; new vs `output/20261215` config differs only
    in those two camera symbols plus compiler-version symbols and
    `CONFIG_WARN_CONTEXT_ANALYSIS=y` (clang ≥23 warning flag). Module set
    adds only `dw9714.ko.zst`, and the built-in `v4l2-flash-led-class.o`
    object is newly linked; DTB semantic diff is only `flash-leds = <0xdf>`
    on `camera@10` plus phandle renumbering; initramfs hooks and
    dependencies are unchanged.
  - Flash-probe audit (host): `leds-qcom-flash` was already built-in, but
    with `CONFIG_V4L2_FLASH_LED_CLASS=y` its probe calls
    `v4l2_flash_init()` -> `v4l2_flash_init_controls()` ->
    `v4l2_ctrl_handler_setup()` instead of the old `qcom_flash_v4l2_init()`
    stub returning 0. Default LED_MODE NONE runs brightness 0 plus
    `strobe_set(false)`, producing about 17 field read-modify-write calls
    (actual SPMI writes conditional) to PM8150L flash registers `0xd340`
    (CHAN_TIMER), `0xd343` (ITARGET), `0xd346` (MODULE_EN), `0xd347`
    (IRESOLUTION), `0xd349` (CHAN_STROBE) and `0xd34c` (CHAN_EN), in
    addition to the old baseline's reads (`0xd304`/`0xd305`) and final
    `0xd3ec` TORCH_CLAMP=39 field write. Locks are `hdl->lock`,
    `flash_data->lock`, regmap spinlock and SPMI arb raw spinlock. SPMI
    polling (`pmic_arb_wait_for_done`) is bounded at
    `PMIC_ARB_TIMEOUT_US=1000` iterations of `udelay(1)` (~1 ms per
    transfer), with no completion, `msleep` or unbounded polling; the
    worst-case error path is about 34 ms. `leds-qcom-flash` and
    `v4l2-flash-led-class` have no reboot notifier, `.shutdown` or suspend
    resume callback; `v4l2_flash_release()` runs only on unbind. `0010` is
    DT-only, `0011` only adds `get_selection`, and `dw9714` is
    unloaded/absent from DT. The audit finds no unbounded wait or blocking
    defect that could explain a multi-minute hang, though the new early-boot
    PMIC flash-register writes remain an untested behavioral difference.
  - Untested diagnosis plan (documented, not run): a scratch incremental
    `CONFIG_V4L2_FLASH_LED_CLASS=n` build can reuse `.build/kbuild/obj` via
    a `cp -a --reflink=auto` copy, toggle the symbol in the scratch `.config`
    with `olddefconfig`, and run `make -C .build/kbuild/src/linux-elish-7.3.8
    O=<scratch> ARCH=arm64 LLVM=1 -j16 W=1
    KCFLAGS="-mtune=cortex-a77" Image.gz dtbs modules` plus
    `modules_install`; only `leds-qcom-flash.o` should recompile,
    `v4l2-flash-led-class.o` drops out of ThinLTO `vmlinux`, and total time
    is estimated at ~6-8 min without touching tracked files or running a
    full `--rebuild`. **No build was run.** The host has only clang 23.1.7;
    reproducing the Actions clang 21.1.8 ThinLTO kernel would need clang-21
    or a workflow run, and a non-LTO clang23 test would be a full ~16-18 min
    rebuild.
  - Recovery: `arch-elish-prev.conf` was hardened to point at pre-install
    DTBs extracted from the cached rollback package and saved as
    `/boot/dtbs/qcom/sm8250-xiaomi-elish-{csot,boe}-prev.dtb` (sha256
    `f9ce9187…` / `e8117eb4…`), together with `/boot/vmlinuz-linux-elish-prev`
    (`3d843c8a…`) and `initramfs-linux-elish-prev.img` (`25fa26cc…`);
    `loader.conf` default/timeout were unchanged. The cached rollback pkg
    still installs older non-LTO `90de99b2…`, not `3d843c8a…`.
- Resolution (2026-12-18): the 7.3.4–7.3.8 hard-lockup bisect and
  `drivers/misc/fastrpc.c` audit (B-208) identified the probe-time
  `qcom_scm_assign_mem()` of the `reusable` 8 MiB `adsp-rpc-remote-heap` CMA
  region without allocating it from CMA. Driver remove does not run on
  reboot, so the XPU assignment survived a warm reset and the next kernel
  touched XPU-owned pages before console and network came up. Patch `0012`
  allocates the region with `dma_alloc_attrs(..., DMA_ATTR_NO_KERNEL_MAPPING)`
  before the assignment and adds a reboot notifier that returns the region to
  HLOS when the Audio PD never received the heap (`!audio_init_mem`; on elish
  only `/dev/fastrpc-sdsp` is used and SDSP has no memory-region).
- Verification (CSOT, 2026-12-18, `linux-elish 7.3.8-2`, vmlinuz `2f577d19…`,
  package `ee83badc…`): two consecutive user-authorized warm reboots, both
  initiated from Debug Mode, were clean. Warm reboot #1 from Debug Mode
  (`=== VERIFY_738_WARM_REBOOT_START 2026-12-17T18:31:30Z ===` logged to
  `/dev/kmsg`) returned healthy in Debug Mode (SSH_OK at 18:32:05Z, ~35 s
  after the marker; `LoaderEntryOneShot` absent from the efivar list; no
  black-screen hang). Warm reboot #2 (`=== VERIFY_738_WARM_REBOOT2_DAILY_START
  2026-12-17T18:34:33Z ===`) returned on SSH at 18:35:19Z (uptime 18.46 s)
  in Standard Daily Mode with 0 failed units, clean fastrpc/CMA dmesg and a
  passed Daily Mode stress run (0 lockup signatures). B-205 is fixed;
  `7.3.8-2` is boot-clean for warm reboots initiated from Debug Mode into both
  Debug and Daily Mode (a reboot initiated from Standard Daily Mode was not
  separately exercised; same kernel binary/reboot-notifier path; fresh
  full-flash image acceptance remains pending).
- Evidence: `docs/device-verification.md` (2026-12-17 and 2026-12-18
  sections), `docs/camera-bringup.md` section 10, B-208.

### B-206 — compile freeze and hard reset with thread placement; schedplace masked in shipped rootfs

**Status:** open; user-reported, not reproduced or root-caused on the device.

- Symptom (user report, 2026-12-17): compiling software on the tablet with
  `schedplace` active froze the system; recovery required a forced hard reset,
  which then left software corrupted. The user asked for thread placement to
  be disabled in the build. It is not yet proven whether the daemon, the
  `compile-keep`/cpuset rules or another compile-time factor caused the
  freeze; B-198 previously fixed compile threads being placed on little cores.
- Fix (build configuration): `schedplace.service` is no longer enabled by
  `scripts/build-rootfs.sh`; the unit is masked to `/dev/null`
  (`configs/rootfs/etc/systemd/system/schedplace.service` plus
  `apply_systemd`), stale `*.wants`/`*.requires` links are removed, and
  `verify_rootfs_payload` fails closed if the mask or cleanup regresses. The
  binary, config and unit remain installed for manual opt-in after unmasking.
  `output/20261215` (built before this change) still contains
  `multi-user.target.wants/schedplace.service`; a new rootfs build or a device
  sync of the mask is needed.
- Verification (host): `TMPDIR=/tmp bash tests/run.sh` reports `9 step(s),
  0 failed` including `ok schedplace.service masked to /dev/null in overlay and
  build-rootfs.sh (B-206)`; `bash -n scripts/build-rootfs.sh tests/run.sh`
  passes. Not verified on device: masking the unit, compiling without
  schedplace and confirming no freeze, forced reset or corruption remain
  pending, as does reproducing the original freeze.
- Evidence: `docs/build-performance.md`, `perf/schedplace/README.md`,
  `scripts/build-rootfs.sh`, `configs/rootfs/etc/systemd/system/schedplace.service`,
  `tests/run.sh`.

### B-207 — unowned empty directory left when a local package replaces a repo package

**Status:** fixed in the build script; `output/20261215` still carries the empty
directory because no rootfs rebuild was run.

- Symptom (rootfs ownership audit of
  `output/20261215/gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst`,
  2026-12-17): every tar entry was matched against the 712 packages in the
  embedded pacman local DB (136,331 owned of 141,523 entries). All unowned
  entries are intentional overlay, firmware, pacman DB metadata or generated
  caches/state except one empty directory: `/usr/lib/installed-tests/libssc/`.
- Root cause: the rootfs build installs local `libssc` 0.4.4-3 over repo
  `libssc` 0.4.4-1. `scripts/build-rootfs.sh` removed stale files of the
  replaced package but skipped directory entries (`[ -d ... ] && continue`),
  leaving `/usr/lib/installed-tests/libssc/` empty after `ssc-server` moved to
  `/usr/libexec/installed-tests/libssc/ssc-server`.
- Fix: `install_local_packages` now prunes directories owned by the replaced
  package that are absent from the new package and not owned by any remaining
  package (`owned-elsewhere.txt`), deepest first with `rmdir` so non-empty
  directories remain. Package integrity itself was otherwise clean: 586
  inventory packages match the DB (the 126 base bootstrap packages are omitted
  by design), 0 duplicates/version mismatches, and six DB file entries are
  intentional removals (four `/boot/dtbs/...` entries pruned by `prune_boot`,
  two systemd firstboot wants links removed by `apply_systemd`).
- Verification: scratch simulation of the extracted pruning block removed the
  stale `libssc` directory while keeping `/usr/lib/installed-tests` and the
  new `/usr/libexec/installed-tests/libssc`; `TMPDIR=/tmp bash tests/run.sh`
  passes with the added static check. No full rootfs rebuild was run, so
  `output/20261215` still contains the empty directory; it has no functional
  effect and this is not yet retested on the device.
- Evidence: `scripts/build-rootfs.sh`, `tests/run.sh`, `docs/findings/rootfs.md`.

### B-208 — 7.3.4–7.3.8 fastrpc probe-time SCM assign of reusable CMA heap causes CPU hard lockups

**Status:** fixed and device-verified on 2026-12-18 (kernel `7.3.8-2`, patch
`0012`; Debug Mode, two warm reboots and Standard Daily Mode).

- Symptom: `linux-elish` 7.3.4, 7.3.5 and 7.3.8 hard-lock multiple CPUs under
  Debug Mode (`irqchip.gicv3_pseudo_nmi=1`) during memory pressure (tar+zstd,
  large `adb push`, `io_uring` torture). Split-4 `7.3.4-5` locked CPUs 3/6/7:
  `kcompactd0` stuck in `__buffer_migrate_folio` -> `invalidate_bh_lrus` ->
  `smp_call_function_many_cond`, a kworker in `kick_all_cpus_sync` <-
  `netstamp_clear`, and CPUs 3/6/7 did not respond to the NMI backtrace.
  7.3.3 was good; the same probe-time assignment also left the warm-reboot
  black-screen hang B-205.
- Root cause: 7.3.4 included upstream commit `9e47ad9c562e` (stable
  `827cf4797be4`, "misc: fastrpc: Allocate entire reserved memory for Audio PD
  in probe", CVE-2026-138849). In `drivers/misc/fastrpc.c`,
  `fastrpc_init_reserved_mem()` calls `qcom_scm_assign_mem(res.start, 8 MiB,
  HLOS -> LPASS/ADSP_HEAP)` at rpmsg probe on the `adsp-rpc-remote-heap`
  range without allocating it from the DMA pool. `sm8250.dtsi` defines that
  node as `shared-dma-pool`, dynamic `alloc-ranges`, `reusable`, alignment
  4 MiB, size 8 MiB (no `reg`, no `no-map`), so `rmem_cma_setup()` creates a
  CMA pool at `0xff800000` and the pages remain free in buddy as
  `MIGRATE_CMA` (also exposed through `/dev/dma_heap/adsp-rpc-remote-heap`).
  Ownership has already moved to LPASS/ADSP_HEAP, so any HLOS CMA allocation,
  compaction/migration or dma-heap access touches XPU-protected memory and
  hangs the CPU. 7.3.3 allocated the heap first via
  `fastrpc_remote_heap_alloc()` -> `dma_alloc_coherent()` ->
  `cma_alloc_aligned(rdev->cma_area)` and only then called
  `qcom_scm_assign_mem()`. The assignment is never undone on reboot because
  driver remove does not run, explaining B-205.
- Bisect matrix (CSOT device, Debug Mode, 7.3.3 -> 7.3.4 delta):
  - baseline `7.3.3-1` GOOD; `7.3.4-1`, `7.3.5-1`, `7.3.8-1` BAD.
  - Split-1 `7.3.4-2` (Group B 734 / Group A 733): GOOD.
  - Split-2a `7.3.4-3` (Group B + A-H1 734 / A-H2 733): GOOD -> culprit in
    A-H2.
  - Split-3 `7.3.4-4` (`a-h2a`, +A2a 734): GOOD -> culprit in A2b.
  - Split-4 `7.3.4-5` (`a-h2b-cheap`, A2b cheap 734, Group I + Group II):
    BAD -> hard lockup CPUs 3/6/7, stacks above.
  - Split-5 `7.3.4-6` (`a-h2b-cheap-i`, Group I 734 / Group II 733): GOOD ->
    culprit in Group II (18 compiled files at 7.3.3 including
    `drivers/misc/fastrpc.c`, dma-iommu, qcom-ipcc, qcom-geni-se,
    remoteproc_elf_loader, slimbus, devtmpfs, i2c, tpm, hwrng, wcd934x, ghes,
    speakup, hpre, efi libstub, fpga).
  - Split-5 boot dmesg confirmed the CMA region (`Reserved memory: created CMA
    memory pool at 0x00000000ff800000, size 8 MiB`; `OF: reserved mem:
    0xff800000..0xffffffff (8192 KiB) map reusable adsp-rpc-remote-heap`;
    `qcom,fastrpc 17300000.remoteproc...: assigned reserved memory node
    adsp-rpc-remote-heap`). A fastrpc-only test `7.3.4-7` was built
    (`a-h2b-cheap-ii-fastrpc`, package `31d99408…`, Image `2ef9dcbb…`) but
    not sent to the device; the fix was verified directly on full `7.3.8-2`.
- Fix: `configs/kernel/patches/0012-misc-fastrpc-allocate-reusable-reserved-memory-before-scm-assign.patch`
  (added to `configs/kernel/patches/series`, `PKGBUILD` `pkgrel=2`):
  - Allocate the whole region with `dma_alloc_attrs(rdev, size, &dma_addr,
    GFP_KERNEL, DMA_ATTR_NO_KERNEL_MAPPING)` before
    `qcom_scm_assign_mem()` whenever it is backed by a DMA pool
    (`rdev->cma_area` for reusable CMA or `rdev->dma_mem` for a fixed coherent
    pool), verify `dma_addr == res.start`, cache the region for ADSP and SDSP,
    and release it via `fastrpc_release_reserved_mem()` (SCM unassign back to
    HLOS, then `dma_free_attrs(..., DMA_ATTR_NO_KERNEL_MAPPING)`) on probe
    error and remove. Fixed `no-map` regions without a DMA pool (for example
    hamoa/lemans/monaco DTS) keep the previous raw-range handling; their pages
    are never in buddy. Set the 32-bit DMA mask before
    `of_reserved_mem_device_init_by_idx()` and release the reserved-memory
    device reference on probe error and remove.
  - Add a reboot notifier, unregistered first in `fastrpc_rpmsg_remove()`, that
    returns the region to HLOS and frees it only when `!cctx->audio_init_mem`.
    On elish the Audio PD is never initialized (only `/dev/fastrpc-sdsp` is
    used; SDSP has no memory-region), so the 8 MiB is released before warm
    reset; if Audio PD was initialized the region is left assigned because
    the DSP may still use it.
- Verification (host, 2026-12-18): `check-kernel-patches.sh --tree` accepts
  all 12 patches (reverse, fuzz 0, digest `0bba79258b5aca9a349110406e870da00f81e73e455a3aea130cb364b7b0a055`);
  `check-kernel-quality.sh --checkpatch` reports 12 findings, 12 baselined,
  0 new; W=1 `drivers/misc/fastrpc.o` compile has 0 warnings and `--w1-log`
  0 new; `check-kernel-config.sh` 14/14 requirements hold; `tests/run.sh`
  passes `9 step(s), 0 failed`; `linux-elish-7.3.8-2` package `ee83badc…`
  (30,521,724 B) and headers `b6a87471…` (11,948,952 B), vmlinuz `2f577d19…`
  (51,241,472 B, identical in `/usr/lib/modules/7.3.8/vmlinuz` and
  `/boot/vmlinuz-linux-elish`), 607 modules, both DTBs unchanged.
- Verification (device CSOT, 2026-12-18, `7.3.8-2`):
  - Debug Mode (`arch-elish-csot-debug.conf`): `Linux elish 7.3.8 #6 SMP
    PREEMPT Fri Dec 18 02:19:14 CST 2026 aarch64`, cmdline `elish.debug=1
    irqchip.gicv3_pseudo_nmi=1 workqueue.watchdog_thresh=30`, 0 failed units,
    gdm + hexagonrpcd-sdsp active, `usb0 UP <device-ip>/24`, adb online,
    netconsole live. dmesg shows the 8 MiB CMA pool at `0xff800000` mapped
    `reusable adsp-rpc-remote-heap` and assigned to the ADSP fastrpc node,
    with zero `failed to allocate reserved heap` / `reserved heap allocated
    at ... expected ...` errors; `/dev/fastrpc-{adsp,cdsp,cdsp-secure,sdsp}`
    and `/dev/dma_heap/adsp-rpc-remote-heap` exist; `/proc/vmstat` reports
    `nr_free_cma 6646`, `cma_alloc_success 8`, `cma_alloc_fail 0` (debugfs
    `/sys/kernel/debug/cma` not mounted). Extended stress run
    `VERIFY_738_DEBUG_*` (18:27:31Z–18:30:37Z): three Android apps, 128 MiB
    dd+adb push+depmod, 4x tar+zstd+extract (37,489,181 B each), 5 torture
    rounds (~10 s idle + 8 s 4-job io_uring fio 291–335 MiB/s r/w + 64 MiB
    adb push + force-stop/relaunch), extra 128 MiB push (169.7 MB/s) + 60 s
    idle, all rc=0. Device dmesg strict lockup signature count 0; only
    pre-existing boot-time SPMI/clk WARNINGs at t=0.38–1.96 s; host netconsole
    current-boot segment (1713 lines) had 0 strict lockups and no fastrpc
    errors.
  - Warm reboot and Standard Daily Mode (`arch-elish-csot.conf`): two
    consecutive clean warm reboots initiated from Debug Mode (B-205 resolution
    above; #1 returned in Debug Mode, #2 landed in Daily Mode), which has
    `console=tty0 loglevel=7 systemd.gpt_auto=no cma=256M nowatchdog
    workqueue.watchdog_thresh=0`, no `elish.debug=1`, no
    `irqchip.gicv3_pseudo_nmi=1`; `elish-debug.service` inactive because its
    condition is unmet; no `usb0` gadget; 0 failed units; gdm,
    hexagonrpcd-sdsp, iio-sensor-proxy active; GNOME session `elish` seat0
    tty2; wlp1s0 connected; BT controller `elish`; audio card0 Pro + PipeWire;
    adb online; fastrpc/CMA dmesg clean; `cma_alloc_success 8`,
    `cma_alloc_fail 0`. Daily stress `VERIFY_738_DAILY_*` (18:35:54Z–18:37:38Z):
    3 Android apps, 128 MiB dd+adb push (103 MB/s)+depmod and 3 torture rounds
    (10 s idle + 64 MiB push + 8 s 4-job io_uring fio 203–492 MiB/s r/w +
    force-stop/relaunch) and 30 s idle -> `ALL_DONE`; apps/push/dd/depmod rc=0,
    all 3 fio runs printed complete 8001 ms reports with short=0/dropped=0, and
    the Daily script's `fio_rc` captured `tail` rather than fio (the Debug
    script used `PIPESTATUS[0]`); post-run dmesg strict lockups 0, no
    lockup/WARNING/kernel error/fastrpc error after t=30 s (10 WARNINGs all
    pre-existing boot-time SPMI/clk at t<2 s; benign Android userspace
    apexd/servicemanager/certinstaller lines at 44–51 s excluded); host
    netconsole post-reboot segment (1584 lines) strict lockups 0. Device left
    healthy in Standard Daily Mode.
- Evidence: `docs/device-verification.md` (2026-12-18 section),
  `docs/findings/kernel.md`, `configs/kernel/patches/0012-misc-fastrpc-allocate-reusable-reserved-memory-before-scm-assign.patch`.

### B-209 — `elish-fastcharge` restart loop, and no charge pump in the charging path (2026-12-19)

**Status:** fixed in tree and device-verified as `linux-elish 7.3.8-8`
(kernel `7.3.8 #15`); host gates pass (`tests/run.sh` 9/0) and device tests
cover fast charge, thermal cutoff/recovery, topoff/re-arm and suspend/resume.

- Symptom (CSOT, 7.3.8, 2026-12-19): `systemctl status elish-fastcharge` showed
  `activating (auto-restart)` with restart counter 5355 — one clean exit every
  ~5 s since boot. With a PD charger attached, TCPM negotiated a 9 V / 3 A
  contract (27 W ceiling), but both packs together took only ~0.70 A at
  3.864 V ≈ 2.65 W — the linear branch, not fast charging.
- Root cause: `/sys/bus/i2c/devices/15-0065` exposed no `registers` attribute
  (no sc8551/bq25970 driver bound; the four charging drivers were unset in the
  resolved `.config`). The userspace script treated the missing node as
  `exit 0`, and `Restart=always` turned that into an endless loop.
- Fix: removed the obsolete `elish-fastcharge` service, static wants link and
  `/usr/local/bin/elish-fastcharge` script from the rootfs overlay and device;
  enabled `DUAL_FUEL_GAUGE`, `CHARGER_SC8551`, `CHARGER_SC8551_CP_MANAGER` and
  `CHARGER_QCOM_SMB2` built in via `93-charging-fast.config` and patch `0013`.
  Patch `0013` adds the in-kernel thermal throttle 50 °C / hard cutoff 55 °C,
  SMB5 static 1.5 A fallback and lock until <50 °C, 80 % topoff with 120 s
  re-arm, gauge-failure and suspend/remove fallback, hardware BAT/BUS OCP
  (12 A / 4 A per pump) and debugfs thermal/max_temp/cutoff_temp controls.
  Additional defects found and fixed during bring-up: topoff re-arm was
  unreachable from FIXED; the CV cap used requested rather than measured VBUS
  (locking at ~5 A after a current dip); the low-power topoff timer armed
  before PPS started; a PPS hard reset left TCPM's live current limit at 3 A
  while the driver cached 5.4 A; an idle pump could remain enabled but not
  switching after VBAT sag (`VBUS_ERRORHI`), so it could not restart until the
  request voltage was lowered; and SMB5's AICL overrode the static ICL unless
  cancelled/disabled with the software override latched (`qcom_smbx.c`).
- Verification (2026-12-19, CSOT):
  - Build/host: patchset `355062e89ccb663e5ab428dbd26701385a8d3f701a33bc7ed208ff90f89970cc`
    (13 patches), checkpatch 12 baselined / 0 new; incremental build 323 s,
    warnings 0; package 7.3.8-8 and headers installed with `pacman -U`, vmlinuz
    `543608923ebb5d346025f58cb3ed142404d0d32a052257837f818e24d2fad66b`;
    `sha256sum -c` all 8 kernel artifacts passed; `tests/run.sh` with
    `TMPDIR=/tmp` passed 9 steps / 0 failed (updated the fixture count to 13
    patches in `tests/test-kernel-patch-gate.sh`).
  - Device boot: SC8551 master/slave probed (part id `0x51`), `sc8551 CP
    manager ready`; debugfs defaults `max_temp=500 cutoff_temp=550 lock=0
    sensor_fault=0 topoff_soc=80 auto=1`; SMB5 `current_max=500000` after
    probe. Existing behavior retained, not a defect: booting with the charger
    connected can leave TCPM reporting a non-PD/fixed 5 V source until the
    cable is unplugged/reinserted.
  - Fast charge: PPS online=2, `cp=111`, faults 0; 9.061 A at 4.527 V
    (41.0 W) at SOC 72 %, pack temp 40.4 °C; 7.3.8-7 reached 9.679 A at
    4.302 V (~41.6 W). Reset recovery verified on 7.3.8-7 (`cp_manager`
    unchanged in 7.3.8-8): target dip 10→4→10 A recovered; injected 3 A TCPM
    limit restored to 5.4 A in one tick; forced 11 V idle pump restarted at
    8.244 V. High-SOC idle restarts at 159/274/784 s (8804/8846/8886 mV) were
    logged during CV/low-power transitions.
  - Thermal: debugfs `max_temp=300 cutoff_temp=450` throttled target to 2 A /
    1.4 A input with pumps on and `lock=0`; `cutoff_temp=320` produced
    `cp=000`, TCPM fixed 9 V/3 A, `lock=1`, SMB5 `current_max=1.5 A`,
    measured SMB5 input ≈1.49 A, pack current ≈1.65 A at 4.24 V (~7 W),
    faults 0; restoring `550/500` cleared the lock and restarted PPS/pumps.
    Actual 55 °C soak was not heated for safety.
  - Topoff: handoffs logged at SOC 74 % (low-power) and SOC 77 % (VBAT
    4572 mV); 120 s dwell re-arm verified at SOC 76 % after briefly nudging
    `topoff_soc` to 83 and restoring 80; at SOC 80–81 % with default 80 % the
    SMB5/topoff path held (recorded neutrally). Natural discharge below 75 %
    while plugged was not run.
  - Suspend/resume: `systemctl suspend`, user pressed power key; dmesg
    `PM: suspend entry (s2idle)` and `PM: suspend exit`; before suspend
    `tcpm=2/8.88 V/2.2 A cp=110 pps=1`, after resume `tcpm=2/9.0 V/4.15 A
    cp=111 pps=1`, faults 0; all test overrides restored (`topoff_soc=80`,
    `max_temp=500`, `cutoff_temp=550`, `target_fcc=10000000`, `force=0`, `auto=1`).

### B-210 — CS35L41 speaker stack port: PUP/PDN/hibernate noise, UCM gain and volume/compressor (2026-12-20)

**Status:** implemented and host-verified; local packages/files installed on the
live CSOT unit 2026-12-20; **rebooted audio and suspend/power retest pending**
(user test). Supersedes the B-174 `865` gain recommendation and the B-175
keep-stock-driver advice for the new stack.

- Symptoms (pre-port CSOT history): intermittent `Enable(0) failed: -110`
  (`PUP_DONE`/`PDN_DONE` timeouts) and `Wake failed, re-enter hibernate: -42`;
  low/distorted speaker PCM below maximum (B-174), fixed UCM `Digital=865`
  left no headroom, and the desktop slider used the upstream cubic curve.
- Root causes: local `0001` already fixed the CS35L41 component sysclk/PLL root
  cause (B-176), so the arch4elish `drop_global_en` PUP retry is unsafe and is
  not ported; elish runtime hibernate wake is unreliable; `PDN_DONE` timeout
  on POST_PMD is non-fatal; ASP/TDM width did not follow
  `params_physical_width` and QDSP ASM needs S32_LE high-24 mapping; UCM gain
  and slider mapping/headroom differed.
- Fix:
  - `0017-cs35l41-pup-timeout-diag.patch` (diagnostic only: logs PWR_CTRL1,
    IRQ1_STATUS1, PLL_CLK_CTRL and SP_FORMAT on PUP `-ETIMEDOUT`; no retry and
    no `drop_global_en`), `0018-cs35l41-disable-runtime-hibernate.patch`
    (`no_hibernate=true` default module parameter),
    `0019-cs35l41-ignore-pdn-done-timeout.patch` (rate-limited disable warning
    in lib + POST_PMD accepts the INT_BOOST timeout),
    `0020-sm8250-cs35l41-fix-fe-be-bitwidth.patch`,
    `0021-sm8250-q6asm-expose-s32le-for-msb24.patch`.
  - `HiFi.conf`: 8 x `Digital=800` / `Analog=20`, DSP preload + DRE preserved.
  - `packages/local/elish-speaker-compressor/`: LADSPA stereo
    compressor/limiter (`-15 dB`, 4:1, 5 ms attack / 150 ms release, 6 dB knee,
    limiter `-2 dB` ceiling / 120 ms release) and WirePlumber rule for
    `alsa_output.platform-sound.HiFi__Speaker__sink`.
  - Rebuilt `pipewire-pulse 1:1.6.12-4`, `wireplumber 0.5.21-3`, `libpulse
    17.0+r134+g77d25a1e6-5` with the piecewise quadratic curve (0-25 %
    `0.5*p^1.5`, 25-100 % `p^2`: 10 % ~ -36 dB, 25 % ~ -24 dB, 50 % ~ -12 dB,
    100 % = 0 dB); `patchelf` restores the stock `/usr/lib/pipewire-0.3`
    RUNPATH on the two rebuilt modules.
- Verification (host, 2026-12-20): fresh 7.3.8 extraction, all 25 patches apply
  at `--fuzz=0` (patchset
  `c9ea803b749e367b47e72ae150a9d253540e118c0603d89e5f4d6f1c8dccd7ed`); 23
  kernel config requirements hold; four DTBs build; checkpatch 23 findings /
  23 baselined / 0 new / 0 stale; `--dt-binding-check` rc 0;
  `--dtbs-check` 80 findings / 80 baselined / 0 new / 0 stale; W=1 patched-file
  gate 0/0. Clean rebuild took 878 s under concurrent package builds with two
  pre-existing upstream `qcom_fg.c` missing-prototype warnings in an untouched
  file. `linux-elish`/headers 7.3.8-14 built and passed namcap; local packages
  built (libfprint 5 tests OK / 1 skipped / 0 failed; `qsee-supplicant` make
  check passed), all 10 cache entries fresh, namcap OK on the six new packages
  plus both kernel packages; `TMPDIR=/tmp bash tests/run.sh` reported
  `9 step(s), 0 failed`.
- Live install (no reboot): installed `linux-elish`/headers 7.3.8-14,
  `elish-speaker-compressor 0.1.0-1`, `pipewire-pulse 1:1.6.12-4`,
  `wireplumber 0.5.21-3`, `libpulse 17.0+r134+g77d25a1e6-5`, synced `HiFi.conf`
  and the compressor rule; hashes/modes match the repository, vmlinuz/initramfs
  rebuilt. Details and backup paths in `docs/device-verification.md`.
- Pending device test after reboot: no `Enable(0) failed: -110` / `Wake failed,
  re-enter hibernate: -42`; eight `Digital=800` / `Analog=20` reads; compressor
  filter attached only to the speaker sink; 10/25/50/100 % volume and
  `speaker-test` both channels; mic record/playback; `systemctl suspend`
  resume and idle power draw.

### B-211 — fingerprint stack absent: QSEECOM TEE, Goodix/FPC kernel, packages and boot entries (2026-12-20)

**Status:** fixed — fingerprint support verified usable 2026-12-20 (FPC
path device-verified: 37/37 enrollment + `fprintd-verify` `verify-match`; see
B-212–B-214 and `docs/device-verification.md`).

- Symptom: the local 7.3.8 kernel had no QSEECOM TEE stack, no Goodix GF3626
  or FPC QSEE kernel driver/bindings, no fingerprint packages or udev/PAM/polkit
  wiring, only two panel DTBs and six Goodix boot entries; the unit's vendor
  (FPC vs Goodix) is unknown.
- Fix:
  - Kernel `0022-qcom-qseecom-tee-driver.patch`,
    `0023-goodix-fp-spi-driver.patch`, `0024-fp-debug.patch`,
    `0025-elish-fpc-qsee-hw.patch`; `configs/kernel/fragments/94-fingerprint-fpc.config`
    and `config-requirements` gain five symbols (total 23); `linux-elish`
    pkgrel 14 ships four DTBs and asserts the fingerprint patch anchors.
  - `packages/local/qsee-supplicant` 0.1.1-1 (upstream + RPMB/Gatekeeper
    patch; BSD-2-Clause LICENSE shipped), `packages/local/libfprint`
    1.94.100-7 (reference `0001`-`0003` + local `0004` transport include fix
    for upstream HEAD; LTO stripped so `--wrap` TA tests work;
    `provides=libfprint-2.so=2-64`), repo `fprintd` added to
    `configs/rootfs/packages.list` and local `IgnorePkg`; rootfs overlays
    60/61 udev rules, `/etc/pam.d/gdm-fingerprint`,
    `/etc/polkit-1/rules.d/50-elish-fprint.rules`, fprintd drop-ins.
  - `make-esp-image.sh --fp-variant fpc|goodix` (default FPC) writes 12 loader
    entries: Goodix (`<panel>`) + FPC (`<panel>-fpc`) daily/debug/fallback for
    CSOT/BOE; default is `arch-elish-<panel>-fpc.conf`; Goodix remains
    selectable.
  - Firmware never committed: extracted 9 `fpcenu.*` and 9 `gfenu.*` files
    read-only from device `modem_a` (`modem_b` hashes identical). On this unit
    `fpcenu.mdt` (`5d227ee6...`) and `fpcenu.b01` (`f1bea519...`) differ from
    arch4elish's reference hashes, the other seven match; the unit's own TA is
    used and `gfenu.*` is installed for the Goodix fallback.
- Verification (host, 2026-12-20): kernel built; DTB inspection shows CSOT/BOE
  `fingerprint { compatible = "goodix,gf3626"; firmware-name = "gfenu"; }` and
  the `-fpc` variants disable that node and add `fingerprint-fpc { compatible =
  "xiaomi,elish-fpc-qsee"; firmware-name = "fpcenu"; }`; 23 config
  requirements hold; `--dt-binding-check` rc 0; `--dtbs-check` 80/80
  baselined, 0 new/stale; namcap OK on the six new packages and both kernel
  packages; all 10 cache entries fresh; `tests/run.sh` 9/0. Live install
  verified nine package versions, four DTBs (hashes equal the build), 12 loader
  entries with default `arch-elish-csot-fpc.conf`, firmware/overlay hashes and
  modes, and `pacman -Qkk` (only expected `/boot` vfat mode/mtime and depmod
  metadata differences); `qsee-supplicant.service`,
  `qsee-app-loader@.service`, `fprintd.service` and the fpcqsee drop-ins are
  present. The device was not rebooted.
- Device test procedure (executed 2026-12-20): reboot into `arch-elish-csot-fpc.conf`;
  check dmesg
  `qseecom`/`fpc_qsee`/`tee`, `qsee-app-loader@fpcenu` via udev, then
  `fprintd-list elish`, `fprintd-enroll elish`, `fprintd-verify elish` and GDM
  unlock. If FPC fails or the unit is Goodix, select `arch-elish-csot.conf`
  (Goodix) and test `gfenu`; use `arch-elish-csot-fpc-debug.conf` for verbose
  logs. Experimental `qseecom_listener_whitelist=1` only if device evidence
  requires it. Backups: `/root/elish-backup-20261220/` on the device and
  `.build/device-backup/20261220/` on the host.
- Device follow-up (2026-12-20): the CSOT unit is FPC (`HWID 0x1811`, its own
  `fpcenu` TA); kernel 7.3.8-15 (dual-edge FPC DTB) and `libfprint
  1.94.100-18` fixed the bring-up defects B-212-B-214. `fprintd-list elish`
  shows `left-index-finger`, enrollment completed 37/37, and
  `fprintd-verify elish` returned `verify-match`. Fingerprint support is
  verified usable; the Goodix fallback is included in the same kernel and
  package set. Details in `docs/device-verification.md`.

### B-212 — FPC enrollment stalls at lift/capture; TA finger-lost status latched (2026-12-20)

**Status:** fixed and device-verified on 2026-12-20 with `linux-elish
7.3.8-15` and `libfprint 1.94.100-18` (full enrollment persisted;
`fprintd-verify` `verify-match`). One cold-boot first-enroll residual is
mitigated and noted below.

- Symptom: after the first FPC sample `fprintd` reported `Enroll result=6`
  or `9` but enrollment stalled at “lift your finger and touch again”;
  subsequent touches were missed. Forcing fast retries could raise TA
  `0xe9c2813f` at BIO_ENROLL, and a capture between `WAKEUP_SETUP` and
  `CAPTURE` broke the acquisition state.
- Root causes (confirmed with device probes and logs):
  - FPC DTSI used GPIO23 `IRQ_TYPE_EDGE_RISING`; press and lift do not both
    notify, so a missed falling edge could block the wait forever.
  - `fpc_qsee_sysfs_wait_irq` continued after a `poll()` timeout without
    re-reading `irq_count`, so a missed sysfs notification never reconciled.
  - The wait loop depended on `CHECK_FINGER_LOST`; after a capture that
    status can stay latched at 0 even with the finger removed, and it can
    also falsely report a positive value while a finger is still down.
  - An initial `wait_finger_lost_wet` in the capture sequence blocked when
    the finger was already on the sensor at start.
  - `WAKEUP_SETUP + CAPTURE(wait_for_finger=1)` is a reliable presence query:
    status 1 with no finger, 0 while pressed; a `CHECK_FINGER_LOST` command
    must not be inserted between setup and capture.
- Fix (local build logic, no reference-repo copy):
  - `configs/kernel/patches/0025-elish-fpc-qsee-hw.patch`: FPC DTSI
    `interrupts = <23 IRQ_TYPE_EDGE_BOTH>`; `scripts/build-kernel.sh` asserts
    it; `tests/run.sh` guards it.
  - `packages/local/libfprint/0005-fpcqsee-wait-hardening.patch`: 100 ms
    slice polling with `irq_count` re-read/rebaseline, direct
    `WAKEUP_SETUP -> CAPTURE(wait=1)` acquisition loop with 50 ms backoff,
    removal of the blocking initial lift wait, capture-probe confirmation of
    both `cmd1 > 0` and periodic zero results (`sensor_probe_finger_state`),
    and retry scans mapped to `FP_DEVICE_RETRY_REMOVE_FINGER`.
  - `linux-elish`/headers rebuilt as `7.3.8-15`; `libfprint` updated through
    `1.94.100-18` (see B-213/B-214).
- Verification (2026-12-20, CSOT FPC unit):
  - Running `Linux version 7.3.8 ... Sun Dec 20 19:02:37 CST 2026`;
    `pacman -Q linux-elish` = `7.3.8-15`; FPC DTB IRQ flags `0x17 0x03`;
    `fpc_qsee_hw` bound with `firmware_name=fpcenu`.
  - Enrollment completed all 37 stages: `Enroll result=0 remaining=0`,
    `Device reported enroll completion ... error: none`, `enroll_cb: result
    enroll-completed`; `fprintd-list elish` shows `left-index-finger`; print
    metadata and TA DB under `/var/lib/fprint/`.
  - `fprintd-verify elish` returned `Verify result: verify-match (done)`
    (`VERIFY_RC=0`) with `Identify status=0 matched=1 update_flag=660
    result_flag=1` and `fpc finger-lost wait: capture probe confirms finger
    gone`.
  - An earlier test enrollment (saved 20:13:55) later returned
    `verify-no-match`; it was backed up to
    `/root/fprint-backup-20261220-202914` on the device and cleared before the
    successful enrollment.
  - Residual: on the first enrollment after a cold boot with `libfprint
    1.94.100-17`, TA returned `0xe9c2813f` at BIO_ENROLL once; reopening
    enrollment succeeded. `1.94.100-18` confirms `cmd1 > 0` with the capture
    probe before accepting a lift, and the final verification passed; a
    fresh cold-boot enrollment retest remains recommended.

### B-213 — False overheating disable cancels FPC enrollment and lock-screen verify (2026-12-20)

**Status:** fixed and device-verified 2026-12-20 (`libfprint 1.94.100-18`).

- Symptom: after roughly three minutes of active use (long enrollment or a
  lock-screen verification loop), fprintd logged `Device disabled to prevent
  overheating` and repeated `verify-disconnected`, cancelling the operation
  even though the sensor was not hot.
- Root cause: the ported `fpcqsee` driver class left `temp_hot_seconds` at
  its default, enabling libfprint's generic temperature model. The reference
  upstream FPC/Goodix drivers (`fpcmoc`, `goodixmoc`, `goodixqsee`) set
  `temp_hot_seconds = -1` because the sensor exposes no thermal telemetry;
  that line was missing in this port.
- Fix: new local `packages/local/libfprint/0006-fpcqsee-always-on.patch` sets
  `dev_class->temp_hot_seconds = -1` in `fpc1553_init()` before
  `fpi_device_class_auto_initialize_features()`; PKGBUILD checksum updated
  and `tests/run.sh` guards the line and patch reference.
- Verification: debug journal shows `Not updating temperature model, device
  can run continuously!` at fprintd start and after operations; long
  enrollment and repeated verification no longer trigger the thermal disable;
  `fprintd-verify` returns `verify-match` after the fix.

### B-214 — fpcqsee-fprintd aborts when loader restart transiently returns EINVAL (2026-12-20)

**Status:** fixed and device-verified 2026-12-20 (`libfprint 1.94.100-18`).

- Symptom: restarting `fprintd` occasionally left the unit with no
  fingerprint response; the wrapper failed and fprintd stayed down. Journal
  showed `qsee-app-loader@fpcenu` `event=loader_error ... stage=acquire
  errno=22 message="Invalid argument"` and `Job for
  qsee-app-loader@fpcenu.service failed because the control process exited
  with error code`.
- Root cause: `packages/local/libfprint/fpcqsee-fprintd` restarted
  `qsee-app-loader@fpcenu.service` once under `set -e`; releasing the old TA
  session can transiently fail with `errno=22`, and the wrapper then exited
  before `exec fprintd`.
- Fix: the wrapper retries the loader restart up to 10 times at 1 s
  intervals; if all attempts fail it prints a warning and continues to exec
  fprintd. `tests/run.sh` guards the retry code and snippet checksum updated
  in the PKGBUILD.
- Verification: on 2026-12-20 20:35:31 the first loader acquire returned
  `errno=22`; the wrapper retried and the loader reported `application_loaded`
  at 20:35:33; fprintd started and reported `entering main loop`.
  Subsequent `systemctl restart fprintd` runs at 20:36:21 and 20:42:40
  completed cleanly; final services are active and only the `fpcenu` loader
  unit is present.

### B-215 — publish-pacman quality gate fails on undeclared libssc Python dependencies (2026-12-20)

**Status:** fixed in `libssc 0.4.4-4`; local `--require-namcap` check passed;
`publish-pacman` run `50636900682` succeeded and published
`libssc-0.4.4-4-aarch64.pkg.tar.zst` to `pacman-latest` (the earlier run
`50632309950` passed the quality gate before hitting B-216).

- Symptom: `publish-pacman` run `50629373353` built kernel and local packages
  successfully, then failed in “Check local package quality and stage packages”
  with `namcap libssc: libssc E: Dependency python-gobject detected and not
  included` and `Dependency python detected and not included`.
- Root cause: the local `libssc` PKGBUILD kept the upstream dependency list
  (`glib2 libqmi protobuf-c libqrtr-glib`) while the package installs
  `/usr/lib/python3.14/site-packages/ssc_server/*` and
  `/usr/libexec/installed-tests/libssc/ssc-server`, which import `gi` and
  standard Python modules. The `Dependency python detected...` allowlist entry
  intended for kernel headers masked one error, but `python-gobject` failed
  closed.
- Fix: add `python` and `python-gobject` to `libssc` `depends`, bump
  `pkgrel` to 4 (so the repository publishes a new asset), update the
  `REPO-INFO` example, and add a `tests/run.sh` guard for the dependency line.
- Verification: local `tests/run.sh` passes; `libssc 0.4.4-4` rebuilt and
  `check-package-quality.sh --require-namcap` passes; `publish-pacman` run
  `50636900682` succeeded and published `libssc-0.4.4-4` (the earlier run
  `50632309950` passed the quality gate and signature verification before
  the B-216 upload failure).

### B-216 — epoch package filename colon rejected by GitHub artifacts/releases (2026-12-20)

**Status:** fixed and verified 2026-12-20 in `publish-pacman` run
`50636900682` (success; signed `pacman-latest` repository with 13 packages,
including normalized `pipewire-pulse-1.1.6.12-4-aarch64.pkg.tar.zst`).

- Symptom: `publish-pacman` run `50632309950` built kernel and local packages,
  passed the quality gate and signed/verified the repository, then failed at
  “Upload a rollback copy of the repository tree” with
  `The path for one of the files in artifact is not valid:
  /pipewire-pulse-1:1.6.12-4-aarch64.pkg.tar.zst. Contains the following
  character: Colon :`. GitHub Release assets likewise rewrite `:` to `.`, so
  the asset name would no longer match the `%FILENAME%` stored in `elish.db`.
- Root cause: `pipewire-pulse` uses `epoch=1`, so makepkg and `repo-add` keep
  `1:` in the archive filename; GitHub Actions artifacts reject it and Release
  assets sanitize it.
- Fix: `scripts/publish-pacman-repo.sh` normalizes `:` to `.` in published
  package filenames before signing, `repo-add` and `REPO-INFO`; `.PKGINFO` and
  the database keep the real epoch version (`1:1.6.12-4`). A local Docker
  pacman test confirmed that pacman installs the normalized filename and
  reports the epoch version. `publish-pacman.yml` reuses assets using the
  normalized prefix, and `tests/test-pacman-repo.sh` now publishes an epoch
  fixture and checks the database version, `%FILENAME%`, signature and absence
  of the colon filename.
- Verification: `TMPDIR=/tmp bash tests/test-pacman-repo.sh` (75 checks) and
  `TMPDIR=/tmp bash tests/run.sh` (9 steps, 0 failed) pass;
  `publish-pacman` run `50636900682` succeeded (42m06s), uploading the
  signed 13-package repository to `pacman-latest` with
  `REPO-INFO` `signed=yes` and the sanitized epoch asset.

### B-217 — ESP boot menu cluttered with cross-panel and fingerprint duplicate entries (2026-12-20)

**Status:** fixed and verified in the generator, tests and remote
`build-full-image` run `50637815270` (commit `19fd7b7`) with
three-entry ESP images; live device `/boot` synced to the same three entries
on 2026-12-20 (backup `/root/boot-loader-backup-20261220-232409`; no reboot).

- Symptom: the CSOT ESP showed 12 systemd-boot entries (CSOT/BOE x Goodix/FPC x
  standard/debug/fallback) after the fingerprint port; the user requested only
  the original three entries (standard, fallback, debug).
- Fix: `scripts/make-esp-image.sh` now writes only the current panel image's
  three original entries (`arch-elish-<panel>.conf`, `-debug.conf`,
  `-fallback.conf`) with FPC as the default fingerprint DTB;
  `--fp-variant goodix` switches those same three entries. The generator no
  longer emits cross-panel or `-fpc` duplicate entries while the kernel package
  keeps all four DTBs. `scripts/verify-boot-payload.sh` rejects extra entries
  and enforces the panel default; `tests/test-esp-and-initcpio.sh` asserts the
  three entries, forbidden extras and FPC device tree. Docs and READMEs updated.
- Verification: `tests/test-esp-and-initcpio.sh` 147 checks passed and
  `tests/test-boot-payload.sh` 25 checks passed, both using real
  dosfstools/mtools ESP images; full `tests/run.sh` 9 steps / 0 failed;
  `build-full-image` run `50637815270` (commit `19fd7b7`) passed both
  jobs and uploaded `elish-flashable-boot-20261220`/
  `elish-flashable-rootfs-20261220` with the three-entry ESP menu. Live
  device `/boot` was later synced over SSH: exactly
  `arch-elish-csot.conf`, `-debug.conf` and `-fallback.conf` remain,
  `loader.conf` defaults to `arch-elish-csot.conf`, all three point to
  `sm8250-xiaomi-elish-csot-fpc.dtb`, and the previous 12-entry loader was backed
  up to `/root/boot-loader-backup-20261220-232409`; no reboot was performed.

### B-218 — GPS/GNSS absent (Airoha AG3335 on QUP0 SE5)

**Status:** fixed — device-verified on 7.3.8-18 (2026-12-21).

- Symptom: the elish image exposed no GPS serial port, power control or
  location source; the only HS UART was Bluetooth (`ttyHS0`). The untested
  GNSS chip booted into BROM and had no usable firmware in its own 4 MiB SPI
  flash.
- Root cause: mainline `sm8250.dtsi` had no `uart5` node or pinctrl state
  for `0x994000`, the elish DTS had no Airoha power/enable or PMIC clock
  node, and no userspace service read NMEA or fed GeoClue. LineageOS `elish`
  vendor files identify an Airoha AG3335 on `ttyHS1`; downstream DTS enables
  `&qupv3_se5_4uart`, and downstream `airoha_gps_driver.c` uses GPIO46
  (`gps-ldo`) and GPIO158 (enable) through `/dev/airoha_gps`.
- Fix: patches `0026-gnss-airoha-gps-power.patch` (mainline-style power
  driver in `drivers/misc/airoha_gps.c` + DT binding) and
  `0027-elish-airoha-gps-dts.patch` (`uart5`/`qup_uart5_default`,
  `serial1 = &uart5`, `airoha-gps` node, PM8150 GPIO3 `gps_clk_default`),
  fragment `96-gps-airoha.config`, local package `elish-airoha-gnss`
  (1.0.0-2: daemon/probe/no-write/provision/ensure-firmware, packaged AG3335
  firmware fetched from the pinned public vendor mirror with SHA-256 checks,
  GeoClue `[network-nmea]` drop-in, install-time service enable and
  `ExecStartPre` automatic BROM provisioning; 921600-baud PAIR382/PAIR002
  initialization, systemd unit and sleep hook), rootfs/CI package lists,
  tests and docs/gps.md.
- Verification: `tests/test-gps-airoha.sh` passes (daemon wake/power-on
  handshake, standard-NMEA forwarding and proprietary-line drop, timeout
  preview, probe, no-write BROM/DA handshake and 18-byte flash report,
  `--provision` protocol/4 KiB padding/checksums, provision refusal without
  confirmation); checkpatch 28/28 baseline (0 new), dt-binding check,
  dtbs_check 80/80 (0 new/0 stale), 28 config requirements, all 27 patches
  apply at `--fuzz=0` on a fresh 7.3.8 extraction (patchset
  `62f0dfeae0259e12baa9e4ebef9463b146f63a846d016fa65d660abfc3f456a3`), and
  14-package local cache provenance passes. Device: 7.3.8-16 booted
  `ttyHS1`/GPIO12–15 but lacked `/dev/airoha_gps` (B-219); 7.3.8-17 booted
  with the driver bound (B-219 verified). `--no-write` proved the BROM/DA
  path and reported `manufacturer=00ef device=0060/0016 mount=00000000
  base=08000000 size=00400000`; with explicit user approval
  `--provision --format --confirm-write` wrote partition table, bootloader,
  firmware and config. Bootloader logs and `$PAIR021,AG3335M_V1.3.0...`
  appeared at 921600, then NMEA stayed silent until the missing PM8150 GPIO3
  clock state was supplied live (B-220). With that clock, `$PAIR382,1*2E`
  + `$PAIR002*38` produced a clean `$GNGGA`/`$GNRMC`/... no-fix stream on
  `/run/elish-airoha-gnss/nmea.sock` while the service stayed active.
  Package `elish-airoha-gnss 1.0.0-2` was then installed on the device with
  `/usr/lib/firmware/airoha/*`, `/etc/geoclue/conf.d/50-airoha-gps.conf` and
  the unit's `ExecStartPre=... --ensure-firmware`; restarting the service
  logged `GNSS firmware already running; no flash write needed`, then
  `NMEA stream started ($GNGG)` and the socket returned `$GNGGA` again. Host
  tests cover both the no-write fast path and BROM auto-provisioning via
  `serve_brom_provision`.
  `linux-elish` 7.3.8-18 with permanent `gps_clk_default` then passed the
  post-reboot check (2026-12-21): PM8150 `gpio3` reads back
  `out low func1 vin-0 no pull` automatically; the enabled service is active
  from boot at 921600 and serves `$GNGGA`/`$GNRMC`/... on the NMEA socket;
  stop removes the socket and drives GPIO46/158 low, start restores them and
  the stream; standalone `--probe` reports NMEA at 921600 and exits 0;
  `bluetooth`/`hci0`, NetworkManager and GDM stay active with zero failed
  units; with GNOME Location Services temporarily enabled, GeoClue logged a
  client connection to the socket (the default setting is off and was
  restored after the test). B-220 records the clock root cause.

### B-219 — Airoha GPS driver not linked when placed under drivers/gnss

**Status:** fixed — device-verified on 7.3.8-17 (2026-12-21).

- Symptom: after installing 7.3.8-16 and rebooting, `/dev/ttyHS1` existed and
  the DTB contained `airoha-gps`, but `/dev/airoha_gps` did not, no
  `airoha_gps` driver was registered, and the platform device stayed
  unbound.
- Root cause: patch 0026 placed `airoha_gps.o` under `drivers/gnss` while
  `drivers/Makefile` descends into `drivers/gnss/` only for
  `obj-$(CONFIG_GNSS)`; elish keeps `CONFIG_GNSS=m`, so the
  `CONFIG_AIROHA_GPS=y` object was never built or linked even though
  `/proc/config.gz` reported it enabled.
- Fix: move the driver and its Kconfig/Makefile wiring to `drivers/misc`
  (always descended), update the build-kernel guard and bump
  `linux-elish` to 7.3.8-17.
- Verification: patch 0026 applies at `--fuzz=0` and builds under
  `drivers/misc`. On the 7.3.8-17 boot (2026-12-21): `/dev/airoha_gps`
  exists (`crw------- 1 root root 10,263`),
  `/sys/bus/platform/devices/airoha-gps/driver -> airoha_gps`, dmesg logs
  `airoha_gps airoha-gps: Airoha AG3335 GPS power controller ready`;
  `/dev/ttyHS1` is the GNSS UART; `998000.serial` registers `ttyHS0` for the
  serdev Bluetooth path, `hci0` is present and `bluetooth` is active.

### B-220 — GNSS firmware silent after bootloader jump without PM8150 GPIO3 clock

**Status:** fixed — device-verified on 7.3.8-18 (2026-12-21); live-clock
workaround had been verified on 7.3.8-17 the same day.

- Symptom: after GNSS flash provisioning, the bootloader ran at 921600 and
  logged `Jump to addr 0x8013000`, but `gnss_demo.bin` produced no NMEA and
  ignored UART commands; the chip was silent.
- Root cause: downstream `elish-sm8250.dtsi` gives its `bcm4775` node
  `pinctrl-0 = <&gps_clk_default>`; that state configures PM8150 GPIO3 as
  `function = "func1"`, `output-low`, `bias-disable`, `power-source = <0>`
  to supply the GNSS clock. Mainline elish DTS did not configure PM8150
  GPIO3, leaving it `normal/input/low`; the GNSS firmware did not start its
  DSP/RF/core and stayed silent.
- Fix: patch 0027 adds `gps_clk_default: gps-clk-default-state` under
  `&pm8150_gpios` and `pinctrl-names = "default";` /
  `pinctrl-0 = <&gps_clk_default>;` on the `airoha-gps` node; the driver core
  applies it at probe. `elish-airoha-gnss` now opens 921600 baud and sends
  `$PAIR382,1*2E` (sleep-lock wake) followed by `$PAIR002*38` (GNSS
  subsystem power-on).
- Verification: with PM8150 GPIO3 set live to `func1` + output-low on
  7.3.8-17, the GNSS firmware immediately emitted its boot banner
  (`$PAIR021,AG3335M_V1.3.0.tms_1_20210628,...`); after `$PAIR382` ack
  (`$PAIR001,382,0`) and `$PAIR002` completion (`$PAIR001,002,0`), standard
  NMEA (`$GNGGA`, `$GNRMC`, `$GNGLL`, `$GNGSA`, `$GSV`, `$GNVTG`, `$GNZDA`)
  streamed once per second and the daemon served clean NMEA on
  `/run/elish-airoha-gnss/nmea.sock` while filtering proprietary
  `$DACFOC_info`/`$PAIR` lines. The new DTB (all four variants) contains
  `gps_clk_default` as `pinctrl-0` phandle. After the 7.3.8-18 reboot,
  `/sys/kernel/debug/gpio` shows PM8150 `gpio3 : out low func1 vin-0 no pull`
  without any helper; `elish-airoha-gnss.service` is enabled/active from boot
  and delivers clean NMEA on `/run/elish-airoha-gnss/nmea.sock`; the
  non-destructive `--probe` exits 0 with NMEA at 921600; GeoClue connects to
  the socket once GNOME Location Services are enabled. See
  `docs/device-verification.md`.

### B-221 — speaker right channel silent after speaker-stack port: amp address parser and TDM slot mismatch (2026-12-21)

**Status:** fixed — host-verified and device-verified on 7.3.8-19 (2026-12-21).

- Symptom: after installing `elish-speaker-dsp` and rebooting into debug mode,
  only the left speaker produced sound; right-channel tones were inaudible
  (mic RMS ~0.006 vs ~0.23 for left); `SP_FRAME_RX_SLOT` (`0x4820`) was
  `00000102` on all i2c1 amps and `00000100` on all i2c3 amps.
- Root cause 1: `sm8250_amp_addr()` parsed `cs35l41.N-004X` by reading only
  `p[1],p[2]` after the last `-`, i.e. `"00"` for every amplifier. All eight
  amps returned address `0x00` and fell back to the DAI-order branch
  (`j < 4` left_slot, `j >= 4` right_slot), grouping by I2C bus instead of
  physical speaker side.
- Root cause 2: default `right_slot=2` conflicted with the configured TDM
  frame: `rx_mask=0x03` enables only TDM slots 0 and 1 in
  `q6tdm_set_tdm_slot()` (`slot_mask = rx_mask & 0xFF`), and the CPU channel
  map writes channel 0 at slot 0 and channel 1 at slot 4; slot 2 carries no
  channel data, so right-group amplifiers selected ASP RX slot 2 and stayed
  silent. On-device A/B tests with module parameters proved
  `left_slot=0 right_slot=1` gives both channels (mic 440 Hz and 1200 Hz peaks
  present) while `right_slot=2` and `right_slot=0` do not; both `bypass on`
  and Audio X `ACTIVE` produced identical slot readbacks and audible output on
  both channels.
- Fix: `configs/kernel/patches/0001-sm8250-per-codec-tdm-slots.patch` now
  derives left/right from `codec_dai->component->name_prefix[1]` (`L` → left,
  otherwise right; same layout as the arch4elish reference), defaults
  `right_slot=1`, and removes `sm8250_amp_addr()`.
  `configs/rootfs/etc/modprobe.d/50-snd-soc-sm8250.conf` sets
  `right_slot=1`. `scripts/build-kernel.sh`, `tests/run.sh`, docs and
  `AGENTS.md` assert the new parser and default.
- Verification (device, 2026-12-21): `linux-elish` / `linux-elish-headers`
  `7.3.8-19` installed over `7.3.8-18` and booted (`Linux 7.3.8 #9 SMP PREEMPT
  Mon Dec 21 12:54:33 CST 2026`); `/boot/vmlinuz-linux-elish` sha256
  `3174a99b…` matches `/usr/lib/modules/7.3.8/vmlinuz`; module parameters
  `left_slot=0 right_slot=1 rx_mask=3 tdm_slots=8 tdm_width=32 tx_mask=0`.
  During stereo playback (`pw-play` 440 Hz left / 1200 Hz right) I2C readback:
  all 8 amps `0x2014=00000001` (GLOBAL_PWR), `0x2018=00003721`,
  `0x2c04=00000670`, `0x6000=0000bf7c`; `0x4820=00000100` on all four
  `L`-prefixed amps (TLH/TLL/BLH/BLL) and `0x4820=00000101` on all four
  `R`-prefixed amps (TRH/TRL/BRH/BRL), independent of which I2C bus an amp
  sits on. Microphone spectral tests (`pw-record`)
  with 440 Hz left / 1200 Hz right / stereo tones showed both peaks with
  Audio X active (440 Hz 0.019, 1200 Hz 0.031) and with DSP bypassed
  (440 Hz 0.025, 1200 Hz 0.041); the filter graph loaded
  `/usr/lib/ladspa/elish-speaker-dsp.so` into PipeWire (`4` mappings) and
  `elish-speaker-dsp-ctl` live SHM/config updates (`set`, `bypass`, `restore`,
  `reset`) and the GTK app launch were exercised. `journalctl -k -b` shows
  0 `Enable(0) failed`, 0 `PUP timed out`, 0 `Wake failed`, and 8 demoted
  `Disable handshake timed out: -110` warnings (no longer fatal errors).
  UCM readback is 8× `Digital PCM Volume=800` and 8× `Analog PCM Volume=20`.
  Also corrected patch `0019`'s `cs35l41-lib.c` hunk so the INT_BOOST disable
  timeout is demoted to a rate-limited warning as intended (the earlier hunk
  landed in the SHD_BOOST branch).

### B-222 — CI chroot setup aborts when drzee rolls systemd past the bootstrap's systemd-sysvcompat pin (2026-12-21)

**Status:** fixed — host-tested and verified in CI (`publish-pacman` and
`build-full-image` both passed the chroot step after the fix).

- Symptom: after pushing the `elish-speaker-dsp` and B-221 commits and
  dispatching `build-full-image`, both `publish-pacman` and
  `build-full-image` (job 2) failed in `Prepare the aarch64 makepkg chroot` /
  `Build locally patched packages`:
  `error: failed to prepare transaction (could not satisfy dependencies)`
  `:: installing systemd (262.3-1) breaks dependency 'systemd=262.2' required
  by systemd-sysvcompat`.
- Root cause: the drzee bootstrap ships `base-3-3` with `systemd-262.2-1`,
  `systemd-libs-262.2-1` and `systemd-sysvcompat-262.2-1`; the fresh rolling
  `core.db` had moved to `systemd-262.3-1`/`systemd-sysvcompat-262.3-1`.
  `scripts/make-aarch64-chroot.sh` runs `pacman -Sy --noconfirm --needed`
  once with the caller's package list, and the workflow lists only `systemd`,
  so pacman tries to upgrade `systemd` while the installed
  `systemd-sysvcompat` still requires `systemd=262.2`. Adding
  `systemd-sysvcompat` to the same transaction resolves it (verified locally
  with `pacman -Sy --print`).
- Fix: `scripts/make-aarch64-chroot.sh` appends `systemd-sysvcompat` whenever
  the requested package list names `systemd`, keeping it in the same
  transaction; `docs/rebuild.md` documents the rule.
- Verification: local chroot dry run
  `sudo bash scripts/chroot-dev.sh .build/aarch64-chroot -- pacman -Sy --print --noconfirm --needed systemd`
  failed with the same message, while adding `systemd-sysvcompat` planned
  `systemd-libs-262.3-1`, `systemd-262.3-1`, `systemd-sysvcompat-262.3-1`;
  the full CI package list dry-runs cleanly. `tests/run.sh` and
  `tests/test-build-parity.sh` re-run after the edit. CI re-run pending.

### B-223 — publish-pacman repository verification still expects 14 packages after adding opt-in elish-speaker-dsp (2026-12-21)

**Status:** fixed — host-tested and CI rerun pending.

- Symptom: on the first successful build of all packages after adding
  `elish-speaker-dsp` to `publish-pacman.yml` (`LOCAL_PKGS`/`ALL_PKGS`), the
  workflow built and signed every package and database successfully, then
  failed in `Verify signed repository tree` with
  `expected 14 packages in .../.build/pacman-repo/aarch64, found 15`.
- Root cause: `.github/workflows/publish-pacman.yml` added
  `elish-speaker-dsp` to `LOCAL_PKGS`, `ALL_PKGS`, path maps, reuse list and
  build/stage lists, but the hardcoded package-count check remained
  `[ "${#repo_pkgs[@]}" -eq 14 ]` (and `tests/test-charge-control.sh` asserted
  the same literal). The signed repository contains 15 packages: the 14
  previously published plus `elish-speaker-dsp`.
- Fix: update the `Verify signed repository tree` check and its error message
  to 15, update `tests/test-charge-control.sh` to assert 15, and update the
  package count/list references in `AGENTS.md`, `docs/pacman-repo.md`,
  `docs/rebuild.md`, `docs/decisions.md` and the `publish-pacman.yml` header
  comment to include `elish-speaker-dsp` / fifteen packages.
- Verification (host, 2026-12-21): `bash tests/test-charge-control.sh`,
  `bash tests/test-speaker-dsp.sh` and `TMPDIR=/tmp bash tests/run.sh` pass;
  `bash scripts/audit-hygiene.sh` reports 0 failures. CI rerun pending.

### B-224 — Full camera stack: CN3927E AF, GPU SoftISP + EEPROM LSC, v4l2loopback WeChat bridge, and 13MP/8MP elish-camera app (2026-12-23)

**Status:** fixed — device-verified on CSOT (`<device-ip>`, `linux-elish 7.3.8-25`, GNOME 51.2) and host-tested.

- Symptom: upstream `libcamera` lacked OV13B10/OV8856 helpers, lens control,
  color calibration and anti-shake AF; rear VCM `CN3927E` and `bl24sa64` EEPROM
  were unwired in DT; third-party V4L2-only apps (Flatpak WeChat) could not open
  the cameras; and GNOME Snapshot capped capture below full 13 MP / 8 MP with no
  manual focus or flash control.
- Root cause & fix:
  1. **Kernel (`0031`–`0032`, `linux-elish 7.3.8-25`)**: added `chipnext,cn3927e`
     support to `dw9768` (stock SAC4 init, `default_pos=253`,
     `pm_runtime_get_if_in_use()` guard), wired `rear_lens` (`20-000c`) and
     read-only `rear_eeprom` (`20-0051`) in DT, and bundled prebuilt
     `v4l2loopback 0.15.4` (`updates/v4l2loopback.ko.zst`, `V4L2LOOPBACK-MODULE`)
     via `scripts/build-kernel.sh` and `packages/local/linux-elish/PKGBUILD`.
  2. **libcamera (`0.7.2-8`, patches `0001`–`0005`)**: OV13B10/OV8856 helpers
     and properties, lazy `CameraLens::open()/close()` (keeping `vreg_l4p` off
     when idle), valid-pixel AWB smoothing, 5×5 Malvar-He-Cutler GPU demosaic
     with 1:1 center crop, slew-limited (`kMaxStepPerFrame=48`) silent
     Contrast-AF bounded to factory EEPROM (`[180, 760]`), anti-shake lock
     cooldown (12 stats frames) and FoM jitter gating (`0.14`), piecewise sRGB
     OETF, soft highlight shoulder above 0.85, low-light chroma denoise, and
     runtime rear EEPROM 17×13 LSC texture on `GL_TEXTURE2` (udev
     `82-elish-camera-hw.rules` grants `video` read on `20-0051/eeprom` and
     write on `white:flash`).
  3. **WeChat/V4L2 bridge (`elish-camera-bridge 1.0.0-2`)**: `modules-load.d` +
     `modprobe.d` create `/dev/video20` (Front) and `/dev/video21` (Rear) with
     `exclusive_caps=1,1`; WirePlumber rule `62-elish-v4l2loopback-hide.conf`
     hides them from GNOME Snapshot. The daemon writes one neutral black YUYV
     frame on startup so `exclusive_caps=1` advertises `VIDEO_CAPTURE`
     (`0x85200001`) while keeping sensors powered off, matches PipeWire nodes
     via `node.nick`/`api.libcamera.location` (not `node.name`), and streams
     on-demand via `inotify` + Mutter rotation tracking.
  4. **Standalone camera app (`elish-camera 1.0.0-2`)**: native C++
     `elish-camera-engine` + GTK4/Libadwaita bilingual UI (`1920×1080` shm
     viewfinder, `4200×3120` 13 MP rear / `3272×2464` 8 MP front still capture
     with 3-frame Lucky-Frame sharpness selection, EXIF APP1 writer, tap/MF
     focus, PM8150L flash/torch). `SIGTERM` and `do_shutdown()` explicitly call
     `shutdown_engine()` so no engine process is orphaned after exit.
- Verification (device, 2026-12-23, `<device-ip>`):
  - `libcamera 0.7.2-8`: `Loaded 17x13 EEPROM LSC table` (`R/G/B=2.494/2.306/2.180`);
    Adreno `FD650` **9.28 ms/frame** at 1080p (**27.8 ms/frame** at 13 MP);
    `max_step=48`, 30.0 fps steady on both cameras; zero GL errors.
  - `v4l2loopback` + `elish-camera-bridge 1.0.0-2`: `state=capture`,
    `0x85200001` on `/dev/video20` and `/dev/video21`; WirePlumber lists only
    the 2 real libcamera sources; `gst-launch-1.0 v4l2src` captured 15 frames
    on both nodes (front 1.07 s / rear 1.00 s, 63 frames bridged) and auto-stopped
    returning `vreg_l4p` to `disabled`; Flatpak `com.tencent.WeChat` sandbox
    saw `0x85200001` on both nodes.
  - `elish-camera 1.0.0-2`: `--oneshot` rear `4200×3120` (4.3 MB JPEG) and front
    `3272×2464` (1.8 MB JPEG) passed `exiv2` EXIF validation; flash `10 -> 0`
    as `elish`; 6 s Wayland GUI `SIGTERM` test exited cleanly with no orphan
    `elish-camera-engine`, `vreg_l4p` `disabled (users=0)`, `flash=0`.
- Verification (host, 2026-12-23): `bash tests/test-camera-stack.sh` (24/24),
  `bash tests/run.sh` and `bash scripts/audit-hygiene.sh` passed.

### B-225 — Active idle power draw and wakeups: GNSS `cx` pin, 120 Hz/CABC-off, SLPI 34 Hz, offline dual-gauge polling, PCIe ASPM (2026-12-23)

- Symptom: Live power profiling on `linux-elish 7.3.8-25` (discharging,
  `bl=628/2047`, `cap=73%`) measured **1.61 W** active idle
  (`4.078 V × 381–406 mA`, `Iavg 393–397 mA`) with continuous wakeups:
  `msm_mdss=120.1/s`, `ipcc_0=33.7/s`, `glink-smem=33.3/s`, `smp2p-slpi=10.2/s`,
  `980000.i2c=13.8/s`, `a94000.i2c=13.8/s`, `cx` domain pinned at
  `on (performance=48)` solely by `994000.serial`, `cabc_mode=off`, single
  `120 Hz` panel mode, `pcie_aspm=[default]`, and `qcom_stats/{aosd,cxsd,ddr}=0`.
- Root causes and fixes (`linux-elish 7.3.8-26`, 34 patches `0001`–`0034`):
  1. **GNSS always powered / pinning `cx` (`elish-airoha-gnss 1.0.0-3`)**:
     daemon opened `/dev/ttyHS1` (`994000.serial`) and powered AG3335 at boot
     even with 0 clients. Added `--idle-timeout 30` on-demand mode: starts in
     standby (`/dev/ttyHS1` closed, powered off, `cx` released), wakes on Unix
     socket client connect, and powers off 30 s after the last client leaves.
  2. **120 Hz-only display & CABC off (patch `0033` + `elish-display-color 1.0.0-4`)**:
     added stock Xiaomi k81 VFP-extended `60 Hz` mode (`vtotal=5516`, pixel
     clock unchanged) alongside preferred `120 Hz` for both CSOT and BOE.
     Initial `7.3.8-26` testing dropped touch at `60 Hz` (with 30× `Unknown pen
     format id!` errors on revert to `120 Hz`) because NT36523 is a TDDI IC and
     `nt36523_prepare()` did not send Xiaomi's stock refresh-rate sync command
     (`Page 0x2A reg 0x23`: `0x0c`=60 Hz, `0x0d`=120 Hz from
     `dsi-panel-k81-{35-02-0b,42-02-0a}-video.dtsi`). Updated `0033` (packaged
     as **`linux-elish 7.3.8-27`**) to save `pinfo->connector` in
     `nt36523_get_modes()` and emit `Page 0x2A reg 0x23` in `nt36523_prepare()`
     before returning to `nt36523_ts` `panel_prepared`;
     `82-elish-panel-cabc.rules` now defaults `ATTR{cabc_mode}="ui"` at boot,
     and `elish-display-color` persists `CABC=` alongside `MODE=` and restores
     it on `apply`.
  3. **`elish-autorotate` broken DPMS & 34 Hz SLPI stream (`libssc 0.4.4-5`)**:
     `elish-autorotate` hardcoded `/sys/class/drm/card0-DSI-1/dpms` (actual
     node is `card1-DSI-1`), kept `ssccli` running while `orientation-lock=true`,
     and had no batching. Fixed dynamic `card*-DSI-1/dpms` globbing, stopped
     `ssccli` on screen-off or lock (waking immediately on unlock), and added
     `SscBatchSpec` + `SSC_NO_WAKEUP` support (`0002-ssc-batch-period-and-non-wakeup.patch`)
     defaulting to `SSC_BATCH_PERIOD_US=333000`, `SSC_NO_WAKEUP=1`.
  4. **Offline dual-`bq27z561` 1 Hz polling (patch `0034`)**: `ftrace` showed
     `sc8551_cp_manager`'s `reg_work` polling 4 gauge properties across both
     I2C buses every second while unplugged (~27.6 IRQs/s). Added
     `power_supply` notifier wakeup + 30 s offline backoff (`SC8551_CPM_IDLE_MS`)
     and skipped gauge reads completely when offline with no active hold/fault;
     debugfs `charge_limit`/`charge_paused` writers wake `reg_work` immediately.
  5. **PCIe ASPM & `usb_1` runtime PM test**: added
     `configs/rootfs/usr/lib/tmpfiles.d/elish-pcie-aspm.conf`
     (`powersupersave`, verified clean across boot and `rtcwake`).
     **`usb_2` (`a8f8800.usb`/`a800000.usb`, Pogo keyboard) was intentionally
     left untouched** (no keyboard available for testing). An experimental
     `usb_1` (`a6f8800.usb`/`a600000.usb`) runtime PM udev rule was tested and
     **reverted**: `dwc3-qcom-legacy` logged `port-1 HS-PHY not in L2`, kept
     `usb30_prim_gdsc` on, and failed resume with `dwc3 a600000.usb: PM: failed
     to resume: error -16`.
- Verification (device, 2026-12-23, `<device-ip>`, `7.3.8-26`, Debug Mode, `bl=628/2047`):
  - **Active idle power (`bl=628`)**: `120 Hz + CABC=off` **1.61 W** →
    `120 Hz + CABC=ui + lock` **1.50 W** (`4.049 V × 365–376 mA`, `Iavg 377–378 mA`,
    −110 mW / −6.8%) → `60 Hz + CABC=ui + lock` **1.19–1.39 W**
    (`4.052 V × 294–343 mA`, −350 mW / −21.7%; zero DSI/DPU/underrun errors).
  - **60 Hz touch acceptance (`7.3.8-27`, 2026-12-23)**: after rebuilding
    initramfs with the updated `panel-novatek-nt36523.ko`, `dmesg` logged
    `nt36523: refresh 120 Hz -> Page 0x2A reg 0x23=0x0d` on boot,
    `60 Hz -> 0x0c` before `nvt_ts_resume`, and `120 Hz -> 0x0d` on revert
    with **0** `Unknown pen format id!` errors; user confirmed touch works at
    60 Hz and accepted it.
  - **GNSS**: boot standby has `/dev/ttyHS1` closed and `cx` **`off-0`** (was
    `on perf=48`); socket connect woke receiver in **0.9 s** and streamed valid
    `$GNGGA`/`$GNGLL`/`$GNGSA`; 30 s after disconnect it powered off, closed
    `/dev/ttyHS1`, and `cx` returned to `off-0`.
  - **SLPI / autorotate**: unlocked screen-on `ipcc_0` **33.7 → 3.8–4.2 /s**
    (−88%), `glink-smem` **33.3 → 3.8–4.2 /s** (−88%), `smp2p-slpi`
    **10.2 → 0.0 /s** (−100%); `orientation-lock=true` stops `ssccli`
    immediately (0 processes, 0.0/s SLPI IRQs) and `false` restarts it.
  - **Dual-I2C**: `ftrace` confirmed `kworker` (`sc8551_cp_manager`) dropped
    from 16 writes/2 s to **0 writes** (only periodic `upowerd` ~30 s bursts
    remain, averaging 0.0–3.0/s).
  - **Suspend/resume (`rtcwake -m mem -s 15`)**: after reverting `usb_1`
    runtime PM, `dwc3` error `-16` is gone and `suspend_stats/success=2 fail=0`
    with clean Wi-Fi/display/`cabc_mode=ui`/`cx off-0` recovery. Note: in Debug
    Mode (`console=ttyGS0`), both `rtcwake` tests exited after ~2.1 s with
    `qcom_stats/{aosd,cxsd,ddr}=0` and a pre-existing SLPI `frpc_dsp` crash on
    resume (auto-recovered in ~0.20 s) reproduced identically even with
    `orientation-lock=true` (`ssccli` stopped), confirming it is unrelated to
    `SSC_NO_WAKEUP=1`.
- Verification (host, 2026-12-23): `tests/test-gps-airoha.sh` (all passed),
  `tests/test-autorotate-toggle.sh` (30/30), `tests/test-display-color.sh`
  (101/101), `tests/run.sh` (9 step(s), 0 failed), and
  `scripts/audit-hygiene.sh` (0 failures).

### B-226 — Linux reboot turns into poweroff or black-screen hang via PSCI reset; hardware watchdog reset for OS switching (2026-12-29)

- Symptom: on CSOT with `linux-elish 7.3.8-27` (booted from slot `_b` into GNOME
  Wayland), `systemctl reboot` completed userspace shutdown (`last -x` recorded
  `shutdown` entries with no following `reboot` boot) and the tablet stayed off
  until the operator pressed the physical power key. Switching slots with
  `qbootctl -s` worked, but a plain reboot did not bring up the selected slot
  without a cold power-on. One bootloader `fastboot reboot` also dropped to
  power-off on the same unit.
- Root cause: normal `reboot` on this mainline device falls through to PSCI
  `SYSTEM_RESET` via the stock TrustZone. The `qcom-wdt` driver only services
  non-panic restarts when `bite_on_panic` is set; `match_data_kpss`
  (`qcom,apss-wdt-sm8250` / `qcom,kpss-wdt`) leaves it false, and
  `qcom_wdt_restart()` returns immediately for non-panic calls
  (`drivers/watchdog/qcom-wdt.c`). The `msm-restart` (`CONFIG_POWER_RESET_MSM`)
  driver is built in but binds no device on this DT, leaving PSCI reset to
  power off or hang at a black screen on warm reboot rather than completing a
  clean warm boot into the newly selected A/B slot.
- Fix: add `elish-os-switch` (CLI), `elish-os-switch-app` (GTK4/Libadwaita UI and
  `org.elish.OsSwitcher.desktop`), and `elish-wdt-reset` under
  `configs/rootfs/usr/local/bin` plus `/usr/share/applications`.
  `elish-os-switch` switches active slot only through `qbootctl` (never writing
  `boot_*`, `dtbo_*` or userdata), checks that the target slot is bootable,
  latches slot 1 successful when leaving Linux, and requires an exact active-slot
  readback before scheduling any restart. Its default `--method watchdog`
  schedules `elish-wdt-reset` in a transient systemd unit after `sleep 3`,
  `sync` and a best-effort root read-only remount; `elish-wdt-reset` triggers a
  `qcom,kpss-wdt` MMIO sequence (`WDT_EN=0`, `WDT_RST=1`, scaled BARK/BITE ticks,
  `WDT_EN=1`) via `/dev/mem` so the hardware watchdog bites in ~0.13 s without
  PSCI. `--method systemd` keeps `systemctl reboot` selectable. No ABL/U-Boot or
  ESP layout changes are required.
- Verification:
  - Host (aarch64 Linux, `2026-12-29`): `tests/test-os-switch.sh` 35/35 checks
    passed (mock `QBOOTCTL`/`SYSTEMD_RUN`; 0755/0644 modes, `py_compile` and
    `--help` smoke tests, `status --json` parsing tolerating real `qbootctl`
    stderr `slot_suffix` warnings, `--dry-run`/`--no-reboot` never scheduling
    reset, unbootable target refused with rc=3, active-slot readback mismatch
    refusing reset with rc=4, `elish-wdt-reset --dry-run` plan). Added to
    `tests/run.sh` static `py_compile` and host sub-test list without changing
    the documented 9-step count.
  - Device (CSOT, `linux-elish 7.3.8-27`, MIUI `V12.5.7.0.RKYCNXM` on slot `_a`,
    2026-12-29):
    - `qbootctl -s 0` + `qcom,kpss-wdt` MMIO hardware reset from Linux `_b`
      booted MIUI on `_a` without any physical power-button press (operator
      confirmed MIUI home screen on the tablet).
    - Installed `/usr/local/bin/elish-os-switch android` from Linux returned
      `Active slot verified` and scheduled `elish-os-switch-reboot.service`;
      MIUI returned on USB ADB in **48.9 s** with `ro.boot.slot_suffix=_a` and
      `ro.build.version.incremental=V12.5.7.0.RKYCNXM`.
    - Reverse path `_a` to `_b` via `fastboot set_active b` + `fastboot reboot`
      returned Linux SSH in **23.7 s**; on a later run one `fastboot reboot`
      dropped to power-off (consistent with PSCI/ABL warm-reset behaviour).
      Full Android-to-Linux companion trigger using the same GPT-only slot
      switch is implemented and pending end-to-end retest.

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
