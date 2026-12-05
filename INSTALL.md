# 安装 Arch Linux aarch64 + GNOME

适用 Xiaomi Mi Pad 5 Pro（xiaomi-elish，SM8250 / 骁龙 870）。除标注"设备侧"外，所有命令在仓库根目录的 Bash 执行。实机验收状态见 [docs/device-verification.md](docs/device-verification.md)。

首次刷写会清空 `linux` 分区。维护已有设备不要重刷 rootfs，日常更新走第 6 节。

## 1. 前置条件

- bootloader 已解锁，型号确认是 elish，数据已备份，`linux` 分区已存在。本教程不创建或调整分区，不提供厂商全量恢复。
- 核对面板：CSOT 用 `boot.img`，BOE 用 `boot-boe-alt.img`；刷错可能黑屏。
- Linux 主机依赖：Bash、curl、bsdtar、zstd、fakeroot、GnuPG、openssl、Python 3、aarch64 QEMU user-mode；内核另需 clang/lld/llvm-*、bc、dtc、flex、bison、pahole、make、perl、patch；boot 另需 cpio、gzip；loop 重建需要 root 和 f2fs-tools；刷写需要 fastboot。缺依赖以脚本前置检查为准。
- 占位符 `<device-ip>`、`<wifi-ssid>` 不入库；尖括号内容优先交互输入，不裸粘贴给 shell。

### 刷写白名单

| 分区 | 允许操作 | 禁止操作 |
|---|---|---|
| boot_b | flash 面板匹配的 boot 镜像 | erase |
| linux | 首次安装 flash 原始 rootfs 镜像 | erase；维护时反复重刷 |
| dtbo_b | 首次安装必需的一次 erase（显式门控 + 二次确认） | flash |
| 其它全部分区 | 不写不擦 | 包括 boot_a、dtbo_a、super、userdata、system_b、vendor_boot、persist、modem |

Android 留在 dtbo_b 的 overlay 与 Linux DTB 冲突，首次安装必须擦除；这不是扩大擦除范围的许可。统一用 `scripts/flash-elish.sh`：默认 dry-run，执行需 `--execute`，自动校验 SHA256 与容量。切槽不是 flash/erase，不修改脚本白名单。

## 2. 构建内核

```sh
export DATE=$(date +%Y%m%d)

ROOT_DIR="$PWD" BUILD_DIR="$PWD/.build/kbuild" \
  OUT_DIR="$PWD/output/$DATE/kernel" MANIFEST="$PWD/output/$DATE/MANIFEST.kernel" \
  bash scripts/build-kernel.sh
```

- 产物：`Image.gz`、`dtbs/qcom/*.dtb`、`modules.tar.zst`、`linux-headers-<krel>.tar.zst`。
- 修改 kernel config 后一律 `--rebuild` 全量重编：增量会混入不同工具链目标（bug.md B-160 操作教训）。
- 内核脚本有历史默认目录，必须像上面那样显式指定本仓库与日期目录。

## 3. 获取固件

```sh
# GPU 小树给 initramfs；完整设备固件 overlay 给 rootfs
bash scripts/fetch-gpu-firmware.sh --out .build/firmware/elish-gpu \
  --rootfs-out .build/firmware/elish-rootfs
```

GPU 固件缺失时 `request_firmware` 返回 -2，GPU/DRM 起不来（bug.md B-058）。两棵树不混用。

## 4. 构建 GNOME rootfs

包源只用 drzee 的 core/extra/forge（`configs/rootfs/etc/pacman.conf`），bootstrap 与依赖解析可先验证：

```sh
bash scripts/build-rootfs.sh --resolve-only
```

完整构建（推荐 root 上下文，见 bug.md B-158）：

```sh
OUT_DIR="$PWD/output/$DATE/gnome-rootfs" OUT_ROOT="$PWD/output/$DATE" \
  sudo env FAKEROOTKEY=1 bash scripts/build-rootfs.sh \
  --modules "output/$DATE/kernel/modules.tar.zst" \
  --firmware .build/firmware/elish-rootfs
```

| 参数 | 接受内容 |
|---|---|
| --modules | kernel 产出的**完整** modules.tar.zst 或模块树；禁止 `.build/modstage`（那是 initramfs 裁剪集，错用会导致触屏/蓝牙/音频全缺，bug.md B-157） |
| --firmware | qcom 固件树或含 `usr/lib/firmware` 的 overlay |
| --overlay | 可选额外树（如 aarch64 qbootctl），用 `scripts/make-device-overlay.sh` 准备 |
| --size | f2fs sload 路径镜像大小，默认 16G |

产物：`output/$DATE/gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst`（归档，不能直接刷）与 `linux-rootfs-f2fs.img`。

### f2fs 镜像（root/loop 重建）

`sload.f2fs` 有写坏大文件的历史（bug.md B-145），实际镜像用 root/loop/tar 路径重建：

```sh
sudo env OUTPUT_DATE="$DATE" bash scripts/make-f2fs-image-root.sh
```

默认生成 **8 GiB 小镜像**，不在主机预扩。首启由 initramfs 在挂载 root 前做离线 fsck，通过后 `resize.f2fs -f -F` 扩到 linux 实际分区末尾（历史设备约 195 GiB，以实际为准）；失败 fail-closed、不挂载。扩容日志：首启 `/tmp/resize.log`，成功后 `/var/log/resize.log`；`elish.noresize=1` 仅排障用。

重建并核验内容后，`MANIFEST.rootfs` 里的摘要已过期，collector 会拒绝不一致的片段。先重写分项清单，再汇总：

```sh
python3 - "$DATE" <<'PY'
import hashlib, sys, time
from pathlib import Path
root = Path("output") / sys.argv[1] / "gnome-rootfs"
rows = ["# MANIFEST.rootfs — loop 重建后重新核验；目标 linux",
        "# 文件名 | 目标分区 | SHA256 | 构建时间 | 大小(bytes)"]
for name in ("ArchLinux-aarch64-elish-gnome-rootfs.tar.zst", "linux-rootfs-f2fs.img"):
    p = root / name
    if not p.is_file():
        continue
    h = hashlib.file_digest(p.open("rb"), "sha256").hexdigest()
    rows.append(f"gnome-rootfs/{name} | linux | {h} | "
                f"{time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())} | {p.stat().st_size}")
(root.parent / "MANIFEST.rootfs").write_text("\n".join(rows) + "\n")
PY

bash scripts/collect-manifest.sh --date "$DATE"
(cd "output/$DATE" && sha256sum -c SHA256SUMS)
```

摘要只证明文件未变，不代替内容验收。需要主机一次生成全容量镜像时，把 SIZE 与 RESIZE_TARGET 同设为已核对的分区容量（交互读取，不固定 195 GiB）。

## 5. boot.img 与刷写

### 构建 boot

```sh
bash scripts/build-release.sh --date "$DATE" --skip-kernel --no-publish
python3 scripts/make-bootimg.py --verify --input "output/$DATE/boot/boot.img"
python3 scripts/make-bootimg.py --verify --input "output/$DATE/boot/boot-boe-alt.img"
(cd "output/$DATE" && sha256sum -c SHA256SUMS)
```

期望 verify.status = OK。脚本按 modules.dep 选面板依赖闭包，加入 static busybox、GPU 固件与 f2fs-tools（首启扩容依赖，打包时必须核对）。发布文字需人工核对，不构建 rootfs。

### 刷写（设备侧）

人工进入 fastboot 后先只读核对：

```sh
fastboot getvar product          # 期望 elish
fastboot getvar current-slot
fastboot getvar partition-size:linux
fastboot getvar partition-size:boot_b
```

linux 分区容量必须 ≥ 镜像大小。默认 CSOT；BOE 把 BOOT 换成 `boot-boe-alt.img`。先 dry-run：

```sh
BOOT="output/$DATE/boot/boot.img"
ROOT="output/$DATE/gnome-rootfs/linux-rootfs-f2fs.img"
bash scripts/flash-elish.sh --boot "$BOOT" --root "$ROOT" \
  --manifest "output/$DATE/MANIFEST" --erase dtbo_b --allow-dtbo-erase --dry-run
```

审阅只含白名单操作后，操作人明确批准再执行：

```sh
OUTPUT_DATE="$DATE" bash scripts/flash-elish.sh --boot "$BOOT" --root "$ROOT" \
  --manifest "output/$DATE/MANIFEST" --erase dtbo_b --allow-dtbo-erase \
  --confirm-erase dtbo_b --execute
```

日志写 `output/$DATE/FLASH-LOG`。切槽/重启单独确认执行：

```sh
fastboot --set-active=b
fastboot reboot
```

## 6. 首启与日常

设备自动登录 `elish` 进入 GNOME Wayland。公开构建默认密码 elish/1234，首次可用控制台立即改：

```sh
sudo passwd elish
sudo passwd root
```

Wi-Fi 在设备本机交互输入（PSK 由 nmcli secret agent 读取，不进 argv）：

```sh
sudo /usr/local/bin/elish-wifi-setup
nmcli connection show
```

SSH（主机交互输入地址）：

```sh
read -r -p "设备地址: " DEV_HOST && export DEV_HOST
ssh "elish@${DEV_HOST:?}"
```

地址策略：Wi-Fi 使用接口自身（序列号派生）地址 + 扫描随机化；BT 用设备身份派生 BD_ADDR，见 [docs/network-mac.md](docs/network-mac.md)。

日常维护：改仓库真相源 → 经批准同步有限文件 → 验证哈希/权限/实际版本 → 重启对应服务。不重刷 rootfs。缺陷只记 [bug.md](bug.md)。

回 Android（slot 0=a）：

```sh
sudo /usr/local/bin/qbootctl -s 0 && sudo systemctl reboot
# 或 Linux 不可启动时：fastboot --set-active=a && fastboot reboot
```

## 7. 故障排查（设备命令）

| 现象 | 先检查 | 边界 |
|---|---|---|
| 首启扩容失败 / linux 未挂载 | `/var/log/resize.log`；fsck 输出 | fsck 失败 fail-closed；回 fastboot `--set-active=a` 重启，不带错启动 |
| 黑屏/早期失败 | 面板 boot、dtbo_b 擦除记录、initramfs GPU 固件 | 不盲刷 rootfs，不碰其它分区 |
| 会话失败 | `systemctl status gdm`；`journalctl -b -u gdm`；`loginctl list-sessions` | 修 GDM/Wayland，不 restart getty 替代 |
| OSK 不出现 | 用户会话 `gsettings get org.gnome.desktop.a11y.applications screen-keyboard-enabled`（期望 true） | 触摸输入框实测 |
| 无网络 | `systemctl status NetworkManager wlp-mac`；`nmcli device status`；`rfkill list` | 不输出 keyfile，不切断唯一通道 |
| 音频/麦克风 | 用户会话 `wpctl status`；`aplay -l`；`arecord -l` | 对照 UCM/S16LE，需真实录放音 |
| BT 无 controller | `systemctl status elish-bt-mac bluetooth`；`bluetoothctl list`；`btmgmt info` | 查派生地址与 mgmt index，不写固定 MAC |
| log2ram | `systemctl status log2ram`；`findmnt /var/log`；`du -sh /var/hdd.log` | 磁盘副本须放入 256M；`reload` 请求写回 |
| keyring | `journalctl -b -u elish-pacman-keyring`、系统时间 | 修根因后重跑，不关闭签名 |
| 旋转 | `monitor-sensor`；`systemctl --user status elish-autorotate` | 自动旋转走 libssc + elish-autorotate（bug.md B-162） |

完整复测命令见 [docs/device-verification.md](docs/device-verification.md) 与各专题文档。
