# 双系统切换与 Linux 日常体验优化：一键升级与更新说明

本文说明 `feat/linux-daily-ux-os-switch` 分支为小米平板 5 Pro（`xiaomi-elish`）带来的
**一键升级路径**、**双系统切换方法**、**升级 / 优化 / 移除清单** 以及 **未包含项与已知边界**。

## 1. 如何一键升级到本优化版（现有设备无需重刷 rootfs）

### 前置条件

- 平板已安装上游基础 Arch Linux GNOME 系统（基于 `[elish]` / drzee `core/extra/forge` 源）。
- ESP 分区已挂载到 `/boot`（脚本会强校验 `/boot` 挂载点）：
  ```bash
  sudo mount /dev/disk/by-partlabel/esp /boot
  ```
- 平板网络正常（可访问 GitHub Release 软件源与 drzee 镜像源）。

### PR 合并后的官方一行升级命令

```bash
curl -fsSL https://raw.githubusercontent.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/main/update.sh | bash
```

非交互环境或希望自动覆盖已迁移配置、免确认执行 pacman 时：

```bash
curl -fsSL https://raw.githubusercontent.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/main/update.sh | sudo bash -s -- --overwrite -y
```

也可以先下载脚本审阅再执行（推荐习惯）：

```bash
curl -fsSL https://raw.githubusercontent.com/Magma-71453/xiaomi-mipad5pro-archlinuxarm/main/update.sh -o /var/tmp/update.sh
less /var/tmp/update.sh
sudo bash /var/tmp/update.sh --overwrite -y
```

**一键升级实际做了什么（不需要重刷 rootfs）：**

1. `update.sh` 导入并本地签名 `[elish]` 软件源公钥（指纹 `F8683C036DE997BF9B973EFB9DC2701BE8E86ECF`），
   在 `/etc/pacman.conf` 的 `[core]` 之前插入 `[elish]` 源，去掉旧的本地包 `IgnorePkg` 行与过期的
   `ov13b10.yaml` / `ov8856.yaml` `NoExtract` 条目（修改前自动备份为 `/etc/pacman.conf.elish.bak`）。
2. 通过 `--overwrite` 仅对 `MIGRATED_PATHS` 里列出、原先散落在镜像 rootfs 或 `/etc` 下的已迁移文件
   （如 `elish-powerprofiles`、`99-elish-shell.gschema.override`、`/etc/samba/smb.conf` 等）允许 pacman
   接管所有权，绝不用通配符 `*` 覆盖全系统文件。
3. 执行 `pacman -Syu --needed ... ${ELISH_PKGS[@]}`，其中 `ELISH_PKGS` 来自 `pacman -Slq elish`
   （自动排除 opt-in 的 `mesa-turnip-git` 和 `elish-speaker-dsp`）。
   - 新加入默认软件源的 `gnome-control-center 51.2.1-7`（及拆分出的 `gnome-keybindings 51.2.1-7`）
     会被自动安装，替换官方未定制的 Settings，并升级 `gnome-keybindings`。
   - `elish-system-tweaks 1.0.0-5` 作为 `[elish]` 默认本地包自动升级，直接携带全部新脚本、systemd
     服务与 `.wants` 启用软链、GNOME Shell 扩展、GSettings schema、sudoers、SMB 配置和双系统切换工具。
   - `elish-system-tweaks` 和 `gnome-control-center` 的 `depends` 已声明 `samba`、`wsdd`、`dnsmasq`、
     `nftables`、`malcontent`、`fprintd`、`gst-libav`、`gst-plugins-ugly`、`gst-plugins-bad`、`mold`、
     `ccache` 等官方 drzee 仓库软件包，pacman 依赖解析会自动补齐安装，不需要手动逐个装依赖。
4. 升级完成后建议重启一次进入新桌面会话（`update.sh` 结尾也会提示 `sudo reboot`；所有新系统服务与
   扩展软链接已预先写入软件包，重启后自动启用）。GNOME Shell 扩展默认启用采用 GSettings schema 默认值
   + 一次性会话合并助手（`elish-merge-extensions`）：只把缺失的新扩展并入你已有的 `enabled-extensions`
   列表，绝不删除你原有的扩展，也不会在你之后手动关闭某个扩展后再次强制打开。

> 若只想手动同步关键包（已配置好 `[elish]` 源时）：
> ```bash
> sudo pacman -Sy --needed elish-system-tweaks gnome-control-center gnome-keybindings libfprint libcamera libcamera-ipa elish-camera
> ```

### PR 合并前如何提前测试

- 默认 `update.sh` 固定指向官方 `Magma-71453/xiaomi-mipad5pro-archlinuxarm` 仓库与官方 `pacman-latest`
  Release；因此官方一行命令在 **PR 合并并跑完 `publish-pacman.yml` 发布流程后** 才会包含本分支新包。
- 合并前验证方式：克隆本 PR 分支源码，在 aarch64 环境按仓库构建链构建本地包（或 `makepkg -f`），
  本地执行 `sudo pacman -U <本地构建的 pkg.tar.zst>` 安装测试（**不要在运行中的主力桌面盲目覆盖内核**；
  相机与指纹包在实机测试通过后重启生效）。远端 CI 与官方 `pacman-latest` 发布属于合并后动作，本文标记为
  **待合并后验证**。

## 2. 双系统切换方法与实测记录

本分支提供双向一键切换（Android/MIUI `_a` = slot 0 ↔ Arch Linux `_b` = slot 1）：

### Linux → MIUI（Android）

- 桌面应用列表找到「双系统切换（Android / Linux）」（`org.elish.OsSwitcher.desktop`），打开图形界面选择
  切换到 Android。
- 或命令行（默认使用硬件 watchdog 复位并自动回读校验）：
  ```bash
  sudo elish-os-switch status --json
  sudo elish-os-switch android
  ```
  可选参数：`--no-reboot`（只改槽位不重启）、`--dry-run`（仅打印计划，零写入）、
  `--method systemd`（使用普通 `systemctl reboot` 而非默认硬件 watchdog）。

### MIUI → Linux

1. 在 MIUI 安装预编译 APK（见 `packages/android/os-switch/README.md`）：
   ```bash
   adb install packages/android/os-switch/ElisSwitch.apk
   ```
   或在 MIUI 文件管理器中点击 `ElisSwitch.apk` 安装。若 MIUI 弹出「USB 安装」权限提示请在设备上允许；
   若提示签名冲突先卸载旧版 `org.elish.osswitch` 再安装。
2. 打开「双系统切换」应用，点击「检测 Magisk root 权限状态」并在 Magisk 中授予 root 权限。
3. 点击「一键切换到 Arch Linux (b 槽)」。APK 从官方 Magisk v28.1 提取 `bootctl`（SHA-256 固定校验），
   调用官方 BootControl HAL 设置 slot 1，并回读 `get-suffix 1` 确认以 `_b` 结尾后才执行重启；APK 不使用
   `qbootctl`，也不含任何硬编码密码。

### 安全保护与实测记录

- **回读校验**：`elish-os-switch` 设置 active 槽后必须回读确认 active 槽后缀与目标一致才允许重启；
  目标槽不可启动（not bootable）直接拒绝（返回码 `3`），active 回读不符拒绝（返回码 `4`），绝不带病重排。
- **保护 Linux 成功位**：切往 Android 时确保 Linux `_b` 槽保持 `successful` 标记，避免下次引导优先级
  因成功位被清而回退或丢失 Linux。
- **硬件 watchdog 复位避开 PSCI 黑屏**：默认 `watchdog` 模式通过 `elish-wdt-reset` 直接触发 SoC 的
  `qcom,kpss-wdt` MMIO 硬件复位，绕开本机 PSCI `SYSTEM_RESET` 会掉电关机或卡在黑屏的固件缺陷；先 `sync`
  并重新只读挂载根文件系统后再咬狗复位。执行顺序与槽位状态机由离线测试 `tests/test-os-switch.sh`
  使用假 `qbootctl`/`systemd-run` 覆盖（不触碰真机槽位）。
- **实机双向切换实测**：本机已实测 Linux → MIUI 与 MIUI → Linux 双向切换成功，从触发切换到进入对应
  桌面系统实测耗时约 **40–49 秒**。Linux 端 `/usr/local/bin/qbootctl` 来自上游镜像已内置工具。

## 3. 升级了什么（软件包与新增组件）

| 包 / 组件 | 新版本 | 变化说明 |
|---|---|---|
| `elish-system-tweaks` | `1.0.0-5`（原 `1.0.0-3`） | 扩展为日常体验主包：Wi-Fi 自愈、热点、SMB、rfkill 防呆、8 个新增 Shell 扩展默认配置与配套助手、触屏标题栏拖动桥、电源键息屏锁屏、电源模式持久化、MIUI 参数快充、USB 网络助手、OS 切换器三件套与全彩专属桌面图标（脚本全部实际打包安装，附回归测试防漏装）、GStreamer 解码排序配置等（72 个 `source` 文件，SHA-256 全固定） |
| `gnome-control-center` | `51.2.1-7`（新增默认本地包，取代官方 `51.2.1-1`） | 移除 `.opt-in` 进入默认构建与发布；Wi-Fi 面板集成热点/凭证编辑、USB 网络、SMB 共享开关并过滤 `ap0`；电源面板集成充电控制组；隐藏打印机面板与独立充电控制桌面图标；新增侧边栏「快捷与磁贴」与「指纹与密码」面板；`depends` 增加 `malcontent`（修复应用列表「无法列出应用」）、`fprintd`、`pam`、`elish-system-tweaks` |
| `gnome-keybindings` | `51.2.1-7` | `gnome-control-center` 同源码拆分包，同步进入 `[elish]` 默认发布列表与 staging 校验 |
| `libfprint` | `1.94.100-19`（原 `1.94.100-18`） | 保留原 `0001`–`0006`、重试 loader 包装器与去除 LTO 的处理，新增 `0007-fpcqsee-factory-set-gid.patch`（修复 FPC QSEE `route 11 cmd 10` 工厂指令组 ID 路由问题） |
| `libcamera` / `libcamera-ipa` | `0.7.2-11`（原 `0.7.2-9`） | 在 `origin/main` 原有 `0001`–`0005` 与调优 YAML 基础上新增 `0006`（green-pair 对比度统计与高帧率覆盖）与 `0007`（3×3 高斯平滑 Sobel 分块统计 + Top-K 快速粗/细搜索对比度 AF，支持 `AfTrigger`/`AfModeAuto`）IPA 补丁；保持确定性 `git archive` 源 tar 与 SHA-256 |
| `elish-camera` | `1.0.0-3`（原 `1.0.0-2`） | 新增编译安装 `elish-cam-vid`（带析构崩溃修复的裸帧源工具）与 `/etc/elish-camera-af.json` 调优参数（`dac_min=120, dac_max=430`、7 粗 5 细、Top-4 统计块等） |
| `[elish]` pacman 仓库包总数 | `21` → `23` | 同步更新 `build-local-pkgs.sh`、`build-rootfs.sh`、`publish-pacman.yml`、`build-full-image.yml`、`update.sh` 正则、测试断言与文档计数；两个 workflow 的 chroot 构建依赖自动从 `gnome-control-center` PKGBUILD 的 `depends`/`makedepends` 解析注入，保证远端 CI 可编译 |
| MIUI `ElisSwitch.apk` | `1.1`（`versionCode=2`） | 位于 `packages/android/os-switch/ElisSwitch.apk`（SHA-256 `187aaeda...261745`），附完整可复现构建脚本 `build.py` 与 Java/res 源码 |

新增主要系统组件（全部由 `elish-system-tweaks` 或 `gnome-control-center` 软件包管理，随 `update.sh` 下发）：

- 脚本/助手：`elish-wifi-recovery`、`elish-hotspot`、`elish-safe-airplane`、`elish-smb`、`elish-torch`、
  `elish-charge-state-export`、`elish-refresh-rate`、`elish-touch-ssd-drag`、`elish-powerkey-screen`、
  `elish-powerprofiles`、`elish-turbo-charge`、`elish-usb-net`、`elish-os-switch`、`elish-wdt-reset`、
  `elish-os-switch-app`、`elish-set-password`（在 `gnome-control-center` 中）。
- systemd 单元（软件包内 `.wants` 软链接启用，新装与升级均自动生效）：系统级
  `elish-wifi-recovery.service`、`elish-charge-state-export.timer`（及 `.service`）、
  `elish-powerkey-screen.service`、`elish-powerprofiles.service`（从 rootfs 迁移入包）、
  `elish-turbo-charge.service`；用户级 `elish-touch-ssd-drag.service`、`elish-unmute.service`、
  `elish-merge-extensions.service`。`elish-usb-net.service` 安装但不默认开机启用（由设置开关或
  `systemctl enable` 手动开启，避免改变 USB 连接角色偏好）。
- sudoers 最小免密规则（`/etc/sudoers.d/50-elish-*`，权限 `0440`）：仅覆盖上述指定助手的绝对路径与
  `systemctl start|stop|restart elish-usb-net.service` 精确参数；全部通过 `visudo` 语法约束。
- GSettings schema：`org.elish.usb-notify.gschema.xml` 与 `99-elish-shell.gschema.override`
  （从 rootfs 迁移入包，声明 `enabled-extensions` 默认值，不污染系统 dconf 列表键）。

新增/默认启用的 GNOME Shell 扩展清单（均位于 `/usr/share/gnome-shell/extensions/`，兼容 Shell 51）：

1. `elish-autorotate@elish`（原有扩展保留在 rootfs，持续默认启用）
2. `elish-torch@elish`（手电筒开关 + 0–100% 亮度滑块）
3. `elish-fastcharge@elish`（顶栏三态充电/快充简洁图标，配 5 秒 JSON 导出 timer）
4. `elish-usb-notify@elish`（USB 插拔去重通知，支持总开关与插入/拔出独立开关）
5. `elish-airplane-safe@elish`（安全无 rfkill 飞行模式磁贴，隐藏原生写 rfkill 项）
6. `elish-refresh-toggle@elish`（60/120Hz 快捷磁贴）
7. `elish-smb-tile@elish`（SMB 文件共享快捷磁贴）
8. `elish-auto-brightness@elish`（亮度滑块下方自动亮度行）
9. `elish-wifi-dedup@elish`（快捷设置网络列表去重隐藏 `ap0`）

## 4. 优化了什么

- **Wi-Fi 稳定性与防 ath11k panic**：通过 udev 规则将 `/dev/rfkill` 收紧为 `0600 root:root` 并去除
  `uaccess` ACL（配合 `setfacl -b`），阻断桌面守护进程意外写软开关导致 `ath11k` 空指针 panic。
  `elish-wifi-recovery` 提供 L1（重扫+重连）→ L2（重启 `wpa_supplicant`）→ L3（限频重载 `ath11k_pci`
  驱动并恢复派生 MAC）多级无 rfkill 自愈，**全程不写 `/dev/rfkill`、不执行 `nmcli radio`、不重启
  NetworkManager**；连接目标从写死的个人 SSID 改为 **自动探测当前活跃 STA 连接或最高优先级
  autoconnect STA 配置**，也可在可选配置 `/etc/elish-wifi-recovery.conf` 中写
  `ELISH_WIFI_CON=<连接名>` 指定。关闭 Wi-Fi 省电：`wifi.powersave=2` 写入 NetworkManager 配置。
- **热点与无 rfkill 飞行模式**：`elish-hotspot` 在独立 `ap0` 虚拟 AP 上双开，优先跟随 STA 同信道/同频段
  避免跨频段 MCC 导致 WCN6855 固件复位；停止时安全清理 `ap0` vif；**不再写死个人 SSID 或默认弱口令**，
  默认 SSID 为 `Elish-Hotspot`，首次密码随机生成 12 位强密码并在 `/etc/elish-hotspot.conf`（0600）
  保存（可在 Settings 面板直接查看/修改，或 `sudo elish-hotspot get-config` 查看）。
  `elish-safe-airplane` 恢复时自动恢复原 STA 连接与 autoconnect 状态，不再硬编码 `777`。
- **音视频播放修复与扬声器取消静音**：`packages.list` 与 `depends` 增加 `gst-libav`、`gst-plugins-ugly`、
  `gst-plugins-bad` 完整解码器；`/etc/environment.d/50-elish-gstreamer.conf` 设置
  `GST_PLUGIN_FEATURE_RANK=v4l2h264dec:128`，优先软解 `avdec_h264` 避免 Venus 硬解 DMABuf 路径导致
  Showtime 卡在 PAUSED preroll；新增轻量用户服务 `elish-unmute.service` 在会话启动时仅执行
  `wpctl set-mute @DEFAULT_AUDIO_SINK@ 0` 取消默认输出静音，不改用户音量数值。
- **原生相机软件自动对焦**：`libcamera` 新增 `0006`/`0007` IPA 补丁，实现 3×3 高斯平滑 Sobel 分块 +
  Top-K 快速粗（7 步）/细（5 步）搜索对比度 AF，搜索区间 120–430 DAC（`elish-camera-af.json` 同步），
  实测对焦速度达到 **约 2 秒级**；原生 GNOME Snapshot 与 PipeWire/libcamera 客户端无需 AT-SPI 点击
  劫持即可通过 IPA 获得自动对焦。
- **SMB 文件共享与 Windows 直连**：自带 `elish-smb`（管理 `smb`/`nmb`/`winbind`/`wsdd` 并检查 445 端口
  监听）和精简安全的 `smb.conf`（SMB2/SMB3、NTLMv2、禁 guest、不加载打印；**删除显式 `interfaces` 列表**
  改用 `bind interfaces only = no`，避免不存在网卡或 DNS 反查延迟；不含个人用户名映射与固定 IP 段限制，
  支持 `lo`/Wi-Fi/`ap0` 热点直连）。密码绝不写死：升级后用户执行一次 **`sudo smbpasswd -a elish`**
  设置 SMB 密码即可在 Windows 资源管理器用 `\\<device-ip>\Shared` 访问。建议优先走 Wi-Fi 局域网或热点直连；
  USB 网络助手默认网段参数化为 `10.66.12.0/24`（环境变量可调），缺少 `umtprd` 二进制时仅跳过 MTP 而保留
  RNDIS 共享上网，绝不因缺文件卡死。
- **XWayland SSD 标题栏触摸拖动桥**：`elish-touch-ssd-drag` 只读监听 evdev（绝不 `EVIOCGRAB`），仅在
  单指落在 `_MUTTER_NEEDS_FRAME=1` 的非按钮标题栏区域且位移超阈值时用 `XMoveWindow` 平移窗口，锁屏、
  屏幕休眠或非标准旋转时自动停用，不影响 GTK/Qt 自绘标题栏。
- **电源键与续航/锁屏体验**：`elish-powerkey-screen`（SHA 对应实测加固版 `e91bbb7e...`）短按电源键执行
  `bl_power=4` 息屏加 `loginctl` 锁屏，不 grab 输入设备、稳态 0 写背光避免闪烁，唤醒幂等；logind
  `HandlePowerKey=ignore` 与 dconf 最小项 `power-button-action="nothing"`（仅设置电源键动作，不改休眠/
  RDP 空闲策略，避免影响现有 RDP 使用）配合生效。会话运行时 UID 从 `elish` 用户动态查询，不写死 `1000`。
- **电源模式持久化**：`elish-powerprofiles` 迁移为仓库规范要求的可移植 **`GLib.unix_signal_add`**，
  支持 `/etc/elish-powerprofiles.conf`（`ACTIVE_PROFILE=balanced`）持久化用户选择的电源档位并在重启后
  恢复，同时保持 UPower `org.freedesktop.UPower.PowerProfiles` D-Bus 接口兼容。
- **MIUI 参数快充保护曲线**：`elish-turbo-charge` 采用 MIUI k81 阶梯充电与 JEITA FCC 温度分层策略，
  软件硬上限保留 **FCC ≤ 12,400,000 µA（≤12.4A）**、`topoff` SOC **≤94%**、温度门限（48°C 切断泵充 /
  46°C 恢复滞回、50°C 普通高温上限）并响应原有 `charge_hold`/`charge_paused` 联锁；与独立的
  `elish-charge-control` 软件包路径完全分离，无文件冲突。
- **控制中心与桌面交互精简定制**：Wi-Fi 面板集成热点/USB 网络/SMB 开关与热点名称密码编辑并过滤 `ap0`；
  电源面板内嵌充电控制组；飞行模式只保留一个安全的「飞行模式」项；顶栏充电简写图标；亮度滑块下自动亮度行；
  120Hz 磁贴、手电筒亮度滑块、插拔去重的 USB 通知（总开关/插入/拔出三开关与扩展实时联动）；
  「快捷与磁贴」面板可视化启停 5 个磁贴扩展与 3 个 USB 通知开关；「指纹与密码」面板支持查看已录手指、
  打开原生 fprintd 录入对话框、删除指纹、PAM 校验当前密码后修改 `elish` 密码（密码经 stdin 管道传递，
  不明文落盘、不写日志）与锁屏安全开关；修复应用列表因缺少 `malcontent` 守护进程导致的「无法列出应用」。
- **编译加速**：`configs/rootfs` 新增 `/etc/ccache.conf`（`max_size = 2G`）并在 `makepkg.conf` 启用
  `-fuse-ld=mold` 链接与 `MAKEFLAGS="-j6"`，`packages.list` 与 `elish-system-tweaks` `depends` 同步
  `ccache` 与 `mold`。实测编译基准：冷编译 **185.74s → 152.9s**，热缓存重编 **1.15s**，mold 链接阶段
  提速 **33.8%**。（注意：为避免覆盖用户自定义编译配置，`update.sh` 只负责安装 `mold`/`ccache` 包而不强改
  用户 `/etc/makepkg.conf`；老设备如需启用可在确认后自行加上 `-fuse-ld=mold` 与 `-j6`，新装镜像自动获得。）
- **双系统切换工具**：Linux 侧 `elish-os-switch`（CLI）、`elish-os-switch-app`（GTK4/Libadwaita GUI）
  与 `elish-wdt-reset` 全部纳入 `elish-system-tweaks` 包并通过 `update.sh` 分发，桌面图标使用 Adwaita
  已验证存在的 `system-reboot-symbolic` 图标。

## 5. 删除了什么 / 移除了什么

- 从 `configs/rootfs/packages.list` **移除 `simple-scan`（文档扫描仪）和 `gnome-contacts`（联系人）**，
  精简全新安装镜像的预装应用（平板无扫描仪使用场景）。
  - **诚实边界**：`packages.list` 只影响全新镜像的初始安装列表；对已经安装过这两个应用的旧设备，
    `update.sh` / pacman **不会强行卸载**它们。如不需要，用户可手动执行
    `sudo pacman -Rns simple-scan gnome-contacts` 删除；想恢复也可随时 `sudo pacman -S` 装回。
- Settings **隐藏 Printers 打印机面板**（打印机搜索/侧边栏入口不再显示），并在 `depends` 中去掉强制绑定
  的 `cups-pk-helper`；同时隐藏独立的充电控制应用桌面图标（功能已整合进设置电源面板，不会丢失）。
  本 PR 不强行卸载系统里已有的 `cups`/`system-config-printer` 软件包。
- 将原本散在 `configs/rootfs` 的 `elish-powerprofiles`（脚本、service、wants 软链接）和
  `99-elish-shell.gschema.override` **迁移到 `elish-system-tweaks` 包内单一归属**，删除 rootfs 重复文件，
  保证新装镜像与 `update.sh` 老设备升级拿到同一份内容，且通过包归属/parity 检查。
- 不执行任何 MIUI/Android 端 debloat 或应用冻结，也不把任何安卓端精简脚本写入本仓库。

## 6. 未包含项与已知边界

- **严格不含第三方远控软件**：本 PR 不包含 AskLink（向日葵/连连控等）或 UU 远程的任何 APK、
  闭源二进制、下载/补丁脚本、systemd 服务或推荐安装链接；也不包含这些工具补丁脚本引用。
- **不含测试产物与隐私数据**：仓库内没有测试照片/截图（仅扩展自带的 5 个矢量 `.svg` 小图标）、无测试
  视频/音频、无测试日志或 evidence JSON、无 `__pycache__`/`.pyc`/编译产物/密钥库文件/SSH 私钥，除白名单
  `parted-arm64` 外唯一新增预编译二进制为按精确路径+精确 SHA-256 双重锁定的 `ElisSwitch.apk`（内部无 ELF，
  仅 Java DEX 与官方 `bootctl` 资产）。代码、脚本与文档中不含真实局域网 IP、SSID `777` 或硬编码密码
  （相关位置统一使用 `<device-ip>` 或自动探测）。
- **相机对焦为软件对比度 AF**：基于 SoftISP 图像梯度（Sobel/对比度统计）的反差对焦，**不是** MIUI 相机
  的硬件 PDAF（相位对焦）；弱光或纯色低对比场景下合焦速度与精度仍受物理条件限制。原生 GNOME Snapshot
  通过 IPA 自动获得对焦；本 PR 不安装 AT-SPI 模拟点击「切换摄像头」按钮的脆弱包装器，避免桌面自动化冲突。
- **指纹锁屏/GDM 登录采用安全最小方案**：交付 `libfprint 1.94.100-19`（含 `0007` 修复）+ Settings
  「指纹与密码」原生录入与管理页。为降低普通用户登录风险，本 PR **不自动修改 `gdm-password` PAM 栈、
  `sudo`/`sshd` 配置，也不默认安装或启用针对 `libshell-51.so` 的 greeter 二进制补丁**。已录指纹可在
  Settings 内测试匹配；如需在 GDM 登录界面/锁屏启用指纹，属于可选的手动配置步骤，需用户自行备份 PAM
  配置后按 `/etc/pam.d/gdm-fingerprint`（系统自带官方配置）按需接入，并在物理手指现场按压下完成录入。
  （本分支代码不含任何改动 `gdm-password` 的 hook 或脚本。）
- **构建与验证状态标注**：本分支在 Linux 平板（aarch64 实机）完成真实 `makepkg` 构建、namcap 检查与仓库
  `tests/run.sh` 全量回归；不触碰真机槽位切换测试（离线假 `qbootctl` 测试覆盖状态机与失败保护）。双系统
  双向切换 40–49s 与快充/对焦数字来自本机此前实测记录；远端 GitHub Actions 编译、签名仓库发布与官方
  一行 `update.sh` 端到端升级属于 PR 合并后流程，合并前需主代理复核确认。

---

### English summary (short)

This branch adds a single one-line `update.sh` upgrade path (no rootfs reflash) by shipping all daily UX
scripts, systemd/user units with `.wants` links, GNOME Shell 51 extensions, GSettings schemas, sudoers rules,
SMB configuration and the `elish-os-switch` dual-boot toolset inside default local package
`elish-system-tweaks 1.0.0-5`, and by promoting `gnome-control-center 51.2.1-7` (plus its `gnome-keybindings`
sub-package) into the default 23-package `[elish]` pacman repository (CI chroot build deps are derived
directly from its PKGBUILD). `libfprint 1.94.100-19` adds patch `0007` (FPC factory group-id route), and
`libcamera`/`libcamera-ipa 0.7.2-11` adds AF patches `0006`/`0007` (Top-K contrast AF over DAC 120–430, ~2 s
software contrast autofocus, not hardware PDAF). `packages.list` drops `simple-scan` and `gnome-contacts`
(new images only; existing installs are never force-removed) and adds GStreamer codecs, `malcontent`,
`samba`/`wsdd`, `dnsmasq`/`nftables`, `ccache`/`mold` (matching runtime `depends` so `update.sh` installs
them). Wi-Fi recovery/hotspot/safe-airplane scripts contain zero hardcoded SSID (`777`), IP or passwords,
never write `/dev/rfkill`, and avoid `rfkill block/unblock`. Android switching is handled by a single
SHA-pinned prebuilt `packages/android/os-switch/ElisSwitch.apk` (verified by `audit-hygiene.sh`,
`test-hygiene.sh` and `test-android-switcher.py`), verified offline by fake-`qbootctl` tests. No AskLink/UU
remote binaries, scripts, services or install links are included, and GDM `gdm-password`/`sudo`/`sshd` PAM
files are never modified.
