# GNOME 桌面与首启

GDM（Wayland）+ GNOME 51.2，自动登录 `elish`。实机已确认 GDM active、会话在 tty2、greeter 可登录、触摸键盘与自动旋转正常，见 [device-verification.md](device-verification.md)。

| 项目 | 配置 | 真相源 |
|---|---|---|
| GDM | WaylandEnable=true，自动登录 elish | `configs/rootfs/etc/gdm/custom.conf` |
| 默认 target | graphical.target，display-manager 指向 GDM | `scripts/build-rootfs.sh`（apply_systemd） |
| OSK | screen-keyboard-enabled=true | `configs/rootfs/etc/dconf/db/local.d/00-elish` |
| dconf | 用户 profile + system:local，构建时 dconf update | `configs/rootfs/etc/dconf/profile/user` |
| 用户 | elish，附加 wheel/audio/video/input/render，免密 sudo | `scripts/build-rootfs.sh`（apply_users） |
| 应用 | shell/session/控制中心/Nautilus/portal/扩展应用 | `configs/rootfs/packages.list` |
| 音频/传感器 | PipeWire、WirePlumber、iio-sensor-proxy | 同上 |

包版本见 [research/versions.md](research/versions.md)。自定义 `ELISH_USER` 时必须同步核对静态 `AutomaticLogin=elish`，不假定自动跟随。自动登录不是锁屏安全策略，首启自行管理凭据。

## 确认桌面正常

命令在 elish 的 GNOME 会话内运行；不要用 root 的 dconf 数据库代替用户会话。

```sh
systemctl status gdm --no-pager
loginctl list-sessions
gsettings get org.gnome.desktop.a11y.applications screen-keyboard-enabled   # 期望 true
gsettings get org.gnome.mutter experimental-features
```

| 场景 | 通过判据 |
|---|---|
| 冷开机 | 自动进入 elish，Wayland 会话，无循环崩溃 |
| OSK | 触摸聚焦后可见，按键实际输入，焦点切换正常 |
| 旋转 | 四方向画面与触摸同步（自动旋转实现见下） |
| portal | 文件选择器与授权对话框可交互 |

## 自动旋转

加速度计数据经 libssc 进入用户态，由 `elish-autorotate.service`（用户级，`graphical-session.target`）判定方向后调用 `elish-rotate`。iio-sensor-proxy 的 claim 竞态与 udev 挂载矩阵已在本地补丁包中修复（bug.md B-162）。

```sh
systemctl --user status elish-autorotate
elish-accel-status          # DSP 样本、设备系换算、面板 transform
elish-rotate left|normal|right|inverted|status
elish-accel-status --invert-y    # 制造倒置读数，验证旋转真的响应
```

快捷键 `<Control><Alt>r` 绑定手动旋转（系统级 dconf：`configs/rootfs/etc/dconf/db/local.d/10-elish-rotate`）。

## 本地补丁包

三个包因上游缺陷使用 `packages/local` 构建，`/etc/pacman.conf` 里 `IgnorePkg` 锁定，避免滚动源升级覆盖：

| 包 | 原因 |
|---|---|
| libssc | open/close 失败时错误被吞，调用方无法定位 |
| iio-sensor-proxy | claim 早于发现完成的竞态；需 `-Dssc-support=enabled` |
| libgtop | arm64 的 /proc/cpuinfo 无 model name，GNOME「关于」页处理器空白（bug.md B-164） |

重新构建：`sudo bash scripts/build-local-pkgs.sh`（需 aarch64 chroot）。
