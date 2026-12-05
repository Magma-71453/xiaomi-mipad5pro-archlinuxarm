# 实机验证记录

在 Xiaomi Mi Pad 5 Pro（xiaomi-elish）实机上逐项执行并记录结果。命令经 SSH 以 `elish` 用户运行，`<device-ip>` 为占位符。

## 已验证

| 项目 | 结果 | 怎么验的 |
|---|---|---|
| 启动到 GNOME | GDM `active`，`get-default` = `graphical.target`，GNOME Shell 51.2，会话在 `tty2` | `systemctl is-active gdm`、`systemctl get-default`、`gnome-shell --version`、`loginctl list-sessions` |
| 内核与补丁 | 7.3.0，`0005`/`0006` 已随 `boot_b` 刷入 | `uname -r`、`/sys/module/msm/parameters/hdr_curve` 存在 |
| 系统健康 | 失败单元 0 | `systemctl --failed` |
| 面板识别与输出 | DSI-1 报 `XMI / Mi Pad 5 Pro`，`dpms: On` | `gdctl show`、`cat /sys/class/drm/card0-DSI-1/dpms` |
| 背光 | ktz8866 可读可写，范围 2047 | `cat /sys/class/backlight/ktz8866-backlight/{brightness,max_brightness}` |
| 色彩模式 | `[default, sdr-native, bt2100]` 可双向切换，切后 KMS `Colorspace = 9` | `elish-hdr on/off`、`modetest -M msm -c` |
| Wi-Fi | `wlp1s0` connected，MAC `02:7e:d6:a7:1d:f5`（设备身份派生） | `nmcli -t -f DEVICE,STATE device`、`ip -o link` |
| 蓝牙 | `bluetooth` active，controller `02:73:A7:E2:95:40` | `systemctl is-active bluetooth`、`bluetoothctl list` |
| 音频通路 | PipeWire 1.6.12 + WirePlumber 运行，GNOME 客户端已接入，`aplay -l`/`arecord -l` 有声卡 | `wpctl status`、`aplay -l`、`arecord -l` |
| 日志与 TRIM | `/var/log` 是 tmpfs，`fstrim.timer` masked | `findmnt /var/log`、`systemctl is-enabled fstrim.timer` |
| 首启 keyring | `/etc/pacman.d/gnupg/.elish-initialized` 存在（11 月 11 日） | `ls -l` |
| 触摸键盘开关 | `screen-keyboard-enabled` = `true` | `gsettings get org.gnome.desktop.a11y.applications` |
| 传感器服务 | `iio-sensor-proxy` active，`/sys/bus/iio/devices/` 有 3 个设备，`/usr/local/bin/elish-rotate` 在位 | `systemctl is-active`、`ls` |
| 截图 | GNOME `PrintScreen` 可存盘到 `~/图片/截图/`；`grim`（无 wlr-screencopy）与 `gnome-screenshot`（Shell API 拒绝）都不可用 | 实机按键 + `evemu` 注入 |
| HDR 能力 | 连接器带 `Colorspace`/`HDR_OUTPUT_METADATA`，EDID `conformity: PASS`，含 ST2084/type 1/BT2020RGB | 见 [hdr.md](hdr.md) |

## 仍是部分验证或未验证

| 项目 | 现状 |
|---|---|
| 触摸键盘实际弹出 | 开关为 true，未在实机上点输入框验收 |
| 音频听感 | 通路与设备在位，未做录放听感验收 |
| 自动旋转行为 | 传感器服务与脚本就绪，未做转动验收 |
| GDM 登录界面 | 自动登录直达会话，greeter 本身未单独验收 |
| 挂起/恢复 | 策略已配置，s2idle 恢复需复测 |
| 性能与续航 | 未量化 |

## 复测方式

```sh
ssh elish@<device-ip> 'uname -r; systemctl --failed --no-pager | tail -1'
ssh elish@<device-ip> 'systemctl is-active gdm iio-sensor-proxy bluetooth'
ssh elish@<device-ip> 'nmcli -t -f DEVICE,STATE device; bluetoothctl list'
```

设备在电池下空闲 10 分钟会自动挂起，远程操作前先确认它没睡眠（见 [README.md](../README.md) 的电源策略）。
