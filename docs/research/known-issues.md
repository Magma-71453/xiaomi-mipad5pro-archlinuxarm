# 已知限制索引

**结论：不是第二份台账；所有编号与状态只在 [bug.md](../../bug.md) 更新。**

| 主题 | 边界 | 验收入口 |
|---|---|---|
| GDM/OSK | 配置落仓，真实登录触摸待设备验证 | [GNOME](../gnome-desktop.md) |
| 旋转 | mount-matrix存在，无SDSP自启动承诺，待设备验证 | [GNOME](../gnome-desktop.md) |
| Wi-Fi/BT | stable-ssid和派生兜底，实际行为待设备验证 | [network-mac](../network-mac.md) |
| 音频 | 硬件修复保留，声学待设备验证 | [audio](../audio.md) |
| 电源 | 双包求和，suspend/resume从未验证 | [power-charging](../power-charging.md) |
| rootfs/keyring | fsck不证明数据；首启keyring待设备验证 | [rebuild](../rebuild.md) |
| 日志 | 回灌/持久化待设备验证 | [log2ram](../log2ram.md) |

当前无DEV_HOST，不做设备操作；main历史结果不升级为GNOME验收。交接见 [handoff](../handoff-gnome-branch.md)。
