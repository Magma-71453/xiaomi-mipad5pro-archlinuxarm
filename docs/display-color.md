# Stock Display Color Calibration

Xiaomi Pad 5 Pro (`elish`) factory HyperOS 1 color calibration, HDR 500 cd/m²
P3 hardware tone mapping, Night Light / eyeCare, PaperMode LUTs, NT36523 CABC,
and the standalone `elish-display-color` pacman package + GTK4/Libadwaita GUI.

Status:
- **Kernel `7.3.8-20` (patches `0028` + `0029`) & Increment 2 (polkit + udev + GNOME `colord` apply)**: live-verified on CSOT panel under GNOME 51.2.
- **Kernel `7.3.8-23` (`0028` PCC row-major transpose fix + `0030` `msm.hdr_pcc` defaulting to `0`) & `elish-display-color 1.0.0-3`**: **HDR & stock display color accepted on device** (CSOT panel, GNOME 51.2, `2026-12-23`).

## Provenance

All calibration values are extracted from the official HyperOS 1 CN fastboot
image (`elish_images_OS1.0.2.0.TKYCNXM_20240507.0000.00_13.0_cn_f8476ce7cc.tgz`)
and the matching downstream Xiaomi `k81` panel DTSIs:

| Source | BOE (`35_02_0b`) | CSOT (`42_02_0a`) |
|---|---|---|
| QDCM XML | `qdcm_calib_data_xiaomi_35_02_0b_video_mode_dual_dsi_cphy_panel.xml` | `qdcm_calib_data_xiaomi_42_02_0a_video_mode_dual_dsi_cphy_panel.xml` |
| Xiaomi DisplayFeature XML | `mdss_dsi_k81_35_02_0b_dual_cphy_video_mi.xml` | `mdss_dsi_k81_42_02_0a_dual_cphy_video_mi.xml` |
| Downstream panel DTSI | `dsi-panel-k81-35-02-0b-video.dtsi` | `dsi-panel-k81-42-02-0a-video.dtsi` |

Key factory differences between BOE and CSOT (`hal_srgb`, Mode 18):

- **BOE**: 1D `IGC -> GC` curve includes a ~3.4% shadow lift and D65 endpoints
  `(R=65535, G=63998, B=58873)`.
- **CSOT**: 1D `IGC -> GC` curve is nearly linear with D65 endpoints
  `(R=65535, G=63229, B=59898)`, and `FT=3` 3D Gamut fits a 3×3 matrix with
  RMSE `0.00113`.
- Both panels share identical `unlimitedCT` multipliers
  (`warm: 255/217/209`, `cold: 230/222/255`), `eyeCare` range (`4000–7000 K`),
  `PaperMode` matrices, and DCS CABC sequences on Page `0x10`.

## Architecture

### Kernel patches

1. **`configs/kernel/patches/0005-drm-msm-dsi-publish-hdr-capabilities.patch`** (updated)
   - Fixes corrupted base-block chromaticity bytes `25..34` to stock Display P3
     primaries `R(0.6837,0.3186), G(0.2551,0.6870), B(0.1396,0.0643), W(0.3127,0.3290)`
     (base checksum `0x90`).
   - Updates CTA HDR static metadata peak luminance & max-FALL bytes `136..137`
     from `0x50, 0x00` (`282.84 cd/m²`) to stock `500 cd/m²` (`0x6a, 0x6a` =
     `496.74 cd/m²`, extension checksum `0xc1`).

2. **`configs/kernel/patches/0028-drm-msm-dpu-fix-ctm-s3-15-sign-conversion.patch`**
   - Replaces the broken `CONVERT_S3_15()` macro in `dpu_crtc.c` with
     `drm_color_ctm_s31_32_to_qm_n(val, 3, 15) & GENMASK(17, 0)`.
   - Converts `dpu_hdr_bt2020_to_bt709[]` from two's-complement `s64` to true
     DRM S31.32 sign-magnitude `u64` (`BIT_ULL(63) | mag`).
   - Fixes row-major PCC assignment in `_dpu_crtc_get_pcc_coeff_hdr()` and
     `_dpu_crtc_get_pcc_coeff()` to match `dpu_hw_dspp.c` (`cfg->r.{r,g,b}` is
     the red output row `0x10/0x1C/0x28`, not column 0). Previously the
     transposed BT.2020→P3 matrix turned neutral PQ white into neon magenta.
   - Linux 7.3.8's `drm_crtc_legacy_gamma_set()` already bridges legacy
     `DRM_IOCTL_MODE_SETGAMMA` to atomic `GAMMA_LUT` when `gamma_set` is NULL.

3. **`configs/kernel/patches/0029-drm-panel-nt36523-add-elish-cabc-mode.patch`**
   - Adds `cabc_mode` (RW) and `cabc_available_modes` (RO: `off ui still moving`)
     sysfs attributes for `elish` BOE and CSOT panels only (`j606f` untouched).
   - Uses exact stock Page `0x10` DCS sequences (`off`: `0xb9 0x04`, `0x55 0x00`,
     `0xb9 0x02`; `ui/still/moving`: `0x55 0x01/0x02/0x03`), guarded by
     `mode_lock` and replayed on `nt36523_prepare()` for non-off modes.
   - **Live-verified on `7.3.8-20`**: `off → ui → still → moving → off` exact
     readback with zero `dmesg` errors.

4. **`configs/kernel/patches/0030-drm-msm-dpu-hdr-500nit-pq-p3-tonemap.patch`**
   - Adds `dpu_hdr_pq_500[1024]` (exact ST.2084 PQ EOTF → `500 cd/m²` linear,
     1:1 up to `420 cd/m²` with smooth exponential shoulder to `500 cd/m²`, →
     sRGB OETF) and `dpu_hdr_bt2020_to_p3[9]` (BT.2020 → Display P3 D65 in DRM
     S31.32 sign-magnitude `u64`).
   - Defaults `msm.hdr_curve = 4` (auto 500 nit P3) and activates ONLY when
     `DRM_MODE_COLORIMETRY_BT2020_RGB` AND `conn_state->hdr_output_metadata`
     carrying `HDMI_STATIC_METADATA_TYPE1` + `HDMI_EOTF_SMPTE_ST2084` are both
     present, so SDR and Denial `srgb` HDR remain untouched.
   - In auto mode (`hdr_curve = 4`), `hdr_use_gc` overrides a lingering
     compositor `GAMMA_LUT` blob (observed on GNOME / Mutter 51.2 even with
     `colord` disabled) so `DSPP_GC` always receives `dpu_hdr_pq_500`.
   - Adds runtime module parameter `msm.hdr_pcc` (`0` off [default], `1`
     BT.2020→P3, `2` BT.2020→BT.709): DSPP PCC runs before GC on SM8250, so
     bypassing PCC by default avoids distorting non-linear ST.2084 PQ pixels
     while allowing live sysfs A/B tuning.

### Standalone package: `packages/local/elish-display-color/`

All display-color userspace tooling lives in the standalone default-repository
package `elish-display-color` (no duplicate files in `configs/rootfs/`):

| Packaged path | Source file | Purpose |
|---|---|---|
| `/usr/local/bin/elish-display-color` | `elish-display-color` | Dual-backend CLI (GNOME `colord`/Night Light/`gdctl` & Denial `denialctl`), plus CABC and built-in `hdr` subcommand |
| `/usr/local/bin/elish-display-color-app` | `elish-display-color-app` | Bilingual (zh/en) GTK4 + Libadwaita GUI controller (`ELISH_DISPLAY_COLOR_LANG=zh|en`) |
| `/usr/local/lib/elish-display-color/generate-icc.py` | `generate-icc.py` | Pure-Python deterministic ICC v2.4 + 17³ `.cube` 3D LUT generator |
| `/usr/share/color/icc/elish/*.{icc,cube}` | generated in `package()` | 10 stock ICC profiles (`boe`/`csot` × `original-srgb`/`vivid`/`p3`/`warm`/`cold`) + 5 stock `.cube` LUTs (`eyecare-{low,medium,high}`, `paper-{color,bw}`) |
| `/usr/lib/systemd/user/elish-display-color.service` | `elish-display-color.service` | First-session oneshot applying `original` (`--if-unset --wait 15`), enabled in `graphical-session.target.wants/` |
| `/etc/polkit-1/rules.d/50-elish-colord.rules` | `50-elish-colord.rules` | Grants `org.freedesktop.color-manager.*` to `elish` for passwordless `colormgr` control |
| `/usr/lib/udev/rules.d/82-elish-panel-cabc.rules` | `82-elish-panel-cabc.rules` | Sets `cabc_mode` to `0664 root:video` for non-root CABC switching |
| `/usr/share/applications/org.elish.DisplayColor.desktop` | `org.elish.DisplayColor.desktop` | Launcher entry (`Display Color` / `屏幕色彩`) |

`configs/rootfs/usr/local/bin/elish-hdr` remains in `configs/rootfs/` as the
standalone dual-backend HDR switcher (`gdctl bt2100/default` on GNOME;
`denialctl color hdr DSI-1 on <white> srgb|bt2020` on Denial).

## Usage

```sh
elish-display-color status
elish-display-color mode original        # stock hal_srgb (sRGB, D65)
elish-display-color mode vivid           # stock smart_MC (wide gamut, native white)
elish-display-color mode p3              # stock hal_dcip3 (DCI-P3, D65)
elish-display-color mode warm            # stock sRGB + unlimitedCT warm ratio
elish-display-color mode cold            # stock vivid + unlimitedCT cold ratio
elish-display-color mode off             # disable profile on DSI-1

elish-display-color eyecare low          # GNOME Night Light 5500 K / Denial eyeCare LUT
elish-display-color eyecare medium       # 4700 K
elish-display-color eyecare high         # 4000 K
elish-display-color eyecare custom 4500
elish-display-color eyecare off

elish-display-color paper color          # Denial desktop 3D LUT only
elish-display-color paper bw
elish-display-color paper off

elish-display-color cabc ui              # non-root via video group + patch 0029
elish-display-color cabc still
elish-display-color cabc moving
elish-display-color cabc off

elish-display-color hdr on               # GNOME: bt2100 + hdr_curve=4; Denial: srgb tone-map
elish-display-color hdr off
elish-display-color hdr status

elish-display-color-app                  # launch GTK4/Libadwaita GUI
```

## Live verification record

### 2026-12-23 — `7.3.8-20` + Increment 2 (CSOT panel, GNOME 51.2, `<device-ip>`)

- `cabc_mode` sysfs node permissions: `-rw-rw-r-- root video` via `82-elish-panel-cabc.rules`.
- Non-root `elish-display-color cabc ui/still/moving/off`: exact readback, zero `dmesg` errors.
- Non-root `elish-display-color apply --if-unset`: imported and activated
  `elish-csot-original-srgb.icc` (`icc-b07cf7c1839f7085bc3ad4de3f2b5229`) with
  `crtc[94]: color_mgmt_changed=1` and zero polkit errors.

### 2026-12-23 — `7.3.8-21` + `elish-display-color 1.0.0-1` (CSOT panel, GNOME 51.2, `<device-ip>`)

- `hdr_curve` defaulted to `4`; `di-edid-decode` reported `EDID conformity: PASS`
  with stock Display P3 primaries and `Desired content max luminance: 106 (496.743 cd/m^2)`.
- `elish-display-color hdr on` triggered `HDR tone map: curve 0 -> 4` via `dynamic_debug`
  and reverted cleanly on `hdr off` with zero DRM/DPU/panel errors.
- Inspection caught three polish items fixed in `7.3.8-22` / `1.0.0-2`:
  1. Mutter 51.2 keeps a non-NULL `GAMMA_LUT` blob on CRTC 94 in `bt2100` mode (even with
     `colord` disabled), so `0006` skipped writing `dpu_hdr_pq_500` to `DSPP_GC`. Fixed by
     `hdr_use_gc` in `0030` (`hdr_curve == 4` overrides lingering `GAMMA_LUT`).
  2. `gdctl show --verbose` emits `├──color-mode ⇒  bt2100`, not `color-mode: bt2100`.
     Fixed regex in `elish-display-color-app`.
  3. `/etc/polkit-1/rules.d/` mode in `PKGBUILD` changed `755` → `750` to match Arch `polkit`.

### 2026-12-23 — `7.3.8-22` + `elish-display-color 1.0.0-2` (CSOT panel, GNOME 51.2, `<device-ip>`)

- Installed via `pacman -U` with zero conflicts and zero `/etc/polkit-1/rules.d/`
  permission warnings (`drwxr-x--- root polkitd`).
- `/usr/lib/modules/7.3.8/vmlinuz` and `/boot/vmlinuz-linux-elish` SHA-256 matched.
- After reboot: `hdr_curve == 4`, `EDID conformity: PASS`, `Desired content max luminance: 106 (496.743 cd/m^2)`, `cabc_mode` `-rw-rw-r-- root video`.
- With `mode original` active and `dynamic_debug` enabled:
  - `elish-display-color hdr on` → `HDR tone map: curve 0 -> 4 (gc=hdr)` and live GUI `parse_status_output()` reported `hdr_enabled: True`.
  - `elish-display-color hdr off` → `HDR tone map: curve 4 -> 0 (gc=user)` and live GUI `parse_status_output()` reported `hdr_enabled: False`.
- Zero DRM/DPU/panel errors in `dmesg`.

### 2026-12-23 — `7.3.8-23` + `elish-display-color 1.0.0-3` HDR acceptance (CSOT panel, GNOME 51.2, `<device-ip>`)

- Installed via `pacman -U` with zero conflicts and zero `/etc/polkit-1/rules.d/` warnings (`drwxr-x--- root polkitd`).
- `/usr/lib/modules/7.3.8/vmlinuz` and `/boot/vmlinuz-linux-elish` SHA-256 matched.
- `msm.hdr_curve = 4`, `msm.hdr_pcc = 0` (`pcc=1` live-toggled and restored); `dynamic_debug` logged `HDR tone map: curve 0 -> 4 (gc=hdr pcc=0)` on `hdr on` and `curve 4 -> 0 (gc=user pcc=0)` on `hdr off`; zero DRM/DPU/panel errors in `dmesg`.
- Default 166% GNOME scaling (`1.6666666269302368`) applied and preserved across `elish-display-color hdr on/off` and `elish-hdr on/off`.
- End-to-end 4K 10-bit HDR10 playback via `mpv --profile=elish-hdr`: `VO: [gpu-next] 3840x1608 yuv420p10`, `VK_FORMAT_R16G16B16A16_UNORM`, `wp_color_manager_v1 v2`, `In: bt.2020/pq | Out: bt.2020/pq`, `A-V: 0.000`.
- Maintainer confirmed visual acceptance (**HDR accepted**). BOE panel ICC/DT/EDID are built and host-verified; BOE hardware remains untested.

## Deferred (Phase B)

Hardware DSPP `IGC` (`DEGAMMA_LUT`), `PA`/`HSIC`, `COLOR_PIPELINE`, and
17×17×17 3D Gamut hardware blocks are deferred: Linux 7.3.8 `dpu1` does not
expose plane `COLOR_PIPELINE`, and Denial currently uses `Colorspace`, `CTM`,
`GAMMA_LUT`, and `HDR_OUTPUT_METADATA` only.
