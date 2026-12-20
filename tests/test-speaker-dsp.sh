#!/usr/bin/env bash
# Host verification for opt-in packages/local/elish-speaker-dsp:
#   - packaging policy (.opt-in, conflicts/provides, no replaces, sha256sums)
#   - WirePlumber rule compactness (< 511 bytes spa.alsa property limit)
#   - strict compilation (-Wall -Wextra -Werror) of elish-speaker-dsp.so
#   - real-time DSP math via dlopen: 50 Hz HPF, Virtual Bass harmonics,
#     Audio X 7125 Hz resonance notch, multiband regulator + -2 dBFS hard
#     ceiling on full-scale bursts, bypass safety contract, 10-band GEQ,
#     and zero-restart seqlock live reload driven by elish-speaker-dsp-ctl.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
PKG_DIR="$REPO/packages/local/elish-speaker-dsp"
COMP_DIR="$REPO/packages/local/elish-speaker-compressor"

PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); printf '  ok  %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1" >&2; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

printf '== test-speaker-dsp ==\n'

# 1. Packaging & opt-in mutual exclusion checks
if [ -f "$PKG_DIR/.opt-in" ]; then
    ok "elish-speaker-dsp carries .opt-in marker"
else
    fail "missing $PKG_DIR/.opt-in"
fi

if [ -f "$COMP_DIR/PKGBUILD" ] && [ -f "$COMP_DIR/elish-speaker-compressor.c" ]; then
    ok "stock elish-speaker-compressor package remains intact"
else
    fail "stock elish-speaker-compressor package missing"
fi

if grep -q "^conflicts=('elish-speaker-compressor')" "$PKG_DIR/PKGBUILD" \
    && grep -q "^provides=('elish-speaker-compressor')" "$PKG_DIR/PKGBUILD" \
    && ! grep -q "^replaces=" "$PKG_DIR/PKGBUILD"; then
    ok "PKGBUILD declares conflicts/provides without replaces (opt-in mutual exclusion)"
else
    fail "PKGBUILD conflicts/provides/replaces policy mismatch"
fi

# Verify PKGBUILD sha256sums match source files
if python3 - "$PKG_DIR" <<'PY'; then
import hashlib, os, re, sys
pkgdir = sys.argv[1]
txt = open(os.path.join(pkgdir, "PKGBUILD"), encoding="utf-8").read()
src_m = re.search(r"source=\((.*?)\)", txt, re.S)
sum_m = re.search(r"sha256sums=\((.*?)\)", txt, re.S)
assert src_m and sum_m, "missing source or sha256sums"
sources = re.findall(r"'([^']+)'", src_m.group(1))
sums = re.findall(r"'([^']+)'", sum_m.group(1))
assert len(sources) == len(sums) and len(sources) > 0, "length mismatch"
for name, expected in zip(sources, sums):
    h = hashlib.sha256(open(os.path.join(pkgdir, name), "rb").read()).hexdigest()
    assert h == expected, f"{name}: got {h}, expected {expected}"
PY
    ok "PKGBUILD sha256sums match all source files"
else
    fail "PKGBUILD sha256sums mismatch"
fi

# 2. WirePlumber rule check (< 511 byte spa.alsa string property limit)
WP_CONF="$PKG_DIR/99-elish-speaker-dsp.conf"
if grep -q 'alsa_output.platform-sound.HiFi__Speaker__sink' "$WP_CONF" \
    && grep -q 'plugin = elish-speaker-dsp' "$WP_CONF" \
    && grep -q 'label = elish_speaker_dsp' "$WP_CONF"; then
    node_line=$(grep '{ nodes = \[' "$WP_CONF" | sed 's/^[[:space:]]*//')
    node_len=${#node_line}
    if [ "$node_len" -gt 0 ] && [ "$node_len" -lt 511 ]; then
        ok "99-elish-speaker-dsp.conf targets Speaker sink only and node string is ${node_len}B (< 511B)"
    else
        fail "99-elish-speaker-dsp.conf node string too long or empty (${node_len}B)"
    fi
else
    fail "99-elish-speaker-dsp.conf missing expected Speaker sink / plugin / label"
fi

# 3. Compile LADSPA plugin with strict warnings
if gcc -O2 -Wall -Wextra -Werror -fPIC -shared \
    -I"$PKG_DIR" -o "$TMP/elish-speaker-dsp.so" "$PKG_DIR/elish-speaker-dsp.c" -lm; then
    ok "elish-speaker-dsp.c compiles cleanly with -Wall -Wextra -Werror"
else
    fail "elish-speaker-dsp.c failed strict compilation"
    exit 1
fi

# 4. CLI round-trip test
export ELISH_SPEAKER_DSP_CONFIG="$TMP/config.json"
export ELISH_SPEAKER_DSP_SHM="$TMP/dsp.shm"
CTL="$PKG_DIR/elish-speaker-dsp-ctl"

if python3 "$CTL" reset >/dev/null \
    && python3 "$CTL" set --intensity 85 --virtual-bass 110 >/dev/null \
    && python3 "$CTL" eq 1000 +6 >/dev/null \
    && python3 "$CTL" bypass on >/dev/null \
    && python3 "$CTL" status --json > "$TMP/status.json" \
    && python3 - "$TMP/status.json" <<'PY'; then
import json, sys
d = json.load(open(sys.argv[1]))
assert d["live_shm"]["bypass_dsp"] is True
assert abs(d["live_shm"]["intensity"] - 85.0) < 0.1
assert abs(d["live_shm"]["virtual_bass"] - 110.0) < 0.1
assert abs(d["live_shm"]["geq_db"][5] - 6.0) < 0.1
PY
    ok "elish-speaker-dsp-ctl CLI updates JSON config and SHM seqlock"
else
    fail "elish-speaker-dsp-ctl CLI test failed"
fi

# 5. Compile and run C DSP signal-processing harness against elish-speaker-dsp.so
cat > "$TMP/dsp_harness.c" <<'EOF'
#include <dlfcn.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

typedef float LADSPA_Data;
typedef struct _LADSPA_Descriptor {
    unsigned long UniqueID;
    const char *Label;
    int Properties;
    const char *Name;
    const char *Maker;
    const char *Copyright;
    unsigned long PortCount;
    const int *PortDescriptors;
    const char *const *PortNames;
    const void *PortRangeHints;
    void *ImplementationData;
    void *(*instantiate)(const struct _LADSPA_Descriptor *, unsigned long);
    void (*connect_port)(void *, unsigned long, LADSPA_Data *);
    void (*activate)(void *);
    void (*run)(void *, unsigned long);
    void (*run_adding)(void *, unsigned long);
    void (*set_run_adding_gain)(void *, LADSPA_Data);
    void (*deactivate)(void *);
    void (*cleanup)(void *);
} LADSPA_Descriptor;

typedef const LADSPA_Descriptor *(*DescFn)(unsigned long);

#define SR 48000
#define BLOCK 256

static double measure_tone_rms(const LADSPA_Descriptor *d, void *h,
                               float *in_l, float *in_r, float *out_l, float *out_r,
                               double freq, double amp, double *peak_out, int *nan_cnt) {
    const int total = SR / 2; /* 0.5 s */
    const int settle = SR / 4;
    double sum_sq = 0.0;
    int count = 0;
    double peak = 0.0;
    int nans = 0;

    for (int pos = 0; pos < total; pos += BLOCK) {
        int n = (total - pos < BLOCK) ? (total - pos) : BLOCK;
        for (int i = 0; i < n; ++i) {
            float s = (float)(amp * sin(2.0 * M_PI * freq * (double)(pos + i) / (double)SR));
            in_l[i] = s;
            in_r[i] = s;
        }
        d->run(h, (unsigned long)n);
        for (int i = 0; i < n; ++i) {
            double y = (double)out_l[i];
            if (!isfinite(y) || !isfinite((double)out_r[i])) nans++;
            double ay = fabs(y);
            if (ay > peak) peak = ay;
            if (pos + i >= settle) {
                sum_sq += y * y;
                count++;
            }
        }
    }
    if (peak_out) *peak_out = peak;
    if (nan_cnt) *nan_cnt = nans;
    return sqrt(sum_sq / (double)count);
}

static double goertzel_mag(const float *buf, int n, double freq) {
    double w = 2.0 * M_PI * freq / (double)SR;
    double cw = cos(w);
    double coeff = 2.0 * cw;
    double q0 = 0.0, q1 = 0.0, q2 = 0.0;
    for (int i = 0; i < n; ++i) {
        q0 = coeff * q1 - q2 + (double)buf[i];
        q2 = q1;
        q1 = q0;
    }
    double mag2 = q1 * q1 + q2 * q2 - q1 * q2 * coeff;
    return sqrt(mag2 > 0.0 ? mag2 : 0.0) / (double)n;
}

static int run_cmd(const char *cmd) {
    return system(cmd);
}

int main(int argc, char **argv) {
    if (argc < 3) return 2;
    const char *so_path = argv[1];
    const char *ctl_path = argv[2];

    void *lib = dlopen(so_path, RTLD_NOW);
    if (!lib) { fprintf(stderr, "dlopen failed: %s\n", dlerror()); return 1; }
    DescFn fn = (DescFn)dlsym(lib, "ladspa_descriptor");
    if (!fn) { fprintf(stderr, "dlsym failed\n"); return 1; }
    const LADSPA_Descriptor *d = fn(0);
    if (!d || strcmp(d->Label, "elish_speaker_dsp") != 0) {
        fprintf(stderr, "unexpected descriptor label\n");
        return 1;
    }

    char cmd[512];
    snprintf(cmd, sizeof(cmd), "python3 '%s' reset >/dev/null", ctl_path);
    if (run_cmd(cmd) != 0) return 1;

    void *h = d->instantiate(d, SR);
    if (!h) return 1;

    float in_l[BLOCK], in_r[BLOCK], out_l[BLOCK], out_r[BLOCK];
    float p_thresh = -15.0f, p_ratio = 4.0f, p_att = 5.0f, p_rel = 150.0f;
    float p_knee = 6.0f, p_makeup = 0.0f, p_ceil = -2.0f, p_lrel = 120.0f, p_sr = (float)SR;

    d->connect_port(h, 0, in_l);
    d->connect_port(h, 1, in_r);
    d->connect_port(h, 2, out_l);
    d->connect_port(h, 3, out_r);
    d->connect_port(h, 4, &p_thresh);
    d->connect_port(h, 5, &p_ratio);
    d->connect_port(h, 6, &p_att);
    d->connect_port(h, 7, &p_rel);
    d->connect_port(h, 8, &p_knee);
    d->connect_port(h, 9, &p_makeup);
    d->connect_port(h, 10, &p_ceil);
    d->connect_port(h, 11, &p_lrel);
    d->connect_port(h, 12, &p_sr);
    d->activate(h);

    /* Test A: Audio X 7125 Hz resonance notch vs 1 kHz (low level, below comp threshold) */
    double rms_1k = measure_tone_rms(d, h, in_l, in_r, out_l, out_r, 1000.0, 0.02, NULL, NULL);
    double rms_7k = measure_tone_rms(d, h, in_l, in_r, out_l, out_r, 7125.0, 0.02, NULL, NULL);
    double notch_db = 20.0 * log10((rms_7k + 1e-12) / (rms_1k + 1e-12));
    if (notch_db > -18.0) {
        fprintf(stderr, "FAIL: 7125 Hz notch too shallow: %.2f dB\n", notch_db);
        return 1;
    }
    printf("  ok  Audio X 7125 Hz resonance notch: %.1f dB relative to 1 kHz\n", notch_db);

    /* Test B: 50 Hz HPF attenuates 20 Hz sub-bass */
    double rms_20 = measure_tone_rms(d, h, in_l, in_r, out_l, out_r, 20.0, 0.02, NULL, NULL);
    if (rms_20 >= rms_1k) {
        fprintf(stderr, "FAIL: 20 Hz not attenuated by 50 Hz HPF (%.5f vs %.5f)\n", rms_20, rms_1k);
        return 1;
    }
    printf("  ok  50 Hz HPF attenuates 20 Hz sub-bass (%.1f dB vs 1 kHz)\n",
           20.0 * log10((rms_20 + 1e-12) / (rms_1k + 1e-12)));

    /* Test C: Virtual Bass generates 120 Hz / 180 Hz harmonics from 60 Hz sine */
    const int cap_n = 8192;
    float *cap = (float *)calloc(cap_n, sizeof(float));
    int cap_pos = 0;
    for (int pos = 0; pos < SR / 2; pos += BLOCK) {
        for (int i = 0; i < BLOCK; ++i) {
            float s = (float)(0.08 * sin(2.0 * M_PI * 60.0 * (double)(pos + i) / (double)SR));
            in_l[i] = s; in_r[i] = s;
        }
        d->run(h, BLOCK);
        if (pos >= SR / 4 && cap_pos < cap_n) {
            int copy = (cap_n - cap_pos < BLOCK) ? (cap_n - cap_pos) : BLOCK;
            memcpy(cap + cap_pos, out_l, (size_t)copy * sizeof(float));
            cap_pos += copy;
        }
    }
    double h2_on = goertzel_mag(cap, cap_n, 120.0);
    double h3_on = goertzel_mag(cap, cap_n, 180.0);

    /* Live hot-reload: turn virtual bass to 0% without restarting plugin */
    snprintf(cmd, sizeof(cmd), "python3 '%s' set --virtual-bass 0 >/dev/null", ctl_path);
    if (run_cmd(cmd) != 0) return 1;
    cap_pos = 0;
    for (int pos = 0; pos < SR / 2; pos += BLOCK) {
        for (int i = 0; i < BLOCK; ++i) {
            float s = (float)(0.08 * sin(2.0 * M_PI * 60.0 * (double)(pos + i) / (double)SR));
            in_l[i] = s; in_r[i] = s;
        }
        d->run(h, BLOCK);
        if (pos >= SR / 4 && cap_pos < cap_n) {
            int copy = (cap_n - cap_pos < BLOCK) ? (cap_n - cap_pos) : BLOCK;
            memcpy(cap + cap_pos, out_l, (size_t)copy * sizeof(float));
            cap_pos += copy;
        }
    }
    double h2_off = goertzel_mag(cap, cap_n, 120.0);
    free(cap);
    if (!(h2_on > h2_off * 4.0 && (h2_on + h3_on) > 1e-3)) {
        fprintf(stderr, "FAIL: Virtual Bass harmonics insufficient (h2_on=%.5f h3_on=%.5f h2_off=%.5f)\n",
                h2_on, h3_on, h2_off);
        return 1;
    }
    printf("  ok  Virtual Bass 60 Hz -> 120/180 Hz harmonics active (%.4f/%.4f vs off %.5f)\n",
           h2_on, h3_on, h2_off);

    /* Test D: 10-band User GEQ live reload (+6 dB vs -6 dB at 1 kHz) */
    snprintf(cmd, sizeof(cmd), "python3 '%s' reset >/dev/null && python3 '%s' eq 1000 +6 >/dev/null", ctl_path, ctl_path);
    if (run_cmd(cmd) != 0) return 1;
    double rms_eq_p6 = measure_tone_rms(d, h, in_l, in_r, out_l, out_r, 1000.0, 0.01, NULL, NULL);
    snprintf(cmd, sizeof(cmd), "python3 '%s' eq 1000 -6 >/dev/null", ctl_path);
    if (run_cmd(cmd) != 0) return 1;
    double rms_eq_m6 = measure_tone_rms(d, h, in_l, in_r, out_l, out_r, 1000.0, 0.01, NULL, NULL);
    double eq_delta = 20.0 * log10((rms_eq_p6 + 1e-12) / (rms_eq_m6 + 1e-12));
    if (eq_delta < 9.0) {
        fprintf(stderr, "FAIL: 10-band GEQ +6/-6 dB delta too small: %.2f dB\n", eq_delta);
        return 1;
    }
    printf("  ok  10-band User GEQ live reload 1 kHz +6/-6 dB delta: %.1f dB\n", eq_delta);

    /* Test E: Aggressive full-scale 0 dBFS bursts never exceed -2.0 dBFS ceiling */
    snprintf(cmd, sizeof(cmd), "python3 '%s' reset >/dev/null", ctl_path);
    if (run_cmd(cmd) != 0) return 1;
    const double ceil_lin = pow(10.0, -2.0 / 20.0) + 1e-5;
    const double stress_freqs[] = { 47.0, 141.0, 4688.0, 1000.0 };
    for (int f = 0; f < 4; ++f) {
        double pk = 0.0;
        int nans = 0;
        measure_tone_rms(d, h, in_l, in_r, out_l, out_r, stress_freqs[f], 1.0, &pk, &nans);
        if (nans > 0 || pk > ceil_lin) {
            fprintf(stderr, "FAIL: stress %.0f Hz exceeded ceiling (peak=%.5f, ceil=%.5f, nans=%d)\n",
                    stress_freqs[f], pk, ceil_lin, nans);
            return 1;
        }
    }
    printf("  ok  0 dBFS stress bursts (47/141/4688/1000 Hz) clamped <= -2.0 dBFS, 0 NaN\n");

    /* Test F: Live bypass disables Audio X EQ while keeping -2.0 dBFS safety limiter ON */
    snprintf(cmd, sizeof(cmd), "python3 '%s' bypass on >/dev/null", ctl_path);
    if (run_cmd(cmd) != 0) return 1;
    double byp_1k = measure_tone_rms(d, h, in_l, in_r, out_l, out_r, 1000.0, 0.02, NULL, NULL);
    double byp_7k = measure_tone_rms(d, h, in_l, in_r, out_l, out_r, 7125.0, 0.02, NULL, NULL);
    double flat_diff = fabs(20.0 * log10((byp_7k + 1e-12) / (byp_1k + 1e-12)));
    double byp_pk = 0.0;
    int byp_nans = 0;
    measure_tone_rms(d, h, in_l, in_r, out_l, out_r, 1000.0, 1.0, &byp_pk, &byp_nans);
    if (flat_diff > 0.5 || byp_nans > 0 || byp_pk > ceil_lin) {
        fprintf(stderr, "FAIL: bypass contract violated (flat_diff=%.2f dB, pk=%.5f, nans=%d)\n",
                flat_diff, byp_pk, byp_nans);
        return 1;
    }
    printf("  ok  bypass on: flat response (%.2f dB diff) and safety limiter still clamps <= -2.0 dBFS\n",
           flat_diff);

    d->cleanup(h);
    dlclose(lib);
    return 0;
}
EOF

if gcc -O2 -Wall -Wextra -o "$TMP/dsp_harness" "$TMP/dsp_harness.c" -ldl -lm \
    && "$TMP/dsp_harness" "$TMP/elish-speaker-dsp.so" "$CTL"; then
    ok "DSP signal-processing and live seqlock harness passed"
else
    fail "DSP signal-processing harness failed"
fi

# 6. GTK4/Libadwaita GUI headless model, SHM parity, and desktop entry checks
APP="$PKG_DIR/elish-speaker-dsp-app"
DESKTOP="$PKG_DIR/org.elish.SpeakerDsp.desktop"
if [ -x "$APP" ] && [ -f "$DESKTOP" ] \
    && grep -q '^Exec=/usr/local/bin/elish-speaker-dsp-app$' "$DESKTOP" \
    && grep -q '^Name\[zh_CN\]=扬声器音效$' "$DESKTOP" \
    && grep -q '^StartupWMClass=org.elish.SpeakerDsp$' "$DESKTOP"; then
    ok "org.elish.SpeakerDsp.desktop and executable elish-speaker-dsp-app valid"
else
    fail "GUI app or desktop entry invalid"
fi

if python3 -B - "$APP" "$CTL" "$TMP/gui-cfg.json" "$TMP/gui.shm" <<'PY'; then
import importlib.machinery, importlib.util, os, subprocess, json, sys

app_path, ctl_path, cfg_p, shm_p = sys.argv[1:5]
os.environ["ELISH_SPEAKER_DSP_CONFIG"] = cfg_p
os.environ["ELISH_SPEAKER_DSP_SHM"] = shm_p
os.environ["ELISH_SPEAKER_DSP_LANG"] = "zh"

loader = importlib.machinery.SourceFileLoader("elish_dsp_app", app_path)
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)

assert mod.LANGUAGE == "zh"
assert mod.tr("Speaker DSP") == "扬声器音效"
cfg = mod.default_config()
cfg["intensity"] = 90.0
cfg["virtual_bass"] = 120.0
cfg["geq_db"][0] = 4.5
cfg["geq_db"][9] = -3.0
mod.save_config(cfg)
seq = mod.write_shm(cfg)
assert (seq & 1) == 0 and seq >= 2

# Verify elish-speaker-dsp-ctl reads the exact same SHM & JSON written by GUI
out = subprocess.check_output(["python3", ctl_path, "status", "--json"], text=True)
data = json.loads(out)
assert data["live_shm"]["seq"] == seq
assert abs(data["live_shm"]["intensity"] - 90.0) < 0.1
assert abs(data["live_shm"]["virtual_bass"] - 120.0) < 0.1
assert abs(data["live_shm"]["geq_db"][0] - 4.5) < 0.1
assert abs(data["live_shm"]["geq_db"][9] - (-3.0)) < 0.1
PY
    ok "elish-speaker-dsp-app zh/en translation and SHM/JSON parity with CLI passed"
else
    fail "elish-speaker-dsp-app headless model/SHM parity check failed"
fi

printf '== test-speaker-dsp: %d passed, %d failed ==\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
