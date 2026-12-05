# AGENTS.md — GNOME 分支操作手册

## 1. 目的与架构

为 Xiaomi Mi Pad 5 Pro（xiaomi-elish，SM8250 / 骁龙 870）构建 Arch Linux aarch64 + GNOME 平板系统。archlinux-gnome 仅保留 main 的 configs/kernel（config、0001/0002、fragments），用户空间重写为 **drzee core/extra/forge → GNOME → GDM Wayland 自动登录 elish**。

**设备已实机验证过一批项目**：GDM→GNOME 51.2、面板与背光、色彩模式切换、Wi-Fi/BT 与派生 MAC、PipeWire 通路、日志 tmpfs 与 fstrim mask、首启 keyring、触摸键盘开关，命令与结果见 [docs/device-verification.md](docs/device-verification.md)。**仍未验收**：触摸键盘弹出、音频听感、自动旋转行为、GDM greeter、挂起恢复、性能续航。主机回归不证明硬件可用。地址不进仓库，用 `<device-ip>`。

niri、tablet-shell、wvkbd 已移除；不提供 FEX-Emu、Waydroid。docs 与 bug.md 的旧桌面记录仅是历史材料，不是恢复旧方案的指令。

## 2. 硬性约束

1. **仅 flash boot_b（boot 镜像）、linux（rootfs）；dtbo_b 只准 erase**。首次装机必须去掉 Android overlay，但通过 flash-elish 的 --allow-dtbo-erase 门控，执行另需二次确认；其它分区不写不擦，禁止 flashall/wipe/format。
2. 交付产物只放 output/YYYYMMDD/，写 MANIFEST 与校验和；.build 仅为忽略的缓存/中间树。保留参数与源码追溯。
3. 不跟踪二进制、固件、镜像、下载缓存或口令文件。
4. **bug.md 唯一缺陷台账**，不建第二套问题文件。按 B 编号递增，记录现象/根因/修法/验证，区分历史证据与当前复测。
5. 经授权后阶段性独立 commit，说明做什么/为什么/怎么验证；任务禁止 commit 时仅交付 diff，不用本条覆盖限制。
6. **维护已有设备不要重刷 rootfs**。仓库改真相源，经批准同步有限文件，验证内容/权限/实际版本，再重启相关服务；首次安装才刷完整镜像。
7. 不写真实 IP/SSID/密码/代理配置。文档只用 `<device-ip>`、`<wifi-ssid>`、`<redacted>`；真实值仅在本机环境或忽略的私有文件。PSK 不进 argv。
8. 无授权不操作设备、不切槽、不重启；没有 DEV_HOST 不猜地址。完整命令见 [INSTALL.md](INSTALL.md)。

## 3. 目录与 rootfs 真相源

| 路径 | 职责 |
|---|---|
| configs/kernel/ | main 保留的 config、patches、fragments |
| configs/rootfs/packages.list | 显式包列表，依赖交给 resolver |
| configs/rootfs/{etc,usr,home}/ | rootfs overlay 真相源 |
| configs/initramfs/init | 早期引导、挂载/扩容 |
| scripts/、scripts/lib/ | 构建、解析、校验、刷写工具 |
| tests/run.sh | 六步主机回归入口 |
| output/YYYYMMDD/ | 交付产物、清单、FLASH-LOG，不入库 |
| .build/ | 包、rootfs tree、内核、日志等忽略的中间树 |
| docs/ | 专题/历史背景，冲突时回查现役源文件 |
| bug.md | 唯一缺陷台账 |

**configs/rootfs 是真相源，设备 /etc 是副本。** keyring unit、用户/组、systemd symlink、编译后的 dconf DB 是构建器生成的，不一定存在静态 overlay 文件。修改必须覆盖生成逻辑与最终树，不能只改 .build/rootfs/tree 或设备就宣称已入库。复制 overlay 时检查所有者/权限，避免覆盖包文件模式。

## 4. drzee 构建链

仅用 `https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64` 的 core/extra/forge，不混 Arch Linux ARM 官方源。bootstrap 为该站 /arch/tarballs/os/aarch64/archlinux-bootstrap-latest-aarch64.tar.zst；本轮历史记录 144,127,187 B / SHA256 `3631c82e15fe7bbd3472f4e383bb19e14a88c87b40c10e968fd1c452f5f8ac10`。latest 会变，不能永久硬套历史哈希。

| 阶段 | 依据与验证 |
|---|---|
| bootstrap/解析 | build-rootfs --resolve-only；历史 126 bootstrap 记录+451 待装包、52 显式包缺失 0；重新执行才是当前证据 |
| keyring | 指纹 9B2C213B21883BB65CE2FB900CF25682E6BA0751；生成 elish-pacman-keyring.service，init/populate/add/lsign，成功 marker 为 /etc/pacman.d/gnupg/.elish-initialized |
| rootfs | --modules 目录或 tar.zst；--firmware 目录；可选 --overlay；以 --help 和实现为准 |
| GDM | enable gdm，display-manager 指向 gdm，default.target 指向 graphical.target，不靠登录 shell 启桌面 |
| 基础服务 | NetworkManager、timesyncd/resolved、蓝牙/MAC/重连、sshd、log2ram、keyring 等，以 enable 列表为准 |
| 存储/日志 | mask fstrim.timer；log2ram 1.7.2，256M tmpfs，journald 64M |
| 产物 | gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst 与 linux-rootfs-f2fs.img；MANIFEST.rootfs/SHA256SUMS 在 OUT_ROOT |
| boot/release | build-release --no-publish 构建 boot/initramfs，打包已有 rootfs，不构建 rootfs；发布文字需人工核对 |

内核单独运行有历史 ROOT_DIR/OUT_DIR 默认值，必须显式指定本仓库、日期目录、MANIFEST。复用 INSTALL 的命令。qbootctl overlay 只装 aarch64 文件；原生 meson 脚本不是交叉编译工具。

**f2fs 陷阱：** sload 曾损坏大文件，非零返回不准忽略，fsck 元数据通过不证明内容。make-f2fs-image-root 用 root/loop/tar 重建，默认 SIZE=8G 小镜像，不在主机预扩；首启 initramfs 挂载前 fsck 门禁通过才 resize.f2fs -f -F 到 linux 实际分区末尾。失败 fail-closed、不挂载 linux，提示回 fastboot 切 Android；/tmp/resize.log 持久化为 /var/log/resize.log，elish.noresize=1 仅排障。显式 SIZE/RESIZE_TARGET 同设为已核对容量可恢复主机全容量生成，不固定假设 195 GiB。重建并核验内容后先更新 MANIFEST.rootfs 摘要/大小，再 collect-manifest --date 刷新汇总 MANIFEST/SHA256SUMS；collector 会拒绝摘要过期的片段，完整可复制命令见 INSTALL。

## 5. GNOME / GDM / dconf / OSK

| 真相源 | 约定 |
|---|---|
| packages.list | GNOME shell/session、GDM、控制中心、Nautilus、GNOME portal、PipeWire/WirePlumber |
| etc/gdm/custom.conf | WaylandEnable=true、AutomaticLoginEnable=true、AutomaticLogin=elish |
| etc/dconf/profile/user 与 db/local.d/00-elish | local DB 启用 screen-keyboard-enabled，构建时 dconf update |
| build-rootfs 用户生成段 | 默认 elish，wheel/audio/video/input/render；改 ELISH_USER 时复核 GDM/home |

目标 GNOME 51.2，本轮解析 shell 1:51.2-1、GDM/mutter 51.2-1、session 51.0-1；滚动源不锁版本。OSK 用 GNOME 内置方案，dconf true 不证明实际触摸键盘可用，须真实用户会话点输入框验证，不搬旧 IPC/外置键盘验证法。

## 6. 音频、MAC 与硬件维护点

| 模块 | 文件与约束 |
|---|---|
| UCM2 | usr/share/alsa/ucm2/Xiaomi/elish/HiFi.conf，8 amp Digital=913/Analog=20、DSP+DRE；B-036 增益不可随意提高或关保护 |
| 麦克风 | ADC1/ADC4 switch、独立 MultiMedia2 FE（B-131/B-132）；etc/wireplumber/wireplumber.conf.d/61-elish-mic-format.conf 仅 mic 强制 S16LE |
| TDM | kernel 0001 与 UCM 配套，保留 B-034/B-059 右声道；0002 WCD938x capture |
| Wi-Fi | etc/NetworkManager/conf.d/10-mac-random.conf：cloned-mac=`permanent`（用接口自身地址，即 wlp-mac 从序列号派生的值）+scan random；不再用 stable-ssid——它依赖每次装机重生成的 secret_key，导致同机不同网络/不同装机 MAC 都变，且 GNOME 界面建的连接根本不在其覆盖内 |
| BT | elish-bt-mac、elish-bt-autoconnect、usr/local/bin/elish-mac-address，设备身份派生地址，不固定写死 |
| 日志 | etc/log2ram.conf、log2ram.service、etc/systemd/journald.conf.d/10-log2ram.conf；降 SIZE 前检查 /var/hdd.log |
| 快充 | elish-fastcharge 经 rootfs overlay 的 multi-user.target.wants 静态链接启用，apply_systemd 显式列表未重复列出；实际快充依赖 bq2597x/电源 sysfs，实机行为待验证 |
| 旋转/DSP | iio-sensor-proxy + usr/lib/udev/rules.d/81-libssc-xiaomi-elish.rules；hexagonrpcd-sdsp.conf 仅配置，三仓无 hexagonrpcd，无 SDSP 自启动 |

elish-wifi-setup 交互读取 SSID，nmcli --ask 取 PSK，不改成参数传密码。profile 显式 MAC 设置可覆盖全局默认，分别验证驱动、扫描、连接层。实际 MAC/音频声学均待验。

## 7. 验证与交付证据

### 主机侧

```sh
bash tests/run.sh
bash scripts/build-rootfs.sh --help
bash scripts/build-rootfs.sh --resolve-only
git status --porcelain
git diff --stat
```

六步为静态 shell/Python、drzee resolver、boot build/verify、flash 安全、hygiene、initramfs mock。resolve-only 访问滚动包源，不构建镜像。明确输出属于本轮还是历史。

### 设备侧

已在实机执行并通过的项见 [docs/device-verification.md](docs/device-verification.md)。下列命令用于复测与补验，获准且设备可达时在设备控制台执行：

```sh
systemctl status gdm elish-pacman-keyring NetworkManager wlp-mac --no-pager
journalctl -b -u gdm -u elish-pacman-keyring --no-pager
loginctl list-sessions
systemctl is-enabled fstrim.timer
findmnt /var/log
systemctl status log2ram elish-bt-mac --no-pager
nmcli device status
ip link show wlp1s0
bluetoothctl list
aplay -l
arecord -l
```

期望 GDM active、真实 Wayland 图形会话可见；keyring 成功日志和 marker（oneshot 可 inactive）；fstrim masked；/var/log 为 tmpfs。在 GNOME 用户会话运行 wpctl status、gsettings get org.gnome.desktop.a11y.applications screen-keyboard-enabled，另做触摸 OSK、录放音、旋转实测。设备 UI 改动保存相同场景/视口/主题 Before/After，没有实机图就说明缺失，不以配置 diff 替代。

## 8. 仍适用的主分支经验

- dtbo_b 必须擦但必须门控；boot 面板 DTB、模块与 initramfs 固件要匹配。
- fstrim.timer 保持 mask，历史 trim D 状态可能阻碍重启；不承诺 GNOME 挂起/恢复已过验收。
- BT 零 BD_ADDR：hci0 不等于 BlueZ controller，先看 mgmt index 和派生地址；HID 要分 hidp、L2CAP、外设状态，不凭错误字符串归因。
- 双电池：读取所有 type=Battery 求和；PM8150B 单支不包括 bq2597x。不要靠无效 current_max 写入宣称解锁快充。
- UCM 与内核是音频契约，通用桌面设置可能覆盖增益/FE/S16LE；历史声学结果不自动继承到新镜像。
- .git/info/exclude 的裸 local/ 会忽略任意层级 usr/local，应锚定 /local/。文件未进 status 时用 git check-ignore -v 与 git ls-files 查证。
- 旧设备远端可能是 fish，新镜像用户/shell 现场核对，不假定仍是 magma；自动化用 ssh 的 bash -s 读取本地脚本，避免 Bash 语法被 fish 解析。
- 服务调用 /usr/local/bin 工具用绝对路径；同步后验证哈希/权限/时间戳/运行版本。a && b && c 中途失败可能让 install 根本没执行。
- 远程不关唯一 Wi-Fi/BT 通道，GNOME 网络控件同样能断 SSH；先准备备用路径/现场恢复，旧注入坐标不可复用。
- qbootctl slot 0=a=Android、1=b=Linux；GitLab 下载受阻时脚本用 linux-msm GitHub 镜像。切槽/重启独立授权。
- 默认 elish 免密 sudo，首启改公开默认密码；不要把旧 polkit/会话故障直接当新桌面结论。

## 9. 文档与提交规则

中文正文、英文术语保留，最多三级标题。命令给运行位置/前置变量/期望结果，未跑标待验证。README 是入口，INSTALL 是安装教程，本文件是 agent 手册，docs 为专题/历史，bug.md 唯一记缺陷。

交付检查范围、Markdown 围栏/链接、敏感信息、脚本 --help 参数、产物名、设备未验标记。不要因文档任务改配置/bug.md/设备。任务的提交授权与写入边界优先于通用阶段提交约定。
