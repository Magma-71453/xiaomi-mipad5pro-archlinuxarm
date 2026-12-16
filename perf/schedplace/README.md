# schedplace

## What it does

`schedplace` is a rule-driven thread placement daemon written in C11 with no third-party dependencies. It does two things:

1. Selects threads using lightweight match keys (process name, thread `comm`, executable path regex, cgroup, UID, or CPU utilization).
2. Places matched threads onto a runtime-discovered CPU cluster by setting `sched_setaffinity`, optionally moving them into a cgroup v2 `cpuset`, and optionally adjusting `nice`.

It does **not** lock frequencies, offline cores, change governors, touch CPU hotplug, or alter `SCHED_*` policies. Frequency scaling and power efficiency remain under the kernel's `schedutil` + EAS scheduler.

`cluster = keep` is a matched exemption, not a placement on a reserved core: it never changes a cpuset or `nice`, and if the thread inherits an affinity mask that is a proper subset of the online CPUs, the daemon restores the full online mask.

## Build, test, and install

Build artifacts always live outside the repository (default `../../../.build/perf/schedplace`), configurable via `BUILD_DIR=`:

```sh
make -C perf/schedplace                  # default BUILD_DIR is outside the repo
make -C perf/schedplace test             # unit tests + end-to-end tests
make -C perf/schedplace BUILD_DIR=/tmp/sp test
sudo make -C perf/schedplace install DESTDIR=/  # install binary, config, unit
```

Binary path: `${BUILD_DIR:-../../../.build/perf/schedplace}/schedplace`. Run `make -C perf/schedplace print-build-dir` to print the resolved directory.

## Running

```sh
# Observe only, no writes (no root required)
./schedplace --once --dry-run --config ../../configs/perf/schedplace.conf
./schedplace --dry-run --config ../../configs/perf/schedplace.conf   # daemon dry-run

# Active placement (requires root for cpuset and cross-process affinity)
sudo ./schedplace --config /etc/schedplace/schedplace.conf

# Inspect topology and validate config
./schedplace --show-topology --sysfs-root /sys/devices/system/cpu
./schedplace --check-config --config ../../configs/perf/schedplace.conf

# Dump live status (SIGUSR1 prints topology, counters, per-rule hits, tracked threads)
kill -USR1 $(pidof schedplace)
```

Exit codes:

| Code | Meaning |
|---|---|
| 0 | Success |
| 1 | Usage or configuration error |
| 2 | Safety refusal (for example, legacy performance profile without `--allow-profile-performance`) |
| 3 | Runtime failure |

## References

- Design and rule semantics: comments in `main.c`, `lib/sp_rules.c`, and `include/sp_rules.h` are the source of truth.
- Active rule set: `configs/perf/schedplace.conf`.
- Rootfs build and verification: `docs/rebuild.md` and `docs/build-performance.md`.

## GNOME session rules and verification

Thread names in rules must be observed on a real session rather than guessed. Inspect live GNOME threads on the device with:

```sh
for t in /proc/*/task/*; do c=$(cat "$t/comm" 2>/dev/null) || continue;
  case "$c" in gnome-shell*|Mutter*|KMS*|gsd-*) echo "$c";; esac; done | sort | uniq -c | sort -rn
```

`configs/perf/schedplace.conf` targets GNOME 51 / Mutter threads (`Mutter Input`, `KMS thread`, `gsd-*`) and session processes (`gnome-shell`, `gnome-session`, `xdg-desktop-portal*`). Interactive desktop threads default to `big ∪ prime`, while background workloads (indexers, package managers, `tracker-miner`, `flatpak`) stay on the little cluster. Build drivers (`makepkg`, `paru`, `yay`, `pamac-manager`) are not moved to the background cpuset; compile threads (`make`, `ninja`, `cc1*`, `lto1`, `ld*`, `clang*`) hit `compile-keep`.

On an x86_64 host, end-to-end tests that read real `/proc` cannot run under `qemu-user` (`scan failed: /proc produced no readable processes`). Host checks can still compile, parse rules, and inspect topology:

```sh
make -C perf/schedplace BUILD_DIR=/tmp/sp-check
/tmp/sp-check/schedplace --check-config --config configs/perf/schedplace.conf
/tmp/sp-check/schedplace --show-topology
```

On the device (with `sudo`), observe in dry-run mode before enabling:

```sh
sudo schedplace --once --dry-run --config /etc/schedplace/schedplace.conf
sudo systemctl unmask schedplace.service
sudo systemctl enable --now schedplace
sudo systemctl kill -s USR1 schedplace && journalctl -u schedplace -n 40 --no-pager
```

In the shipped rootfs the unit is masked to `/dev/null` by default because of a
user-reported compile freeze, hard reset and software corruption (bug.md B-206);
unmask with `sudo systemctl unmask schedplace.service` before enabling.

Acceptance criteria: `decisions` increases as GNOME render/input threads run, and `refused_writes` stays at `0`.
