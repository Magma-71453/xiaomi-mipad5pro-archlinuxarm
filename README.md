# Xiaomi Mi Pad 5 Pro · Arch Linux + GNOME

为 **Xiaomi Mi Pad 5 Pro（xiaomi-elish，SM8250 / 骁龙 870）** 构建 Arch Linux aarch64 + GNOME 平板系统。

> 默认分支 `main` 就是 GNOME 移植线（本地开发时叫 `archlinux-gnome`）。
>
> **实机已验证**：GDM 启动到 GNOME 51.2、面板识别与背光、`default`/`bt2100` 色彩模式切换、Wi-Fi 与蓝牙（设备派生 MAC）、PipeWire 通路、`/var/log` tmpfs 与 fstrim mask、首启 keyring、触摸键盘开关。逐项命令与结果见 [docs/device-verification.md](docs/device-verification.md)。
>
> **仍待验收**：触摸键盘实际弹出、音频听感、自动旋转行为、GDM greeter、挂起恢复、性能续航。首次安装清空 linux 分区，日常维护不要重刷 rootfs。

```sh
git clone git@github.com:Magma-71453/xiaomi-mipad5pro-archlinuxarm.git
cd xiaomi-mipad5pro-archlinuxarm
bash tests/run.sh          # 六步主机回归，克隆后可直接跑
```

仓库不跟踪任何二进制：`.build/tools` 下的静态 busybox、f2fs-tools、qemu-user 由脚本首次构建时按 sha256 自动获取。

## 特性

| 项目 | 当前方案 |
|---|---|
| 桌面 | GNOME 51；本轮包解析 gnome-shell 1:51.2-1、GDM/mutter 51.2-1；GDM Wayland 自动登录 elish，GNOME 内置 OSK |
| 包源 | drzee 非官方 Arch aarch64 端口，仅 core/extra/forge，滚动更新，不锁定上述版本 |
| 内核 | 保留 main 的 configs/kernel：pmaports config、0001/0002 补丁、fragments，LLVM 交叉构建 |
| 音频 | UCM2 八路功放增益、DSP/DRE、TDM 右声道修复、ADC1/ADC4 麦克风、独立 MultiMedia2 FE、WirePlumber S16LE |
| MAC | NetworkManager stable-ssid（每 SSID 稳定随机）与扫描随机；Wi-Fi/BT 零地址由设备身份派生兜底 |
| 日志 | log2ram 1.7.2，256M tmpfs，journald 64M 上限 |
| 平板硬件 | 保留 bq2597x 快充、蓝牙重连、iio-sensor-proxy + libssc mount-matrix 规则、SDSP 配置；限制见下文 |

## 快速构建

在仓库根目录的 Bash 执行；依赖和完整安装见 [INSTALL.md](INSTALL.md)。以下不连接设备。

**1. 测试与依赖解析**：

```sh
bash tests/run.sh
bash scripts/build-rootfs.sh --resolve-only
```

**2. 内核与固件**：

```sh
export DATE=$(date +%Y%m%d)
ROOT_DIR="$PWD" BUILD_DIR="$PWD/.build/kbuild" \
  OUT_DIR="$PWD/output/$DATE/kernel" MANIFEST="$PWD/output/$DATE/MANIFEST.kernel" \
  bash scripts/build-kernel.sh
bash scripts/fetch-gpu-firmware.sh --out .build/firmware/elish-gpu \
  --rootfs-out .build/firmware/elish-rootfs
```

**3. GNOME rootfs 与 boot**：

```sh
OUT_DIR="$PWD/output/$DATE/gnome-rootfs" OUT_ROOT="$PWD/output/$DATE" \
  bash scripts/build-rootfs.sh --modules "output/$DATE/kernel/modules.tar.zst" \
  --firmware .build/firmware/elish-rootfs
bash scripts/build-release.sh --date "$DATE" --skip-kernel --no-publish
```

可选 `--overlay` 可加入已构建的 aarch64 qbootctl，不能装入主机二进制。rootfs 的 sload.f2fs 路径有大文件损坏历史，**非零退出不得刷入**；loop 重建与清单刷新见安装教程。

## 产物

所有交付产物在 `output/YYYYMMDD/`；`.build/` 只存忽略的缓存/中间树，不入库。

| 相对日期目录的路径 | 用途 |
|---|---|
| gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst | rootfs 归档，不能直接 fastboot flash |
| gnome-rootfs/linux-rootfs-f2fs.img | 默认 loop 路径生成约 8 GiB 小镜像；首启挂载前离线扩到 linux 分区实际末尾 |
| kernel/Image.gz、kernel/dtbs/、kernel/modules.tar.zst | 内核、面板 DTB、配套模块 |
| boot/boot.img / boot/boot-boe-alt.img | CSOT / BOE 面板镜像，只写 boot_b |
| boot/initramfs.cpio.gz | 已打入 boot 镜像的 initramfs |
| MANIFEST.rootfs、MANIFEST、SHA256SUMS | rootfs 分项清单、汇总清单和校验和；默认 OUT_ROOT 为日期目录 |

## 已知限制

- 所有设备验收仍待执行；主机测试和解析不证明硬件正常。
- 小镜像是设计选择，linux 容量必须 ≥ 镜像大小；首启 fsck 门禁失败会 fail-closed、不挂载 linux，提示回 fastboot 切 Android。日志 /var/log/resize.log（initramfs 内 /tmp/resize.log）；elish.noresize=1 只用于跳过扩容排障。换机型/分区表必须重新核对，不能固定假设 195 GiB。
- 不提供 FEX-Emu、Waydroid；niri、tablet-shell、wvkbd 均已移除，不再是现役方案。
- 三仓没有 hexagonrpcd；保留 hexagonrpcd-sdsp.conf 不代表 SDSP 自启动。自动旋转待验。
- elish-fastcharge 经 rootfs overlay 的 multi-user.target.wants 静态链接启用；apply_systemd 显式列表未重复列出。实际快充依赖 bq2597x 与电源 sysfs，实机行为待验证。
- build-release 只打包已有 rootfs，不构建它；生成的 Release 说明仍须人工复核，不能当实机证据。

## 文档索引

| 文档 | 用途 |
|---|---|
| [INSTALL.md](INSTALL.md) | 构建、安装、首启、排障、回 Android |
| [AGENTS.md](AGENTS.md) | 后续 agent 安全约束与维护手册 |
| [bug.md](bug.md) | 唯一缺陷台账，历史证据须结合当前分支复核 |
| [docs/audio.md](docs/audio.md) | 音频历史专题，配置以 configs/rootfs 为准 |
| [docs/power-charging.md](docs/power-charging.md) | 双电池与快充背景 |
| [docs/flash-guide.md](docs/flash-guide.md) | 引导历史背景；操作以本分支顶层教程和脚本为准 |

`docs/` 保留历史材料，不能据其恢复已移除桌面组件。
