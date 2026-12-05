# schedplace

## 这是什么

一个按规则放置线程的守护进程（C11，无第三方依赖）。它只做两件事：

1. 用简单的匹配键（进程名 / 线程 comm / 可执行路径正则 / cgroup / uid / CPU 占用）选出线程；
2. 把这些线程放到运行时探测到的某个核簇：设置 `sched_setaffinity` 掩码，可选加入 cgroup v2 的 cpuset 组，可选调整 nice。

它**不**锁频、**不**停核、**不**改 governor、**不**写 CPU hotplug、**不**改 `SCHED_*` 策略。频率和能效仍然归内核的 schedutil + EAS。

## 构建 / 测试 / 安装

构建产物一律放在仓库之外（默认 `../../../.build/perf/schedplace`），可以用 `BUILD_DIR=` 改：

```sh
make -C perf/schedplace                  # 默认 BUILD_DIR 在仓库外
make -C perf/schedplace test             # 单元测试 + 端到端测试
make -C perf/schedplace BUILD_DIR=/tmp/sp test
sudo make -C perf/schedplace install DESTDIR=/          # 装 bin/config/unit
```

二进制路径：`${BUILD_DIR:-../../../.build/perf/schedplace}/schedplace`。`make -C perf/schedplace print-build-dir` 会打印实际目录。

## 运行

```sh
# 只观察，不写任何文件（不需要 root）
./schedplace --once --dry-run --config ../../configs/perf/schedplace.conf
./schedplace --dry-run --config ../../configs/perf/schedplace.conf   # 常驻观察

# 真正生效（需要 root：写 cpuset + 给别的进程设 affinity）
sudo ./schedplace --config /etc/schedplace/schedplace.conf

# 查拓扑与配置
./schedplace --show-topology --sysfs-root /sys/devices/system/cpu
./schedplace --check-config --config ../../configs/perf/schedplace.conf

# 运行中看状态（SIGUSR1 打印拓扑、计数器、逐规则命中数、被跟踪线程）
kill -USR1 $(pidof schedplace)
```

退出码：

| 码 | 含义 |
|---|---|
| 0 | 正常 |
| 1 | 用法或配置错误 |
| 2 | 安全拒绝（例如配置要求 legacy performance profile，但没给 `--allow-profile-performance`） |
| 3 | 运行时失败 |

## 文档

- 设计与规则语义：本目录 `main.c`、`lib/sp_rules.c`、`include/sp_rules.h` 的注释为唯一真相源。
- 现役规则集：`configs/perf/schedplace.conf`。
- 分支整体构建与验收：`docs/rebuild.md`、`docs/handoff-gnome-branch.md`。

## GNOME 会话下的规则依据与验证

规则里的线程名必须来自真实会话，不能凭版本猜。在目标机的 GNOME 会话里采集：

```sh
for t in /proc/*/task/*; do c=$(cat "$t/comm" 2>/dev/null) || continue;
  case "$c" in gnome-shell*|Mutter*|KMS*|gsd-*) echo "$c";; esac; done | sort | uniq -c | sort -rn
```

`configs/perf/schedplace.conf` 当前针对 GNOME 45+/GNOME Shell 51 的已知线程（`Mutter Input`、`KMS thread`、`gsd-*`）与进程（`gnome-shell`、`gnome-session`、`xdg-desktop-portal*`）。默认放置在 `big ∪ prime`，后台类（索引、打包、`tracker-miner`、`flatpak`）落小核。

本目录不提供在 x86 主机上跑完整网关测试的办法：端到端测试需要读真实 `/proc`，qemu-user 下会报 `scan failed: /proc produced no readable processes`，那 21 项失败属环境限制。主机上能做的是：

```sh
make -C perf/schedplace BUILD_DIR=/tmp/sp-check            # 交叉/本机编译
/tmp/sp-check/schedplace --check-config --config configs/perf/schedplace.conf   # 只解析配置
/tmp/sp-check/schedplace --show-topology                   # 只看簇探测
```

设备侧（有 root）先观察再启用：

```sh
sudo schedplace --once --dry-run --config /etc/schedplace/schedplace.conf
sudo systemctl enable --now schedplace
sudo systemctl kill -s USR1 schedplace && journalctl -u schedplace -n 40 --no-pager
```

判据：`decisions` 计数随 GNOME 渲染/输入线程增长，`refused_writes` 保持 0；`uname -r` 对应 7.3.0。
