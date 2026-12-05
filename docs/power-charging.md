# 电源与充电：双电池及电荷泵

**结论：双电量计功率必须求和；保留 elish-fastcharge 的 bq2597x 电荷泵控制。本分支的充电速率、温升与 suspend/resume 行为仍未验收；已确认的是设备能从电池正常启动到桌面。静态启用链接 configs/rootfs/etc/systemd/system/multi-user.target.wants/elish-fastcharge.service 已保留；不只看 apply_systemd 显式列表判断默认是否启用。**

| 现象 | 根因 | 当前处置 | 依据 |
|---|---|---|---|
| B-121 功率少一半 | 只读bq27z561-0，漏-1 | 枚举所有type=Battery，分别读电流/电压后求和 | 历史硬件结论；configs/rootfs/usr/local/bin/elish-fastcharge:12-14 |
| PM8150B电流小 | current_now只含线性支路，不含泵 | 不把该值当整机输入功率 | 同脚本:4-8 |
| 9V下泵未启用 | 2:1泵需VBUS约两倍VBAT | elish-fastcharge.service控制 | configs/rootfs/etc/systemd/system/elish-fastcharge.service:1 |
| trim阻塞重启 | 历史fstrim D状态 | rootfs mask fstrim.timer | scripts/build-rootfs.sh:815 |

| 保护/参数 | 值 | 真相源 |
|---|---|---|
| 寄存器入口 | /sys/bus/i2c/devices/15-0065/registers | configs/rootfs/usr/local/bin/elish-fastcharge:12 |
| VBUS | ≥8,000,000µV，对应9V PDO | 同文件:49 |
| VBAT | 3,400,000–4,350,000µV | 同文件:50-51 |
| 温度 | ≤420，即42.0°C | 同文件:52 |
| 周期/退出 | 10秒；退出时关泵 | 同文件:35-36、60 |
| 过流保护 | 5A | 同文件:21-22 |

脚本判断取自单包，**不等于双包完整热安全保证**。不要按文档直接写寄存器；current_max是线性支路ICL，不是“解锁泵”的接口。历史功率不当成本分支实测。

## 验收（待设备验证）

以下设备只读命令本轮未执行。电压/电流通常为µV/µA，换算为V×A后按符号求双包总和。

```sh
ls /sys/class/power_supply/
grep -H . /sys/class/power_supply/*/type
cat /sys/class/power_supply/bq27z561-0/uevent
cat /sys/class/power_supply/bq27z561-1/uevent
systemctl status elish-fastcharge --no-pager
journalctl -b -u elish-fastcharge --no-pager
systemctl is-enabled fstrim.timer
```

| 验收 | 判据 | 状态 |
|---|---|---|
| 双包 | UPower/GNOME显示不丢一包 | 待设备验证 |
| 充电 | PD合约、双包电流、温升联合观察；拔线后泵停 | 待设备验证 |
| timer | fstrim.timer为masked | 待设备验证 |
| 挂起恢复 | 有现场恢复能力后单独验收，关屏不代替suspend | 待设备验证 |

B-097原义是电源键防护事故，不是suspend已修编号。configs/rootfs/etc/systemd/logind.conf.d/10-power-key.conf:1-3 的实际行为需现场核对，不远程注入KEY_POWER。唯一台账见 [bug.md](../bug.md)。
