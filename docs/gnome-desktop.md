# GNOME 51 桌面与首启

**结论：archlinux-gnome 使用 GDM Wayland + GNOME。** 实机已确认 GDM active、`default.target=graphical.target`、GNOME Shell 51.2 会话在 tty2 运行，详见 [device-verification.md](device-verification.md)。触摸键盘弹出、自动旋转行为与 GDM greeter 仍未验收，配置解析成功不等于这些项已通过。

| 项目 | 当前配置 | 真相源 |
|---|---|---|
| GDM | WaylandEnable=true；自动登录 elish | configs/rootfs/etc/gdm/custom.conf:1-4 |
| 默认 target | graphical.target；display-manager.service 指向 GDM | scripts/build-rootfs.sh:811-814 |
| OSK | screen-keyboard-enabled=true | configs/rootfs/etc/dconf/db/local.d/00-elish:1-2 |
| dconf | 用户 profile + system:local；构建编译数据库 | configs/rootfs/etc/dconf/profile/user:1-2；scripts/build-rootfs.sh:915-916 |
| 用户附加组 | wheel,audio,video,input,render | scripts/build-rootfs.sh:620 |
| 会话/应用 | gnome-shell、gnome-session、gdm、控制中心、文件管理器、portal | configs/rootfs/packages.list:4-11 |
| 音频/传感器 | PipeWire、WirePlumber、iio-sensor-proxy | configs/rootfs/packages.list:12-17、27 |

包版本见 [versions](research/versions.md)。自定义 ELISH_USER 时必须核对静态 AutomaticLogin=elish，不假定它自动跟随；自动登录不是锁屏安全策略。首启必须自行管理凭据，真实口令不入库。

## 验收命令（待设备验证）

以下命令本分支未在设备执行，不能作已通过证据。gsettings 在 elish 的 GNOME 会话运行，不用 root 的 dconf 数据库替代。

```sh
systemctl status gdm --no-pager
journalctl -b -u gdm --no-pager
loginctl list-sessions
gsettings get org.gnome.desktop.a11y.applications screen-keyboard-enabled
monitor-sensor
```

| 场景 | 通过判据 | 状态 |
|---|---|---|
| 冷开机 | 自动进入 elish，Wayland 会话，无循环崩溃 | 待设备验证 |
| OSK | 触摸聚焦后可见，按键实际输入，焦点切换正常 | 待设备验证 |
| 旋转 | 四方向画面与触摸同步，传感器读数正确 | 待设备验证 |
| portal | 文件选择器与授权对话框可交互 | 待设备验证 |

旋转使用 configs/rootfs/usr/lib/udev/rules.d/81-libssc-xiaomi-elish.rules:1-2 的 accelerometer mount-matrix。三仓无 hexagonrpcd；仅保留 configs/rootfs/usr/share/hexagonrpcd/hexagonrpcd-sdsp.conf:1-2，**没有 SDSP 自启动承诺**。规则存在不证明旋转通过。唯一缺陷台账见 [bug.md](../bug.md)。
