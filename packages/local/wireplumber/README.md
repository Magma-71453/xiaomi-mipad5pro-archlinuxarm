# wireplumber: elish piecewise volume mapping

Local rebuild of Arch Linux ARM `wireplumber 0.5.21-1` as `0.5.21-3`.

WirePlumber's `module-mixer-api` converts between linear channel amplitudes and
0..1 mixer percentages. Upstream uses a cubic curve (`v³` / `cbrt(v)`), which
makes `wpctl` disagree with the desired percentage scale. This package
changes the conversions in `modules/module-mixer-api.c` to the same piecewise
mapping, keeping the historic `SCALE_CUBIC` enum name for configuration
compatibility. The result is:

| percentage | linear amplitude | level |
| --- | --- | --- |
| 10% | ~0.0158 | ~-36 dB |
| 25% | 0.0625 | -24 dB |
| 50% | 0.25 | -12 dB |
| 100% | 1.0 | 0 dB |

The mapping is piecewise: 0–25% uses `0.5 * p^1.5` and 25–100% uses
`p^2`, continuous at 25% (0.0625), so 25%, 50% and 100% stay anchored.

This keeps `wpctl` consistent with `pactl` and GNOME's slider (patched in the
companion `pipewire-pulse` package).

The official `wireplumber-0.5.21-1-aarch64.pkg.tar.xz` is used only as a base
archive so the new package keeps the exact same file list; its
`libwireplumber-module-mixer-api.so` is replaced with the rebuilt module. Both
the upstream tarball and the base archive are local build inputs excluded from
Git.
