# 电源与充电

双电量计、bq2597x 电荷泵与挂起策略。挂起/恢复已在实机确认；充电速率与温升没有量化测量。

| 现象 | 根因 | 处置 | 真相源 |
|---|---|---|---|
| 功率显示少一半（B-121） | 只读 `bq27z561-0`，漏了 `-1` | 枚举所有 `type=Battery`，分别读电流/电压后求和 | `configs/rootfs/usr/local/bin/elish-fastcharge` |
| PM8150B 电流偏小 | 只含线性支路，不含电荷泵 | 不把该值当整机输入功率 | 同上 |
| 9V 未启用泵 | 2:1 泵需要 VBUS ≈ 2×VBAT | `elish-fastcharge.service` 控制 | `configs/rootfs/etc/systemd/system/elish-fastcharge.service` |
| trim 阻塞重启 | 历史 fstrim D 状态 | rootfs mask `fstrim.timer` | `scripts/build-rootfs.sh` |
| 电源键误关机（B-097） | 单个 evdev 节点被 grab，挡不住其它电源键来源 | 保留 logind `HandlePowerKey` 策略 | `configs/rootfs/etc/systemd/logind.conf.d/10-power-key.conf` |

| 参数 | 值 |
|---|---|
| 寄存器入口 | `/sys/bus/i2c/devices/15-0065/registers` |
| VBUS | ≥ 8,000,000 µV（对应 9V PDO） |
| VBAT | 3,400,000–4,350,000 µV |
| 温度上限 | 420（42.0 °C） |
| 轮询 / 退出 | 10 秒；退出时关泵 |
| 过流保护 | 5 A |

脚本判断取自单包，不等于双包完整热安全保证。不要按文档直接写寄存器；`current_max` 是线性支路 ICL，不是"解锁泵"的接口。B-097 是电源键防护事故，不是 suspend 的编号。

## 验证

```sh
ls /sys/class/power_supply/
grep -H . /sys/class/power_supply/*/type
cat /sys/class/power_supply/bq27z561-0/uevent
cat /sys/class/power_supply/bq27z561-1/uevent
systemctl status elish-fastcharge upower --no-pager
systemctl is-enabled fstrim.timer     # 期望 masked
```

电压/电流通常是 µV/µA，换算成 V×A 后按符号求双包总和。

| 验收 | 判据 | 状态 |
|---|---|---|
| 双包显示 | GNOME/UPower 不丢一包 | 求和逻辑落仓，未单独核对显示 |
| 挂起恢复 | 电源键唤醒，会话可用 | 实机通过 |
| 充电 | PD 合约、双包电流、温升联合观察；拔线后泵停 | 未量化 |
| timer | fstrim.timer 为 masked | 实机通过 |

挂起前准备好现场恢复路径；不要远程注入 KEY_POWER。
