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
| PQ → panel curve | implemented with stock 500 cd/m² P3 curve (`hdr_curve=4` default, patch `0030`, `hdr_use_gc` override, `hdr_pcc=0` default) + `0028` PCC transpose fix + fixed EDID (`0005`); live-verified on `7.3.8-23` (GNOME 51.2, `2026-12-23`) |
| Dolby Vision output | impossible: mainline has no DV display path; the ceiling is post-decode tone mapping |
| Panel calibration | stock HyperOS 1 EDID P3 primaries + `500 cd/m²` (`0x6a` = `496.74 cd/m²`) wired; colorimeter measurement not yet done |

## Usage

```sh
elish-hdr status          # current and available colour modes
elish-hdr on [WHITE]      # GNOME: bt2100; Denial: srgb tone-map (default 203 nit)
elish-hdr on-pq [WHITE]   # Denial raw BT.2020 PQ output (debug msm.hdr_curve)
elish-hdr off             # back to SDR default (normal desktop)
```

`elish-hdr` (`configs/rootfs/usr/local/bin/elish-hdr`) and the built-in
`elish-display-color hdr` subcommand (`packages/local/elish-display-color/`)
both support **GNOME** (`gdctl set -L -M DSI-1 --primary --color-mode bt2100|default`)
and **Denial** (`denialctl color hdr DSI-1 on <white> srgb|bt2020|off`).

## Tone-map runtime knob

The PQ to panel curve lives behind the `hdr_curve` module parameter
(`/sys/module/msm/parameters/hdr_curve`). Starting with patch `0030`, it
defaults to `4` (auto 500 nit P3 tone mapping) and activates **only** when the
connector has both `Colorspace = BT2020_RGB` and `HDR_OUTPUT_METADATA` carrying
`HDMI_STATIC_METADATA_TYPE1` + `HDMI_EOTF_SMPTE_ST2084`. SDR desktops and
Denial `srgb` HDR remain untouched.

| hdr_curve | effect |
|---|---|
| 0 | off |
| 1 | PQ to SDR at 100 nit (manual legacy) |
| 2 | PQ to SDR at 203 nit (manual legacy) |
| 3 | inverted (diagnostic) |
| 4 | auto 500 nit ST.2084 PQ → Display P3 (default, patch `0030`) |

The HDR PCC matrix lives behind `msm.hdr_pcc` (`/sys/module/msm/parameters/hdr_pcc`)
because SM8250 DSPP PCC runs **before** GC (so a linear-light BT.2020→P3 matrix
applied directly to non-linear ST.2084 PQ pixels shifts saturated colors):

| hdr_pcc | effect |
|---|---|
| 0 | off — pure `DSPP_GC` tone-map curve (default) |
| 1 | BT.2020 → Display P3 matrix (row-major, fixed in `0028`) |
| 2 | BT.2020 → BT.709 matrix (row-major, fixed in `0028`) |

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

Prior to `7.3.8-23`, Mutter 51.2's `bt2100` mode forced the backlight to
`2047/2047` while `msm.hdr_curve=0` left raw ST.2084 PQ pixels unmapped
(washed-out), and `0006`/`0028` initially carried a transposed PCC matrix
(neon magenta) while Mutter kept a lingering `GAMMA_LUT` blob. Starting with
`7.3.8-23` (patch `0005` stock P3 + 500 cd/m² EDID, patch `0028` row-major
PCC fix, patch `0030` `hdr_curve=4` + `hdr_use_gc` + `hdr_pcc=0`), end-to-end
4K 10-bit HDR10 playback via `mpv --profile=elish-hdr` negotiates
`wp_color_manager_v1 v2` (`bt.2020/pq`) and hardware-maps PQ cleanly in
`DSPP_GC`.

The desktop default remains `default` (SDR) for normal daily use; switch to
`bt2100` via `elish-display-color hdr on` or `elish-hdr on` (both preserve the
current GNOME scale and transform) when watching HDR10 content.

- Real peak, EOTF and primaries still use stock HyperOS 1 spec (`500 cd/m²` /
  `0x6a = 496.743 cd/m²`); colorimeter measurement has not yet been performed.
- Lowering the refresh rate is not required: 10-bit at 90 Hz costs about 6.25%
  less bandwidth than 8-bit at 120 Hz. DSC is configurable upstream, but elish
  does not set `dsi->dsc`, and panel decompression would have to be proven first.

## Implementation

| Step | Location |
|---|---|
| Connector publishes HDR capabilities (stock P3 + 500 cd/m² EDID) | `configs/kernel/patches/0005-drm-msm-dsi-publish-hdr-capabilities.patch` |
| PQ → panel mapping | `configs/kernel/patches/0006-drm-msm-dpu-tone-map-pq-for-bt2020.patch` |
| CTM S3.15 sign + row-major PCC fix | `configs/kernel/patches/0028-drm-msm-dpu-fix-ctm-s3-15-sign-conversion.patch` |
| 500 nit PQ → P3 auto tone map (`hdr_curve=4`, `hdr_use_gc`, `hdr_pcc=0`) | `configs/kernel/patches/0030-drm-msm-dpu-hdr-500nit-pq-p3-tonemap.patch` |
| User entry point | `configs/rootfs/usr/local/bin/elish-hdr`, `elish-display-color hdr` |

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

Device result (**HDR accepted — CSOT, GNOME 51.2, `linux-elish 7.3.8-23`, 2026-12-23**):

- `di-edid-decode` reports `EDID conformity: PASS` with stock Display P3
  primaries and `Desired content max luminance: 106 (496.743 cd/m^2)`.
- `msm.hdr_curve = 4`, `msm.hdr_pcc = 0` (`pcc=1` live-toggled and restored);
  `dynamic_debug` confirmed `HDR tone map: curve 0 -> 4 (gc=hdr pcc=0)` on
  `elish-display-color hdr on` and `curve 4 -> 0 (gc=user pcc=0)` on `hdr off`,
  with zero DRM/DPU/panel errors.
- 4K 10-bit HDR10 playback via `mpv --profile=elish-hdr` negotiated
  `wp_color_manager_v1 v2` and `VK_FORMAT_R16G16B16A16_UNORM`, reporting
  `VO: [gpu-next] 3840x1608 yuv420p10`, `In: bt.2020/pq | Out: bt.2020/pq`,
  `A-V: 0.000`. Maintainer confirmed visual acceptance (neutral white balance
  and contrast; no magenta tint).
- Note: Linux Firefox does not yet support Canvas 2D `rec2100-pq` HDR web
  tests (e.g. `testufo.com/hdr`); use `mpv --profile=elish-hdr` or Chromium on
  Wayland (`--enable-features=WaylandWpColorManagerV1`).

## Do not

Fake EDID/HDR metadata, force 10-bit, invent refresh-rate options, or treat
`DXVK_HDR=1` as a display solution. Capabilities must be verified in order: active
framebuffer, link configuration, instrument reading.
