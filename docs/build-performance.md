# 构建性能与调度

设备端的构包参数与 GNOME 线程放置。这些是编译/调度配置，不是帧率、续航或温度保证。

## makepkg

| 参数 | 值 | 位置 |
|---|---|---|
| 架构 | aarch64 / aarch64-unknown-linux-gnu | `configs/rootfs/etc/makepkg.conf` |
| CPU | armv8.2-a 公共扩展，`mtune=cortex-a77` | 同上 |
| 并发 | `MAKEFLAGS=-j$(nproc)` | 同上 |
| LTO | `-flto=4`，仅包开启时生效 | 同上 |
| 缓存 | BUILDENV 启用 ccache | 同上 |
| 包格式 | `.pkg.tar.zst` | 同上 |
| Fortran / Rust | 分文件参数 | `configs/rootfs/etc/makepkg.conf.d/` |

长时构包前现场确认温度、内存与双包功率。

## schedplace

`perf/schedplace` 是按规则放置线程的守护进程（C11，无第三方依赖）：用进程名/线程 comm/路径正则/cgroup/uid/CPU 占用选出线程，设置 affinity，可选加入 cpuset 或调 nice。它不锁频、不停核、不改 governor 与 `SCHED_*` 策略——频率与能效仍归内核 schedutil + EAS。

规则集 `configs/perf/schedplace.conf` 针对 GNOME 51 的实际线程（`Mutter Input`、`KMS thread`、`gsd-*`）与进程（`gnome-shell`、`gnome-session`、`xdg-desktop-portal*`），默认放 `big ∪ prime`，后台类（索引、打包、tracker-miner、flatpak）落小核。线程名必须来自目标机真实采集，不能凭版本猜。

```sh
for t in /proc/*/task/*; do c=$(cat "$t/comm" 2>/dev/null) || continue;
  case "$c" in gnome-shell*|Mutter*|KMS*|gsd-*) echo "$c";; esac; done | sort | uniq -c | sort -rn
```

设备侧先观察再启用：

```sh
sudo schedplace --once --dry-run --config /etc/schedplace/schedplace.conf
sudo systemctl enable --now schedplace
sudo systemctl kill -s USR1 schedplace && journalctl -u schedplace -n 40 --no-pager
```

判据：`decisions` 随 GNOME 渲染/输入线程增长，`refused_writes` 保持 0。构建与测试见 [perf/schedplace/README.md](../perf/schedplace/README.md)。

使用说明与已知约束见 [rebuild.md](rebuild.md)、[power-charging.md](power-charging.md)。
