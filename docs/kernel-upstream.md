# Sending the twelve elish kernel patches upstream

Status: **prepared only, nothing sent.** No `git send-email` was run and no
mailing-list subscription or maintainer identity exists yet. This page is the
checklist for the "upstream the patch series" part of the kernel quality gate
(candidate item 8).

Maintainers and lists below come from
`scripts/get_maintainer.pl --no-git --no-git-fallback --no-rolestats -f`
(originally queried on 7.3.0 for `0001`–`0007` and on `elish-7.3.8` for
`0008`–`0012`); re-run it before sending, since maintainers change.

## Per-patch target

| Patch | File | List / maintainers (abridged) | Blockers before submission |
|---|---|---|---|
| `0001-sm8250-per-codec-tdm-slots.patch` | `sound/soc/qcom/sm8250.c` | linux-sound, linux-arm-msm; Srinivas Kandagatla, Liam Girdwood, Mark Brown | bare diff (no commit message/Signed-off-by); checkpatch warnings in baseline (retuned, indent, ENOTSUPP). Split the TDM channel map and CS35L41 sysclk into reviewable commits with the measured right_slot=1 evidence (B-176 / B-221) |
| `0002-sm8250-xiaomi-elish-wcd938x-capture.patch` | `sm8250-xiaomi-elish-common.dtsi` | linux-arm-msm, devicetree; Bjorn Andersson, Konrad Dybcio, Rob Herring, Krzysztof Kozlowski, Conor Dooley | bare diff; needs binding-compatible property review and a real-device capture log (B-131/B-132) |
| `0003-ov13b10-dt-match.patch` | `drivers/media/i2c/ov13b10.c` | linux-media; Sakari Ailus, Arec Kao, Mauro Carvalho Chehab | bare diff; compare with what mainline 7.3.8 already has (no OF match table) before proposing |
| `0004-elish-depth-detach.patch` | `sm8250-xiaomi-elish-common.dtsi` | as 0002 | bare diff; depends on 0003 and the elish DTS shape |
| `0005-drm-msm-dsi-publish-hdr-capabilities.patch` | `drivers/gpu/drm/msm/dsi/dsi_manager.c` | dri-devel, freedreno, linux-arm-msm; Rob Clark, Dmitry Baryshkov, Abhinav Kumar, Jessica Zhang, Sean Paul | bare diff; needs the BT.2100/colour-mode ABI discussion and user-space wiring (elish-hdr) in the cover letter |
| `0006-drm-msm-dpu-tone-map-pq-for-bt2020.patch` | `disp/dpu1/dpu_crtc.c`, `dpu_crtc.h` | same DRM lists | bare diff; the PQ tables are uncalibrated and the `hdr_curve` module parameter is a debug knob — flag it as RFC; keep the B-197 state-caching fix as its own commit |
| `0007-drm-panel-nt36523-round-up-elish-clock.patch` | `panel-novatek-nt36523.c` | dri-devel; Jianhua Lu, Neil Armstrong, Jessica Zhang, Maarten Lankhorst, Maxime Ripard | already has a Subject/description and passes checkpatch cleanly; still needs a Signed-off-by |
| `0008-elish-camera-rotation-landscape.patch` | `sm8250-xiaomi-elish-common.dtsi` | as 0002 | already has a Subject/description and passes checkpatch cleanly; still needs a Signed-off-by and confirmation of the physical sensor mounting orientation against upstream DT bindings (B-204) |
| `0009-ov8856-ov13b10-drop-flip-controls.patch` | `drivers/media/i2c/ov8856.c`, `drivers/media/i2c/ov13b10.c` | linux-media; Sakari Ailus, Mauro Carvalho Chehab, Arec Kao | device/user-space workaround (OV8856 VFLIP breaks 3280x2464 / 1080p streaming when libcamera drives sensor flips; B-204). Passes checkpatch cleanly, needs Signed-off-by; upstream should fix OV8856 VFLIP or handle it in libcamera rather than dropping V4L2 flip controls — keep local or mark as non-upstreamable workaround |
| `0010-elish-camera-flash-leds-link.patch` | `sm8250-xiaomi-elish-common.dtsi` | as 0002 | has Subject/description and passes checkpatch cleanly; needs Signed-off-by (real-device V4L2 flash subdev verification passed 2026-12-17 on CSOT, B-203) |
| `0011-ov13b10-ov8856-get-selection.patch` | `drivers/media/i2c/ov13b10.c`, `drivers/media/i2c/ov8856.c` | as 0009 | has Subject/description and passes checkpatch + W=1 cleanly; split into one commit per sensor, add Signed-off-by, and verify active/try selection rectangles with libcamera on hardware (B-202) |
| `0012-misc-fastrpc-allocate-reusable-reserved-memory-before-scm-assign.patch` | `drivers/misc/fastrpc.c` | linux-arm-msm, linux-kernel; Srinivas Kandagatla, Ekansh Gupta, Arnd Bergmann, Greg Kroah-Hartman | has Subject/description and passes checkpatch + W=1 cleanly; add Signed-off-by, a proper `Fixes: 9e47ad9c562e ("misc: fastrpc: Allocate entire reserved memory for Audio PD in probe")` tag and the CVE-2026-138849 / reusable-CMA regression report, plus device Tested-by (7.3.8-2 Debug + Daily Mode, two warm reboots, B-208/B-205) |

## Before any send

1. Add a commit message to every bare-diff patch (subject, problem, measured
   numbers, Fixes/Tested-by, `Signed-off-by`) or convert the series to
   `git format-patch` output. `scripts/check-kernel-quality.sh --checkpatch`
   accepts the current bare diffs only through
   `configs/kernel/checkpatch-baseline.txt`.
2. Subscribe the sender address to the lists and confirm the From domain is
   not rejected; send with `git send-email --dry-run` first.
3. Keep patches independent: 0001 (ASoC) and 0006 (DPU) touch different
   maintainer trees and should go out as separate thread series.
4. Track replies in `docs/findings/kernel.md`; drop a patch from
   `configs/kernel/patches/` only after the upstream commit exists and a local
   kernel build without it passes `tests/run.sh` and the device smoke.

## Current local gate status

- `scripts/check-kernel-quality.sh --checkpatch`: 0 ERROR, 12 WARNINGs across
  all twelve patches (`0001`–`0012`, verified on `elish-7.3.8`; `0007`–`0012`
  produce 0 findings), all 12 listed with reasons in
  `configs/kernel/checkpatch-baseline.txt`.
- `scripts/check-kernel-quality.sh --dt-binding-check`: SKIP (no patch touches
  `Documentation/devicetree/bindings/` or `include/dt-bindings/`).
- `scripts/check-kernel-quality.sh --w1-log`: 0 warnings in patched files
  (`0 baselined, 0 new` across a full `KERNEL_W=1` ThinLTO `build-kernel.sh
  --rebuild` on `elish-7.3.8`, 1125 kernel-wide warnings; 0 warnings on
  `ov13b10`, `ov8856`, `dw9714`, `v4l2-flash-led-class`, `leds-qcom-flash`,
  and `fastrpc.c` in the 0012 `drivers/misc/fastrpc.o` W=1 compile on
  2026-12-18).
- `configs/kernel/dtbs-check-baseline.txt`: the four `dual-fuelgauge` phandle
  bytes were updated after `0010` (verified via `dtc` on both CSOT and BOE
  DTBs); on 2026-12-19 the two `cp-manager` `max-temp-decidegrees` entries were
  refreshed from 480 (`b'\x00\x00\x01\xe0'`) to 500
  (`b'\x00\x00\x01\xf4'`) after `0013`. Full `--dtbs-check` ran in the CI
  `publish-pacman`/`build-full-image` jobs and passed with 40 findings all
  baselined, 0 new and 0 stale (the local host still lacks `python-dtschema`).
