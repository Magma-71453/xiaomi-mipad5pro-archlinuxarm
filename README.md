# Arch Linux + GNOME on the Xiaomi Mi Pad 5 Pro

A tablet-first Arch Linux aarch64 system for the Xiaomi Mi Pad 5 Pro (`xiaomi-elish`, SM8250 / Snapdragon 870), running GNOME 51 on Wayland.

Every item marked *verified* below was exercised on real hardware; commands and output are recorded in [docs/device-verification.md](docs/device-verification.md).

```
fastboot flash boot_b  boot.img   — kernel + DTB + initramfs (per-panel build)
        │
        ▼
   initramfs   panel modules · GPU firmware (a650_gmu/sqe/zap) · f2fs-tools
        │      fsck gate → resize.f2fs → switch_root
        ▼
   linux (f2fs)   systemd → GDM (Wayland) → GNOME 51, auto-login
```

## Hardware status

| Component | State | Notes |
|---|---|---|
| Display, touch, backlight | verified | CSOT and BOE panel variants, ktz8866 backlight |
| Audio | verified | 8× CS35L41 speakers, WCD938x mic; acoustic metrics not quantified |
| Auto-rotation | verified | libssc → `elish-autorotate` → mutter, not iio-sensor-proxy alone |
| Ambient light, accelerometer | verified | via SLPI DSP + hexagonrpcd + libssc |
| Wi-Fi / Bluetooth | verified | serial-derived MACs, scan randomisation |
| Suspend / resume | verified | restore tested with the power key |
| Cameras | partial | both sensors output RAW frames; libcamera capture works; no autofocus or app pipeline |
| HDR10 | partial | BT.2100 colour mode switchable; tone-map curve uncalibrated |
| Dolby Vision | no output path | mainline has no DV engine; playback goes through renderer tone mapping |
| Depth camera | unsupported | node disabled in DT, endpoints detached |

Kernel is the postmarketOS SM8250 tree plus six local patches (TDM slots, WCD938x capture, OV13B10 DT match, depth detach, HDR connector capabilities, PQ→panel tone mapping) and three config fragments.

## Quick start

Host needs Linux and Bash. From the repository root, without a device attached:

```sh
git clone https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm.git
cd xiaomi-mipad5pro-archlinuxarm
bash tests/run.sh          # six host-side checks
```

Building an image and flashing it are documented step by step in [INSTALL.md](INSTALL.md).

## Documentation

| Document | Contents |
|---|---|
| [INSTALL.md](INSTALL.md) | Full build and flash procedure, first boot, troubleshooting |
| [docs/device-verification.md](docs/device-verification.md) | What was tested on the device and how |
| [docs/rebuild.md](docs/rebuild.md) | rootfs assembly, release gates, local package builds |
| [docs/flash-guide.md](docs/flash-guide.md) | Partition whitelist and release order |
| [docs/partitioning.md](docs/partitioning.md) | Partition layout and image sizing |
| [docs/gnome-desktop.md](docs/gnome-desktop.md) | GDM/OSK configuration, autorotation, patched packages |
| [docs/audio.md](docs/audio.md) | UCM2 mapping and audio verification |
| [docs/network-mac.md](docs/network-mac.md) | Wi-Fi/BT addressing scheme |
| [docs/power-charging.md](docs/power-charging.md) | Dual battery, charge pump, suspend |
| [docs/log2ram.md](docs/log2ram.md) | 256M tmpfs logging |
| [docs/hdr.md](docs/hdr.md) | HDR path and its current limits |
| [docs/sensors-camera-plan.md](docs/sensors-camera-plan.md) | Sensor stack and camera bringup |
| [bug.md](bug.md) | Defect ledger: every known issue with root cause and status |
| [AGENTS.md](AGENTS.md) | Operating manual for automated contributors |

## Safety

Only three partitions are ever touched: write `boot_b`, write `linux`, and a single gated `dtbo_b` erase during first installation. Everything else — `boot_a`, `super`, `system_b`, `userdata`, `vendor_boot`, `persist`, `modem` — is refused by `scripts/flash-elish.sh`, which runs dry-run by default and requires a verified SHA256 plus a partition-size check before writing.

First installation wipes the `linux` partition. Do not reflash rootfs to maintain an existing system; see [INSTALL.md](INSTALL.md) §6. Build artefacts belong in `output/YYYYMMDD/` and are never committed.

## License

GPL-2.0-only, see [LICENSE](LICENSE). Third-party components keep their own licences: Arch packages under distribution terms, the Linux kernel under GPL-2.0, GNOME under GPL/LGPL, UCM2 configuration under alsa-ucm-conf terms.

---

# 中文说明

面向 Xiaomi Mi Pad 5 Pro（`xiaomi-elish`，SM8250 / 骁龙 870）的 Arch Linux aarch64 平板系统，使用 GNOME 51 Wayland 桌面。

下表标为"已验证"的项目均在实机执行过，命令与结果记录在 [docs/device-verification.md](docs/device-verification.md)。

## 硬件状态

| 部件 | 状态 | 说明 |
|---|---|---|
| 屏幕、触摸、背光 | 已验证 | CSOT / BOE 两种面板，ktz8866 背光 |
| 音频 | 已验证 | 8× CS35L41 扬声器 + WCD938x 麦克风；声学指标未量化 |
| 自动旋转 | 已验证 | libssc → `elish-autorotate` → mutter，不完全依赖 iio-sensor-proxy |
| 环境光、加速度计 | 已验证 | 经 SLPI DSP + hexagonrpcd + libssc |
| Wi-Fi / 蓝牙 | 已验证 | 序列号派生 MAC，扫描随机化 |
| 挂起 / 恢复 | 已验证 | 电源键唤醒已实测 |
| 相机 | 部分可用 | 前后摄可出 RAW 帧，libcamera 可取帧；无自动对焦、无应用级链路 |
| HDR10 | 部分可用 | 可切换 BT.2100 色彩模式；tone map 曲线未标定 |
| 杜比视界 | 无输出通路 | mainline 无 DV 引擎，只能靠渲染端 tone map |
| 景深副摄 | 不支持 | DT 中 disabled 并摘除 endpoint |

内核为 postmarketOS SM8250 树加六个本地补丁（TDM 声道、WCD938x capture、OV13B10 DT 匹配、景深摘除、HDR 连接器能力、PQ→面板映射）与三个 config fragment。

## 快速开始

主机需要 Linux 与 Bash，在仓库根目录执行，不需要连接设备：

```sh
git clone https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm.git
cd xiaomi-mipad5pro-archlinuxarm
bash tests/run.sh          # 六步主机检查
```

完整构建与刷写步骤见 [INSTALL.md](INSTALL.md)。

## 文档

文件清单见上方英文表格；`docs/` 为专题说明，[bug.md](bug.md) 是唯一缺陷台账，[AGENTS.md](AGENTS.md) 是自动化协作手册。

## 安全提示

只操作三个分区：写 `boot_b`、写 `linux`，以及首次安装时一次门控的 `dtbo_b` 擦除。其余分区（`boot_a`、`super`、`system_b`、`userdata`、`vendor_boot`、`persist`、`modem`）都会被 `scripts/flash-elish.sh` 拒绝；脚本默认 dry-run，执行前要求已核验的 SHA256 与分区容量检查。

首次安装会清空 `linux` 分区。维护已有设备不要重刷 rootfs，见 [INSTALL.md](INSTALL.md) 第 6 节。构建产物只放 `output/YYYYMMDD/`，不入库。

## 许可证

GPL-2.0-only，全文见 [LICENSE](LICENSE)。第三方组件遵循各自许可：Arch 软件包按发行版条款，Linux 内核按 GPL-2.0，GNOME 按 GPL/LGPL，UCM2 配置按 alsa-ucm-conf 条款。
