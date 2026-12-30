#!/usr/bin/env bash
# Offline regression test for the xiaomi-elish camera stack:
#   - libcamera Simple/SoftISP tuning profiles (ov13b10.yaml w/ LSC & AF, ov8856.yaml)
#   - udev rules for rear EEPROM LSC + PM8150L flash LED
#   - v4l2loopback module load/options and WirePlumber dedup rule
#   - elish-camera-bridge syntax, self-test, systemd unit, PKGBUILD
#   - elish-camera syntax, self-test, desktop entry, PKGBUILD
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"

emit "test-camera-stack: tuning YAMLs and hardware configs"
python3 - "$REPO" <<'PY'
import sys, pathlib, yaml
repo = pathlib.Path(sys.argv[1])
ov13 = yaml.safe_load((repo / "packages/local/libcamera/ov13b10.yaml").read_text())
algs = {next(iter(a)): (a[next(iter(a))] or {}) for a in ov13["algorithms"]}
assert "Lsc" in algs, "ov13b10.yaml missing Lsc"
assert algs["Lsc"]["eepromPath"] == "/sys/bus/i2c/devices/20-0051/eeprom"
assert algs["Lsc"]["offset"] == 108
assert "Af" in algs, "ov13b10.yaml missing Af"
assert 180 <= algs["Af"]["minPosition"] < algs["Af"]["maxPosition"] <= 760
assert algs["Af"]["retriggerDropRatio"] >= 0.25

ov88 = yaml.safe_load((repo / "packages/local/libcamera/ov8856.yaml").read_text())
algs88 = {next(iter(a)): (a[next(iter(a))] or {}) for a in ov88["algorithms"]}
assert "Ccm" in algs88 and "BlackLevel" in algs88
print("ok")
PY
[ $? -eq 0 ] && pass "ov13b10.yaml and ov8856.yaml validated (Lsc + Af + Ccm)" || bad "camera YAML validation failed"

assert_contains "udev grants video read on rear EEPROM" 'KERNEL=="20-0051"' \
    "$REPO/packages/local/libcamera/82-elish-camera-hw.rules"
assert_contains "udev grants video write on white:flash" 'KERNEL=="white:flash"' \
    "$REPO/packages/local/libcamera/82-elish-camera-hw.rules"
assert_contains "libcamera ships configuration.yaml" "mode: gpu" \
    "$REPO/packages/local/libcamera/configuration.yaml"
assert_contains "modules-load enables v4l2loopback" "v4l2loopback" \
    "$REPO/packages/local/elish-camera-bridge/elish-v4l2loopback.conf"
assert_contains "modprobe creates video20/video21 exclusive_caps" "video_nr=20,21" \
    "$REPO/packages/local/elish-camera-bridge/60-elish-v4l2loopback.conf"
assert_contains "modprobe sets exclusive_caps=1,1" "exclusive_caps=1,1" \
    "$REPO/packages/local/elish-camera-bridge/60-elish-v4l2loopback.conf"
assert_contains "WirePlumber hides /dev/video20" "/dev/video20" \
    "$REPO/packages/local/elish-camera-bridge/62-elish-v4l2loopback-hide.conf"
assert_contains "WirePlumber hides /dev/video21" "/dev/video21" \
    "$REPO/packages/local/elish-camera-bridge/62-elish-v4l2loopback-hide.conf"

for dup in \
    "$REPO/configs/rootfs/etc/libcamera/configuration.yaml" \
    "$REPO/configs/rootfs/usr/share/libcamera/ipa/simple/ov13b10.yaml" \
    "$REPO/configs/rootfs/usr/share/libcamera/ipa/simple/ov8856.yaml" \
    "$REPO/configs/rootfs/usr/lib/udev/rules.d/82-elish-camera-hw.rules" \
    "$REPO/configs/rootfs/etc/modules-load.d/elish-v4l2loopback.conf" \
    "$REPO/configs/rootfs/etc/modprobe.d/60-elish-v4l2loopback.conf" \
    "$REPO/configs/rootfs/etc/wireplumber/wireplumber.conf.d/62-elish-v4l2loopback-hide.conf"; do
    assert_file_absent "no duplicate in configs/rootfs: ${dup#$REPO/}" "$dup"
done

for pkg in libcamera elish-camera-bridge elish-camera; do
    if python3 - "$REPO/packages/local/$pkg" <<'PY'
import hashlib, os, re, sys
d = sys.argv[1]
txt = open(os.path.join(d, "PKGBUILD")).read()
sources = re.findall(r"['\"]([^'\"]+)['\"]", txt.split("source=(")[1].split(")")[0])
sums = re.findall(r"['\"]([0-9a-f]{64})['\"]", txt.split("sha256sums=(")[1].split(")")[0])
assert len(sources) == len(sums), (d, len(sources), len(sums))
checked = 0
for name, expected in zip(sources, sums):
    p = os.path.join(d, name)
    if not os.path.exists(p):
        continue
    actual = hashlib.sha256(open(p, "rb").read()).hexdigest()
    assert actual == expected, f"{d}/{name}: {actual} != {expected}"
    checked += 1
assert checked > 0, f"no local files checked in {d}"
PY
    then
        pass "$pkg PKGBUILD sha256sums match checked-in files"
    else
        bad "$pkg PKGBUILD sha256sums mismatch"
    fi
done

emit "test-camera-stack: elish-camera-bridge"
if python3 "$REPO/packages/local/elish-camera-bridge/elish-camera-bridge" --self-test >/dev/null 2>&1; then
    pass "elish-camera-bridge --self-test passed"
else
    bad "elish-camera-bridge --self-test failed"
fi
assert_contains "bridge serializes active camera slots (B-226)" "_other_active_slot" \
    "$REPO/packages/local/elish-camera-bridge/elish-camera-bridge"
assert_contains "bridge supports fast handoff and wake on stop (B-226)" "_wake_waiting_slots" \
    "$REPO/packages/local/elish-camera-bridge/elish-camera-bridge"
assert_contains "bridge retries transient failures with capped backoff (B-226)" "compute_retry_delay_ms" \
    "$REPO/packages/local/elish-camera-bridge/elish-camera-bridge"
assert_contains "bridge self-test covers overlapping-open repro (B-226)" "_test_overlapping_open_handoff" \
    "$REPO/packages/local/elish-camera-bridge/elish-camera-bridge"
assert_contains "bridge PKGBUILD name" "pkgname=elish-camera-bridge" \
    "$REPO/packages/local/elish-camera-bridge/PKGBUILD"
assert_contains "bridge unit ExecStart" "ExecStart=/usr/local/bin/elish-camera-bridge" \
    "$REPO/packages/local/elish-camera-bridge/elish-camera-bridge.service"

emit "test-camera-stack: elish-camera"
if python3 "$REPO/packages/local/elish-camera/elish-camera" --self-test >/dev/null 2>&1; then
    pass "elish-camera --self-test passed"
else
    bad "elish-camera --self-test failed"
fi
assert_contains "camera PKGBUILD name" "pkgname=elish-camera" \
    "$REPO/packages/local/elish-camera/PKGBUILD"
assert_contains "camera desktop Exec" "Exec=/usr/local/bin/elish-camera" \
    "$REPO/packages/local/elish-camera/org.elish.Camera.desktop"
assert_contains "camera engine supports 13MP rear" "4200" \
    "$REPO/packages/local/elish-camera/elish-camera-engine.cpp"
assert_contains "camera engine supports 8MP front" "3272" \
    "$REPO/packages/local/elish-camera/elish-camera-engine.cpp"
assert_contains "camera engine writes EXIF APP1" "JPEG_APP0 + 1" \
    "$REPO/packages/local/elish-camera/elish-camera-engine.cpp"

emit "test-camera-stack: build and CI wiring"
assert_contains "build-local-pkgs includes elish-camera-bridge" "elish-camera-bridge" \
    "$REPO/scripts/build-local-pkgs.sh"
assert_contains "build-local-pkgs includes elish-camera" "elish-camera" \
    "$REPO/scripts/build-local-pkgs.sh"
assert_contains "build-local-pkgs extracts libcamera into chroot" '"$name" = "libcamera"' \
    "$REPO/scripts/build-local-pkgs.sh"
assert_contains "build-rootfs enables elish-camera-bridge.service" \
    "enable_user_unit_link elish-camera-bridge.service" \
    "$REPO/scripts/build-rootfs.sh"
assert_contains "publish-pacman expects 23 packages" '[ "${#repo_pkgs[@]}" -eq 23 ]' \
    "$REPO/.github/workflows/publish-pacman.yml"
assert_contains "build-kernel builds v4l2loopback" "build_v4l2loopback_module" \
    "$REPO/scripts/build-kernel.sh"
assert_contains "linux-elish provides V4L2LOOPBACK-MODULE" "V4L2LOOPBACK-MODULE" \
    "$REPO/packages/local/linux-elish/PKGBUILD"

summary "test-camera-stack"
