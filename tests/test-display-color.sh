#!/usr/bin/env bash
# Host regression checks for v1 stock display color calibration:
#   - kernel patches 0028/0029 present in series with expected symbols/sequences
#   - generate-icc.py produces 10 deterministic, spec-valid ICC v2.4 profiles
#   - real lcms2 (transicc) transform sanity when transicc is installed
#   - elish-display-color CLI exercised against mock colormgr/gsettings/DT/sysfs
#   - user unit and build-rootfs.sh wiring present
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
. "$HERE/lib.sh"

WORK=$(mktemp -d "${TMPDIR:-/var/tmp}/elish-dispcolor.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

PAT="$REPO/configs/kernel/patches"
SERIES="$PAT/series"
P28="$PAT/0028-drm-msm-dpu-fix-ctm-s3-15-sign-conversion.patch"
P29="$PAT/0029-drm-panel-nt36523-add-elish-cabc-mode.patch"
P30="$PAT/0030-drm-msm-dpu-hdr-500nit-pq-p3-tonemap.patch"
P05="$PAT/0005-drm-msm-dsi-publish-hdr-capabilities.patch"
PKG_DIR="$REPO/packages/local/elish-display-color"
HDR_CLI="$PKG_DIR/elish-hdr"
GEN="$PKG_DIR/generate-icc.py"
CLI="$PKG_DIR/elish-display-color"
APP="$PKG_DIR/elish-display-color-app"
UNIT="$PKG_DIR/elish-display-color.service"
POLKIT_RULE="$PKG_DIR/50-elish-colord.rules"
UDEV_RULE="$PKG_DIR/82-elish-panel-cabc.rules"
DESKTOP="$PKG_DIR/org.elish.DisplayColor.desktop"
PKGBUILD="$PKG_DIR/PKGBUILD"
INSTALL_SH="$PKG_DIR/elish-display-color.install"
ROOTFS_SH="$REPO/scripts/build-rootfs.sh"

emit "kernel patches 0028 and 0029"
assert_eq "0028 exists" 0 "$([ -s "$P28" ]; echo $?)"
assert_eq "0029 exists" 0 "$([ -s "$P29" ]; echo $?)"
assert_contains "0028 listed in series" "0028-drm-msm-dpu-fix-ctm-s3-15-sign-conversion.patch" "$SERIES"
assert_contains "0029 listed in series" "0029-drm-panel-nt36523-add-elish-cabc-mode.patch" "$SERIES"
assert_contains "0028 uses drm_color_ctm_s31_32_to_qm_n" "drm_color_ctm_s31_32_to_qm_n" "$P28"
assert_contains "0028 uses BIT_ULL(63) sign-magnitude" "BIT_ULL(63)" "$P28"
assert_contains "0028 maps row-major cfg->r.g from ctm->matrix[1]" \
    "cfg->r.g = dpu_crtc_convert_s3_15(ctm->matrix[1])" "$P28"
assert_contains "0028 maps row-major cfg->g.r from ctm->matrix[3]" \
    "cfg->g.r = dpu_crtc_convert_s3_15(ctm->matrix[3])" "$P28"
if grep -q 'drm_atomic_helper_legacy_gamma_set' "$P28"; then
    bad "0028 must not reference removed drm_atomic_helper_legacy_gamma_set"
else
    pass "0028 omits removed drm_atomic_helper_legacy_gamma_set"
fi
assert_contains "0029 exposes cabc_mode" "cabc_mode" "$P29"
assert_contains "0029 exposes cabc_available_modes" "cabc_available_modes" "$P29"
assert_contains "0029 includes stock CABC off unlock 0xb9 0x04" "0xb9, 0x04" "$P29"
assert_contains "0029 includes stock CABC off write 0x55 0x00" "0x55, 0x00" "$P29"
assert_contains "0029 includes stock CABC off lock 0xb9 0x02" "0xb9, 0x02" "$P29"
assert_contains "0029 includes CABC UI write 0x55 0x01" "0x55, 0x01" "$P29"
assert_contains "0029 includes CABC still write 0x55 0x02" "0x55, 0x02" "$P29"
assert_contains "0029 includes CABC moving write 0x55 0x03" "0x55, 0x03" "$P29"
assert_eq "0030 exists" 0 "$([ -s "$P30" ]; echo $?)"
assert_contains "0030 listed in series" "0030-drm-msm-dpu-hdr-500nit-pq-p3-tonemap.patch" "$SERIES"
assert_contains "0030 defines dpu_hdr_pq_500" "dpu_hdr_pq_500" "$P30"
assert_contains "0030 defines dpu_hdr_bt2020_to_p3" "dpu_hdr_bt2020_to_p3" "$P30"
assert_contains "0030 gates auto mode on ST.2084" "HDMI_EOTF_SMPTE_ST2084" "$P30"
assert_contains "0030 defaults hdr_curve to 4" "hdr_curve = 4;" "$P30"
assert_contains "0030 overrides lingering gamma_lut via hdr_use_gc" "hdr_use_gc" "$P30"
assert_contains "0030 exposes runtime hdr_pcc module parameter" "module_param(hdr_pcc" "$P30"
assert_contains "0030 gates HDR PCC on hdr && hdr_pcc" "else if (hdr && hdr_pcc)" "$P30"

emit "patch 0005 EDID stock 500 cd/m^2 and P3 primaries"
if python3 - "$P05" <<'PY'
import re, sys
txt = open(sys.argv[1]).read()
hexes = re.findall(r'0x([0-9a-fA-F]{2})', txt.split("elish_hdr_edid[] = {")[1].split("};")[0])
b = [int(x, 16) for x in hexes]
assert len(b) == 256
assert sum(b[:128]) % 256 == 0, "base checksum"
assert sum(b[128:]) % 256 == 0, "ext checksum"
assert b[136] == 0x6a and b[137] == 0x6a, f"expected 0x6a 0x6a, got {b[136]:#x} {b[137]:#x}"
rx = ((b[27] << 2) | ((b[25] >> 6) & 3)) / 1024.0
ry = ((b[28] << 2) | ((b[25] >> 4) & 3)) / 1024.0
wx = ((b[33] << 2) | ((b[26] >> 2) & 3)) / 1024.0
wy = ((b[34] << 2) | ((b[26] >> 0) & 3)) / 1024.0
assert rx + ry < 1.01 and 0.65 <= rx <= 0.72 and 0.30 <= wx <= 0.33, (rx, ry, wx, wy)
PY
then
    pass "0005 EDID checksums pass, peak=0x6a (496.7 cd/m^2), P3 primaries valid"
else
    bad "0005 EDID validation failed"
fi

emit "ICC v2.4 generator determinism and structure"
if python3 "$GEN" --out "$WORK/icc1" --with-luts --verify && python3 "$GEN" --out "$WORK/icc2" --with-luts --verify; then
    pass "generate-icc.py --with-luts --verify succeeds for both runs"
else
    bad "generate-icc.py --with-luts --verify failed"
fi
assert_eq "generates exactly 10 ICC files" "10" \
    "$(find "$WORK/icc1" -maxdepth 1 -name 'elish-*.icc' | wc -l | tr -d ' ')"
assert_eq "generates exactly 5 .cube LUT files" "5" \
    "$(find "$WORK/icc1" -maxdepth 1 -name 'elish-*.cube' | wc -l | tr -d ' ')"
if diff -rq "$WORK/icc1" "$WORK/icc2" >/dev/null 2>&1; then
    pass "ICC output is byte-for-byte deterministic"
else
    bad "ICC output differs between identical runs"
fi

if python3 - "$WORK/icc1" <<'PY'
import os, struct, sys
d = sys.argv[1]
expect = {
    "elish-boe-original-srgb.icc": (65535, 63998, 58873),
    "elish-csot-original-srgb.icc": (65535, 63229, 59898),
}
for name, end in expect.items():
    data = open(os.path.join(d, name), "rb").read()
    tc = struct.unpack_from(">I", data, 128)[0]
    tags = {}
    for i in range(tc):
        sig, off, ln = struct.unpack_from(">4sII", data, 132 + i * 12)
        tags[sig] = data[off:off+ln]
    vcgt = tags[b"vcgt"]
    got = tuple(struct.unpack_from(">H", vcgt, 18 + ch * 512 + 255 * 2)[0] for ch in range(3))
    assert got == end, f"{name}: vcgt end {got} != {end}"
PY
then
    pass "BOE and CSOT original-srgb VCGT endpoints match HyperOS 1 QDCM"
else
    bad "VCGT endpoint verification failed"
fi

if command -v transicc >/dev/null 2>&1; then
    emit "lcms2 transicc transform sanity"
    red_orig=$(printf '255 0 0\n' | transicc -i '*sRGB' -o "$WORK/icc1/elish-csot-original-srgb.icc" -b -t 0 | awk '/^R=/{sub(/^R=/,"",$1); print int($1)}')
    white_orig=$(printf '255 255 255\n' | transicc -i '*sRGB' -o "$WORK/icc1/elish-csot-original-srgb.icc" -b -t 0 | awk '/^R=/{sub(/^R=/,"",$1); sub(/^G=/,"",$2); sub(/^B=/,"",$3); print int($1+0.5)","int($2+0.5)","int($3+0.5)}')
    red_vivid=$(printf '255 0 0\n' | transicc -i '*sRGB' -o "$WORK/icc1/elish-csot-vivid.icc" -b -t 0 | awk '/^R=/{sub(/^R=/,"",$1); print int($1)}')
    if [ "${red_orig:-0}" -ge 220 ] && [ "${red_orig:-0}" -le 235 ]; then
        pass "csot-original-srgb clamps sRGB red into wide gamut (R=$red_orig)"
    else
        bad "csot-original-srgb red out of expected range 220..235: got '$red_orig'"
    fi
    if [ "${red_vivid:-0}" -gt "${red_orig:-0}" ]; then
        pass "csot-vivid stays more saturated than original-srgb (R=$red_vivid > $red_orig)"
    else
        bad "csot-vivid red ($red_vivid) not greater than original-srgb ($red_orig)"
    fi
    assert_eq "csot-original-srgb preserves D50 white (255,255,255)" "255,255,255" "$white_orig"
else
    pass "transicc not installed on host (skipping lcms2 check)"
fi

emit "elish-display-color CLI (mocked colormgr, gsettings, DT, sysfs)"
MOCKBIN="$WORK/bin"
DT="$WORK/dt/soc@0/dsi-panel"
SYSFS="$WORK/sysfs/dsi0"
mkdir -p "$MOCKBIN" "$DT" "$SYSFS"
printf 'xiaomi,elish-csot-nt36523\0novatek,nt36523\0' > "$DT/compatible"
printf 'off\n' > "$SYSFS/cabc_mode"
LOG="$WORK/calls.log"
: > "$LOG"

cat > "$MOCKBIN/colormgr" <<EOF
#!/usr/bin/env bash
printf 'colormgr %s\n' "\$*" >> "$LOG"
case "\$1" in
    get-devices-by-kind)
        cat <<'OUT'
Object Path:   /org/freedesktop/ColorManager/devices/xrandr_DSI_1
Device ID:     xrandr-DSI-1
Enabled:       Yes
OUT
        if [ -f "$WORK/default.profile" ]; then
            printf 'Profile 1:     %s\n' "\$(cat "$WORK/default.profile")"
        fi
        ;;
    device-make-profile-default)
        printf '%s\n' "\$3" > "$WORK/default.profile"
        ;;
    device-set-enabled)
        if [ "\$3" = "false" ]; then
            rm -f "$WORK/default.profile"
        fi
        ;;
    find-profile-by-filename)
        if [ -f "$WORK/imported.\$(basename "\$2")" ]; then
            printf 'Profile ID:    icc-mock-001\n'
        else
            exit 1
        fi
        ;;
    import-profile)
        touch "$WORK/imported.\$(basename "\$2")"
        ;;
esac
EOF
cat > "$MOCKBIN/gsettings" <<EOF
#!/usr/bin/env bash
printf 'gsettings %s\n' "\$*" >> "$LOG"
case "\$1" in
    get)
        case "\$3" in
            night-light-enabled) echo "false" ;;
            night-light-temperature) echo "uint32 4700" ;;
        esac
        ;;
esac
EOF
chmod +x "$MOCKBIN/colormgr" "$MOCKBIN/gsettings"

ENV_ARGS=(
    "PATH=$MOCKBIN:$PATH"
    "ELISH_DISPLAY_BACKEND=colord"
    "ELISH_DISPLAY_DSI_OF_GLOB=/nonexistent/elish-dsi-*/of_node/compatible"
    "ELISH_DISPLAY_DT_ROOT=$WORK/dt"
    "ELISH_DISPLAY_ICC_DIR=$WORK/icc1"
    "ELISH_DISPLAY_GEN=$GEN"
    "ELISH_DISPLAY_CONF=$WORK/display.conf"
    "ELISH_DISPLAY_CABC_GLOB=$SYSFS/cabc_mode"
)

env "${ENV_ARGS[@]}" bash "$CLI" --help >/dev/null 2>&1
assert_eq "--help exits 2 with usage" 2 $?

out=$(env "${ENV_ARGS[@]}" bash "$CLI" status)
if printf '%s\n' "$out" | grep -q 'panel: csot' && printf '%s\n' "$out" | grep -q '10 profiles'; then
    pass "status detects csot panel and 10 profiles"
else
    bad "unexpected status output: $out"
fi

if env "${ENV_ARGS[@]}" bash "$CLI" mode original >/dev/null && \
   grep -q 'device-make-profile-default xrandr-DSI-1 icc-mock-001' "$LOG"; then
    pass "mode original imports and sets default profile"
else
    bad "mode original failed to invoke colormgr properly"
fi
assert_contains "config saves MODE=original" "MODE=original" "$WORK/display.conf"

if env "${ENV_ARGS[@]}" bash "$CLI" mode vivid >/dev/null && \
   grep -q 'MODE=vivid' "$WORK/display.conf"; then
    pass "mode vivid updates saved config"
else
    bad "mode vivid failed"
fi

if env "${ENV_ARGS[@]}" bash "$CLI" apply --if-unset >/dev/null && \
   grep -q 'MODE=vivid' "$WORK/display.conf"; then
    pass "apply --if-unset preserves existing user config when profile is active"
else
    bad "apply --if-unset overwrote user config"
fi

# Simulate switching to a backend (e.g. Denial -> GNOME) where CONF_FILE says
# vivid, but colord has no attached Profile yet.
rm -f "$WORK/default.profile"
if env "${ENV_ARGS[@]}" bash "$CLI" apply --if-unset >/dev/null && \
   [ -f "$WORK/default.profile" ] && \
   grep -q 'MODE=vivid' "$WORK/display.conf"; then
    pass "apply --if-unset reapplies saved mode when active backend has no profile"
else
    bad "apply --if-unset did not populate an unconfigured backend"
fi

if env "${ENV_ARGS[@]}" bash "$CLI" mode off >/dev/null && \
   grep -q 'colormgr device-set-enabled xrandr-DSI-1 false' "$LOG"; then
    pass "mode off disables colord device"
else
    bad "mode off failed"
fi

if env "${ENV_ARGS[@]}" bash "$CLI" eyecare medium >/dev/null && \
   grep -q 'gsettings set org.gnome.settings-daemon.plugins.color night-light-temperature 4700' "$LOG"; then
    pass "eyecare medium sets 4700 K Night Light"
else
    bad "eyecare medium failed"
fi

if env "${ENV_ARGS[@]}" bash "$CLI" eyecare custom 4500 >/dev/null && \
   grep -q 'night-light-temperature 4500' "$LOG"; then
    pass "eyecare custom 4500 sets 4500 K"
else
    bad "eyecare custom 4500 failed"
fi

if env "${ENV_ARGS[@]}" bash "$CLI" eyecare off >/dev/null && \
   grep -q 'night-light-enabled false' "$LOG"; then
    pass "eyecare off disables Night Light"
else
    bad "eyecare off failed"
fi

if env "${ENV_ARGS[@]}" bash "$CLI" cabc ui >/dev/null; then
    assert_eq "cabc ui writes sysfs node" "ui" "$(cat "$SYSFS/cabc_mode")"
    assert_contains "cabc ui persists CABC=ui" "CABC=ui" "$WORK/display.conf"
else
    bad "cabc ui failed"
fi
if env "${ENV_ARGS[@]}" bash "$CLI" cabc off >/dev/null; then
    assert_eq "cabc off writes sysfs node" "off" "$(cat "$SYSFS/cabc_mode")"
    assert_contains "cabc off persists CABC=off" "CABC=off" "$WORK/display.conf"
    assert_contains "cabc off preserves MODE=" "MODE=" "$WORK/display.conf"
else
    bad "cabc off failed"
fi
printf 'ui\n' > "$SYSFS/cabc_mode"
if env "${ENV_ARGS[@]}" bash "$CLI" apply --if-unset >/dev/null; then
    assert_eq "apply --if-unset restores saved CABC=off" "off" "$(cat "$SYSFS/cabc_mode")"
else
    bad "apply --if-unset failed to restore CABC"
fi
rm -f "$WORK/display.conf"
printf 'off\n' > "$SYSFS/cabc_mode"
if env "${ENV_ARGS[@]}" bash "$CLI" apply --if-unset >/dev/null; then
    assert_eq "apply --if-unset defaults CABC to ui when conf missing" "ui" "$(cat "$SYSFS/cabc_mode")"
else
    bad "apply --if-unset failed default CABC=ui"
fi

emit "DSI_OF_GLOB detection and denialctl backend"
DSI_OF="$WORK/dsi-of/ae94000.dsi.0/of_node"
mkdir -p "$DSI_OF"
printf 'xiaomi,elish-boe-nt36523\0novatek,nt36523\0' > "$DSI_OF/compatible"
DLOG="$WORK/denial.log"
: > "$DLOG"
cat > "$MOCKBIN/denialctl" <<EOF
#!/usr/bin/env bash
printf 'denialctl %s\n' "\$*" >> "$DLOG"
if [ "\${1:-}" = "color" ] && [ "\${2:-}" = "" ]; then
    echo "ICC: DSI-1 none"
fi
EOF
chmod +x "$MOCKBIN/denialctl"

DENV=(
    "PATH=$MOCKBIN:$PATH"
    "ELISH_DISPLAY_BACKEND=auto"
    "ELISH_DISPLAY_DSI_OF_GLOB=$WORK/dsi-of/*/of_node/compatible"
    "ELISH_DISPLAY_DT_ROOT=/nonexistent"
    "ELISH_DISPLAY_ICC_DIR=$WORK/icc1"
    "ELISH_DISPLAY_GEN=$GEN"
    "ELISH_DISPLAY_CONF=$WORK/denial.conf"
    "ELISH_DISPLAY_CABC_GLOB=$SYSFS/cabc_mode"
)
dout=$(env "${DENV[@]}" bash "$CLI" status)
if printf '%s\n' "$dout" | grep -q 'panel: boe' && printf '%s\n' "$dout" | grep -q 'backend: denial'; then
    pass "auto-detects boe panel via DSI_OF_GLOB and denial backend"
else
    bad "unexpected denial status output: $dout"
fi
if env "${DENV[@]}" bash "$CLI" mode original >/dev/null && \
   grep -q "denialctl color icc DSI-1 load $WORK/icc1/elish-boe-original-srgb.icc" "$DLOG"; then
    pass "denial backend loads stock BOE original-srgb ICC on DSI-1"
else
    bad "denial backend failed to load ICC profile"
fi
if env "${DENV[@]}" bash "$CLI" mode off >/dev/null && \
   grep -q 'denialctl color icc DSI-1 clear' "$DLOG"; then
    pass "denial backend clears ICC on DSI-1 for mode off"
else
    bad "denial backend failed to clear ICC"
fi
if env "${DENV[@]}" bash "$CLI" eyecare medium >/dev/null && \
   grep -q "denialctl color lut load $WORK/icc1/elish-eyecare-medium.cube" "$DLOG"; then
    pass "denial backend loads stock eyeCare medium .cube LUT"
else
    bad "denial backend eyecare medium failed"
fi
if env "${DENV[@]}" bash "$CLI" paper bw >/dev/null && \
   grep -q "denialctl color lut load $WORK/icc1/elish-paper-bw.cube" "$DLOG"; then
    pass "denial backend loads stock PaperMode BW .cube LUT"
else
    bad "denial backend paper bw failed"
fi
if env "${DENV[@]}" bash "$CLI" paper off >/dev/null && \
   grep -q 'denialctl color lut clear' "$DLOG"; then
    pass "denial backend clears desktop LUT for paper off"
else
    bad "denial backend paper off failed"
fi

emit "elish-hdr dual backend (GNOME gdctl & Denial srgb)"
GLOG="$WORK/gdctl.log"
: > "$GLOG"
cat > "$MOCKBIN/gdctl" <<EOF
#!/usr/bin/env bash
printf 'gdctl %s\n' "\$*" >> "$GLOG"
EOF
chmod +x "$MOCKBIN/gdctl"
if env "PATH=$MOCKBIN:$PATH" ELISH_HDR_BACKEND=gnome bash "$HDR_CLI" on >/dev/null && \
   grep -q 'gdctl set -L -M DSI-1 --primary --color-mode bt2100' "$GLOG"; then
    pass "elish-hdr on uses gdctl bt2100 under GNOME"
else
    bad "elish-hdr GNOME on failed"
fi
if env "PATH=$MOCKBIN:$PATH" ELISH_HDR_BACKEND=denial bash "$HDR_CLI" on >/dev/null && \
   grep -q 'denialctl color hdr DSI-1 on 203 srgb' "$DLOG"; then
    pass "elish-hdr on uses denialctl srgb tone-map under Denial"
else
    bad "elish-hdr Denial on failed"
fi

emit "elish-display-color built-in hdr subcommand (GNOME & Denial)"
: > "$GLOG"
if env "PATH=$MOCKBIN:$PATH" ELISH_DISPLAY_BACKEND=colord ELISH_HDR_BACKEND=gnome bash "$CLI" hdr on >/dev/null && \
   grep -q 'gdctl set -L -M DSI-1 --primary --color-mode bt2100' "$GLOG"; then
    pass "elish-display-color hdr on uses gdctl bt2100 under GNOME"
else
    bad "elish-display-color hdr GNOME on failed"
fi
if env "PATH=$MOCKBIN:$PATH" ELISH_DISPLAY_BACKEND=colord ELISH_HDR_BACKEND=gnome bash "$CLI" hdr off >/dev/null && \
   grep -q 'gdctl set -L -M DSI-1 --primary --color-mode default' "$GLOG"; then
    pass "elish-display-color hdr off uses gdctl default under GNOME"
else
    bad "elish-display-color hdr GNOME off failed"
fi
: > "$DLOG"
if env "PATH=$MOCKBIN:$PATH" ELISH_DISPLAY_BACKEND=denial ELISH_HDR_BACKEND=denial bash "$CLI" hdr on >/dev/null && \
   grep -q 'denialctl color hdr DSI-1 on 203 srgb' "$DLOG"; then
    pass "elish-display-color hdr on uses denialctl srgb under Denial"
else
    bad "elish-display-color hdr Denial on failed"
fi

emit "GNOME HDR toggle preserves scale and transform"
cat > "$MOCKBIN/gdctl" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "show" ]; then
    cat <<'SHOW'
Logical monitors:
└──Logical monitor #1
   ├──Position: (0, 0)
   ├──Scale: 1.6666666269302368
   ├──Transform: 90
   ├──Primary: yes
SHOW
    exit 0
fi
printf 'gdctl %s\n' "\$*" >> "$GLOG"
EOF
chmod +x "$MOCKBIN/gdctl"
: > "$GLOG"
if env "PATH=$MOCKBIN:$PATH" ELISH_HDR_BACKEND=gnome bash "$HDR_CLI" on >/dev/null && \
   grep -q -- '--scale 1.6666666269302368 --transform 90 --color-mode bt2100' "$GLOG"; then
    pass "elish-hdr preserves current scale and transform under GNOME"
else
    bad "elish-hdr did not preserve scale/transform: $(cat "$GLOG")"
fi
: > "$GLOG"
if env "PATH=$MOCKBIN:$PATH" ELISH_DISPLAY_BACKEND=colord ELISH_HDR_BACKEND=gnome bash "$CLI" hdr off >/dev/null && \
   grep -q -- '--scale 1.6666666269302368 --transform 90 --color-mode default' "$GLOG"; then
    pass "elish-display-color hdr preserves current scale and transform under GNOME"
else
    bad "elish-display-color hdr did not preserve scale/transform: $(cat "$GLOG")"
fi

emit "default GNOME monitors.xml (166% scaling)"
MON_XML="$REPO/configs/rootfs/home/elish/.config/monitors.xml"
assert_eq "monitors.xml exists" 0 "$([ -s "$MON_XML" ]; echo $?)"
if python3 -B - "$MON_XML" <<'PY'
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
assert root.attrib.get("version") == "2"
lm = root.find("./configuration/logicalmonitor")
assert lm is not None
assert lm.findtext("scale") == "1.6666666269302368"
assert lm.findtext("monitor/monitorspec/connector") == "DSI-1"
assert lm.findtext("monitor/mode/width") == "2560"
assert lm.findtext("monitor/mode/height") == "1600"
assert lm.findtext("monitor/mode/rate") == "120.000"
PY
then
    pass "monitors.xml is valid v2 XML with DSI-1 2560x1600@120 at 166% scale"
else
    bad "monitors.xml validation failed"
fi

emit "polkit and udev rules"
assert_eq "colord polkit rule exists" 0 "$([ -s "$POLKIT_RULE" ]; echo $?)"
assert_contains "polkit rule covers org.freedesktop.color-manager." \
    "org.freedesktop.color-manager." "$POLKIT_RULE"
assert_contains "polkit rule grants elish user" 'subject.user == "elish"' "$POLKIT_RULE"
assert_eq "panel CABC udev rule exists" 0 "$([ -s "$UDEV_RULE" ]; echo $?)"
assert_contains "udev rule targets mipi-dsi subsystem" 'SUBSYSTEM=="mipi-dsi"' "$UDEV_RULE"
assert_contains "udev rule targets cabc_mode" 'cabc_mode' "$UDEV_RULE"
assert_contains "udev rule grants video group" 'chgrp video' "$UDEV_RULE"
assert_contains "udev rule defaults CABC to ui" 'ATTR{cabc_mode}="ui"' "$UDEV_RULE"

emit "standalone package, PKGBUILD checksums, and no rootfs duplicates"
assert_eq "PKGBUILD exists" 0 "$([ -s "$PKGBUILD" ]; echo $?)"
assert_eq "install script exists" 0 "$([ -s "$INSTALL_SH" ]; echo $?)"
assert_eq "desktop entry exists" 0 "$([ -s "$DESKTOP" ]; echo $?)"
assert_eq "no .opt-in marker (default repository package)" 0 "$([ ! -e "$PKG_DIR/.opt-in" ]; echo $?)"
assert_contains "package name is elish-display-color" "pkgname=elish-display-color" "$PKGBUILD"
assert_contains "package arch is aarch64" "arch=('aarch64')" "$PKGBUILD"
assert_contains "PKGBUILD creates /etc/polkit-1/rules.d with mode 750" \
    'install -dm750 "$pkgdir/etc/polkit-1/rules.d"' "$PKGBUILD"
assert_contains "desktop entry launches GUI app" "Exec=/usr/local/bin/elish-display-color-app" "$DESKTOP"
assert_contains "desktop entry has zh_CN name" "Name[zh_CN]=" "$DESKTOP"
for dup in \
    "$REPO/configs/rootfs/usr/local/bin/elish-display-color" \
    "$REPO/configs/rootfs/usr/local/bin/elish-hdr" \
    "$REPO/configs/rootfs/usr/local/lib/elish-display-color/generate-icc.py" \
    "$REPO/configs/rootfs/usr/lib/systemd/user/elish-display-color.service" \
    "$REPO/configs/rootfs/etc/polkit-1/rules.d/50-elish-colord.rules" \
    "$REPO/configs/rootfs/usr/lib/udev/rules.d/82-elish-panel-cabc.rules"; do
    assert_eq "no duplicate in configs/rootfs: ${dup#$REPO/}" 0 "$([ ! -e "$dup" ]; echo $?)"
done
if python3 - "$PKG_DIR" <<'PY'
import hashlib, os, re, sys
d = sys.argv[1]
txt = open(os.path.join(d, "PKGBUILD")).read()
sources = re.findall(r"'([^']+)'", txt.split("source=(")[1].split(")")[0])
sums = re.findall(r"'([0-9a-f]{64})'", txt.split("sha256sums=(")[1].split(")")[0])
assert len(sources) == len(sums) == 8, (sources, len(sums))
for name, expected in zip(sources, sums):
    actual = hashlib.sha256(open(os.path.join(d, name), "rb").read()).hexdigest()
    assert actual == expected, f"{name}: {actual} != {expected}"
PY
then
    pass "PKGBUILD sha256sums match all 8 package source files"
else
    bad "PKGBUILD sha256sums mismatch"
fi

emit "GUI app headless model and i18n checks"
if python3 -B - "$APP" <<'PY'
import importlib.machinery, importlib.util, os, sys
app_path = sys.argv[1]
os.environ["ELISH_DISPLAY_COLOR_LANG"] = "zh"
loader = importlib.machinery.SourceFileLoader("elish_display_color_app", app_path)
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)
assert mod.detect_language() == "zh"
assert mod.tr("Display Color") == "屏幕色彩"
assert mod.normalize_temp(3000) == 4000
assert mod.normalize_temp(9000) == 7000
assert mod.temp_to_eyecare_preset(5500) == "low"
assert mod.temp_to_eyecare_preset(4700) == "medium"
assert mod.temp_to_eyecare_preset(4000) == "high"
assert mod.temp_to_eyecare_preset(4500) == "custom"
assert mod.build_cli_cmd("mode", "original")[-2:] == ["mode", "original"]
assert mod.build_cli_cmd("hdr", "on")[-2:] == ["hdr", "on"]
assert mod.build_cli_cmd("eyecare", 4500)[-3:] == ["eyecare", "custom", "4500"]
assert mod.build_cli_cmd("cabc", "ui")[-2:] == ["cabc", "ui"]
assert mod.build_cli_cmd("paper", "bw")[-2:] == ["paper", "bw"]
st = mod.parse_status_output("""\
panel: csot
backend: colord
saved_mode: vivid
night_light: enabled=true temperature=uint32 4500
cabc_mode: ui (/sys/bus/mipi-dsi/devices/ae94000.dsi.0/cabc_mode)
hdr:
  supported-color-modes: ['default', 'sdr-native', 'bt2100']
  color-mode: bt2100
""")
assert st["panel"] == "csot"
assert st["backend"] == "colord"
assert st["saved_mode"] == "vivid"
assert st["night_light_enabled"] is True
assert st["night_light_temp"] == 4500
assert st["cabc_available"] is True
assert st["cabc_mode"] == "ui"
assert st["hdr_enabled"] is True
dst = mod.parse_status_output("""\
panel: boe
backend: denial
saved_mode: original
cabc_mode: unavailable
hdr:
  HDR: DSI-1 off
""")
assert dst["panel"] == "boe"
assert dst["backend"] == "denial"
assert dst["cabc_available"] is False
assert dst["hdr_enabled"] is False
gst_on = mod.parse_status_output("""\
panel: csot
backend: colord
hdr:
         ├──color-mode ⇒  bt2100
         ├──supported-color-modes ⇒  [default, sdr-native, bt2100]
""")
assert gst_on["hdr_enabled"] is True, gst_on
gst_off = mod.parse_status_output("""\
panel: csot
backend: colord
hdr:
         ├──color-mode ⇒  default
         ├──supported-color-modes ⇒  [default, sdr-native, bt2100]
""")
assert gst_off["hdr_enabled"] is False, gst_off
PY
then
    pass "elish-display-color-app headless model, CLI builder, status parser, and zh/en i18n pass"
else
    bad "elish-display-color-app headless check failed"
fi

emit "systemd user unit, build scripts, and workflow wiring"
assert_eq "user unit exists" 0 "$([ -s "$UNIT" ]; echo $?)"
assert_contains "user unit calls apply --if-unset" "apply --if-unset --wait 15" "$UNIT"
assert_contains "build-local-pkgs includes elish-display-color" \
    "elish-display-color" "$REPO/scripts/build-local-pkgs.sh"
assert_contains "build-rootfs enables elish-display-color.service" \
    "enable_user_unit_link elish-display-color.service" "$ROOTFS_SH"
assert_contains "build-rootfs checks elish-display-color package" \
    "elish-display-color" "$ROOTFS_SH"
assert_contains "build-rootfs invokes generate-icc.py fallback" \
    "generate-icc.py" "$ROOTFS_SH"
assert_contains "build-full-image workflow builds elish-display-color" \
    "elish-display-color" "$REPO/.github/workflows/build-full-image.yml"
assert_contains "publish-pacman workflow builds elish-display-color" \
    "elish-display-color" "$REPO/.github/workflows/publish-pacman.yml"
assert_contains "publish-pacman workflow expects 21 packages" \
    "-eq 21" "$REPO/.github/workflows/publish-pacman.yml"

summary "test-display-color.sh"
