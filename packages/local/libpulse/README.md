# libpulse: elish piecewise volume mapping

Local rebuild of Arch Linux ARM `libpulse 17.0+r134+g77d25a1e6-2` as
`17.0+r134+g77d25a1e6-5`.

`libpulse` performs client-side conversions between `pa_volume_t`, linear
amplitude and decibels (`pa_sw_volume_from_linear()`, `pa_sw_volume_to_linear()`,
`pa_sw_volume_from_dB()`, `pa_sw_volume_to_dB()`). Upstream uses a cubic curve,
which made `pactl get-sink-volume` still display `-60 dB` for 10% even after the
PipeWire server was switched to a quadratic curve, and made `pactl`'s dB/linear
input set a different amplitude from the percentage input.

This package changes the two base conversions in `src/pulse/volume.c` to the
same piecewise mapping. The dB helpers derive from those conversions, so all
client interfaces agree with the patched `pipewire-pulse` and `wireplumber`
packages:

| percentage | linear amplitude | level |
| --- | --- | --- |
| 10% | ~0.0158 | ~-36 dB |
| 25% | 0.0625 | -24 dB |
| 50% | 0.25 | -12 dB |
| 100% | 1.0 | 0 dB |

The mapping is piecewise: 0–25% uses `0.5 * p^1.5` and 25–100% uses
`p^2`, continuous at 25% (0.0625), so 25%, 50% and 100% stay anchored.

The companion `pipewire-pulse` package rebuilds `libpipewire-module-pulse-tunnel`
with local cubic helpers so tunnelling to a standard remote PulseAudio server
stays compatible.

The official `libpulse-17.0+r134+g77d25a1e6-2-aarch64.pkg.tar.xz` is used only
as a base archive so the new package keeps the exact same file list; its
`libpulse.so.0.24.3` and `libpulsecommon-17.0.so` are replaced with the rebuilt
libraries. The rebuilt libraries are staged with `meson install` so their ELF
RUNPATH is rewritten from the build-tree placeholder to `/usr/lib/pulseaudio`;
copying them straight from the build tree leaves `libpulse.so.0` unable to
find `libpulsecommon-17.0.so` for `dlopen()` clients such as `deniald`. The
upstream tarball and base archive are local build inputs excluded from Git.
