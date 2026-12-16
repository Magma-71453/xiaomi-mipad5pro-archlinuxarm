# Build performance and scheduling

On-device packaging parameters and GNOME thread placement. These are compile and
scheduling settings, not promises about frame rate, battery life or temperature.

## makepkg

| Parameter | Value | Location |
|---|---|---|
| Architecture | aarch64 / aarch64-unknown-linux-gnu | `configs/rootfs/etc/makepkg.conf` |
| CPU | armv8.2-a baseline extensions, `mtune=cortex-a77` | same |
| Parallelism | `MAKEFLAGS=-j$(nproc)` | same |
| LTO | `-flto=4`, only when a package enables it | same |
| Cache | ccache enabled in `BUILDENV` | same |
| Package format | `.pkg.tar.zst` | same |
| Fortran / Rust | separate parameter files | `configs/rootfs/etc/makepkg.conf.d/` |

Check temperature, memory and dual-battery power before a long build. `makepkg`
on the device is also how `linux-elish` is rebuilt in place: the PKGBUILD has a
standalone mode that downloads the pinned kernel tarball and applies
`configs/kernel/patches/*` and `configs/kernel/fragments/*` itself, so no host is
required.

## schedplace

`perf/schedplace` is a thread-placement daemon (C11, no third-party
dependencies). It selects threads by process name, thread comm, path regex,
cgroup, uid or CPU usage, sets affinity, and optionally joins a cpuset or changes
nice. It does not pin frequencies, park cores or change the governor or `SCHED_*`
policy — frequency and energy still belong to schedutil + EAS.

`configs/perf/schedplace.conf` targets the threads GNOME 51 actually creates
(`Mutter Input`, `KMS thread`, `gsd-*`) and processes (`gnome-shell`,
`gnome-session`, `xdg-desktop-portal*`) on `big ∪ prime`; background work
(indexers, package managers, `tracker-miner`, `flatpak`) goes to the little
cores. Build drivers (`makepkg`, `paru`, `yay`, `pamac-manager`) are not moved
to the background cpuset, and compile threads (`make`, `ninja`, `cc1*`, `lto1`,
`ld*`, `clang*`) are exempted by `compile-keep`: they never get a cgroup or nice
change, and an affinity mask inherited as a proper subset of the online CPUs is
restored to the full online set. Thread names must come from the target device —
never guess them from a version number.

```sh
for t in /proc/*/task/*; do c=$(cat "$t/comm" 2>/dev/null) || continue;
  case "$c" in gnome-shell*|Mutter*|KMS*|gsd-*) echo "$c";; esac; done | sort | uniq -c | sort -rn
```

Observe before enabling on the device (manual opt-in only, after unmasking):

```sh
sudo schedplace --once --dry-run --config /etc/schedplace/schedplace.conf
sudo systemctl unmask schedplace.service
sudo systemctl enable --now schedplace
sudo systemctl kill -s USR1 schedplace && journalctl -u schedplace -n 40 --no-pager
```

`schedplace.service` is **masked in the shipped rootfs by default**
(`/etc/systemd/system/schedplace.service -> /dev/null`, enforced by
`scripts/build-rootfs.sh`) because a user reported compile freezes, forced hard
resets and software corruption with thread placement active (B-206); the root
cause has not been independently reproduced on the device. The binary, config
and unit stay installed, but the commands above are manual opt-in only: unmask
first (`sudo systemctl unmask schedplace.service`), enable, and verify on the
device. Re-enabling on the device is pending verification.

Criterion: `decisions` grows with GNOME render/input threads while
`refused_writes` stays 0. The daemon opens the cpuset controller itself, so a
missing `cpuset` mount is not a prerequisite. Build and tests are documented in
`perf/schedplace/README.md`.

See [rebuild.md](rebuild.md) for the rootfs path and
[power-charging.md](power-charging.md) for the power side.
