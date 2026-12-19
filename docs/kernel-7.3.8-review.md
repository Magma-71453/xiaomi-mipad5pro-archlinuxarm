# Kernel 7.3.0 -> 7.3.8 review

Host-side review prepared on 2026-12-15, then **executed locally the same day**:
`linux-elish` now builds 7.3.8 as mainline v7.3.8 + the fork `sm8250-7.3.0`
device delta (section 4). Nothing was pushed upstream and no GitHub mirror was
published yet (github work deferred); the source tarball digest is recorded in
`scripts/build-kernel.sh` and `packages/local/linux-elish/PKGBUILD`.

## Sources

All fetched read-only into `.build/tmp/stable/` (ignored):

| Source | Used for |
|---|---|
| `https://cdn.kernel.org/pub/linux/kernel/v7.x/ChangeLog-7.3.1` ... `ChangeLog-7.3.8` | per-release commit list (subjects, CVE references) |
| `https://cdn.kernel.org/pub/linux/kernel/v7.x/patch-7.3.1.xz` ... `patch-7.3.8.xz` | cumulative diff 7.3.0 -> 7.3.N, file lists |
| `https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.3.8.tar.xz` | the files the local patch series touches, for dry-run checks |

There is no `linux-7.3.0.tar.xz` on cdn.kernel.org (404); the fork's
`sm8250-7.3.0` tree is the 7.3.0-based baseline used here. The fork has no
7.3.x stable branch either: `git ls-remote` on
`https://gitlab.nura.eco/soc/qualcomm-sm8250/linux` lists `7.3.0`,
`7.3.0-dev` and tag `sm8250-7.3.0` as the newest, so a move to 7.3.8 has to
be built locally as **stable v7.3.8 + the fork's device delta**, not as a tag
bump.

## 1. Volume and security fixes

Commits per point release (from the per-release ChangeLogs):

| Release | Commits | CVE references in commit bodies |
|---|---:|---|
| 7.3.1 | 40 | 0 |
| 7.3.2 | 548 | 0 |
| 7.3.3 | 4 | 3 |
| 7.3.4 | 1254 | 2 |
| 7.3.5 | 515 | 1 |
| 7.3.6 | 2659 | 2 |
| 7.3.7 | 1004 | 1 |
| 7.3.8 | 742 | 1 |
| **7.3.1..7.3.8** | **6766** | 8 unique ids |

The eight CVE ids named in the changelogs: CVE-2018-5390, CVE-2022-3061,
CVE-2024-21963, CVE-2024-53071, CVE-2026-100080, CVE-2026-100081,
CVE-2026-100082, CVE-2026-68445. Most security-relevant commits carry no CVE
id; a keyword scan of 7.3.8's 742 subjects alone matches 61 for terms such as
use-after-free, out-of-bounds, overflow, null pointer, race, double free, and
uninitialised memory.

## 2. Driver and subsystem changes

Files changed between 7.3.0 and 7.3.8 (cumulative patch, 4934 files total), by
subsystem the tablet uses:

| Subsystem | Files changed | Notes |
|---|---:|---|
| `drivers/gpu/drm/msm/` | 21 | GPU, DPU, DSI, DP, HDMI, GEM |
| `drivers/gpu/drm/panel/` | 4 | none is `panel-novatek-nt36523.c` |
| `sound/soc/qcom/` | 13 | qdsp6, q6afe, q6apm, q6asm, audioreach, topology |
| `drivers/thermal/` + `drivers/devfreq/` | 16 | includes `qcom/qcom-spmi-temp-alarm.c` |
| `drivers/media/i2c/` | 16 | includes `ov8856.c`; **not** `ov13b10.c` |
| `net/wireless/` | 10 | cfg80211 / nl80211 |
| `drivers/iio/` | 79 | none is the elish light/proximity path |
| `arch/arm64/boot/dts/qcom/` | 43 | none matches `elish` or `sm8250` |
| `fs/f2fs/` | 34 commits | see below |

No changed path contains `elish` or `sm8250`.

### 2.1 drm/msm (21 files)

Files: `adreno/a3xx_gpu.c`, `a5xx_gpu.c`, `a6xx_gmu.c`, `a6xx_gpu.c`,
`a8xx_gpu.c`, `adreno_gpu.c`, `adreno_gpu.h`, `disp/dpu1/dpu_core_perf.c`,
`disp/dpu1/dpu_encoder.c`, `disp/dpu1/dpu_encoder_phys_vid.c`,
`disp/mdp5/mdp5_cfg.c`, `dp/dp_ctrl.c`, `dp/dp_debug.c`, `dsi/dsi_host.c`,
`hdmi/hdmi_bridge.c`, `hdmi/hdmi_phy.c`, `msm_drv.c`,
`msm_gem_shrinker.c`, `msm_gem_submit.c`, `msm_gem_vma.c`, `msm_io_utils.c`.

Relevant subjects across 7.3.1..7.3.8:

- `drm/msm: Fix vm_bo use-after-free in with_vm_locks()`
- `drm/msm/a6xx: fix use-after-free of OPP in a6xx_pm_resume`
- `drm/msm/a6xx: check pm_runtime_resume_and_get during resume`
- `drm/msm/a6xx: Fix RPMH dependency votes`
- `drm/msm/a8xx: report the GMEM size of the active slices`
- `drm/msm/dsi: Fix VM leak in dsi_tx_buf_alloc_6g()`
- `drm/msm/dpu: round up the compressed INTF width`
- `drm/msm/dpu: compute the CRTC bandwidth from the state being checked`
- `drm/msm/dpu: disable the slave encoder before the master`
- `drm/msm/dp: don't report link training success after a reinit`
- `drm/msm/gem: Fix VM_BIND range check` / `nr_bos for VM_BIND contexts` /
  `Clear nr_ops in lookup_ops() failure path` / `Decrement loop idx if handle lookup fails`
- `drm/msm/dsi/dsi_manager.c` is **not** in the changed-file list.

### 2.2 ASoC / qcom audio (13 files)

Files: `common.c`, `common.h`, `qdsp6/audioreach.c`, `qdsp6/q6afe.c`,
`qdsp6/q6apm-dai.c`, `qdsp6/q6apm.c`, `qdsp6/q6asm-dai.c`, `qdsp6/q6asm.c`,
`qdsp6/q6dsp-lpass-clocks.c`, `qdsp6/q6prm.c`, `qdsp6/topology.c`,
`sdm845.c`, `x1e80100.c`. `sound/soc/qcom/sm8250.c` is **not** changed.

Notable subjects: `ASoC: qcom: q6apm: Unmap DSP buffers before removing the
topology`, `q6apm: Clear the right handle on pos buffer unmap`,
`q6apm: Fix unmap regions response handling`, `q6asm-dai: wrap the position of
a full ring to 0`, `q6apm-dai: wrap the position of a full ring to 0`,
`q6afe: fix clk vote response type mismatch`, `audioreach: fix module cfg blob
size handling`, `audioreach: use a 32-bit container for S24_LE PCM`,
`audioreach: only disconnect the route a mixer control owns`,
`q6dsp-lpass-clocks: Set driver data before registering clocks`.

### 2.3 thermal / devfreq (16 files)

Includes `drivers/thermal/qcom/qcom-spmi-temp-alarm.c` (`Fix temp_map
indexing`), `thermal: gov_power_allocator: Fix NULL pointer dereference in
update_tz()`, and `thermal: Fix CPU mask truncation in power limit trace
event`. The elish thermal zones (`gpu-top-thermal`, `gpu-bottom-thermal`,
CPU zones) live in `sm8250.dtsi`, which is not in the changed list; the
`CONFIG_DEVFREQ_THERMAL` fragment (B-196) is unaffected.

### 2.4 Wi-Fi, camera, f2fs

- `net/wireless/` (10 files): `cfg80211: fix out-of-bounds read in
  valid_rule()`, `regdb pointer with RCU`, `mac80211` tailroom/beacon fixes,
  `ath11k` IDR/IRQ/leak fixes. The elish Wi-Fi driver (ath11k) is a module
  built from this tree.
- `drivers/media/i2c/` (16 files): `ov8856.c` is among them; **`ov13b10.c`
  is not**, so patch 0003's file is unchanged.
- `fs/f2fs/` (34 commits): includes `flush SIT journal during filesystem
  resize`, `bound the SIT/NAT bitmaps by the checkpoint pack`, `fix to
  check continuousness in f2fs_sync_meta_pages()`. Relevant to the root
  filesystem and the first-boot resize path (B-173), worth a device retest.

## 3. Can the seven local patches move to 7.3.8?

Files touched by the local series (from `+++ b/` headers):

| Patch | Files |
|---|---|
| 0001 | `sound/soc/qcom/sm8250.c` |
| 0002, 0004 | `arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi` |
| 0003 | `drivers/media/i2c/ov13b10.c` |
| 0005 | `drivers/gpu/drm/msm/dsi/dsi_manager.c` |
| 0006 | `drivers/gpu/drm/msm/disp/dpu1/dpu_crtc.c`, `dpu_crtc.h` |
| 0007 | `drivers/gpu/drm/panel/panel-novatek-nt36523.c` |

**None of these files changed upstream between 7.3.0 and 7.3.8** (checked
against the cumulative diff path list: zero matches, and none of the changed
paths mention `elish` or `sm8250`).

Dry-run (`patch --dry-run --fuzz=0`) of each patch against the vanilla 7.3.8
files extracted from `linux-7.3.8.tar.xz`:

| Patch | Result on vanilla 7.3.8 | Cause |
|---|---|---|
| 0001 | FAIL (3 of 4 hunks) | fork `sm8250.c` differs from mainline by 87 lines (fork device delta) |
| 0002 | FAIL (4 of 5 hunks) | fork elish dtsi differs from mainline by 618 lines |
| 0003 | FAIL (1 of 1) | fork `ov13b10.c` carries an OF match table that mainline 7.3.8 does not have |
| 0004 | FAIL (3 of 3 hunks) | same elish dtsi delta |
| 0005 | **applies cleanly** | hunks fall outside the 24-line fork-vs-mainline difference in `dsi_manager.c` |
| 0006 | **applies cleanly** | `dpu_crtc.c` and `dpu_crtc.h` are identical to the fork copies |
| 0007 | **applies cleanly** | `panel-novatek-nt36523.c` is identical to the fork copy |

So the conflicts are with the **fork's own 7.3.0 device delta**, not with
7.3.1..7.3.8. The series was written against the fork tree, and the fork's
touched files did not move upstream.

### 3.1 Rebase feasibility (measured)

Applying the vanilla cumulative diff `patch-7.3.8.xz` with
`patch --dry-run --fuzz=0` onto the pristine fork tree
(`.build/upstream-linux-sm8250-7.3.0`, tag `sm8250-7.3.0`):

- 4934 files checked;
- conflicts in **one file only**: `drivers/power/supply/qcom_smbx.c`
  (11 of 13 hunks failed) — the fork carries a local change there that
  upstream rewrote.

Two further files (`sound/soc/qcom/qdsp6/q6afe.c`,
`sound/soc/qcom/qdsp6/q6dsp-lpass-clocks.c`) were reported by `patch` as
"Reversed (or previously applied)" during the actual run: the fork tree already
contains those stable hunks (every added line of the rejects is present in the
fork files), so skipping them is correct, not a conflict.

## 4. Rebase executed locally (2026-12-15)

**Status:** local build and package gates verified; device smoke pending the
next reflash.

1. Source tree: pristine fork archive `.build/dl/linux-sm8250-7.3.0.tar.gz`
   extracted to `.build/kbuild/src/linux-elish-7.3.8`; cumulative
   `patch-7.3.8.xz` applied with `--fuzz=0` (4934 files). Only
   `drivers/power/supply/qcom_smbx.c` conflicted (11 of 13 hunks).
   Resolution: keep the fork's SMB2/SMB5 driver (it already carries the other
   v7.3.8 fixes — health bitmask tests, overvoltage IRQ error checking,
   `chip->base + BARK_BITE_WDOG_PET`, initial charge enable save/restore and
   float-voltage bounds via `match_data`) and port the one missing upstream
   fix: `CHARGING_ENABLE_CMD` is written after `CHGR_CFG2` in
   `smb2_init_seq`. Details in `docs/findings/kernel.md`.
2. The seven local patches apply cleanly on top (`--fuzz=0`);
   `scripts/check-kernel-patches.sh --tree` passes (7 patches, final
   patchset `b2145b7062e8d4990536629e1f149f562084ddff95e582a72b02253f8abcfa3e`).
3. Config fragments merge and `scripts/check-kernel-config.sh` passes
   (`CONFIG_SECURITY_LANDLOCK=y`, `CONFIG_DEVFREQ_THERMAL=y` in
   `config-7.3.8`).
4. Kernel-quality gates on the 7.3.8 tree: `--checkpatch` 12 findings all
   baselined, 0 new; `--dtbs-check` 40 findings all baselined, 0 new; a
   `KERNEL_W=1` build (1125 kernel-wide warnings) reported
   `w=1: 0 warning(s) in patched files, 0 baselined, 0 new`.
5. Patch 0006 was fixed twice during device verification: B-200 (the helper
   read `crtc_state->state`, which `drm_atomic_helper_swap_state()` clears
   before `commit_tail()`, so it always returned false; it now takes the
   atomic commit passed to `atomic_begin`) and B-201 (the DPU reserved DSPP
   blocks only for a CTM/gamma LUT, leaving `mixer[i].hw_dspp` NULL, and the
   helper only inspected connectors present in the commit; it now reserves the
   LM-paired DSPP blocks unconditionally and scans the current connector
   states). The HDR kprobe test on the device passes with the final patch
   (pcc/gc called with non-NULL cfg/lut only on colour-mode transitions,
   0 calls across 108+134 plane/window commits, disabled with NULL on exit).
6. Build: `Image` 47833600 B (sha256 `2bac3452…`), `Image.gz` 15842292 B,
   `modules.tar.zst` 14925023 B, `linux-headers-7.3.8.tar.zst` 13544784 B,
   kernelrelease 7.3.8. The full build logged 2 pre-existing
   `-Wmissing-prototypes` warnings in `drivers/power/supply/qcom_fg.c`
   (fork file, not touched by the local patches); the rebuild after the
   patch-0006 fixes logged 0 and `W=1` on `dpu_crtc.o` logged 0.
7. Packages built with `PKG_BACKEND=chroot scripts/build-kernel-pkg.sh`:
   `linux-elish-7.3.8-1-aarch64.pkg.tar.zst` (31072317 B, sha256
   `808af5c0…`) and `linux-elish-headers-7.3.8-1-aarch64.pkg.tar.zst`
   (13958901 B, sha256 `a135595c…`); the package quality gate passes
   (namcap only allow-listed E: lines). The fixed `linux-elish` package was
   installed on the device with `pacman -U` (boot-kernel hook + mkinitcpio)
   and verified after reboot.
8. Source mirror: `.build/dl/linux-elish-7.3.8.tar.gz` (270794894 B, sha512
   `3b9d89ef…397ddf`) is the pristine elish-7.3.8 tree without the seven
   local patches. `PKGBUILD` has `pkgver=7.3.8`, `_tag=elish-7.3.8`,
   `_sha512` and an `_url` pointing at the planned GitHub release asset
   (not published yet). `scripts/build-kernel.sh` defaults moved to the same
   tag/digest.
9. Rollback: the 7.3.0 artifacts and packages are kept in
   `.build/rollback-7.3.0/kernel` (ignored cache).
10. Fixed full release: `output/20261215` contains the post-B-201 kernel,
    packages, rootfs, ESP images, f2fs image and `MANIFEST`/`SHA256SUMS`;
    `output/20261214` stays as the flashed pre-B-201 snapshot. The device was
    updated in place with the fixed `linux-elish` package (`pacman -U` +
    reboot) rather than a rootfs reflash.

### Patch-series and DTB baseline follow-up (2026-12-19)

The current gate set is 16 patches (`0001`-`0016`). A pristine extraction of
`.build/dl/linux-elish-7.3.8.tar.gz` with `patch --fuzz=0` initially failed
`0013` on 2 of 6 hunks: its final two `qcom_smbx.c` hunks repeated the
`CHARGING_ENABLE_CMD` ordering fix already present in the baseline (see
above). Removing those hunks made all 16 patches apply cleanly and
`scripts/check-kernel-patches.sh` reports pristine + 16 patches (patchset
`269768cff644b3c21c91ca96097ae8adb34460cd5cc172d2f6b19020dbd3aab6`).
`tests/run.sh` now rejects `CHARGING_ENABLE_CMD` in `0013` so the duplicate
cannot return.

Patch `0013` also changed `max-temp-decidegrees` from 480 to 500 in
`sm8250-xiaomi-elish-common.dtsi`; both `sm8250-xiaomi-elish-{boe,csot}.dtb`
entries in `configs/kernel/dtbs-check-baseline.txt` moved from
`b'\x00\x00\x01\xe0'` to `b'\x00\x00\x01\xf4'`. The first clean CI
check failed with 2 new / 2 stale entries before that update; the successful
`publish-pacman` and `build-full-image` runs on 2026-12-19 reported 40
findings all baselined, 0 new and 0 stale. The local host still lacks
`python-dtschema`, so this check runs in CI.

## 5. Open items / to verify on device

- Device smoke after the reflash: boot, display (including the HDR tone map
  after B-200), audio, Wi-Fi, thermal.
- `qcom_smbx.c`: the merged driver was not booted yet; confirm charging
  behaviour on the device.
- Real-device effect of the `f2fs` resize/SIT fixes on the first-boot
  `resize.f2fs` gate (B-173) and of B-196 GPU cooling on 7.3.8.
- The GitHub source mirror/release asset publication is deferred (user:
  github work later). Until it exists a clean checkout needs
  `.build/dl/linux-elish-7.3.8.tar.gz` or a populated `SRC_DIR`, and the
  `ci.yml` host checkpatch job cannot download the tarball yet.
- `linux-7.3.0.tar.xz` does not exist upstream, so the fork delta vs mainline
  7.3.0 could not be inspected directly; the comparison is fork vs vanilla
  7.3.8 (whose touched files equal 7.3.0's by construction).
