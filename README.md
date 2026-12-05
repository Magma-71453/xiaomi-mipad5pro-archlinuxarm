# Xiaomi Mi Pad 5 Pro · Arch Linux + GNOME

为 Xiaomi Mi Pad 5 Pro（`xiaomi-elish`，SM8250 / 骁龙 870）打造的 Arch Linux aarch64 平板系统，运行 GNOME Wayland。

## 特性

- **主线 Linux 内核**：基于上游内核，包含 elish 设备适配与硬件修复。
- **相机可用**：前置与后置摄像头均已实机验证可取帧；覆盖 libcamera 单帧拍摄与内核 RAW 图像链路。
- **音频正常**：扬声器播放、麦克风录音已在设备上确认可用。
- **传感器可用**：环境光与加速度计已验证；屏幕方向功能已实机确认。
- **性能调优**：针对 ARMv8.2-A 与 Cortex-A77 设置软件包编译参数，并提供 GNOME 交互线程调度规则。

> 相机验证指前后摄像头取帧，不代表自动对焦、视频通话或所有 ISP 成像场景均已验收。性能参数是编译与调度配置，不构成帧率、续航或温度保证。

## 快速开始

主机需 Linux 与 Bash。完整依赖、构建和安装步骤见 [INSTALL.md](INSTALL.md)。以下命令在仓库根目录执行，不需要连接设备：

```sh
git clone https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm.git
cd xiaomi-mipad5pro-archlinuxarm
bash tests/run.sh
```

## 文档

- [安装与刷写说明](INSTALL.md)
- [实机验证记录](docs/device-verification.md)
- [相机与传感器记录](bug.md#b-160-sdsp传感器栈与camss-raw链路的实机结论)
- [音频配置与验证](docs/audio.md)
- [性能与 ARMv8.2-A 编译参数](docs/build-performance.md)
- [GNOME 桌面说明](docs/gnome-desktop.md)
- [唯一缺陷台账](bug.md)

## 安全提示

刷写有风险。只操作文档明确列出的分区，并严格遵循 [INSTALL.md](INSTALL.md) 的安全门禁；维护已有设备时不要重刷 rootfs。构建产物只放在 `output/YYYYMMDD/`，不要提交二进制、固件、镜像、下载缓存或口令文件。

## 许可证

本仓库以 **GPL-2.0-only** 分发，全文见 [LICENSE](LICENSE)。目录中的内核补丁同样按 GPL-2.0 授权，与该文件一致。

第三方组件遵循各自许可证：Arch Linux 软件包与 drzee 端口按发行版许可证，Linux 内核按 GPL-2.0，GNOME 按 GPL/LGPL，UCM2 配置按 alsa-ucm-conf 的许可条款。
