#!/usr/bin/env bash
# Aggregate test entry point: any failing step makes this script exit non-zero.
#
#   static checks                   bash -n / py_compile / patch shape / policy files
#   drzee resolver                  core+extra+forge dependency resolution
#   (a) tests/test-bootimg.sh       boot image v0 build + verify (U-Boot empty ramdisk)
#   (b) tests/test-flash-safety.sh  boot_b/esp/linux whitelist, dry-run, size gate
#   (c) tests/test-hygiene.sh       repository cleanliness audit
#   (d) tests/test-esp-and-initcpio.sh  4K FAT32 ESP image + elish-f2fs-resize hook
#       tests/test-boot-payload.sh      fail-closed ESP payload + boot_b MANIFEST mapping
#                                       (both run inside step (d), see esp_step)
#   (e) tests/test-privileged-modes.sh  setuid/setgid restore and archive gate
#   (f) tests/test-autorotate-toggle.sh Auto Rotate switch and the service behind it
#   (g) tests/test-f2fs-image.sh        first-boot f2fs gate (real mkfs/sload/fsck)
#
# That is 2 + 7 = 9 steps; the summary prints the real count.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
BUILD_ROOT=${BUILD_ROOT:-$REPO/.build}
STEPS=0
FAILED=0

step() {
    local name=$1
    shift
    STEPS=$((STEPS + 1))
    printf '\n########## %s ##########\n' "$name"
    if "$@"; then
        printf '[run] PASS %s\n' "$name"
    else
        local rc=$?
        FAILED=$((FAILED + 1))
        printf '[run] FAIL %s (rc=%d)\n' "$name" "$rc"
    fi
}

static_checks() {
    local rc=0 file
    shopt -s nullglob
    local shells=("$REPO"/scripts/*.sh "$REPO"/scripts/lib/*.sh "$REPO"/tests/*.sh \
                  "$REPO"/configs/rootfs/usr/lib/initcpio/install/* \
                  "$REPO"/configs/rootfs/usr/lib/initcpio/hooks/* \
                  "$REPO"/packages/local/elish-display-color/elish-hdr \
                  "$REPO"/packages/local/elish-display-color/elish-display-color \
                  "$REPO"/update.sh)
    shopt -u nullglob
    for file in "${shells[@]}"; do
        if bash -n "$file"; then
            printf '  ok  bash -n %s\n' "${file#$REPO/}"
        else
            printf '  FAIL bash -n %s\n' "${file#$REPO/}"
            rc=1
        fi
    done
    local makepkg_conf="$REPO/configs/makepkg/90-elish.conf"
    if [ -f "$makepkg_conf" ] && bash -n "$makepkg_conf"; then
        printf '  ok  bash -n configs/makepkg/90-elish.conf\n'
    else
        printf '  FAIL bash -n configs/makepkg/90-elish.conf\n'
        rc=1
    fi
    local pys=("$REPO"/scripts/*.py "$REPO"/scripts/lib/*.py \
               "$REPO"/configs/rootfs/usr/local/bin/elish-rotate \
               "$REPO"/packages/local/elish-display-color/generate-icc.py \
               "$REPO"/packages/local/elish-display-color/elish-display-color-app \
               "$REPO"/packages/local/elish-charge-control/elish-charge-control \
               "$REPO"/packages/local/elish-charge-control/elish-charge-control-app \
               "$REPO"/packages/local/elish-speaker-dsp/elish-speaker-dsp-ctl \
               "$REPO"/packages/local/elish-speaker-dsp/elish-speaker-dsp-app \
               "$REPO"/packages/local/elish-camera-bridge/elish-camera-bridge \
               "$REPO"/packages/local/elish-camera/elish-camera)
    for file in "${pys[@]}"; do
        [ -f "$file" ] || continue
        if PYTHONPYCACHEPREFIX="$BUILD_ROOT/pycache" python3 -m py_compile "$file"; then
            printf '  ok  py_compile %s\n' "${file#$REPO/}"
        else
            printf '  FAIL py_compile %s\n' "${file#$REPO/}"
            rc=1
        fi
    done
    for file in "$REPO"/configs/kernel/patches/*.patch; do
        if [ -s "$file" ] && grep -q '^--- ' "$file" && grep -q '^+++ ' "$file"; then
            printf '  ok  patch %s\n' "${file#$REPO/}"
        else
            printf '  FAIL patch %s (empty or missing unified diff headers)\n' "${file#$REPO/}"
            rc=1
        fi
    done

    # B-176 (device-verified 2026-12-12): the CS35L41 takes its system clock from a
    # PLL referenced to the ASP bit clock. The machine driver used to call only the
    # DAI-level set_sysclk (FS monitor), so REFCLK_FREQ stayed at 32.768 kHz and
    # PUP_DONE never asserted (8/8 amps at 0x2c04 = 0x10, sound only after retries).
    # The merged 0001 patch now sets the component clock inside the SINGLE
    # TERTIARY_TDM_RX_0 codec loop, checks both return values and defaults the
    # measured right_slot=1 (B-221: rx_mask=0x03 owns TDM slots 0/1, left=0,
    # right=1; the side comes from the DT sound-name-prefix L/R). The discarded
    # "drop GLOBAL_EN and retry" patch acted on
    # that false timeout and left every amp powered down: never ship it again.
    local slots_patch="$REPO/configs/kernel/patches/0001-sm8250-per-codec-tdm-slots.patch"
    local old_pup="$REPO/configs/kernel/patches/0008-cs35l41-retry-pup-after-dsp-start.patch"
    local split_patch="$REPO/configs/kernel/patches/0008-sm8250-cs35l41-set-component-sysclk.patch"
    local loops added_loops
    [ -f "$slots_patch" ] && loops=$(grep -c 'for_each_rtd_codec_dais' "$slots_patch") || loops=0
    [ -f "$slots_patch" ] && added_loops=$(grep -c '^+.*for_each_rtd_codec_dais' "$slots_patch") || added_loops=0
    if [ -e "$old_pup" ] || [ -e "$split_patch" ]; then
        printf '  FAIL the CS35L41 sysclk must live in 0001: %s / %s is back\n' \
            "$(basename "$old_pup")" "$(basename "$split_patch")"
        rc=1
    elif [ -s "$slots_patch" ] \
        && grep -q 'right_slot = 1' "$slots_patch" \
        && grep -q "prefix\[1\] == 'L'" "$slots_patch" \
        && ! grep -q 'sm8250_amp_addr' "$slots_patch" \
        && grep -q 'snd_soc_component_set_sysclk' "$slots_patch" \
        && grep -q 'CS35L41_CLKID_SCLK' "$slots_patch" \
        && grep -q 'TDM_BCLK_RATE' "$slots_patch" \
        && grep -q 'ret = snd_soc_dai_set_sysclk' "$slots_patch" \
        && grep -q '^+++ b/sound/soc/qcom/sm8250.c' "$slots_patch" \
        && [ "$loops" -le 2 ] && [ "$added_loops" -le 1 ] \
        && ! grep -rq 'drop_global_en' "$REPO/configs/kernel/patches"; then
        printf '  ok  merged per-codec TDM patch: right_slot=1, DT prefix L/R, checked DAI sysclk, component sysclk in one loop (B-176/B-221)\n'
    else
        printf '  FAIL 0001 is missing right_slot=1 / DT prefix L/R / checked set_sysclk / component sysclk in one TERTIARY loop (loops=%s added=%s)\n' \
            "${loops:-0}" "${added_loops:-0}"
        rc=1
    fi

    # pacman 7 downloads build sandboxes when the kernel offers Landlock; the
    # out-of-tree kernel now enables it, so pacman.conf must stop disabling the
    # sandbox (the old DisableSandbox line was the workaround for its absence).
    local landlock="$REPO/configs/kernel/fragments/80-landlock-sandbox.config"
    if [ -f "$landlock" ] && grep -qx 'CONFIG_SECURITY_LANDLOCK=y' "$landlock"; then
        printf '  ok  kernel fragment enables CONFIG_SECURITY_LANDLOCK=y\n'
    else
        printf '  FAIL configs/kernel/fragments/80-landlock-sandbox.config is missing CONFIG_SECURITY_LANDLOCK=y\n'
        rc=1
    fi

    local thinlto="$REPO/configs/kernel/fragments/95-elish-thinlto.config"
    if [ -f "$thinlto" ] && grep -qx 'CONFIG_LTO_CLANG_THIN=y' "$thinlto"; then
        printf '  ok  kernel fragment enables CONFIG_LTO_CLANG_THIN=y\n'
    else
        printf '  FAIL configs/kernel/fragments/95-elish-thinlto.config is missing CONFIG_LTO_CLANG_THIN=y\n'
        rc=1
    fi

    local camfrag="$REPO/configs/kernel/fragments/91-camera-support.config"
    if [ -f "$camfrag" ] \
        && grep -qx 'CONFIG_V4L2_FLASH_LED_CLASS=y' "$camfrag" \
        && grep -qx 'CONFIG_VIDEO_DW9714=m' "$camfrag"; then
        printf '  ok  kernel fragment enables V4L2 flash class and DW9714 VCM module (B-203)\n'
    else
        printf '  FAIL configs/kernel/fragments/91-camera-support.config missing CONFIG_V4L2_FLASH_LED_CLASS=y or CONFIG_VIDEO_DW9714=m\n'
        rc=1
    fi

    local dbgfrag="$REPO/configs/kernel/fragments/92-debug-observability.config"
    local dbgunit="$REPO/configs/rootfs/etc/systemd/system/elish-debug.service"
    local dbgbin="$REPO/configs/rootfs/usr/local/bin/elish-debug-mode"
    local dbgnm="$REPO/configs/rootfs/etc/NetworkManager/conf.d/20-usb0-unmanaged.conf"
    if [ -f "$dbgfrag" ] \
        && grep -qx 'CONFIG_DETECT_HUNG_TASK=y' "$dbgfrag" \
        && grep -qx 'CONFIG_DETECT_HUNG_TASK_BLOCKER=y' "$dbgfrag" \
        && grep -qx 'CONFIG_DEFAULT_HUNG_TASK_TIMEOUT=0' "$dbgfrag" \
        && grep -qx 'CONFIG_U_SERIAL_CONSOLE=y' "$dbgfrag" \
        && grep -qx 'CONFIG_NETCONSOLE=m' "$dbgfrag" \
        && grep -qx 'CONFIG_NETCONSOLE_DYNAMIC=y' "$dbgfrag" \
        && [ -f "$dbgunit" ] \
        && grep -qx 'ConditionKernelCommandLine=elish.debug=1' "$dbgunit" \
        && [ -x "$dbgbin" ] && bash -n "$dbgbin" \
        && [ -f "$dbgnm" ] && grep -q 'interface-name:usb0' "$dbgnm" \
        && [ "$(stat -c %a "$dbgfrag")" = 644 ] \
        && [ "$(stat -c %a "$dbgunit")" = 644 ] \
        && [ "$(stat -c %a "$dbgbin")" = 755 ] \
        && [ "$(stat -c %a "$dbgnm")" = 644 ] \
        && grep -q 'elish-debug\.service' "$REPO/scripts/build-rootfs.sh"; then
        printf '  ok  debug mode observability fragment, cmdline-gated service, USB ACM/ECM + netconsole helper wired\n'
    else
        printf '  FAIL debug mode kernel fragment, elish-debug.service, elish-debug-mode or build-rootfs wiring incomplete\n'
        rc=1
    fi

    local camyaml camyaml_ok=1
    for camyaml in ov13b10.yaml ov8856.yaml; do
        local yp="$REPO/packages/local/libcamera/$camyaml"
        if [ ! -f "$yp" ] \
            || [[ "$(stat -c %A "$yp")" != ???????r?? ]] \
            || ! grep -qx 'version: 1' "$yp" \
            || ! grep -Eq '^[[:space:]]+-[[:space:]]+BlackLevel:$' "$yp" \
            || ! grep -Eq '^[[:space:]]+blackLevel:[[:space:]]*4096$' "$yp" \
            || ! grep -Eq '^[[:space:]]+-[[:space:]]+Awb:$' "$yp" \
            || ! grep -Eq '^[[:space:]]+-[[:space:]]+Adjust:$' "$yp" \
            || ! grep -Eq '^[[:space:]]+-[[:space:]]+Agc:$' "$yp"; then
            printf '  FAIL libcamera tuning profile invalid, unreadable, or missing: %s\n' "${yp#$REPO/}"
            camyaml_ok=0
            rc=1
        fi
    done
    if [ "$camyaml_ok" -eq 1 ] \
        && grep -q 'usr\\/share\\/libcamera\\/' "$REPO/scripts/build-rootfs.sh" \
        && grep -q 'substr(\$1, 10, 1) != "x"' "$REPO/scripts/build-rootfs.sh"; then
        printf '  ok  libcamera simple IPA profiles present, world-readable, and tarball-guarded for files+dirs (ov13b10.yaml, ov8856.yaml; B-202)\n'
    elif [ "$camyaml_ok" -eq 1 ]; then
        printf '  FAIL scripts/build-rootfs.sh tarball readability check missing usr/share/libcamera/ or directory traverse check\n'
        rc=1
    fi

    if grep -qx 'umask 022' "$REPO/scripts/build-kernel.sh" \
        && grep -q 'flash-leds = <&rear_flash>;' "$REPO/scripts/build-kernel.sh" \
        && grep -q 'ov13b10_get_selection' "$REPO/scripts/build-kernel.sh" \
        && grep -q 'ov8856_get_selection' "$REPO/scripts/build-kernel.sh"; then
        printf '  ok  build-kernel.sh sets umask 022 and enforces 0010/0011 post-patch structural guards\n'
    else
        printf '  FAIL scripts/build-kernel.sh missing umask 022 or 0010/0011 post-patch guards\n'
        rc=1
    fi

    # elish-7.3.8 already carries the CHARGING_ENABLE_CMD ordering fix; 0013 must
    # not re-apply it or the patch fails on a pristine tarball in CI.
    local charge_patch="$REPO/configs/kernel/patches/0013-elish-fast-charge-safety.patch"
    if [ -f "$charge_patch" ] && ! grep -q 'CHARGING_ENABLE_CMD' "$charge_patch"; then
        printf '  ok  kernel 0013 does not duplicate the baseline CHARGING_ENABLE_CMD ordering\n'
    else
        printf '  FAIL kernel 0013 re-applies CHARGING_ENABLE_CMD ordering already in elish-7.3.8\n'
        rc=1
    fi

    # B-212: FPC finger press is a rising edge but lift is a falling edge on
    # GPIO23.  The DT IRQ must catch both edges, and libfprint must re-check
    # the TA finger-lost state on bounded slices because a single missed
    # sysfs notify otherwise blocks enrollment forever at "lift finger".
    local fpc_patch="$REPO/configs/kernel/patches/0025-elish-fpc-qsee-hw.patch"
    local fpc_wait_patch="$REPO/packages/local/libfprint/0005-fpcqsee-wait-hardening.patch"
    if [ -f "$fpc_patch" ] \
        && grep -q 'interrupts = <23 IRQ_TYPE_EDGE_BOTH>;' "$fpc_patch" \
        && ! grep -q 'interrupts = <23 IRQ_TYPE_EDGE_RISING>;' "$fpc_patch" \
        && [ -f "$fpc_wait_patch" ] \
        && grep -q 'fpc_qsee_sysfs_read_irq_count(sysfs_node, &latest)' "$fpc_wait_patch" \
        && grep -q 'ret == -ETIMEDOUT' "$fpc_wait_patch" \
        && grep -q 'sensor_probe_finger_state' "$fpc_wait_patch" \
        && grep -q 'cmd1=%d overruled' "$fpc_wait_patch" \
        && grep -q '0005-fpcqsee-wait-hardening.patch' "$REPO/packages/local/libfprint/PKGBUILD" \
        && [ -f "$REPO/packages/local/libfprint/0006-fpcqsee-always-on.patch" ] \
        && grep -q 'temp_hot_seconds = -1' "$REPO/packages/local/libfprint/0006-fpcqsee-always-on.patch" \
        && grep -q '0006-fpcqsee-always-on.patch' "$REPO/packages/local/libfprint/PKGBUILD" \
        && grep -q 'systemctl restart qsee-app-loader@fpcenu.service' "$REPO/packages/local/libfprint/fpcqsee-fprintd" \
        && grep -q 'attempt' "$REPO/packages/local/libfprint/fpcqsee-fprintd" \
        && grep -q 'FPC DTS must use IRQ_TYPE_EDGE_BOTH' "$REPO/scripts/build-kernel.sh"; then
        printf '  ok  FPC IRQ dual-edge, libfprint wait probe, always-on model and loader retry wired (B-212/B-213/B-214)\n'
    else
        printf '  FAIL FPC fixes missing: IRQ dual-edge, 0005 capture-probe lift, 0006 always-on or loader retry\n'
        rc=1
    fi

    # Keep standalone linux-elish PKGBUILD prepare() config assertions in sync
    # with configs/kernel/config-requirements and ensure each check fails closed
    # (makepkg's error() prints to stderr and returns 0, so `|| error` does not
    # abort prepare()).
    local kreq="$REPO/configs/kernel/config-requirements"
    local kpkg="$REPO/packages/local/linux-elish/PKGBUILD"
    if python3 - "$kreq" "$kpkg" <<'PY'; then
import re, sys
reqs = []
for raw in open(sys.argv[1]):
    line = raw.split("#", 1)[0].strip()
    if line:
        reqs.append(line)
pkg = open(sys.argv[2]).read()
m = re.search(r'^prepare\(\)\s*\{(.*?)^\}', pkg, re.M | re.S)
if not m:
    sys.exit("prepare() not found in PKGBUILD")
body = m.group(1)
missing = []
nonfatal = []
for req in reqs:
    pat = re.compile(
        r"grep\s+-qx\s+'" + re.escape(req) + r"'\s+\.config\s*\|\|\s*\{([^}]*)\}",
        re.S,
    )
    bm = pat.search(body)
    if not bm:
        if f"grep -qx '{req}' .config" in body:
            nonfatal.append(req)
        else:
            missing.append(req)
    elif "return 1" not in bm.group(1):
        nonfatal.append(req)
if missing or nonfatal:
    if missing:
        print("missing from PKGBUILD prepare():", ", ".join(missing), file=sys.stderr)
    if nonfatal:
        print("non-fatal check in PKGBUILD prepare() (missing return 1):", ", ".join(nonfatal), file=sys.stderr)
    sys.exit(1)
PY
        printf '  ok  linux-elish PKGBUILD prepare() fails closed on all config-requirements symbols\n'
    else
        printf '  FAIL linux-elish PKGBUILD prepare() config-requirements parity / fail-closed check\n'
        rc=1
    fi

    local pconf="$REPO/configs/rootfs/etc/pacman.conf"
    if grep -Eq '^IgnorePkg\s*=.*\blinux\b.*\blinux-headers\b' "$pconf" \
        && grep -Eq '^IgnorePkg\s*=.*\bpipewire-pulse\b.*\bwireplumber\b.*\blibpulse\b' "$pconf" \
        && grep -Eq '^IgnorePkg\s*=.*\blibcamera\b.*\blibcamera-ipa\b' "$pconf" \
        && grep -Eq '^NoExtract\s*=.*usr/share/alsa/ucm2/Xiaomi/elish/\*' "$pconf" \
        && grep -Eq '^NoExtract\s*=.*usr/lib/firmware/qcom/sm8250/xiaomi/elish/\*' "$pconf" \
        && ! grep -q 'usr/share/libcamera/ipa/simple/ov13b10\.yaml' "$pconf" \
        && ! grep -q 'usr/share/libcamera/ipa/simple/ov8856\.yaml' "$pconf"; then
        if grep -q '^[[:space:]]*DisableSandbox' "$pconf"; then
            printf '  FAIL pacman.conf still disables the download sandbox (DisableSandbox)\n'
            rc=1
        elif command -v pacman-conf >/dev/null 2>&1; then
            if pacman-conf --config "$pconf" IgnorePkg | grep -qx 'linux' \
                && pacman-conf --config "$pconf" IgnorePkg | grep -qx 'libssc' \
                && pacman-conf --config "$pconf" IgnorePkg | grep -qx 'libfprint' \
                && pacman-conf --config "$pconf" IgnorePkg | grep -qx 'pipewire-pulse' \
                && pacman-conf --config "$pconf" IgnorePkg | grep -qx 'wireplumber' \
                && pacman-conf --config "$pconf" IgnorePkg | grep -qx 'libpulse' \
                && pacman-conf --config "$pconf" IgnorePkg | grep -qx 'libcamera' \
                && pacman-conf --config "$pconf" IgnorePkg | grep -qx 'libcamera-ipa' \
                && pacman-conf --config "$pconf" NoExtract | grep -qxF 'usr/share/alsa/ucm2/Xiaomi/elish/*'; then
                printf '  ok  pacman.conf guards, sandbox enabled (pacman-conf validated)\n'
            else
                printf '  FAIL pacman.conf guards (pacman-conf check failed)\n'
                rc=1
            fi
        else
            printf '  ok  pacman.conf guards, sandbox enabled\n'
        fi
    else
        printf '  FAIL pacman.conf missing kernel/libcamera IgnorePkg or UCM/firmware NoExtract guards\n'
        rc=1
    fi

    # ESP /boot mount must not be masked by a stale boot.mount -> /dev/null link
    # (B-029 is handled by systemd.gpt_auto=no + boot.automount mask; masking
    # boot.mount itself blocks /etc/fstab from mounting PARTLABEL=esp at /boot).
    if [ -e "$REPO/configs/rootfs/etc/systemd/system/boot.mount" ] || [ -L "$REPO/configs/rootfs/etc/systemd/system/boot.mount" ]; then
        printf '  FAIL configs/rootfs/etc/systemd/system/boot.mount mask blocks /etc/fstab ESP /boot mount\n'
        rc=1
    elif grep -Eq '^PARTLABEL=esp[[:space:]]+/boot[[:space:]]+vfat\b' "$REPO/configs/rootfs/etc/fstab"; then
        printf '  ok  fstab mounts PARTLABEL=esp at /boot and boot.mount is not masked\n'
    else
        printf '  FAIL configs/rootfs/etc/fstab missing PARTLABEL=esp /boot vfat entry\n'
        rc=1
    fi

    # B-177 guard: build scripts must never use `mount --rbind` or `umount -l`
    # (shared peer-group propagation detaches host /dev/shm and /dev/pts).
    local bad_mounts
    bad_mounts=$(grep -rnE '(^|[^#])(\bmount\s+--rbind\b|\bumount\s+-l\b)' "$REPO/scripts" | grep -v ':[0-9]*:[[:space:]]*#' || true)
    if [ -n "$bad_mounts" ]; then
        printf '  FAIL unsafe mount --rbind or umount -l found in scripts/ (B-177):\n%s\n' "$bad_mounts"
        rc=1
    else
        printf '  ok  no unsafe mount --rbind or umount -l in scripts/ (B-177)\n'
    fi

    # D-010/B-145: sload.f2fs corrupted large files, so a default build-rootfs.sh
    # run must produce only the archive (+ boot/ESP) and the legacy sload image
    # stage must stay behind an explicit --with-sload.
    local brootfs="$REPO/scripts/build-rootfs.sh" brootfs_help
    # Capture --help once and grep the text: `bash --help | grep -q` exits 141
    # under pipefail whenever grep closes the pipe first, so that form fails at
    # random (measured: 141 0 141 141 0 over five identical runs). A here-string
    # keeps it pipe-free, so neither the failure nor the `!` inversion can race.
    brootfs_help=$(bash "$brootfs" --help 2>/dev/null || true)
    if grep -q '^SLOAD_IMAGE=0$' "$brootfs" \
        && grep -q '^    --with-sload)' "$brootfs" \
        && grep -q -- '--with-sload' <<< "$brootfs_help" \
        && ! grep -q 'default 16G' <<< "$brootfs_help"; then
        printf '  ok  build-rootfs.sh defaults to no sload.f2fs; the legacy stage is --with-sload only (D-010)\n'
    else
        printf '  FAIL build-rootfs.sh lost the archive-only default or the --with-sload opt-in (D-010/B-145)\n'
        rc=1
    fi

    # B-206: schedplace.service is masked in the shipped rootfs. Heavy compiles
    # were user-reported to freeze and force hard resets with it enabled, so it
    # stays installed only for manual opt-in and must never be enabled by the build.
    local scp_overlay="$REPO/configs/rootfs/etc/systemd/system/schedplace.service"
    if [ -L "$scp_overlay" ] && [ "$(readlink "$scp_overlay")" = /dev/null ] \
        && grep -q 'ln -sfn /dev/null "$unit_dir/schedplace.service"' "$brootfs" \
        && ! sed -n '/for u in NetworkManager\.service/,/; do$/p' "$brootfs" | grep -q 'schedplace\.service' \
        && grep -q 'die "schedplace.service is not masked to /dev/null"' "$brootfs" \
        && grep -q 'die "stale schedplace.service enablement link present: $stale"' "$brootfs"; then
        printf '  ok  schedplace.service masked to /dev/null in overlay and build-rootfs.sh (B-206)\n'
    else
        printf '  FAIL schedplace.service must be masked to /dev/null and never enabled by build-rootfs.sh (B-206)\n'
        rc=1
    fi

    # Local packages replace the repo build in place; stale directories the old
    # package owned must be pruned when empty (libssc left
    # /usr/lib/installed-tests/libssc unowned after moving to /usr/libexec).
    if grep -q 'owned-elsewhere.txt' "$brootfs" \
        && grep -q 'rmdir -- "$TREE/$stale_dir" 2>/dev/null || true' "$brootfs"; then
        printf '  ok  local package replacement prunes stale empty owned directories\n'
    else
        printf '  FAIL build-rootfs.sh no longer prunes stale directories from replaced packages\n'
        rc=1
    fi

    # Audit #2 / B-227: every local PKGBUILD is SHA-pinned (no SKIP) and
    # build-local-pkgs.sh + local PKGBUILDs never fetch volatile git-host
    # auto-generated archives (which drift across CDN/server upgrades).
    # linux-elish/PKGBUILD keeps a sha512-pinned _v4l2lb_url only for
    # standalone on-device makepkg outside build-local-pkgs.sh.
    local pkgbuild skips=0 dyn_urls="" dyn_hits=""
    if grep -q '^depends=.*python.*python-gobject' "$REPO/packages/local/libssc/PKGBUILD"; then
        printf '  ok  libssc declares python and python-gobject for its packaged Python server/tests (B-215)\n'
    else
        printf '  FAIL libssc missing python/python-gobject runtime depends (B-215)\n'
        rc=1
    fi

    for pkgbuild in "$REPO"/packages/local/*/PKGBUILD; do
        if grep -qE "'SKIP'|\"SKIP\"" "$pkgbuild"; then
            printf '  FAIL %s still has an unpinned SKIP checksum\n' "${pkgbuild#$REPO/}"
            skips=$((skips + 1))
            rc=1
        fi
    done
    [ "$skips" -eq 0 ] && printf '  ok  all packages/local/*/PKGBUILD sources are SHA-pinned (no SKIP)\n'

    local dyn_re='/-/archive/|github\.com/.*/archive/|codeberg\.org/.*/archive/'
    dyn_hits=$(grep -nE "$dyn_re" "$REPO/scripts/build-local-pkgs.sh" || true)
    [ -n "$dyn_hits" ] && dyn_urls="scripts/build-local-pkgs.sh:$dyn_hits"$'\n'
    for pkgbuild in "$REPO"/packages/local/*/PKGBUILD; do
        [ "$pkgbuild" = "$REPO/packages/local/linux-elish/PKGBUILD" ] && continue
        dyn_hits=$(grep -nE "$dyn_re" "$pkgbuild" || true)
        [ -n "$dyn_hits" ] && dyn_urls="${dyn_urls}${pkgbuild#$REPO/}:$dyn_hits"$'\n'
    done
    if [ -z "$dyn_urls" ]; then
        printf '  ok  build-local-pkgs.sh and local PKGBUILDs use no dynamic git archive URLs (B-227)\n'
    else
        printf '  FAIL dynamic git archive URLs found (B-227):\n%s' "$dyn_urls"
        rc=1
    fi

    # Bilingual README: English is the default entry point, Chinese is the mirror,
    # and README.md must stay a relative symlink so the two never drift apart.
    local en="$REPO/English-README.md" zh="$REPO/SChinese-README.md"
    if [ -L "$REPO/README.md" ] && [ "$(readlink "$REPO/README.md")" = "English-README.md" ] \
        && [ -f "$en" ] && [ -f "$zh" ] \
        && head -n 5 "$en" | grep -q '^#' \
        && head -n 5 "$en" | grep -q 'SChinese-README.md' \
        && head -n 5 "$zh" | grep -q 'English-README.md'; then
        printf '  ok  README.md -> English-README.md, SChinese-README.md mirror, switch links in lines 1-5\n'
    else
        printf '  FAIL README layout: README.md must be a relative symlink to English-README.md with a Chinese mirror and switch links in lines 1-5\n'
        rc=1
    fi

    # Audit #14: the flash policy cites docs/decisions.md; the record has to exist.
    local decisions="$REPO/docs/decisions.md" missing_decisions=""
    if [ -f "$decisions" ]; then
        for d in D-009 D-010 D-013 D-018 D-019; do
            grep -q "$d" "$decisions" || missing_decisions="$missing_decisions $d"
        done
        if [ -z "$missing_decisions" ]; then
            printf '  ok  docs/decisions.md records D-009 D-010 D-013 D-018 D-019\n'
        else
            printf '  FAIL docs/decisions.md is missing:%s\n' "$missing_decisions"
            rc=1
        fi
    else
        printf '  FAIL docs/decisions.md is missing (the flash policy and initramfs cite it)\n'
        rc=1
    fi

    # Leftovers from the pre-U-Boot architecture must not come back.
    local leftover
    for leftover in \
        "configs/rootfs/usr/share/elish/wifi-profile.nmconnection.template" \
        "configs/rootfs/usr/share/hexagonrpcd/hexagonrpcd-sdsp.conf" \
        "INSTALL.md" \
        "docs/handoff-gnome-branch.md"; do
        if [ -e "$REPO/$leftover" ]; then
            printf '  FAIL leftover still present: %s\n' "$leftover"
            rc=1
        fi
    done
    printf '  ok  removed leftovers stay removed (wifi template, hexagonrpcd config, INSTALL.md, handoff doc)\n'

    local obsolete="table[t]-shell|nir[i]|mang[o]|wvk[b]d|seat[d]|getty@tt[y]1" status=0
    grep -rnE "$obsolete" "$REPO/scripts" "$REPO/tests" "$REPO/configs" || status=$?
    if [ "$status" -ne 1 ]; then
        printf '  FAIL removed desktop references or grep error\n'
        rc=1
    fi

    # UCM fixed speaker gain for the arch4elish speaker stack: the eight CS35L41
    # digital volumes sit at 800 (-2.125 dB) with Analog PCM Volume 20; DSP1
    # preload, DRE and the K81 calibration firmware stay on (B-036).  The old
    # B-174 value 865 (+6 dB) is deliberately not kept: the new kernel bitwidth
    # and compressor path uses the reference-validated 800/20 gain contract.
    local ucm="$REPO/configs/rootfs/usr/share/alsa/ucm2/Xiaomi/elish/HiFi.conf"
    local dig ana pre dre src
    dig=$(grep -c "Digital PCM Volume' 800\"" "$ucm")
    ana=$(grep -c "Analog PCM Volume' 20\"" "$ucm")
    pre=$(grep -c "DSP1 Preload Switch' 1\"" "$ucm")
    dre=$(grep -c "DRE Switch' 1\"" "$ucm")
    src=$(grep -c "PCM Source' DSP\"" "$ucm")
    if [ "$dig" = 8 ] && [ "$ana" = 8 ] && [ "$pre" = 8 ] && [ "$dre" = 8 ] \
        && [ "$src" = 8 ] && ! grep -q "Digital PCM Volume' 865" "$ucm" \
        && ! grep -q "Digital PCM Volume' 913" "$ucm" \
        && ! grep -q "Digital PCM Volume' 817" "$ucm"; then
        printf '  ok  elish UCM speaker gain (8x digital 800, 8x analog 20, protection on)\n'
    else
        printf '  FAIL elish UCM speaker gain: digital=%s analog=%s preload=%s dre=%s source=%s (want 8/8/8/8/8, no 865/913/817; see docs/audio.md)\n' \
            "$dig" "$ana" "$pre" "$dre" "$src"
        rc=1
    fi

    # Every CLI the workflows call must still answer --help, so a renamed flag
    # fails here instead of mid-release.
    local helper
    for helper in setup-waydroid-touch.sh check-f2fs-image.sh build-uboot.sh \
                  build-kernel-pkg.sh make-esp-image.sh \
                  check-kernel-patches.sh check-local-pkgs-cache.sh \
                  check-kernel-headers.sh chroot-dev.sh make-aarch64-chroot.sh verify-boot-payload.sh \
                  check-kernel-config.sh check-kernel-quality.sh check-package-quality.sh \
                  publish-pacman-repo.sh split-release-assets.sh; do
        if [ ! -f "$REPO/scripts/$helper" ]; then
            printf '  FAIL scripts/%s is missing\n' "$helper"
            rc=1
        elif bash "$REPO/scripts/$helper" --help >/dev/null 2>&1; then
            printf '  ok  %s --help\n' "$helper"
        else
            printf '  FAIL %s --help\n' "$helper"
            rc=1
        fi
    done

    # The provenance gates that decide "is the cached build really built from this
    # tree", plus workflow/local step parity: the kernel patch series (partial/fuzzy
    # applies, stale stamps), the local package cache (stale or untracked packages
    # reaching the rootfs), the kernel headers (aarch64 package carrying build-host
    # Kbuild helpers, B-183) and the workflow step order (AGENTS.md §9).
    # They keep their own fixtures, so they stay a sub-step to hold the printed
    # step count stable.
    local provenance
    for provenance in test-kernel-patch-gate.sh test-local-pkgs-cache.sh \
                      test-fetch-git-archive.sh test-boot-stage-inputs.sh \
                      test-elf-arch-gate.sh \
                      test-kernel-headers.sh test-external-module.sh test-build-parity.sh \
                      test-manifest-provenance.sh test-release-preflight.sh \
                      test-pacman-repo.sh test-charge-control.sh test-gps-airoha.sh \
                      test-speaker-dsp.sh test-display-color.sh test-camera-stack.sh \
                      test-glycin-jxl-guard.sh test-f2fs-loop-guard.sh test-update-script.sh \
                      test-split-release-assets.sh test-os-switch.sh; do
        if bash "$REPO/tests/$provenance"; then
            printf '  ok  %s\n' "$provenance"
        else
            printf '  FAIL %s\n' "$provenance"
            rc=1
        fi
    done
    if PYTHONDONTWRITEBYTECODE=1 python3 "$HERE/test-android-switcher.py"; then
        printf '  ok  test-android-switcher.py\n'
    else
        printf '  FAIL test-android-switcher.py\n'
        rc=1
    fi
    return "$rc"
}

printf '== elish test suite: %s ==\n' "$REPO"

# Step (d) runs two scripts: the ESP/initcpio behaviour test and the boot payload
# verifier the release and both workflows call. Keeping them in one printed step
# preserves the documented 9-step count (AGENTS.md 7).
esp_step() {
    local rc=0
    bash "$HERE/test-esp-and-initcpio.sh" || rc=1
    bash "$HERE/test-boot-payload.sh" || rc=1
    return "$rc"
}

step "static checks (bash -n, py_compile, policy assertions)" static_checks
step "drzee repository and bootstrap dependency resolution" python3 "$HERE/test-drzee-resolve.py"
step "(a) boot image v0 build + verify (U-Boot empty ramdisk)" bash "$HERE/test-bootimg.sh"
step "(b) flash whitelist (boot_b/esp/linux) / dry-run / size gate" bash "$HERE/test-flash-safety.sh"
step "(c) repository hygiene audit" bash "$HERE/test-hygiene.sh"
step "(d) ESP image build + elish-f2fs-resize initcpio hook + boot payload" esp_step
step "(e) setuid/setgid restoration and archive gate" bash "$HERE/test-privileged-modes.sh"
step "(f) auto-rotate switch wiring and service gating" bash "$HERE/test-autorotate-toggle.sh"
step "(g) first-boot f2fs image gate" bash "$HERE/test-f2fs-image.sh"

printf '\n== run.sh summary: %d step(s), %d failed ==\n' "$STEPS" "$FAILED"
[ "$FAILED" -eq 0 ] || exit 1
printf 'ALL TESTS PASSED\n'
