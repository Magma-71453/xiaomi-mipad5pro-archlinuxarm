# 分区与镜像

按 partition label 寻址，不把 `/dev/sdX` 或历史盘符当固定接口。白名单不授权改分区表。

| 对象 | 用途 | 说明 |
|---|---|---|
| boot_b | `_b` 槽内核 + DTB + initramfs | 只写这里，`boot_a` 不动 |
| linux | 独立 f2fs rootfs | initramfs 按 `/dev/disk/by-partlabel/linux` 查找；无 udev 时扫 sysfs PARTNAME |
| dtbo_b | 清除 Android 遗留 overlay | 仅门控 erase，禁止 flash |
| `_a` 槽 | 原系统（Android） | 不写不擦，不创建/移动/删除分区 |

槽位约定：0 = a = Android，1 = b = Linux。切槽与重启不由刷写脚本执行。

## rootfs 镜像尺寸

| 项 | 默认 | 说明 |
|---|---|---|
| root/loop 镜像 | 8 GiB（8,589,934,592 B） | `scripts/make-f2fs-image-root.sh` 默认；`RESIZE_TARGET` 为空，主机不预扩 |
| build-rootfs 的 sload 路径 | 16G | 与 root/loop 的 8 GiB 默认值不是一回事 |
| 首启 | 扩到 linux 实际分区末尾 | initramfs 挂载前离线 fsck 通过才 `resize.f2fs -f -F` |
| 显式全容量 | SIZE 与 RESIZE_TARGET 同设为已核对容量 | 交互读取，不固定 195 GiB |

f2fs 使用 4096 字节块，镜像参数与目标分区一致。

## 尺寸验收

现场 `fastboot getvar partition-size:linux` 必须与镜像字节数核对，不能照搬样本值。

| 验收 | 通过条件 |
|---|---|
| 标签 | 确认是 `linux`，不猜盘符 |
| 容量 | 镜像 ≤ 分区；文件系统块数与分区匹配 |
| 数据 | 关键 ELF 与归档/构建树一致，fsck 通过只是必要条件 |
| 清单 | 最终哈希与字节数写入 MANIFEST / SHA256SUMS |

首启扩容日志：`/tmp/resize.log`，成功后为 `/var/log/resize.log`。fsck 失败 fail-closed、不挂载 linux，回 fastboot 切 Android。

白名单与刷写顺序见 [flash-guide.md](flash-guide.md)；历史布局调查不扩大白名单。
