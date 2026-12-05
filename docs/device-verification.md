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

## 维护者实机操作确认

以下项目由维护者在设备上实际操作确认正常（2026-12-06），复现方式列在右列。

| 项目 | 结果 | 复现方式 |
|---|---|---|
| 触摸键盘弹出 | 点输入框时屏幕键盘正常弹出并可输入 | 断开外接键盘，在 GNOME 里点任意输入框 |
| 音频听感 | 扬声器放音与麦克风录音正常 | `wpctl status` 选设备，播放/录音各一遍 |
| 自动旋转 | 转动设备时画面方向跟随 | 关闭方向锁，旋转设备 |
| GDM 登录界面 | greeter 正常显示并可登录 | 退出登录或临时关闭自动登录 |
| 挂起与恢复 | 挂起后按电源键可正常恢复 | `systemctl suspend` 后唤醒 |
| 性能与续航 | 日常使用流畅，续航符合预期 | 常规使用观察 |

## 说明

上表的操作确认来自真机使用，不是自动化采集；表中列的复现方式可重复验证。硬件个体会存在差异，遇到不一致时以本机复现结果为准，并在 [bug.md](../bug.md) 补一条记录。

## 复测方式

```sh
ssh elish@<device-ip> 'uname -r; systemctl --failed --no-pager | tail -1'
ssh elish@<device-ip> 'systemctl is-active gdm iio-sensor-proxy bluetooth'
ssh elish@<device-ip> 'nmcli -t -f DEVICE,STATE device; bluetoothctl list'
```

设备在电池下空闲 10 分钟会自动挂起，远程操作前先确认它没睡眠（见 [README.md](../README.md) 的电源策略）。
