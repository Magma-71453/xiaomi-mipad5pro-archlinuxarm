# Audio

The tablet's speaker and microphone contracts are the kernel patch series,
UCM2 and the local PipeWire/WirePlumber packages; generic desktop settings
must not override them. The arch4elish speaker stack (kernel fixes,
LADSPA compressor/limiter and quadratic volume mapping) was ported on
2026-12-20; **device audio retest is pending** (see the checklist below).
Earlier device passes (B-034/B-036/B-059/B-131/B-132/B-174/B-176) remain
historical evidence for the older stack.

| Issue | Root cause | Fix | Source of truth |
|---|---|---|---|
| Left channel only (B-034 / B-159 / B-168 / B-221) | RX selector is not a slot index; the fix once sat in the unexecuted PRIMARY branch. B-221: `sm8250_amp_addr()` read `00` from `cs35l41.N-004X` so every amp fell back to DAI order (`j<4` = i2c3 slot 0, `j>=4` = i2c1 slot 2/1), and `right_slot=2` selected a TDM slot outside `rx_mask=0x03` (slots 0/1), muting the right group | loop inside `TERTIARY_TDM_RX_0`; speaker side from DT `sound-name-prefix` (`L`→left_slot=0, else right_slot=1); 8 slots × 32 bit, `rx_mask=0x03` | `configs/kernel/patches/0001-sm8250-per-codec-tdm-slots.patch`; `configs/rootfs/etc/modprobe.d/50-snd-soc-sm8250.conf` |
| Volume too low (B-036) | amplifier gain initialised too low and reset when a stream started | `Analog=20` (+20.5 dB ceiling) carries loudness, DSP preload + DRE | `configs/rootfs/usr/share/alsa/ucm2/Xiaomi/elish/HiFi.conf` |
| CS35L41 `Enable(0) failed: -110`, missing `PUP_DONE` | `0001` already fixes the component sysclk/PLL root cause (B-176); a `PDN_DONE` timeout is still treated as fatal and the reference drop-GLOBAL_EN retry is forbidden | log PUP-timeout registers (`0017`); tolerate `PDN_DONE` timeout on elish (`0019`) | `0017-cs35l41-pup-timeout-diag.patch`, `0019-cs35l41-ignore-pdn-done-timeout.patch` |
| CS35L41 `Wake failed, re-enter hibernate: -42` | runtime hibernate wake handshake is unreliable on elish | default `no_hibernate=true` (runtime param restores upstream behaviour) (`0018`) | `0018-cs35l41-disable-runtime-hibernate.patch` |
| Low/distorted speaker PCM on S24/S32 | FE/BE bitwidth mismatch and QDSP ASM expects the high 24 bits of a 32-bit word | derive ASP width from `params_physical_width`; expose `S32_LE` FE and map it to `S24_LE` BE (`0020`, `0021`) | `0020-sm8250-cs35l41-fix-fe-be-bitwidth.patch`, `0021-sm8250-q6asm-expose-s32le-for-msb24.patch` |
| Hiss/clipping at high volume (historical B-174) | old `Digital=865` (+6 dB) left no headroom for the software slider and peaks | fixed UCM `Digital=800` (−2.125 dB) / `Analog=20`, with stereo-linked compressor/limiter and quadratic slider curve | `HiFi.conf`; `elish-speaker-compressor`; `pipewire-pulse`, `wireplumber`, `libpulse` local rebuilds |
| Recording all zeros (B-131) | ADC1/ADC4 never powered, shared front-end conflict | ADC switches + independent MultiMedia2, PCM device 1 | `HiFi.conf`; `0002-sm8250-xiaomi-elish-wcd938x-capture.patch` |
| Microphone noise floor (B-132) | default sample format does not suit this capture device | force S16LE for the mic source only | `etc/wireplumber/wireplumber.conf.d/61-elish-mic-format.conf` |
| Regression after rebuild (B-059) | repository/device drift | UCM, modprobe and kernel fixes are all assembled from the repository | `etc/modprobe.d/50-snd-soc-sm8250.conf` |

All eight CS35L41 amps (TLH/TLL/TRH/TRL/BLH/BLL/BRH/BRL) use the same
UCM values: `Digital PCM Volume = 800`, `Analog PCM Volume = 20`, `DSP1
Preload Switch = 1`, `DRE Switch = 1`, `PCM Source = DSP`. The K81
calibration firmware and B-036 protection stay enabled. Do not bypass the
protection path and do not raise the fixed UCM gain "to be safe".

## The kernel patch series

`scripts/build-kernel.sh` applies `0001`–`0027` in filename order with
`-p1 --fuzz=0` to a fresh 7.3.8 extraction (current patchset digest
`69dba24b8293b29d0f021543f43bc6a9d2daf7b430f3584f867d724814f1aa11`).
`0003`/`0004`/`0008`–`0011` cover camera, `0005`–`0007` display/HDR,
`0012`–`0016` fastrpc/charging, `0017`–`0021` the speaker fixes below, and
`0022`–`0025` fingerprint support (see [fingerprint.md](fingerprint.md)); `0026`–`0027` add Airoha GPS power/UART DT support (see [gps.md](gps.md)).

| Patch | Purpose |
|---|---|
| `0001-sm8250-per-codec-tdm-slots.patch` | TDM per-codec slots, `right_slot=1` default (left=0, rx_mask=0x03 slots 0/1), speaker side from DT `sound-name-prefix` (`L`/`R`), channel map **and** CS35L41 component sysclk in one `for_each_rtd_codec_dais` loop inside `TERTIARY_TDM_RX_0` |
| `0002-sm8250-xiaomi-elish-wcd938x-capture.patch` | WCD938x analogue capture on an independent MultiMedia2 front-end |
| `0017-cs35l41-pup-timeout-diag.patch` | log `PWR_CTRL1`, `IRQ1_STATUS1`, `PLL_CLK_CTRL` and `SP_FORMAT` if the PUP handshake times out; no retry and no `drop_global_en` (B-176 already fixed the sysclk root cause and forbids that retry) |
| `0018-cs35l41-disable-runtime-hibernate.patch` | skip the broken runtime hibernate wake cycle by default (`no_hibernate` module parameter) |
| `0019-cs35l41-ignore-pdn-done-timeout.patch` | treat the elish `PDN_DONE` timeout as non-fatal during power-down |
| `0020-sm8250-cs35l41-fix-fe-be-bitwidth.patch` | derive ASP physical width from `params_physical_width` so TDM slots are programmed correctly |
| `0021-sm8250-q6asm-expose-s32le-for-msb24.patch` | expose `S32_LE` on the FE and map it to the `S24_LE` BE; the DSP interprets the high 24 bits |

`0001` stays a single loop on purpose: two loops in the same branch is
what allowed the channel map and the sysclk call to drift into
`PRIMARY_TDM_RX_0` (B-159, B-168). `build-kernel.sh` asserts after patching
that the call lives in `TERTIARY_TDM_RX_0`, that exactly one loop exists
there, and that the new speaker/fingerprint structural anchors are present.

## UCM mapping and fixed gain

`conf.d/sm8250/sm8250.conf` is the mandatory mapping for the hardware card
and falls back to `/Xiaomi/elish/HiFi.conf` by card name/driver. Do not add
`conf.virt.d/Pro.conf`: the virtual branch only produces a dummy sink.

The fixed UCM speaker gain was changed from the historical B-174 value
`865` (+6.00 dB) to the arch4elish speaker-stack value:

| Control | Value | Meaning |
|---|---|---|
| ALSA neutral point | `817` | 0.00 dB; chip register `0x6000` reads `0x8004` |
| `Digital PCM Volume` (current UCM) | `800` | −2.125 dB, 17 steps of 0.125 dB below neutral; leaves headroom for the compressor ceiling |
| `Digital PCM Volume` (historical B-174) | `865` | +6.00 dB, register readback `0x8184`; superseded by B-210 |
| `Digital PCM Volume` (maximum) | `913` | +12.00 dB, register readback `0x8304`; never use |
| `Analog PCM Volume` | `20` | +20.5 dB ceiling, unchanged |

The register field is the control value minus 817, shifted left 3 bits;
`865` is an ALSA control value, not `0x361`. Do not mix the two schemes.
The exact `0x6000` readback for 800 is pending the device retest.

Desktop volume is **software** volume: UCM uses bare `PlaybackVolume` /
`PlaybackMixerElem` names without the amp prefix, so `amixer` cannot find
them and the slider never touches the amp digital stage. The local
`pipewire-pulse`, `wireplumber` and `libpulse` rebuilds replace the old
cubic curve with the piecewise mapping:

- 0–25 % of the slider: `gain = 0.5 * p^1.5`
- 25–100 %: `gain = p^2`
- 10 % ≈ −36 dB, 25 % ≈ −24 dB, 50 % = −12 dB, 100 % = 0 dB

The pulse tunnel keeps cubic conversion for standard remote PulseAudio
servers; the local server-side and client-side mappings are quadratic.
Package versions in the local repository: `pipewire-pulse 1:1.6.12-4`,
`wireplumber 0.5.21-3`, `libpulse 17.0+r134+g77d25a1e6-5`. They are published in
the signed `[elish]` repository and pinned in rootfs `IgnorePkg` so an image
without `[elish]` enabled cannot have its volume curve overwritten by an
upstream sysupgrade.

## Speaker compressor / limiter

`elish-speaker-compressor` builds `/usr/lib/ladspa/elish-speaker-compressor.so`
and installs `/etc/wireplumber/wireplumber.conf.d/99-elish-speaker-compressor.conf`.
The filter graph is attached only to the real hardware sink name
`alsa_output.platform-sound.HiFi__Speaker__sink` (not the microphone or
headphone paths). Its fixed parameters from arch4elish are: stereo-linked
compressor threshold −15 dB, ratio 4.0, attack 5 ms, release 150 ms, knee
6 dB, makeup 0 dB; lookahead limiter ceiling −2 dB with 120 ms release at
48 kHz. The plugin does not replace UCM's fixed gain; both act in sequence.

### Opt-in Audio X speaker DSP (`elish-speaker-dsp`)

`packages/local/elish-speaker-dsp` is an **opt-in** package (carries `.opt-in`,
published in the `[elish]` pacman repository for manual installation via
`pacman -S elish-speaker-dsp`). It declares `conflicts` and `provides` on
`elish-speaker-compressor` (without `replaces`, so default rootfs images and
`pacman -Syu` keep `elish-speaker-compressor` untouched).

When installed, `/usr/lib/ladspa/elish-speaker-dsp.so` and
`/etc/wireplumber/wireplumber.conf.d/99-elish-speaker-dsp.conf` attach to
`alsa_output.platform-sound.HiFi__Speaker__sink` only (headphones and Bluetooth
stay untouched) and run:

1. 50 Hz Butterworth sub-bass protection HPF (`bass-extraction-cutoff-frequency=50`)
2. Psychoacoustic Virtual Bass (40–135 Hz → 2nd/3rd harmonics mixed into 70–240 Hz)
3. 4-band Linkwitz-Riley (LR4) crossover + Audio X 20-band speaker optimizer
   (`dax-default.xml` `speaker_landscape`, including 5.8/7.1 kHz resonance notches)
   + per-band dynamic regulator
4. 10-band User GEQ (`31 Hz`–`16 kHz`, `±12 dB`)
5. Always-active stereo-linked safety compressor (`-15 dB`, `4:1`) + 5 ms lookahead
   peak limiter (`-2 dBFS` ceiling), remaining active even when Audio X is bypassed

Live control without restarting PipeWire uses the GTK4/Libadwaita GUI
(`elish-speaker-dsp-app`, desktop entry `Speaker DSP` / `扬声器音效`) or the CLI
`elish-speaker-dsp-ctl` (both share `~/.config/elish-speaker-dsp/config.json`
and lock-free seqlock SHM at `$XDG_RUNTIME_DIR/elish-speaker-dsp.shm`),
verified on host by `tests/test-speaker-dsp.sh` and on the device (Audio X
active and bypassed, both channels audible; see the checklist below).

## Verification

Run inside the `elish` GNOME session; read `aplay -l` first for the card
number. Record to device `/tmp` only.

```sh
aplay -l
arecord -l
wpctl status
systemctl --user status wireplumber pipewire
# fixed UCM gain: expect 8x Digital 800, 8x Analog 20
amixer -c0 controls | grep -E 'Digital PCM Volume|Analog PCM Volume'
# compressor filter and quadratic volume mapping
wpctl inspect @DEFAULT_AUDIO_SINK@ | grep -E 'node.name|filter'
pactl get-sink-volume @DEFAULT_AUDIO_SINK@
pactl set-sink-volume @DEFAULT_AUDIO_SINK@ 25% && pactl get-sink-volume @DEFAULT_AUDIO_SINK@
speaker-test -c 2 -t wav
arecord -f S16_LE -r 48000 -c 2 -d 5 /tmp/elish-mic.wav && aplay /tmp/elish-mic.wav
```

| Check | Criterion | State |
|---|---|---|
| Kernel build | 27 patches apply at fuzz 0; 4 DTBs; 28 config requirements; 2 pre-existing warnings in untouched upstream `qcom_fg.c` (0 in patched files / W=1 gate) | host pass 2026-12-21 for 7.3.8-19 (B-221; patchset `69dba24b8293b29d0f021543f43bc6a9d2daf7b430f3584f867d724814f1aa11`, Image sha256 `3174a99b…`) |
| Live install | packages 7.3.8-19 (`linux-elish`/headers; B-221 right_slot=1/DT prefix fix) + opt-in `elish-speaker-dsp 0.1.0-1` (replaces stock `elish-speaker-compressor 0.1.0-1`); `/boot/vmlinuz-linux-elish` `3174a99b…` and modules synced | installed + rebooted 2026-12-21; Audio X active, DSP filter graph loaded in PipeWire |
| UCM fixed gain | 8 × `Digital=800`, 8 × `Analog=20`, DSP preload/DRE on, source DSP | host test pass; device readback 8×800/8×20 on 2026-12-21 |
| dmesg speaker path | no `Enable(0) failed: -110` and no `Wake failed, re-enter hibernate: -42` at boot/play; PUP/PLL state healthy | device 2026-12-21: 0 `Enable(0) failed`, 0 PUP timeout, 0 Wake failed, 8 demoted non-fatal `Disable handshake timed out` warnings; amps `0x2014=1`, `0x2018=3721`, `0x2c04=670` during playback |
| Compressor / DSP loaded | WirePlumber filter graph attached to `HiFi__Speaker__sink` (LADSPA `elish_speaker_dsp`); no filter on mic | device 2026-12-21: `elish-speaker-dsp` installed instead of stock compressor; `.so` mapped in PipeWire, live SHM/CLI/GUI verified |
| Slider curve | 25 % ≈ −24 dB, 50 % ≈ −12 dB, 100 % = 0 dB; raise to 100 % without old clipping | not re-measured in 7.3.8-19 device pass |
| Playback/record | `speaker-test` audible both channels; mic recording usable | device 2026-12-21: 440 Hz left / 1200 Hz right / stereo mic spectral peaks both present with Audio X active and bypassed; Auto-rotation/OSK etc. unchanged |
| Suspend/resume | audio survives `systemctl suspend` and resume with `no_hibernate=true`; no wake failure | pending device (power draw retest) |

Before touching the driver, confirm which `reg` case the DTS actually uses:
a merged patch is not an executed branch, which is the B-159/B-168 lesson.
With `snd_soc_sm8250=m` a fix only changes the module, so an unchanged
`Image.gz` hash does not prove the change is missing.

## Historical residual log noise (B-175) and its fix

The earlier stack occasionally logged `Enable(0) failed: -110`
(`-ETIMEDOUT` on `PDN_DONE`/`PUP_DONE`) and `Wake failed, re-enter hibernate:
-42` (`-ENOMSG` on the runtime wake handshake) while audio still worked
after the driver's internal retries. Those messages were observed on the
device before this port. Patch `0017` only logs the PUP-timeout registers;
it deliberately does **not** port the reference arch4elish drop-GLOBAL_EN
retry, which B-176 found left every amp powered down and `tests/run.sh`
rejects. Patch `0018` defaults to skipping runtime hibernate and `0019`
tolerates `PDN_DONE` timeout; the previous advice to keep the stock driver
because of idle-power risk is superseded by B-210 and must be rechecked for
power draw during the device retest.

## Acoustic status

All acoustic and volume-curve results are pending a user listening test on
the device. Host verification (kernel build, unit tests, package metadata
and exact binary hashes) is not a substitute for the device retest and
does not claim measured loudness or THD.