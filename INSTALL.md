# 安装 Arch Linux aarch64 + GNOME

适用 Xiaomi Mi Pad 5 Pro（xiaomi-elish，SM8250 / 骁龙 870），远端默认分支 `main`（本地开发分支名 `archlinux-gnome`）。除明确标注设备侧外，命令在仓库根目录的 Bash 执行。

> 实机已验证的项（GDM→GNOME、面板与背光、色彩模式切换、Wi-Fi/BT 与派生 MAC、PipeWire 通路、日志 tmpfs 与 fstrim、首启 keyring、触摸键盘开关）见 [docs/device-verification.md](docs/device-verification.md)；触摸键盘弹出、音频听感、自动旋转、greeter、挂起恢复仍未验收。首次刷 linux 会清空已有系统，维护已有设备不要重刷 rootfs。

## 1. 前置条件与刷写白名单

- bootloader 已解锁，型号确认是 elish，已备份数据，已有 linux 分区。本教程不创建或调整分区，不提供厂商全量恢复流程。
- 核对面板：CSOT 用 boot.img，BOE 用 boot-boe-alt.img；刷错可能黑屏。
- Linux 主机：Bash、curl、bsdtar、zstd、fakeroot、GnuPG、openssl、Python 3、aarch64 QEMU user-mode、文件系统工具；内核另需 clang/lld/llvm-*、bc、dtc、flex、bison、pahole、make、perl、patch；boot 另需 cpio/gzip。缺依赖以脚本前置检查为准。loop 重建需要 root 和 f2fs-tools；刷写需要 fastboot。
- 示例占位符为 `<device-ip>`、`<wifi-ssid>`、`<redacted>`；真实值不进仓库。尖括号不能裸粘贴给 shell，优先用交互输入。

| 分区 | 允许操作 | 禁止操作 |
|---|---|---|
| boot_b | 写面板匹配的 boot 镜像 | erase |
| linux | 首次安装写原始 rootfs 镜像 | erase；维护时反复重刷 |
| dtbo_b | 首次安装必需的一次 erase，显式门控+二次确认 | flash |
| 其它全部分区 | 不写不擦 | 包括 boot_a、dtbo_a、super、userdata、system_b、vendor_boot、persist、modem |

Android 留在 dtbo_b 的 overlay 与 Linux DTB 冲突，历史经验是必须擦除；这不是扩大擦除范围的许可。统一用 scripts/flash-elish.sh：默认 dry-run，执行需 --execute、可验证 SHA256 与容量检查。切槽不是 flash/erase，不修改脚本白名单实现切槽。

## 2. drzee bootstrap 与首启 keyring

目标仅 drzee 非官方 Arch aarch64 core/extra/forge，真相源是 configs/rootfs/etc/pacman.conf：

```ini
[core]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64
[extra]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64
[forge]
Server = https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64
```

bootstrap URL：`https://arch-linux-repo.drzee.net/arch/tarballs/os/aarch64/archlinux-bootstrap-latest-aarch64.tar.zst`。本轮已记录快照 144,127,187 B，SHA256 `3631c82e15fe7bbd3472f4e383bb19e14a88c87b40c10e968fd1c452f5f8ac10`；latest 会滚动，不是永久锁定。构建器验证 bootstrap/元数据并核对 drzee key 指纹 `9B2C213B21883BB65CE2FB900CF25682E6BA0751`。

```sh
bash tests/run.sh
bash scripts/build-rootfs.sh --help
bash scripts/build-rootfs.sh --resolve-only
```

--resolve-only 只验证 bootstrap 并解析依赖，不组装镜像。历史记录为 bootstrap 126 个包记录、451 个待装包，packages.list 52 个包名缺失 0；源更新后须重跑，不能拿历史数字冒充本次结果。

构建器生成 /etc/pacman.d/drzee.key、/usr/local/libexec/elish-init-pacman-keyring 与 elish-pacman-keyring.service。首启依次 pacman-key --init、--populate archlinux、--add、--lsign-key，成功写 /etc/pacman.d/gnupg/.elish-initialized。unit 排在 NetworkManager/GDM/sshd 前，实际效果待设备验证；禁止通过关闭签名检查绕过失败。

## 3. 内核与固件

保留 main 的 configs/kernel/config-postmarketos-qcom-sm8250.aarch64、patches/0001-sm8250-per-codec-tdm-slots.patch、0002-sm8250-xiaomi-elish-wcd938x-capture.patch 和 fragments。脚本按文件名顺序应用；不要因桌面迁移替换内核契约。显式指定日期路径，避免内核脚本历史默认目录。

```sh
export DATE=$(date +%Y%m%d)
ROOT_DIR="$PWD" BUILD_DIR="$PWD/.build/kbuild" \
  OUT_DIR="$PWD/output/$DATE/kernel" MANIFEST="$PWD/output/$DATE/MANIFEST.kernel" \
  bash scripts/build-kernel.sh
bash scripts/fetch-gpu-firmware.sh --out .build/firmware/elish-gpu \
  --rootfs-out .build/firmware/elish-rootfs
```

GPU 小树给 initramfs，完整设备固件 overlay 给 rootfs，不混用。模块必须与 boot 内核版本一致。

## 4. GNOME rootfs

```sh
OUT_DIR="$PWD/output/$DATE/gnome-rootfs" OUT_ROOT="$PWD/output/$DATE" \
  bash scripts/build-rootfs.sh --modules "output/$DATE/kernel/modules.tar.zst" \
  --firmware .build/firmware/elish-rootfs
```

| 参数 | 实际接受内容 |
|---|---|
| --modules | modules.tar.zst，或含 lib/modules/版本 的目录/模块树 |
| --firmware | qcom/... 树或含 usr/lib/firmware/... 的完整 overlay |
| --overlay | 可选额外根目录树，例如已含 usr/local/bin/qbootctl 的目录 |
| --size | 默认 16G，不是设备容量保证 |
| --resolve-only | 只验证与解析，不产镜像 |

qbootctl 必须是 aarch64。scripts/build-qbootctl.sh 是原生 meson/ninja 构建，不自动交叉编译；先在 aarch64 环境制得目标文件并准备 overlay，才可运行以下可选命令：

```sh
file .build/qbootctl-overlay/usr/local/bin/qbootctl
OUT_DIR="$PWD/output/$DATE/gnome-rootfs" OUT_ROOT="$PWD/output/$DATE" \
  bash scripts/build-rootfs.sh --modules "output/$DATE/kernel/modules.tar.zst" \
  --firmware .build/firmware/elish-rootfs --overlay .build/qbootctl-overlay
```

产物：output/$DATE/gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst 与同目录 linux-rootfs-f2fs.img；MANIFEST.rootfs/SHA256SUMS 在 OUT_ROOT。归档不是可直接刷入的镜像。

**sload.f2fs 安全警告：** 有大文件损坏历史，构建器非零退出不可忽略；fsck 只查元数据，不证明文件内容正确。可用已生成归档走 root/loop/tar 重建。默认 root/loop 重建使用 **SIZE=8G 的小镜像**，不预扩到分区大小，这是设计选择而非缺陷。首次启动由 initramfs 在挂载 root 之前离线 fsck 校验，通过后执行 `resize.f2fs -f -F` 扩到 linux 实际分区末尾（历史设备约 195 GiB，不固定容量）。

```sh
sudo env OUTPUT_DATE="$DATE" bash scripts/make-f2fs-image-root.sh
# 内容/容量人工核验通过后，更新分项清单再汇总（旧摘要会被 collector 拒绝）
python3 - "$DATE" <<'PY'
from pathlib import Path
from datetime import datetime, timezone
import hashlib, sys
root = Path("output") / sys.argv[1]
rows = ["# MANIFEST.rootfs — loop 重建后重新核验；目标 linux"]
for name in ("linux-rootfs-f2fs.img", "ArchLinux-aarch64-elish-gnome-rootfs.tar.zst"):
    path = root / "gnome-rootfs" / name
    with path.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    rows.append(f"gnome-rootfs/{name} | linux | {digest} | {datetime.now(timezone.utc).isoformat()} | {path.stat().st_size}")
(root / "MANIFEST.rootfs").write_text("\n".join(rows) + "\n")
PY
bash scripts/collect-manifest.sh --date "$DATE"
(cd "output/$DATE" && sha256sum -c SHA256SUMS)
```

该脚本替换镜像并保留 .sload.bak；主机退出码不代替容量及归档/挂载镜像关键大文件内容核验。分项清单更新只记录摘要，不代替内容验收；collector 会拒绝与磁盘不符的旧片段。上述片段仅针对默认 f2fs+归档，若另产 ext4 需同时保留其清单条目。

### 首启扩容与可选全容量镜像

首启日志在 initramfs 的 `/tmp/resize.log`，成功挂载后持久化到 `/var/log/resize.log`。扩容前有 fsck 门禁；校验失败会 **fail-closed：不挂载 linux**，提示回 fastboot 切 Android，不带可疑文件系统启动。实际首启流程仍待设备验证。

`elish.noresize=1` 是内核 cmdline 逃生开关，只用于排障时跳过扩容，不是常规启动参数。修改 boot cmdline 后须重新打包、校验，再按白名单刷 boot_b，不照抄未经核对的 boot 参数。

若明确要主机一次生成全容量镜像，可显式设置两项为已核对的分区容量，不固定使用 195 GiB：

```sh
read -r -p "linux 容量（bytes）: " LINUX_BYTES
if [[ "$LINUX_BYTES" =~ ^[0-9]+$ ]] && [ "$LINUX_BYTES" -gt 0 ]; then
  sudo env OUTPUT_DATE="$DATE" SIZE="$LINUX_BYTES" RESIZE_TARGET="$LINUX_BYTES" \
    bash scripts/make-f2fs-image-root.sh
else
  echo "容量无效，停止" >&2
  exit 1
fi
```

这是可选旧行为，默认不预扩。之后仍需核验内容，并重新执行本节更新 MANIFEST.rootfs 与汇总校验和的命令。

## 5. boot.img 与 initramfs

```sh
bash scripts/build-release.sh --date "$DATE" --skip-kernel --no-publish
python3 scripts/make-bootimg.py --verify --input "output/$DATE/boot/boot.img"
python3 scripts/make-bootimg.py --verify --input "output/$DATE/boot/boot-boe-alt.img"
(cd "output/$DATE" && sha256sum -c SHA256SUMS)
```

期望 verify.status = OK。--skip-kernel 复用上述日期目录与 .build/kbuild；自定义构建路径时同步设置 KERNEL_BUILD/MODROOT。--no-publish 不发布。脚本按 modules.dep 选面板依赖闭包，加入 static busybox、GPU a650_gmu.bin/a650_sqe.fw/设备 a650_zap.mbn，生成 CSOT 和 BOE boot。

EXTRA_DIR 存在才加入 f2fs-tools/glibc 供离线扩容；小镜像首启扩容依赖这些工具，打包时必须核对；未核对工具与运行结果不得承诺实机扩容成功。发布脚本仅打包已有 rootfs，不构建它；生成说明仍有旧终端/Dock 文字，人工审阅，以本教程和实际包清单为准。

## 6. 首次刷写（设备侧，待执行/待验证）

人工进入 fastboot 后先只读核对：

```sh
fastboot getvar product
fastboot getvar current-slot
fastboot getvar partition-size:linux
fastboot getvar partition-size:boot_b
```

默认小镜像只写约 8 GiB，不把历史约 195 GiB 分区全量传输；归档变大时核对实际镜像字节数。**linux 分区容量必须 ≥ 镜像大小**，首启扩到实际分区末尾；换机型或分区表必须重新核对。扩容发生在挂载 root 之前，不把首启等待误判为 GDM 卡死。默认 CSOT；BOE 把 BOOT 改为 boot-boe-alt.img。以下首次安装会清空 linux，维护已有系统不要运行：

```sh
BOOT="output/$DATE/boot/boot.img"
ROOT="output/$DATE/gnome-rootfs/linux-rootfs-f2fs.img"
bash scripts/flash-elish.sh --boot "$BOOT" --root "$ROOT" \
  --manifest "output/$DATE/MANIFEST" --erase dtbo_b --allow-dtbo-erase --dry-run
```

审阅仅白名单后，操作人明确批准再执行：

```sh
OUTPUT_DATE="$DATE" bash scripts/flash-elish.sh --boot "$BOOT" --root "$ROOT" \
  --manifest "output/$DATE/MANIFEST" --erase dtbo_b --allow-dtbo-erase \
  --confirm-erase dtbo_b --execute
```

日志 output/$DATE/FLASH-LOG。脚本拒绝其它 erase、flashall、format/wipe。切槽/重启不由此脚本支持，单独确认执行；不 flash/erase 槽位元数据分区：

```sh
fastboot --set-active=b
fastboot reboot
```

## 7. 首启 GDM、Wi-Fi 与 MAC

构建器 enable gdm、display-manager 指向 gdm、default.target 指向 graphical.target。custom.conf 配置 AutomaticLoginEnable=true、AutomaticLogin=elish、WaylandEnable=true。elish 附加 wheel/audio/video/input/render，有免密 sudo。/etc/dconf/db/local.d/00-elish 启用 screen-keyboard-enabled，构建器 dconf update，使用 GNOME 内置 OSK。

公开构建默认密码由 ELISH_DEFAULT_PASSWORD/ROOT_PASSWORD 控制，未覆盖为 elish/1234，不是真实网络凭据。首次可用控制台立刻改密码，桌面自动登录不免除改密码：

```sh
sudo passwd elish
sudo passwd root
systemctl status gdm elish-pacman-keyring --no-pager
sudo journalctl -b -u elish-pacman-keyring --no-pager
sudo test -f /etc/pacman.d/gnupg/.elish-initialized
```

keyring oneshot 成功后可 inactive，结合 journal 与 marker 判断，不只看 active。修正时钟/导入错误后再升级，不关闭签名。

Wi-Fi 在设备本机交互输入 `<wifi-ssid>`，PSK 由 nmcli secret agent 读取，**不进 argv、不输出日志**：

```sh
sudo /usr/local/bin/elish-wifi-setup
nmcli connection show
nmcli device status
```

保存为 NetworkManager 0600 keyfile。禁止 nmcli password 参数传 PSK。需要 SSH 时在主机交互输入 `<device-ip>`：

```sh
read -r -p "设备地址（<device-ip>）: " DEV_HOST
export DEV_HOST
ssh "elish@${DEV_HOST:?}"
```

| 层次 | 行为 |
|---|---|
| Wi-Fi 兜底 | wlp-mac.service 在 NM 前调用 elish-wlan-mac，修 ath11k 全零地址 |
| 连接地址 | 全局 wifi.cloned-mac-address=stable-ssid，每 SSID 稳定随机，旧 profile 显式值可能覆盖 |
| 扫描地址 | wifi.scan-rand-mac-address=yes |
| BT | elish-bt-mac 调用 elish-mac-address bt 派生设备唯一地址，autoconnect 重连受信任外设 |

不要手写固定 MAC，也不要把驱动兜底等同于连接随机地址。用 ip link、nmcli GENERAL.HWADDR、bluetoothctl show 并跨 SSID/重连对照；实际行为待验。远程测试不得关闭唯一网络/BT 输入通道，先准备备用路径或现场操作人。

## 8. 音频、传感器与 log2ram

- UCM2 Xiaomi/elish/HiFi.conf：8 amp Digital=913 / Analog=20、DSP+DRE（B-036）；B-034/B-059 TDM 右声道与内核补丁配套。ADC1/ADC4 switch、独立 MultiMedia2 FE、WirePlumber mic S16LE 保留 B-131/B-132 修复。不要提高增益或关闭保护，声学效果待验。
- iio-sensor-proxy 包和 libssc mount-matrix udev 规则保留；规则存在不证明 provider/libssc 已装好或旋转可用。三仓无 hexagonrpcd，只有 hexagonrpcd-sdsp.conf，无 SDSP 自启动。
- elish-fastcharge 单元/脚本控制 bq2597x，经 rootfs overlay 的 multi-user.target.wants 静态链接启用；apply_systemd 显式列表未重复列出。实际快充依赖 bq2597x 与电源 sysfs，实机行为待验证。双电池需读取所有 type=Battery 并求和，PM8150B 单支电流不含电荷泵通路。
- log2ram 1.7.2：256M tmpfs 挂 /var/log，磁盘副本 /var/hdd.log；journald persistent，SystemMaxUse/RuntimeMaxUse=64M、单文件 16M。旧磁盘副本超过 SIZE 会拒绝启动，先检查容量。fstrim.timer 必须 mask，历史 trim 可卡死重启。

## 9. 故障排查（设备命令）

| 现象 | 先检查 | 边界 |
|---|---|---|
| 首启扩容失败 / linux 未挂载 | initramfs 的 /tmp/resize.log；成功启动后 /var/log/resize.log；容量和 fsck 输出 | fsck 失败 fail-closed、不挂载 linux；回 fastboot 执行 fastboot --set-active=a 再 fastboot reboot，不强制带错启动；elish.noresize=1 仅明确排障时使用 |
| 黑屏/早期失败 | 面板 boot、dtbo_b 擦除记录、initramfs GPU 固件与模块闭包 | 不盲刷 rootfs，不碰其它分区 |
| 会话失败 | systemctl status gdm；journalctl -b -u gdm；loginctl list-sessions | 修 GDM/Wayland，不 restart getty 替代桌面 |
| OSK 不出现 | 用户 GNOME 会话运行 gsettings get org.gnome.desktop.a11y.applications screen-keyboard-enabled，期望 true | sudo dconf update 后重新登录，触摸输入框实测 |
| 无网络 | systemctl status NetworkManager wlp-mac；nmcli device status；rfkill list | 不输出 keyfile，不切断唯一通道 |
| 音频/麦克风 | 用户会话 wpctl status；aplay -l；arecord -l；journalctl --user -b -u wireplumber | 对照 UCM/S16LE，需真实录放音 |
| BT 无 controller | systemctl status elish-bt-mac bluetooth；bluetoothctl list；sudo btmgmt info | 查异常地址与 mgmt index，不写固定 MAC |
| BT HID 失败 | lsmod 查 hidp；journalctl -b -u bluetooth | 分清模块、L2CAP、外设睡眠/占用，不凭报错归因 |
| log2ram 失败 | systemctl status log2ram；findmnt /var/log；sudo du -sh /var/hdd.log | 副本须放入 256M；sudo systemctl reload log2ram 可请求写回 |
| keyring 失败 | journalctl -b -u elish-pacman-keyring、系统时间 | 修根因后 sudo systemctl start elish-pacman-keyring 并查 marker |
| 旋转失败 | systemctl status iio-sensor-proxy；monitor-sensor | 查 provider/libssc/matrix，不把 SDSP 配置当服务 |

## 10. 回 Android 与后续维护（待设备验证）

slot 0=a=Android，slot 1=b=Linux。若 overlay 带 aarch64 qbootctl，设备本机执行：

```sh
sudo /usr/local/bin/qbootctl -s 0
sudo systemctl reboot
```

Linux 不可启动或没有 qbootctl 时人工进入 fastboot，再执行：

```sh
fastboot --set-active=a
fastboot reboot
```

无需重写 Android、不恢复 dtbo_b；a 槽使用 dtbo_a。厂商双槽恢复超出范围。日常维护走仓库真相源修改、经批准同步有限文件、核对哈希/权限/实际版本、重启对应服务，不重新刷 rootfs。缺陷只记 bug.md；主机回归与设备证据分开报告。
