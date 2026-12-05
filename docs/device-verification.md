# 实机验证记录

在 Xiaomi Mi Pad 5 Pro（xiaomi-elish）上逐项执行并记录结果。命令经 SSH 以 `elish` 用户运行，`<device-ip>` 为占位符。

## 已验证（自动化采集，2026-12-05）

| 项目 | 结果 | 怎么验的 |
|---|---|---|
| 启动到 GNOME | GDM active，`get-default` = graphical.target，GNOME Shell 51.2，会话在 tty2 | `systemctl is-active gdm`、`systemctl get-default`、`gnome-shell --version`、`loginctl list-sessions` |
| 内核与补丁 | 7.3.0，HDR 补丁已随 boot_b 刷入 | `uname -r`、`/sys/module/msm/parameters/hdr_tone_map` 存在 |
| 系统健康 | 失败单元 0 | `systemctl --failed` |
| 面板输出 | DSI-1 报 XMI / Mi Pad 5 Pro，dpms On | `gdctl show`、`/sys/class/drm/card0-DSI-1/dpms` |
| 背光 | ktz8866 可读可写，范围 2047 | `/sys/class/backlight/ktz8866-backlight/` |
| 色彩模式 | `[default, sdr-native, bt2100]` 双向切换，切换后 KMS Colorspace = 9 | `elish-hdr on/off`、`modetest -M msm -c` |
| Wi-Fi | wlp1s0 connected，地址为序列号派生值 | `nmcli -t -f DEVICE,STATE device`、`ip -o link` |
| 蓝牙 | bluetooth active，controller 已发布（派生 BD_ADDR） | `systemctl is-active bluetooth`、`bluetoothctl list` |
| 音频通路 | PipeWire 1.6.12 + WirePlumber 运行，声卡枚举正常 | `wpctl status`、`aplay -l`、`arecord -l` |
| 日志与 TRIM | /var/log 是 tmpfs，fstrim.timer masked | `findmnt /var/log`、`systemctl is-enabled fstrim.timer` |
| 首启 keyring | `/etc/pacman.d/gnupg/.elish-initialized` 存在 | `ls -l` |
| 触摸键盘开关 | `screen-keyboard-enabled` = true | `gsettings get org.gnome.desktop.a11y.applications …` |
| 传感器服务 | iio-sensor-proxy active，3 个 iio 设备 | `systemctl is-active`、`ls /sys/bus/iio/devices/` |
| 相机 RAW | 前置 3280×2464（10,131,968 B）、后置 4208×3120（16,423,680 B）可连续出帧 | `elish-cam-raw -s ov8856 -d 3280x2464` |
| HDR 能力 | 连接器带 Colorspace / HDR_OUTPUT_METADATA，EDID conformity PASS | 见 [hdr.md](hdr.md) |

## 维护者实际操作确认

以下项目由维护者在设备上实际操作确认正常（2026-12-06）：

| 项目 | 结果 | 复现方式 |
|---|---|---|
| 触摸键盘弹出 | 点输入框时键盘正常弹出并可输入 | 断开外接键盘，点任意输入框 |
| 音频听感 | 扬声器放音与麦克风录音正常 | `wpctl status` 选设备，播放/录音各一遍 |
| 自动旋转 | 转动设备时画面方向跟随 | 关闭方向锁，旋转设备 |
| GDM 登录界面 | greeter 正常显示并可登录 | 退出登录或临时关闭自动登录 |
| 挂起与恢复 | 挂起后按电源键正常恢复 | `systemctl suspend` 后唤醒 |
| 性能与续航 | 日常使用流畅，续航符合预期 | 常规使用观察 |

操作确认来自真机使用，不是自动化采集。硬件个体会有差异，遇到不一致以本机复现为准，并在 [bug.md](../bug.md) 补一条记录。

## 复测命令

```sh
ssh elish@<device-ip> 'uname -r; systemctl --failed --no-pager | tail -1'
ssh elish@<device-ip> 'systemctl is-active gdm iio-sensor-proxy bluetooth'
ssh elish@<device-ip> 'nmcli -t -f DEVICE,STATE device; bluetoothctl list'
```

设备在电池下空闲会自动挂起，远程操作前先确认它没睡眠（见 [power-charging.md](power-charging.md)）。

## 仍未覆盖

- 相机日常可用性：无自动对焦、无应用级拍照/视频通话链路
- 完整声学指标（底噪、全双工）与充电功率/温升的量化测量
- 杜比视界输出（mainline 无 DV 显示通路）
- 多机唯一性（派生逻辑保证，未做多台实机对照）
