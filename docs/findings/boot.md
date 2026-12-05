# Boot：面板、initramfs与故障分层

**结论：有背光无桌面不一定是GPU故障；先验boot、rootfs内容与PID 1，再验GDM。本分支启动待设备验证。**

| 层次 | 处置 | 真相源 |
|---|---|---|
| DTB | 默认boot.img为CSOT；BOE用boot-boe-alt.img，先确认面板 | scripts/build-release.sh:311-312 |
| overlay | 遗留dtbo_b可致黑屏，仅门控erase | scripts/flash-elish.sh:9-22 |
| initramfs | devtmpfs+PARTNAME定位linux | configs/initramfs/init:57-78 |
| 模块 | 面板与依赖装入initramfs，解压模块并改modules.dep | scripts/build-initramfs.sh:87-117 |
| rootfs | f2fs优先，ext4回退 | configs/initramfs/init:18-23 |
| 数据 | B-145大文件大小相同也可能损坏 | scripts/build-rootfs.sh:1054-1070 |
| 桌面 | GDM/display-manager，graphical.target | scripts/build-rootfs.sh:811-814 |

已执行bash tests/run.sh：6步通过，boot image v0与mock mount不验证真实面板/USB/GNOME。

## 设备诊断（待设备验证）

以下命令本轮未在设备执行：

```sh
uname -a
systemctl status gdm --no-pager
journalctl -b -p err --no-pager
journalctl -b -u gdm --no-pager
```

| 现象 | 优先检查 |
|---|---|
| 无kernel输出 | DTB、dtbo_b、boot镜像、面板依赖 |
| root挂载失败 | 标签、容量、superblock；不碰非白名单分区 |
| PID 1退出 | 动态库与正确归档一致性，B-145/B-148历史教训 |
| 系统可达无桌面 | GDM、Wayland、GPU固件，不恢复旧会话 |

不以远程强制重启/挂起为诊断第一步。见 [flash-guide](../flash-guide.md)、[GNOME](../gnome-desktop.md)。
