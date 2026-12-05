# Boot：面板、initramfs 与故障分层

有背光无桌面不一定是 GPU 故障。按 boot → rootfs 内容 → PID 1 → GDM 的顺序分层排查。

| 层 | 处置 | 真相源 |
|---|---|---|
| DTB | 默认 `boot.img` 为 CSOT；BOE 用 `boot-boe-alt.img`，先确认面板 | `scripts/build-release.sh` |
| overlay | 遗留 dtbo_b 可致黑屏，仅门控 erase | `scripts/flash-elish.sh` |
| initramfs | devtmpfs + PARTNAME 定位 linux | `configs/initramfs/init` |
| 模块 | 面板模块及依赖装入 initramfs，解压后重写 modules.dep | `scripts/build-initramfs.sh` |
| rootfs | f2fs 优先，ext4 回退 | `configs/initramfs/init` |
| 数据 | 文件大小相同也可能损坏（B-145） | `scripts/build-rootfs.sh` |
| 桌面 | GDM + graphical.target | `scripts/build-rootfs.sh` |

initramfs 里的 GPU 固件（`a650_gmu.bin`、`a650_sqe.fw`、`a650_zap.mbn`）缺失时 `request_firmware` 返回 -2，DRM 起不来（bug.md B-058）。GPU 小树只给 initramfs，完整设备固件给 rootfs，不混用。

## 设备诊断

```sh
uname -a
systemctl status gdm --no-pager
journalctl -b -p err --no-pager
journalctl -b -u gdm --no-pager
```

| 现象 | 优先检查 |
|---|---|
| 无 kernel 输出 | DTB、dtbo_b、boot 镜像、面板依赖 |
| root 挂载失败 | 标签、容量、superblock；不碰非白名单分区 |
| PID 1 退出 | 动态库与归档一致性（B-145 / B-148 的历史教训） |
| 系统可达但无桌面 | GDM、Wayland、GPU 固件；不恢复旧会话 |

不要以远程强制重启或挂起作为诊断第一步。见 [flash-guide](../flash-guide.md)、[gnome-desktop](../gnome-desktop.md)。
