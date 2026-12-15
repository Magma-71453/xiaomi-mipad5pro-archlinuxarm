# Sending the seven elish kernel patches upstream

Status: **prepared only, nothing sent.** No `git send-email` was run and no
mailing-list subscription or maintainer identity exists yet. This page is the
checklist for the "upstream the patch series" part of the kernel quality gate
(candidate item 8).

Maintainers and lists below come from
`scripts/get_maintainer.pl --no-git --no-git-fallback --no-rolestats -f` in the
7.3.0 tree; re-run it before sending, since maintainers change.

## Per-patch target

| Patch | File | List / maintainers (abridged) | Blockers before submission |
|---|---|---|---|
| `0001-sm8250-per-codec-tdm-slots.patch` | `sound/soc/qcom/sm8250.c` | linux-sound, linux-arm-msm; Srinivas Kandagatla, Liam Girdwood, Mark Brown | bare diff (no commit message/Signed-off-by); checkpatch warnings in baseline (retuned, indent, ENOTSUPP). Split the TDM channel map and CS35L41 sysclk into reviewable commits with the measured right_slot=2 evidence (B-176) |
| `0002-sm8250-xiaomi-elish-wcd938x-capture.patch` | `sm8250-xiaomi-elish-common.dtsi` | linux-arm-msm, devicetree; Bjorn Andersson, Konrad Dybcio, Rob Herring, Krzysztof Kozlowski, Conor Dooley | bare diff; needs binding-compatible property review and a real-device capture log (B-131/B-132) |
| `0003-ov13b10-dt-match.patch` | `drivers/media/i2c/ov13b10.c` | linux-media; Sakari Ailus, Arec Kao, Mauro Carvalho Chehab | bare diff; compare with what mainline 7.3.8 already has (no OF match table) before proposing |
| `0004-elish-depth-detach.patch` | `sm8250-xiaomi-elish-common.dtsi` | as 0002 | bare diff; depends on 0003 and the elish DTS shape |
| `0005-drm-msm-dsi-publish-hdr-capabilities.patch` | `drivers/gpu/drm/msm/dsi/dsi_manager.c` | dri-devel, freedreno, linux-arm-msm; Rob Clark, Dmitry Baryshkov, Abhinav Kumar, Jessica Zhang, Sean Paul | bare diff; needs the BT.2100/colour-mode ABI discussion and user-space wiring (elish-hdr) in the cover letter |
| `0006-drm-msm-dpu-tone-map-pq-for-bt2020.patch` | `disp/dpu1/dpu_crtc.c`, `dpu_crtc.h` | same DRM lists | bare diff; the PQ tables are uncalibrated and the `hdr_curve` module parameter is a debug knob — flag it as RFC; keep the B-197 state-caching fix as its own commit |
| `0007-drm-panel-nt36523-round-up-elish-clock.patch` | `panel-novatek-nt36523.c` | dri-devel; Jianhua Lu, Neil Armstrong, Jessica Zhang, Maarten Lankhorst, Maxime Ripard | already has a Subject/description and passes checkpatch cleanly; still needs a Signed-off-by |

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

- `scripts/check-kernel-quality.sh --checkpatch`: 0 ERROR, 12 WARNINGs, all
  listed with reasons in `configs/kernel/checkpatch-baseline.txt`.
- `scripts/check-kernel-quality.sh --dt-binding-check`: SKIP (no patch touches
  `Documentation/devicetree/bindings/` or `include/dt-bindings/`).
- `scripts/check-kernel-quality.sh --w1-log`: no W=1 warning in the files the
  series touches (host compile of the five touched objects with W=1, 0 warnings).
