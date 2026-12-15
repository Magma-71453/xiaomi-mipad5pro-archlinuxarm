# Display and HDR

The panel receives 8 bit per channel (8+2 FRC, perceived as 10 bit), the DPU has a
1024-entry `GAMMA_LUT` and a CTM, and GNOME already uses an XR30 10-bit
framebuffer. What was missing was software: the DSI connector exposed neither a
colorspace property nor HDR metadata, so Mutter could never offer BT.2100. The
kernel patches add both, and the system-level colour mode is switchable on the
device.

| Capability | State |
|---|---|
| HDR10 playback | mpv `gpu-next` + libplacebo tone-map to SDR at the renderer; acceptable quality |
| System-level BT.2100 | implemented: `[default, sdr-native, bt2100]` both ways, KMS `Colorspace=9` |
| PQ → panel curve | implemented, uncalibrated; off by default, debug knob `msm.hdr_curve` |
| Dolby Vision output | impossible: mainline has no DV display path; the ceiling is post-decode tone mapping |
| Panel calibration | not done: no peak-luminance/EOTF/primary measurements, 400 nit is a conservative assumption |

## Usage

```sh
elish-hdr status   # current and available colour modes
elish-hdr on       # switch to BT.2100 (HDR sources, HDR games)
elish-hdr off      # back to SDR default (normal desktop)
```

GNOME settings has no colour-mode UI; the script wraps `gdctl set -L -M DSI-1
--primary --color-mode …`. Source of truth:
`configs/rootfs/usr/local/bin/elish-hdr`.

## Tone-map runtime knob

The PQ to panel curve lives behind the `hdr_curve` module parameter
(`/sys/module/msm/parameters/hdr_curve`). It is a debug knob, not a stable
interface, and it is off by default, so an SDR desktop never enters the path.

| hdr_curve | effect |
|---|---|
| 0 | off (default) |
| 1 | PQ to SDR at 100 nit |
| 2 | PQ to SDR at 203 nit |
| 3 | inverted (diagnostic) |

```sh
cat /sys/module/msm/parameters/hdr_curve
echo 1 | sudo tee /sys/module/msm/parameters/hdr_curve
```

A BT.2100 connector state selects the mapping; the DPU reprograms PCC and the
1024-entry GC LUT only when the colour-management state, a modeset, or the
HDR/curve state actually changes. Plane and cursor commits no longer re-enter
that path. Device verification found that the helper read
`crtc_state->state`, which is NULL after `drm_atomic_helper_swap_state()`,
so the mapping had never been programmed (B-200); patch 0006 now uses the
atomic commit passed to `atomic_begin`. Device retest on 7.3.8 then found two
more holes (B-201): the DPU reserved DSPP blocks only when a CTM or gamma LUT
was requested (leaving `mixer[i].hw_dspp` NULL), and the helper only inspected
connectors in the current commit (a plane-only commit carries none, so the
first window update disabled the tone map). Patch 0006 now reserves the
LM-paired DSPP blocks unconditionally and reads the current connector states.
Verified on the device: `elish-hdr on` programs PCC/GC once (2 mixers,
non-NULL cfg/LUT), plane/window commits cause 0 further programming calls, and
`elish-hdr off` disables PCC/GC (NULL cfg/LUT).

Dolby Vision: play directly with mpv; decoding and RPU reshaping are done by
libplacebo.

```sh
mpv 'Dolby Vision source.mkv'
mpv --vf=format=dolbyvision=no 'a.mkv'    # comparison: RPU reshaping off
```

Profile 5 has no reliable HDR10 fallback and needs the RPU; profile 7 usually has
an HDR10 base layer. With `elish-hdr on`, DV content is output in HDR10 form.

## Known trade-offs

**Mutter 51.2's bt2100 mode has no real HDR effect, only side effects.** Screenshots
are pixel-identical to the source (Mutter does not encode SDR content as PQ) while
the backlight is forced to maximum 2047/2047 — the washed-out look is the
backlight, not a colour transform.

The default therefore stays `default`. The kernel curve is built for a 100 nit
reference white (100 nit PQ output lands at about 94% white, above that an
exponential shoulder compresses to 1.0); normalising to a 400 nit peak would leave
SDR white at 54% grey and the whole screen dark.

- In bt2100 mode an SDR desktop is dim (SDR white is a quarter of peak). That is
  normal HDR behaviour but wrong for daily use.
- 400 nit is a conservative estimate; real peak, EOTF and primaries need a
  colorimeter before replacing the LUT or matrix.
- Lowering the refresh rate is not required: 10-bit at 90 Hz costs about 6.25%
  less bandwidth than 8-bit at 120 Hz. DSC is configurable upstream, but elish
  does not set `dsi->dsc`, and panel decompression would have to be proven first.

## Implementation

| Step | Location |
|---|---|
| Connector publishes HDR capabilities | `configs/kernel/patches/0005-drm-msm-dsi-publish-hdr-capabilities.patch` |
| PQ → panel mapping | `configs/kernel/patches/0006-drm-msm-dpu-tone-map-pq-for-bt2020.patch` |
| User entry point | `configs/rootfs/usr/local/bin/elish-hdr` |

Patch essentials: synthesise a 256-byte EDID (native timing 1600×2560@120 plus a
CTA extension advertising ST2084/type 1 and BT2020RGB), attach
`HDR_OUTPUT_METADATA` and `Colorspace` (`Default`/`BT2020_RGB`), and let the DPU
program DSPP GC (1024-entry PQ→sRGB) and PCC (BT.2020→BT.709) automatically when
the connector is in BT2020 and the user has no custom LUT.

Two traps that cost time: the EDID Colorimetry block is rejected as empty by
libdisplay-info when it carries a one-byte payload (it must be two), and creating
the Colorspace property is not enough — it must be attached with
`drm_connector_attach_colorspace_property()`, otherwise Mutter cannot see it.
Mutter matches properties by name, so order does not matter.

## Verification

```sh
modetest -M msm -c | grep -E 'Colorspace|HDR_OUTPUT_METADATA'
gdctl show --verbose | grep -i color          # expect bt2100 present
elish-hdr on && modetest -M msm -c            # Colorspace value: 9
mpv -v /tmp/hdr10.mp4 2>&1 | grep 'wayland\] transfer'   # expect gamma2.2 / bt.709
```

Device result: `di-edid-decode` reports EDID conformity PASS with all three
capabilities, colour-mode switching keeps output alive, no DPU/atomic errors and
no failed units.

## Do not

Fake EDID/HDR metadata, force 10-bit, invent refresh-rate options, or treat
`DXVK_HDR=1` as a display solution. Capabilities must be verified in order: active
framebuffer, link configuration, instrument reading.
