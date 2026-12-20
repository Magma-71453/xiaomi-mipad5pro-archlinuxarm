# pipewire-pulse: elish piecewise volume mapping

Local rebuild of Arch Linux ARM `pipewire-pulse 1:1.6.12-1` as `1:1.6.12-4`.

The PulseAudio protocol converts between linear channel amplitudes and
`pa_volume_t` percentages. Upstream uses a cubic curve (`v³` / `cbrt(v)`),
which makes 10% equal -60 dB and 50% equal -18 dB. On elish the speaker is
already quiet at low settings, so this package changes the two conversions in
`src/modules/module-protocol-pulse/message.c` to a piecewise curve:

| percentage | linear amplitude | level |
| --- | --- | --- |
| 10% | ~0.0158 | ~-36 dB |
| 25% | 0.0625 | -24 dB |
| 50% | 0.25 | -12 dB |
| 100% | 1.0 | 0 dB |

The mapping is piecewise: 0–25% uses `0.5 * p^1.5` and 25–100% uses
`p^2`, continuous at 25% (0.0625), so 25%, 50% and 100% stay anchored.

This covers GNOME's volume slider, `pactl`, and other libpulse clients. The
WirePlumber companion patch covers `wpctl`; the libpulse companion patch covers
client-side linear/dB conversions used by `pactl`.

`libpipewire-module-pulse-tunnel.so` is also rebuilt with a small patch that
keeps its conversion to a standard remote PulseAudio server cubic, because
remote PulseAudio still uses the historic `pa_volume_t` cubic protocol scale.

The official `pipewire-pulse-1.6.12-1-aarch64.pkg.tar.xz` is used only as a
base archive so the new package keeps the exact same file list; its
`libpipewire-module-protocol-pulse.so` and
`libpipewire-module-pulse-tunnel.so` are replaced with the rebuilt modules.
Both the upstream tarball and the base archive are local build inputs excluded
from Git.
