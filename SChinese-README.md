# 小米平板 5 Pro 的 Arch Linux + GNOME

面向 `xiaomi-elish`（SM8250 / 骁龙 870）的 Arch Linux aarch64 平板镜像，GNOME 51 Wayland，自动登录，包源为 drzee 的 core/extra/forge。

[English](English-README.md) | [简体中文](SChinese-README.md)

## 完整本地构建

从[干净主机的构建指南](docs/rebuild.md#clean-host-build)开始。按同一套命令从新克隆的仓库构建并验证镜像，不刷机，也不发布。主机可用联网的 Arch Linux x86_64 或 Ubuntu 26.04，需 sudo、loop 挂载和 f2fs 内核支持；除编译空间外，还要为 8 GiB 镜像**及其检查副本**预留磁盘空间。

不想配置本机环境？按 [GitHub Actions 完整构建步骤](docs/rebuild.md#build-on-github-actions)运行 `build-full-image`；只跑 `build-boot` 不会生成可安装的系统。

1. [安装主机工具](docs/rebuild.md#install-the-host-tools)，[验证引导包签名并准备构建 chroot](docs/rebuild.md#set-up-the-checkout-and-chroot)。x86_64 主机须先启用静态 QEMU 的 binfmt 注册，**再用准备好的 aarch64 GCC sysroot 编译内核**。完整镜像 CI 在 `ubuntu-26.04-arm` 上编译，在 `ubuntu-24.04-arm` 上组装 rootfs，不需要模拟器。
2. [编译内核、内核包和 U-Boot](docs/rebuild.md#build-the-kernel-bootloader-and-packages)。内核 `sm8250-7.2.0_git20261010` 使用 LLVM；U-Boot `v2026.10` 必须使用 GNU `ld.bfd` 链接。源码版本固定，但主机工具与 drzee 软件包会更新。
3. [构建设备程序并获取固件](docs/rebuild.md#build-device-binaries-and-fetch-firmware)。构建需要下载上游的预编译软件包和固件。组装 rootfs 时要用完整的 `elish-rootfs` 固件树，而非仅有三个文件的 GPU 固件目录。
4. [组装并验证产物](docs/rebuild.md#assemble-and-verify-the-delivery)。rootfs 步骤生成归档和两个 ESP；另用 root 权限通过 loop 挂载生成并检查 f2fs 镜像。任何检查失败都应停止。

| `output/YYYYMMDD/` 下的位置 | 产物 |
|---|---|
| `boot/` | 不含内核的 `u-boot.img`；`esp-csot.img`、`esp-boe.img` 均含 systemd-boot、内核、DTB 和 initramfs |
| `kernel/` | `Image`、`Image.gz`、两种面板 DTB、`modules.tar.zst`、头文件归档、配置，以及 `linux-elish` 和 `linux-elish-headers` 两个 pacman 包 |
| `gnome-rootfs/` | `ArchLinux-aarch64-elish-gnome-rootfs.tar.zst`（不能直接刷写）；`linux-rootfs-f2fs.img` 及原始镜像的 `.sha256` |
| 日期目录本身 | `MANIFEST.kernel`、`MANIFEST.boot`、`MANIFEST.rootfs`、汇总 `MANIFEST` 与 `SHA256SUMS` |

在日期目录内验证 `SHA256SUMS`。CI 交付的是 `.img.zst`，与本地产出的原始镜像不同：先解压，再进入 `gnome-rootfs/` 验证 `linux-rootfs-f2fs.img.sha256`；这个摘要**不用于验证压缩文件**。`.build/` 只存放中间文件。

**首次登录：** GDM 自动登录 `elish`，该用户可免密使用 sudo。启用远程访问前，请在平板上修改用户和 root 的密码。参见 [GNOME 与首次启动](docs/gnome-desktop.md)和[实机验证清单](docs/device-verification.md)。

## 刷写指南（已解锁 bootloader 之后）

**已有 Linux：** 不要重新分区、擦除 `dtbo_b` 或重刷 `linux`。更新内核前先确认 ESP 已挂载到
`/boot`，再用 `pacman -U` 安装对应的 `linux-elish` 包；其他维护只更新受影响的文件。

**仅首次安装：** 写入前备份 Android 和 Linux 数据，确认能恢复设备。准备分区可能清空
Android 的 `userdata`；写入 `linux` 会覆盖其整个文件系统。

1. 在 Android 或 recovery shell 中读取 `/proc/cmdline`。`42_02_0a` 选 CSOT ESP，
   `35_02_0b` 选 BOE ESP；两者共用内核，但默认 DTB 不同。无法确认面板就停止。
   仅 CSOT 有实机验证。
2. 按分区名核对[分区布局](docs/partitioning.md)：`esp` 为 512 MiB、GPT 类型为 ESP；
   `linux` 不小于解压后的镜像。若布局不符，先停止，单独准备分区。不要照抄其他设备的
   磁盘路径、分区号或 `userdata` 边界。
3. 在主机仓库根目录按[首次安装步骤](docs/flash-guide.md#first-installation)操作：
   核验所选构建（CI 产物必须来自同一次完整镜像构建），解压并校验原始镜像，再核对预演。
   只允许擦除 `dtbo_b`，只写入 `boot_b`、`esp` 和 `linux`。
4. 切槽与重启要分开确认。12 月 12 日这台 CSOT 的 `dtbo_b` 擦除和三个分区写入均成功
   （`linux` 分八块）。链式命令中的下一条 `fastboot set_active b` 在主机侧失败，所以
   `fastboot reboot` 没有执行；维护者手动物理重启后，设备从槽位 `b` 启动 Linux。
   这次失败是主机侧 USB 线材/连接故障，不是设备限制：这台平板的 `a`/`b` 槽位切换与
   重启都正常。该次运行**仅适用于这台设备和这个镜像**；不要据此推断其他平板的槽位或
   BOE 面板，也不要重复刷写。使用确认良好的数据线和端口；任何一步报错都应停止并保存
   输出。用 `fastboot getvar current-slot` 核对槽位，用 `fastboot set_active <slot>`
   切槽（在 Linux 中：`/usr/local/bin/qbootctl -s 0|1`）。

返回 Android 前先确认槽 `a` 上的 Android 完好，再参见[返回 Android](docs/flash-guide.md#back-to-android)。不需要刷写镜像。

实机证据、各专题命令与已知缺陷见 [docs/device-verification.md](docs/device-verification.md)
与 [bug.md](bug.md)；构建内部细节见 [docs/rebuild.md](docs/rebuild.md) 与
[docs/decisions.md](docs/decisions.md)。
