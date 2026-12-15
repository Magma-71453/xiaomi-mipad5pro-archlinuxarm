# 小米平板 5 Pro 的 Arch Linux + GNOME

[English](English-README.md) | [简体中文](SChinese-README.md)

面向 `xiaomi-elish`（SM8250 / Snapdragon 870）的 Arch Linux ARM 平板系统，采用 GNOME 51.2 + Wayland，提供完整的桌面 Linux 使用体验。

- **设备：** Xiaomi Mi Pad 5 Pro (`xiaomi-elish`)
- **平台：** ARM64 / Qualcomm SM8250
- **桌面：** GNOME 51.2 / Wayland
- **引导：** U-Boot + systemd-boot
- **文件系统：** F2FS
- **软件源：** drzee Arch Linux ARM (`core` / `extra` / `forge`)

---

## 1. 完整构建

本项目支持在本地 Linux 主机上从源码构建完整的可安装系统镜像，也支持通过 GitHub Actions 自动构建。两条链路调用**同一批脚本、同一批配置**，产物布局一致。

### 本地构建

**构建环境：**

- Arch Linux x86_64，或 Ubuntu 26.04（x86_64 / aarch64）
- 需要 `sudo`、可用的 mount namespace、loop 设备与 F2FS 内核支持
- x86_64 主机必须先启用 `qemu-aarch64` binfmt（`systemctl restart systemd-binfmt`）；aarch64 主机不需要 QEMU，但**两种架构都要** `.build/aarch64-chroot`
- 磁盘：8 GiB 系统镜像 + 一份同样大小的探测副本（默认 `/var/tmp`，可用 `--probe-dir` 改路径）+ 约 13 GiB `.build/`（本机实测值，非硬性上限；文档只承诺「tens of GiB」）

**开始构建：**

```bash
git clone https://github.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm.git
cd xiaomi-mipad5pro-archlinuxarm
```

准确命令见 [本地完整构建指南](docs/rebuild.md#clean-host-build)，顺序固定：

1. `bash scripts/build-rootfs.sh --resolve-only`：下载并验签 bootstrap、解析软件包闭包（不生成 rootfs）。
2. `sudo bash scripts/make-aarch64-chroot.sh --chroot "$CHROOT" --packages '…'`：建立 ARM64 chroot，软件包列表见指南。
3. `bash scripts/build-kernel.sh`：内核 `Image`、`Image.gz`、两块面板 DTB、`modules.tar.zst`、headers 归档。
4. `PKG_BACKEND=chroot bash scripts/build-kernel-pkg.sh`：`linux-elish` 与 `linux-elish-headers` 软件包。
5. `bash scripts/build-uboot.sh`：`u-boot.img`（含 elish 补丁与横屏控制台）。
6. `build-local-pkgs.sh` / `build-hexagonrpcd.sh` / `build-schedplace.sh` / `build-qbootctl.sh`：设备专用程序，随后由 `sudo … bash scripts/build-rootfs.sh …` 组装 GNOME rootfs、initramfs 与两个 ESP 镜像（内部调用 `make-esp-image.sh`）。
7. `make-f2fs-image-root.sh`：F2FS 系统镜像，含首次启动的 fsck 门禁。
8. `bash scripts/collect-manifest.sh --date YYYYMMDD`：聚合 `MANIFEST` 与 `SHA256SUMS`。

构建完成后，完整产物位于：

```text
output/YYYYMMDD/
├── boot/
│   ├── u-boot.img
│   ├── vmlinuz-linux-elish
│   ├── initramfs-linux-elish.img
│   ├── initramfs-linux-elish-fallback.img
│   ├── dtbs/qcom/*.dtb
│   ├── esp-csot.img
│   ├── esp-boe.img
│   └── u-boot.inputs
├── kernel/
│   ├── Image / Image.gz
│   ├── dtbs/qcom/*.dtb
│   ├── modules.tar.zst
│   ├── config-7.3.8
│   ├── elish-patchset
│   ├── headers/ 与 linux-headers-7.3.8.tar.zst
│   ├── linux-elish-*.pkg.tar.zst
│   ├── linux-elish-headers-*.pkg.tar.zst
│   └── SHA256SUMS
├── gnome-rootfs/
│   ├── ArchLinux-aarch64-elish-gnome-rootfs.tar.zst
│   ├── linux-rootfs-f2fs.img
│   └── linux-rootfs-f2fs.img.sha256
├── MANIFEST.kernel
├── MANIFEST.boot
├── MANIFEST.rootfs
├── MANIFEST
└── SHA256SUMS
```

其中：

- `u-boot.img`：U-Boot 引导镜像，只写 `boot_b`。
- `vmlinuz-linux-elish`、两个 `initramfs` 与 `dtbs/qcom/*.dtb`：ESP 内容，打包进 `esp-<panel>.img`。
- `esp-csot.img` / `esp-boe.img`：CSOT / BOE 面板对应的 ESP 镜像（384 MiB，写 `esp` 分区）。
- `dtbs/qcom/*.dtb` 与 `elish-patchset`、`config-7.3.8`：面板设备树、补丁集与最终配置，复现构建用。
- `linux-rootfs-f2fs.img`：可直接 `fastboot flash linux` 的系统镜像。
- `ArchLinux-aarch64-elish-gnome-rootfs.tar.zst`：rootfs 归档，**不能**当分区镜像刷写。

**注意：** 本地构建不会刷写设备。文档给出的本地流程也不发布 Release；`scripts/build-release.sh` 默认会发布，需要只构建时加 `--no-publish`。默认内核基线 `elish-7.3.8` 的 GitHub Release 源码归档尚未上传（`docs/decisions.md` D-022）：干净环境构建前需先发布该 Release 资产（或在本地预置 `.build/dl/linux-elish-7.3.8.tar.gz`）。

### GitHub Actions 构建

不希望配置本地交叉编译环境？可以直接使用 GitHub Actions。

1. 打开仓库的 Actions 页面。
2. 选择 `build-full-image`。
3. 点击 `Run workflow`。
4. 等待完整构建成功（两个作业：`build-boot` → `build-rootfs-and-image`）。
5. 下载同一次构建产生的两个交付 Artifact：
   - `elish-flashable-boot-YYYYMMDD`
   - `elish-flashable-rootfs-YYYYMMDD`

一次运行还会附带内部工件 `elish-boot-stage-YYYYMMDD`，供作业之间传递，**不是**交付物。

两个交付 Artifact 必须来自同一次成功的构建。解压到**同一个日期目录**并保持相对路径，然后按顺序校验：

```bash
sha256sum -c SHA256SUMS.release
sha256sum -c SHA256SUMS
zstd -d gnome-rootfs/linux-rootfs-f2fs.img.zst
sha256sum -c gnome-rootfs/linux-rootfs-f2fs.img.sha256
```

`.img.sha256` 校验的是**解压后的 `.img`**，不是下载到的 `.zst`（bug.md B-173）。CI 只提供 `.zst`，本地构建提供未压缩的 `.img`；`kernel/linux-headers-*.tar.zst` 是源码归档，不是 pacman 包。

**注意：** `build-boot` 仅生成引导阶段产物，没有 rootfs、F2FS 镜像和 ESP，不构成可安装系统。

**[GitHub Actions 完整构建指南 →](docs/rebuild.md#build-on-github-actions)**

---

## 2. 完整镜像刷写

<sub>适用于已经解锁 Bootloader 的 Xiaomi Mi Pad 5 Pro。</sub>

**前置条件（缺一不可）：**

- 主机已安装 `fastboot`（`android-tools`），USB 线可稳定传输；
- 设备处于 bootloader / fastboot 模式，`fastboot devices` 能看到序列号；
- 已确认分区布局，并确认 Android 仍完整保留在槽位 `a`；
- 已准备恢复路径（见下）。

首次安装会覆盖 `linux` 分区并擦除 `dtbo_b`；它**不会**重新分区，也不会改动 Android 的 `userdata`。分区布局必须事先存在并已核对，刷写过程不负责准备 Android 数据分区。刷写前请备份重要数据。

### 准备镜像

面板标识**只能**从 **Android 系统（或恢复系统）** 的 `/proc/cmdline` 读取；本项目安装的 Linux 其 cmdline 里没有该字段。无法确认面板时，不要继续刷写。

| 面板 | Android `/proc/cmdline` 标识 | 对应 ESP |
|---|---|---|
| CSOT | `42_02_0a` | `esp-csot.img` |
| BOE | `35_02_0b` | `esp-boe.img` |

进入仓库根目录，指定解压好的产物目录并选择面板：

```bash
D=output/YYYYMMDD
read -r -p 'Confirmed panel (csot or boe): ' panel
```

### 执行刷写

首次安装必须先擦除 `dtbo_b`：Android 的 dtbo 覆盖层会让面板 DTB 不生效。这一步**只做一次**，单独执行，并且必须同时带上两个确认：

```bash
bash scripts/flash-elish.sh --release-dir "$D" --panel "$panel" \
     --erase dtbo_b --allow-dtbo-erase --dry-run

bash scripts/flash-elish.sh --release-dir "$D" --panel "$panel" \
     --erase dtbo_b --allow-dtbo-erase --execute --confirm-erase dtbo_b
```

日常刷写与再次刷写只使用下面这组参数，**不得**包含 `--erase`：

```bash
args=(--release-dir "$D" --panel "$panel" --manifest "$D/MANIFEST")
bash scripts/flash-elish.sh "${args[@]}" --dry-run
bash scripts/flash-elish.sh "${args[@]}" --execute
```

`--confirm-erase` 只在非交互运行时必需；有终端时脚本会要求手输 `dtbo_b`。

检查预演结果，确认：

- 目标面板正确；
- `boot_b`、`esp`、`linux` 三个写入目标正确；
- 仅擦除 `dtbo_b`；
- 每行出现 `sha256 ok`。出现 `WARN no expected sha256` 时先用 `--boot-sha256` / `--esp-sha256` / `--root-sha256` 或补齐 sidecar，`--execute` 会拒绝无校验的镜像。

分区容量**不在预演中检查**：`--execute` 时才用 `fastboot getvar partition-size:<part>` 比较，预演不读设备，因此预演不能证明容量足够。

刷写完成后先确认槽位，再单独授权重启。两条路径互斥：

- 在 fastboot 模式：`fastboot getvar current-slot` 确认是 `b`；若不是，单独授权后 `fastboot set_active b`，再复核一次。
- 在已启动的 Linux 里：`qbootctl -a` 查看活动槽位，`sudo /usr/local/bin/qbootctl -s 1` 切到 `b`（0 = `a` = Android，1 = `b` = Linux）。

写入 `boot_b` 本身不会让它成为活动槽位。`qbootctl -s` 只改 priority / active / retry，**不设置 success 位**；镜像内的 `elish-abl-mark-success.service` 会在挂载根文件系统后执行 `qbootctl -m 1`，ABL 才停止递减重试计数。开机后确认：

```bash
systemctl is-enabled elish-abl-mark-success.service
sudo /usr/local/bin/qbootctl -n 1
```

**恢复路径同样要在刷写前确认：** Android 仍完整保留在槽位 `a`。需要回到 Android 时不要重刷镜像，用 `sudo /usr/local/bin/qbootctl -s 0`（或 fastboot 下 `fastboot set_active a`），复核槽位后再单独授权重启。无法确认槽位或 Android 状态时，停止操作。

> `scripts/flash-elish.sh` 是唯一带完整门禁的刷写入口：默认只空跑（dry-run），实际写入必须显式 `--execute`，且只允许 `boot_b`、`esp`、`linux` 三个目标加 `dtbo_b` 的有门禁擦除。Release 说明里给出的裸 `fastboot flash` 序列等价于同样的写入，但**放弃**了镜像校验、容量检查与擦除确认，出问题时不会停下。

### 已有 Linux 系统

如果设备已经安装本项目，不需要直接重刷完整镜像。

**内核更新：** 先确认 ESP 已挂载到 `/boot`（`findmnt --mountpoint /boot`），再安装软件包：

```bash
sudo pacman -U linux-elish*.pkg.tar.zst
```

该通配符只匹配 `linux-elish` 与 `linux-elish-headers` 两个包，不会匹配 `*.pkg.tar.zst.sha256` 校验文件（用 `*.pkg.tar.*` 会把 sidecar 交给 pacman，整笔事务失败）。

`linux-elish` 携带 `80-elish-boot-kernel.hook`：它把 `/usr/lib/modules/<krel>/vmlinuz` 复制到引导器实际启动的 `/boot/vmlinuz-linux-elish`，随后 `90-mkinitcpio-install` 用新镜像重建 initramfs。安装后确认：

```bash
ls -l /boot/vmlinuz-linux-elish
sudo pacman -Q linux-elish linux-elish-headers
```

重启后 `uname -r` 应显示新版本；若 `/boot` 没有挂载 ESP，钩子会告警而不会静默成功。

> 同版本 `pacman -U` 内核包更新已在 CSOT 真机验证（2026-12-14 的 `7.3.0-1` 与 2026-12-15 的 `7.3.8-1`，见 [docs/device-verification.md](docs/device-verification.md) 与 [docs/kernel-update.md](docs/kernel-update.md)）；跨标签版本原地 `pacman -U`（不重刷镜像）仍待验证。

其他维护操作只更新对应文件，不要重新分区或整块覆盖 `linux` 分区。

---

## 3. 系统说明

- GDM 自动登录用户：`elish`
- `elish` 用户默认具有免密 sudo 权限。
- GNOME 51.2，Wayland 会话。
- 提供 CSOT 与 BOE 两种面板对应的 ESP 引导镜像；**仅 CSOT 已在真机验证**，BOE 链路仍待验证。
- 内核、设备程序和固件针对 `xiaomi-elish` 定制。
- 镜像默认**已启用** `sshd.service`，且使用公开默认口令（`elish` / `elish`、`root` / `1234`）。

**首次启动后必须立即修改这两个口令**，再接入网络或启用远程访问；暂不需要远程登录时可以先 `sudo systemctl mask --now sshd`。

---

## 4. 文档

| 文档 | 内容 |
|---|---|
| [docs/rebuild.md](docs/rebuild.md) | 本地完整构建与 GitHub Actions |
| [docs/flash-guide.md](docs/flash-guide.md) | 完整镜像刷写、内核更新及返回 Android |
| [docs/kernel-update.md](docs/kernel-update.md) | 设备端内核包更新、外置模块重编与回滚 |
| [docs/partitioning.md](docs/partitioning.md) | GPT 分区布局与文件系统 |
| [docs/gnome-desktop.md](docs/gnome-desktop.md) | GNOME 配置与首次启动 |
| [docs/device-verification.md](docs/device-verification.md) | 实机验证记录 |
| [docs/decisions.md](docs/decisions.md) | 技术决策及设计依据 |
| [bug.md](bug.md) | 已知问题与缺陷记录 |

---

## 5. 开源协议

本项目采用 **GNU General Public License v2.0 (GPL-2.0)** 开源协议。

你可以在遵守 GPL-2.0 条款的前提下使用、修改和分发本项目。

完整协议见 [LICENSE](LICENSE)。
