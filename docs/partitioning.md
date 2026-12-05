# 分区与镜像尺寸

**结论：按partition label寻址，不把历史/dev/sdX当固定接口；白名单不授权改分区表。**

| 对象 | 用途 | 边界/依据 |
|---|---|---|
| boot_b | _b槽内核+DTB+initramfs | scripts/flash-elish.sh:1-22 |
| linux | 独立f2fs rootfs | configs/rootfs/etc/fstab:1 |
| dtbo_b | 清除冲突overlay，仅门控erase | scripts/flash-elish.sh:116-134 |
| _a槽 | 原系统，禁止本任务写 | 不创建/移动/删除分区 |
| root/loop默认镜像 | 8 GiB；RESIZE_TARGET默认空，不在主机预扩 | scripts/make-f2fs-image-root.sh:17-18、49-57 |

initramfs按/dev/disk/by-partlabel/linux查找；无udev时扫描sysfs PARTNAME补链接（configs/initramfs/init:57-78）。先f2fs后ext4（同文件:18-23）；默认产物仍为f2fs。

## 尺寸验收（待设备验证）

现场bootloader实际partition-size:linux必须与镜像字节数核对，不能照搬样本。scripts/flash-elish.sh:357-378提供门控；scripts/make-f2fs-image-root.sh:49-57的resize/fsck含容错，不可仅凭done放行。

| 验收 | 通过条件 |
|---|---|
| 标签 | 明确是linux，不猜测盘符 |
| 容量 | 镜像不大于分区，文件系统块数匹配 |
| 数据 | 关键ELF与归档一致，不仅fsck成功 |
| 清单 | 最终哈希、字节数写MANIFEST/SHA256SUMS |

本次未操作设备。见 [flash-guide](flash-guide.md)、[flash-layout](research/flash-layout.md)。

首启initramfs离线fsck门禁通过后才扩至linux实际容量（configs/initramfs/init:158-211），设备侧待设备验证。主机全容量需显式SIZE/RESIZE_TARGET同时设置目标实测容量；不能固定假设195GiB。
