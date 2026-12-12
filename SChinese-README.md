# 小米平板 5 Pro 的 Arch Linux + GNOME

面向 `xiaomi-elish`（SM8250 / 骁龙 870）的 Arch Linux aarch64 平板镜像，GNOME 51 Wayland，自动登录，包源为 drzee 的 core/extra/forge。

[English](English-README.md) | [简体中文](SChinese-README.md)

## 完整本地构建

全部内容在本仓库内构建，不使用预编译产物。一次构建产出 U-Boot 镜像、两个 ESP 镜像、两个内核包、rootfs 归档与 f2fs 根文件系统镜像，均带校验和，放在 `output/YYYYMMDD/`。

### 主机依赖

Arch Linux x86_64（GitHub Actions 使用 `ubuntu-24.04-arm`）：

| 用途 | 软件包 |
|---|---|
| 内核编译 | `clang`、`lld`、`llvm`、`bc`、`cpio`、`perl`、`tar`、`zstd`、`curl`、`libarchive`、`flex`、`bison` |
| U-Boot 编译 | `bison`、`flex`、`swig`、`python`、`python-setuptools`、`openssl`、`gnutls`、`util-linux`（Debian 系为 `uuid-dev`） |
| ESP 镜像 | `dosfstools`（`mkfs.fat`、`fsck.fat`）、`mtools`（`mcopy`、`mdir`） |
| rootfs 组装 | x86_64 需 `qemu-aarch64-static` + binfmt_misc；`fakeroot`、`gnupg`、`zstd`、`bsdtar`、`git` |

脚本会自行抓取允许抓取的工具（缺 `f2fs-tools`/`dosfstools`/`mtools` 时落到 `.build/tools/`），缺少必需工具时给出明确报错而不是静默继续。

### 构建顺序

```sh
export DATE=$(date +%Y%m%d)

# 1. 内核：Image、Image.gz、两种面板 DTB、modules.tar.zst、headers
OUT_DIR="$PWD/output/$DATE/kernel" \
MANIFEST="$PWD/output/$DATE/MANIFEST.kernel" \
  bash scripts/build-kernel.sh

# 2. linux-elish 与 linux-elish-headers pacman 包
bash scripts/build-kernel-pkg.sh \
  --kernel-out "$PWD/output/$DATE/kernel" \
  --modroot "$PWD/.build/kbuild/modinstall" \
  --out "$PWD/.build/local-pkgs" \
  --copy-to "$PWD/output/$DATE/kernel"

# 3. 主线 U-Boot v2026.10 -> output/YYYYMMDD/boot/u-boot.img
bash scripts/build-uboot.sh --out-dir "$PWD/output/$DATE/boot"

# 4. 本地补丁包与设备端二进制（aarch64 chroot）
sudo CHROOT="$PWD/.build/aarch64-chroot" OUT="$PWD/.build/local-pkgs" \
  bash scripts/build-local-pkgs.sh libssc iio-sensor-proxy libgtop
git clone https://github.com/linux-msm/hexagonrpc.git .build/hexagonrpc
sudo env HEXAGONRPC_SRC="$PWD/.build/hexagonrpc" ARM_CHROOT="$PWD/.build/aarch64-chroot" \
  HEXAGONRPCD_DIR="$PWD/.build/hexagonrpcd" bash scripts/build-hexagonrpcd.sh
sudo ARM_CHROOT="$PWD/.build/aarch64-chroot" SCHEDPLACE_BIN="$PWD/.build/schedplace/schedplace" \
  bash scripts/build-schedplace.sh
bash scripts/build-qbootctl.sh
bash scripts/make-device-overlay.sh --bin-dir .build/qbootctl

# 5. 固件：小树给 initramfs，完整树给 rootfs
bash scripts/fetch-gpu-firmware.sh \
  --out .build/firmware/elish-gpu --rootfs-out .build/firmware/elish-rootfs

# 6. rootfs：包、overlay、linux-elish、mkinitcpio，并生成两个 ESP 镜像
sudo env FAKEROOTKEY=1 \
  OUT_DIR="$PWD/output/$DATE/gnome-rootfs" \
  OUT_ROOT="$PWD/output/$DATE" \
  bash scripts/build-rootfs.sh \
    --kernel-pkg "$PWD/output/$DATE/kernel" \
    --firmware .build/firmware/elish-rootfs \
    --overlay .build/device-overlay \
    --tar-only

# 7. f2fs 根镜像（默认 8 GiB，首启扩容）
sudo env OUT_DIR="$PWD/output/$DATE/gnome-rootfs" \
  bash scripts/make-f2fs-image-root.sh

# 8. 汇总 MANIFEST 与 SHA256SUMS
bash scripts/collect-manifest.sh --date "$DATE"
```

必须写成 `sudo env VAR=...`，不能写成 `VAR=... sudo`：环境变量要传进 root shell。
`--kernel-pkg` 会把真正的 `linux-elish` 包装进树并登记到 pacman 数据库，
`build-rootfs.sh` 随后运行 `mkinitcpio` 并调用 `make-esp-image.sh`。
`.build/aarch64-chroot` 只准备一次，步骤见 [docs/rebuild.md](docs/rebuild.md)；
`--resolve-only` 只验签并解析依赖闭包，不构建任何产物。

### 产物结构

```
output/YYYYMMDD/
├── boot/
│   ├── u-boot.img            boot_b     主线 U-Boot（不含内核）
│   ├── esp-csot.img          esp        4K FAT32：systemd-boot + vmlinuz + initramfs + DTB
│   ├── esp-boe.img           esp        同上，默认 BOE 面板
│   └── *.sha256
├── kernel/
│   ├── Image  Image.gz       vmlinuz / ABL 载荷
│   ├── dtbs/qcom/sm8250-xiaomi-elish-{csot,boe}.dtb
│   ├── modules.tar.zst       完整模块树
│   ├── linux-elish-*.pkg.tar.zst         pacman 包（vmlinuz + 模块 + DTB）
│   ├── linux-elish-headers-*.pkg.tar.zst 头文件
│   ├── config-<krel>         最终内核配置
│   └── MANIFEST.kernel
├── gnome-rootfs/
│   ├── ArchLinux-aarch64-elish-gnome-rootfs.tar.zst   不能直接刷写
│   ├── linux-rootfs-f2fs.img                          linux     可刷写
│   ├── linux-rootfs-f2fs.img.sha256                   解压后 .img 的摘要
│   └── MANIFEST.rootfs
├── MANIFEST                  汇总清单，每行一个产物与其目标分区
├── SHA256SUMS
└── FLASH-LOG                 由 scripts/flash-elish.sh 写入
```

`.build/` 是忽略的缓存（源码、chroot、工具包），`output/` 不入库。`.img` 的摘要
对应解压后的镜像，不对应 `.zst` 归档。

## 刷写指南（已解锁 bootloader 之后）

需要解锁的 bootloader、`fastboot`；只有重新分区这一步需要在设备上的 recovery 或
Android shell 里执行。分区只做一次，之后的更新只重刷 `linux`（或推送新的
`linux-elish` 包）。

> [!WARNING]
> 第 2 步会销毁 Android `userdata` 分区的内容，先备份照片与账号。`_a` 槽、
> `super`、`system_b`、`vendor_boot`、`persist`、`modem` 永远不写不擦。

### 1. 确认面板

两种面板都存在，内核不同：

```sh
# 在设备上（Android 或 recovery shell）
cat /proc/cmdline
# CSOT -> 面板片段含 42_02_0a
# BOE  -> 面板片段含 35_02_0b
```

`42_02_0a` 用 `esp-csot.img`，`35_02_0b` 用 `esp-boe.img`。选错的表现是有背光但
屏幕全黑，而不是 bootloader 报错。

### 2. 重新划分 UFS（`/dev/block/sda`），仅一次

在设备 recovery shell 里执行。ESP 需要 512 MiB，`linux` 占用 `userdata` 缩小后的
剩余空间。

```sh
parted /dev/block/sda
```

```
unit MiB
print                      # 记下 userdata 的起始与大小
```

先清空 Android 用户数据（recovery 里的 `Format Data`，或
`make_f2fs -f /dev/block/by-name/userdata`），再缩小——Android 文件系统无法在线缩小：

```
resizepart <userdata-num> <new-end-MiB>     # new-end = 起始 + 目标大小
mkpart esp fat32 <esp-start-MiB> <esp-start-MiB + 512>
set <esp-num> esp on
mkpart linux f2fs <linux-start-MiB> 100%
print                      # 核对：esp 512 MiB 且带 esp 标志，linux 到末尾
quit
```

`quit` 之前再 `print` 一次；不要照抄本文档里的编号，编号来自设备自己的分区表。
`linux` 不得小于镜像（默认 8 GiB）。内核 cmdline 带 `systemd.gpt_auto=no`，
`/boot` 靠 `PARTLABEL=esp` 显式挂载，所以 GPT 的 `esp` 标志与分区名都要对。

### 3. 刷写

```sh
cd output/YYYYMMDD
sha256sum -c boot/u-boot.img.sha256 boot/esp-csot.img.sha256
sha256sum -c gnome-rootfs/linux-rootfs-f2fs.img.sha256   # 解压后的 .img

fastboot devices
fastboot erase dtbo_b                     # 仅首次安装：清除 Android overlay
fastboot flash boot_b boot/u-boot.img
fastboot flash esp    boot/esp-csot.img   # BOE 用 esp-boe.img
fastboot flash linux  gnome-rootfs/linux-rootfs-f2fs.img
fastboot set_active b
fastboot reboot
```

也可以让刷写脚本执行同样的步骤（默认 dry-run，`--execute` 才写入，写入前校验
SHA256 与 `fastboot getvar partition-size:` 容量）：

```sh
bash scripts/flash-elish.sh --release-dir output/YYYYMMDD --panel csot                 # 预演
bash scripts/flash-elish.sh --release-dir output/YYYYMMDD --panel csot --execute
# 仅首次安装，且只有预演确实只打印了这一条 erase 时才执行：
bash scripts/flash-elish.sh --release-dir output/YYYYMMDD --panel csot --execute \
  --allow-dtbo-erase --confirm-erase dtbo_b
```

首启会先做一次离线 f2fs 检查，通过后才把文件系统扩到分区末尾，日志在
`/var/log/resize.log`。若停在 `[FSCK] ... [Fail]`，说明分区上的镜像不完整：
用 `bash scripts/check-f2fs-image.sh --probe` 重新核验解压后的 `.img` 再重刷。

### 4. 回到 Android

```sh
fastboot --set-active=a && fastboot reboot      # 在主机上
sudo qbootctl -s 0 && sudo systemctl reboot     # 在设备上，需 aarch64 qbootctl
```

不恢复 `dtbo_b`：a 槽使用自己的 `dtbo_a`。

实机证据、各专题命令与已知缺陷见 [docs/device-verification.md](docs/device-verification.md)
与 [bug.md](bug.md)；构建内部细节见 [docs/rebuild.md](docs/rebuild.md) 与
[docs/decisions.md](docs/decisions.md)。
