# archlinux-gnome 交接

实机已完成验收，当前分支为 xiaomi-elish / SM8250 的 drzee Arch Linux aarch64 + GNOME 51.2 重写用户空间。main 保留范围为 `configs/kernel` 的 config、0001–0006 补丁与 fragments；用户空间完全重写，不沿用任何旧桌面验收结论。

## 当前状态

| 决策 | 当前值 | 入口 |
|---|---|---|
| 目标 | Xiaomi Mi Pad 5 Pro / xiaomi-elish / SM8250，aarch64 + GNOME 51.2 | [versions](research/versions.md) |
| 包源 | drzee 非官方端口，仅 core/extra/forge | `configs/rootfs/etc/pacman.conf` |
| 内核 | main config + 0001–0006 + fragments | [findings/kernel.md](findings/kernel.md) |
| 桌面 | GDM Wayland，自动登录 elish，dconf OSK | [gnome-desktop.md](gnome-desktop.md) |
| 网络 | permanent 派生 MAC + 扫描随机，Wi-Fi 冷启延迟修复 | [network-mac.md](network-mac.md) |
| 日志 | vendored log2ram 1.7.2，256M / 64M | [log2ram.md](log2ram.md) |
| 传感器/相机 | libssc + elish-autorotate，前后摄 RAW 可出帧 | [sensors-camera-plan.md](sensors-camera-plan.md) |
| HDR | 内核补丁已刷入，bt2100 色彩模式实机切换 | [hdr.md](hdr.md) |
| 台账 | bug.md 唯一，旧编号不复用 | [bug.md](../bug.md) |

## 构建入口

```sh
bash scripts/build-rootfs.sh --resolve-only     # 只验签与解析
bash tests/run.sh                               # 六步主机回归

# 完整组装
OUT_DIR="$PWD/output/$DATE/gnome-rootfs" OUT_ROOT="$PWD/output/$DATE" \
  sudo env FAKEROOTKEY=1 bash scripts/build-rootfs.sh \
  --modules "output/$DATE/kernel/modules.tar.zst" \
  --firmware .build/firmware/elish-rootfs
```

| 产物 | 位置 |
|---|---|
| 归档 | `output/YYYYMMDD/gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst` |
| f2fs 镜像 | 同目录 `linux-rootfs-f2fs.img` |
| boot | `output/YYYYMMDD/boot/boot.img`（CSOT）/ `boot-boe-alt.img`（BOE） |
| 清单 | `OUT_ROOT/MANIFEST.rootfs`、`OUT_ROOT/SHA256SUMS` |

输入准备与 B-145 见 [rebuild.md](rebuild.md)，白名单见 [flash-guide.md](flash-guide.md)。产物只放 `output/YYYYMMDD/`，不入库，不记录真实 IP/SSID/口令。

## 关键约束

- rootfs 的 `--modules` 必须是 kernel 产出的完整 `modules.tar.zst`，禁止 `.build/modstage`（bug.md B-157）。
- 修改 kernel config 后一律 `--rebuild` 全量重编（bug.md B-160 操作教训）。
- 不混装 Arch Linux ARM 官方源。
- 切槽/重启单独授权执行，不由刷写脚本执行。

## 本地补丁包

`packages/local` 下三个包因上游缺陷锁定版本，不允许滚动源升级覆盖：`libssc`（open/close 错误被吞）、`iio-sensor-proxy`（claim 竞态）、`libgtop`（arm64 处理器名称空白，B-164）。重新构建：`sudo bash scripts/build-local-pkgs.sh`（需 aarch64 chroot）。

## Git 历史节点

| 提交 | 内容 |
|---|---|
| 608c2f6 | audio：8 amp 增益、Mic S16LE |
| 0ad53ec | net：stable-ssid（已废弃），全零兜底 |
| c0970ba | rootfs：GNOME 51、GDM 自动登录 |
| 7435bfa | log2ram：vendored 1.7.2 |
| d0ac056 | build：drzee、新 rootfs 管线 |
| 7c52140 | 修复特殊位补偿表达式（B-156，随后删除） |
| d09a20b | 保留包内 numeric 所有权，删除拍平逻辑（B-155） |
| fe71cca | Wi-Fi 冷启延迟：等待窗口 60s + timer 重试（B-163） |

设备恢复后以现场证据回填 [bug.md](../bug.md)；不另建台账。
