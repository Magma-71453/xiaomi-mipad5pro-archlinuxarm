# Xiaomi Mi Pad 5 Pro · Arch Linux + GNOME

在小米平板 5 Pro（`xiaomi-elish`，SM8250 / 骁龙 870）上运行 Arch Linux aarch64 与 GNOME 51（Wayland），GDM 自动登录，桌面为触屏优化的平板形态。

`Arch Linux aarch64` · `GNOME 51.2` · `GDM on Wayland` · `SM8250 (xiaomi-elish)` · `已实机验收`

## 特性

| 项目 | 方案 |
|---|---|
| 桌面 | GNOME 51，GDM Wayland 自动登录 `elish`，使用 GNOME 内置屏幕键盘 |
| 包源 | drzee 非官方 Arch aarch64 端口，仅 `core` / `extra` / `forge`，滚动更新不锁版本 |
| 内核 | 沿用主线 `configs/kernel`：pmaports config、`0001`/`0002` 补丁与 fragments，LLVM 交叉构建 |
| 显示 | 原厂 2560×1600 面板（CSOT / BOE 两版 DTB），8 bit + FRC 输出；连接器发布 HDR 能力，`elish-hdr` 可切换 BT.2100 |
| 音频 | UCM2 八路功放增益与 DSP/DRE、TDM 右声道修复、ADC1/ADC4 麦克风、独立 MultiMedia2 FE、WirePlumber 麦克风 S16LE |
| 无线 | NetworkManager 按接口固有地址固定 MAC、扫描随机；Wi-Fi/BT 零地址由设备身份派生兜底，配置了蓝牙自动重连 |
| 电源与日志 | log2ram 256M tmpfs 承载 `/var/log`，journald 上限 64M，`fstrim.timer` 保持 mask |
| 平板硬件 | bq2597x 快充、iio-sensor-proxy 与 libssc 挂载矩阵（自动旋转）、SDSP 配置 |

## 实机状态

整套系统已在真机安装并验收：启动进入 GNOME 桌面、触摸键盘、音频、自动旋转、Wi-Fi 与蓝牙、挂起恢复、HDR 相关内核能力均正常。逐项命令与结果见 [docs/device-verification.md](docs/device-verification.md)。

已知限制与仍待量化的项目（充电功率与温升、性能续航数字）记录在 [bug.md](bug.md)，该文件同时是本项目唯一的缺陷台账。

## 快速开始

主机需 Linux + Bash；依赖清单与完整安装流程见 [INSTALL.md](INSTALL.md)。以下命令均在仓库根目录执行，不需要连接设备。

```sh
git clone git@github.com:Magma-71453/xiaomi-mipad5pro-archlinuxarm.git
cd xiaomi-mipad5pro-archlinuxarm
bash tests/run.sh              # 六步主机回归
bash scripts/build-rootfs.sh --resolve-only   # 解析 drzee 依赖闭包
```

仓库不跟踪任何二进制；`.build/tools` 下的静态 busybox、f2fs-tools、qemu-user 由脚本首次构建时按 sha256 自动获取。

**构建内核与固件**：

```sh
export DATE=$(date +%Y%m%d)
ROOT_DIR="$PWD" BUILD_DIR="$PWD/.build/kbuild" \
  OUT_DIR="$PWD/output/$DATE/kernel" MANIFEST="$PWD/output/$DATE/MANIFEST.kernel" \
  bash scripts/build-kernel.sh
bash scripts/fetch-gpu-firmware.sh --out .build/firmware/elish-gpu \
  --rootfs-out .build/firmware/elish-rootfs
```

**组装 rootfs 与 boot 镜像**：

```sh
OUT_DIR="$PWD/output/$DATE/gnome-rootfs" OUT_ROOT="$PWD/output/$DATE" \
  bash scripts/build-rootfs.sh --modules "output/$DATE/kernel/modules.tar.zst" \
  --firmware .build/firmware/elish-rootfs
bash scripts/build-release.sh --date "$DATE" --skip-kernel --no-publish
```

rootfs 的 `sload.f2fs` 路径有损坏大文件的历史，**非零退出不得刷入**；loop 重建与清单刷新见 [INSTALL.md](INSTALL.md)。

## 产物

全部产物写入 `output/YYYYMMDD/`，`.build/` 只是被忽略的缓存与中间树。

| 路径（相对日期目录） | 用途 |
|---|---|
| `gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst` | rootfs 归档，不能直接 fastboot flash |
| `gnome-rootfs/linux-rootfs-f2fs.img` | 默认 loop 路径生成约 8 GiB 小镜像，首启挂载前离线扩到 linux 分区末尾 |
| `kernel/Image.gz`、`kernel/dtbs/`、`kernel/modules.tar.zst` | 内核、面板 DTB、配套模块 |
| `boot/boot.img` / `boot/boot-boe-alt.img` | CSOT / BOE 面板的 boot 镜像，只写 `boot_b` |
| `boot/initramfs.cpio.gz` | 已打入 boot 镜像的 initramfs |
| `MANIFEST.rootfs`、`MANIFEST`、`SHA256SUMS` | rootfs 分项清单、汇总清单与校验和 |

## 刷写安全

**只写 `boot_b` 与 `linux`，`dtbo_b` 只允许一次性门控 erase，其余分区一律不写不擦。** 统一通过 `scripts/flash-elish.sh`：默认 dry-run，执行需 `--execute`，刷前校验 SHA256 与容量。首次装机需要清空 `linux` 并擦除 `dtbo_b` 上的 Android overlay，具体门控与二次确认见 [INSTALL.md](INSTALL.md) 与 [docs/flash-guide.md](docs/flash-guide.md)。

## 文档

| 文档 | 内容 |
|---|---|
| [INSTALL.md](INSTALL.md) | 从零安装：前置条件、分区白名单、bootstrap、刷写与首启 |
| [docs/device-verification.md](docs/device-verification.md) | 实机验收清单与复测命令 |
| [docs/hdr.md](docs/hdr.md) | 显示色彩能力、BT.2100 的可行性实测与结论 |
| [docs/gnome-desktop.md](docs/gnome-desktop.md) | GNOME/GDM/dconf 方案与屏幕键盘 |
| [docs/audio.md](docs/audio.md) | UCM2、功放与麦克风链路 |
| [docs/network-mac.md](docs/network-mac.md) | Wi-Fi/BT 地址派生与连接策略 |
| [docs/power-charging.md](docs/power-charging.md) | 双电量计、快充与电源策略 |
| [docs/flash-guide.md](docs/flash-guide.md) | 刷写参数契约与安全门禁 |
| [docs/rebuild.md](docs/rebuild.md) | 重建 rootfs 的完整契约与历史坑 |
| [bug.md](bug.md) | 唯一缺陷台账（B 编号） |

## 参与贡献

- 修改配置时以 `configs/` 为真相源，设备上的 `/etc` 只是副本；只改设备不入库的改动不会被接受。
- 提交前跑 `bash tests/run.sh`，六步应全部通过；新增行为请同时补测试或文档。
- 不提交二进制、固件、镜像、下载缓存与任何口令文件；产物只放 `output/YYYYMMDD/`。
- 硬件相关结论请附实机证据（命令与输出），未在设备上复现的改动标注为待验证。
- 缺陷与回归记录进 [bug.md](bug.md)，按 B 编号递增，说明现象、根因、修法与验证。

## 免责声明

刷机有风险：写错分区、刷错面板 DTB 或断电都可能让设备无法开机。请先备份数据并确认机型为 `xiaomi-elish`。本项目按现状提供，不附带任何担保；因使用本仓库内容造成的设备损坏或数据丢失，由使用者自行承担。

第三方组件（Arch Linux 软件包、drzee 端口、Linux 内核、GNOME）遵循各自许可证。本仓库尚未声明自身的分发许可证，补充前请勿视为已授权再分发。
