# log2ram：有界日志 RAM 层

**结论：vendored log2ram 1.7.2 将 /var/log 放入256M tmpfs；journald 上限64M。配置/安装主机测试通过，首启挂载及持久化待设备验证。**

| 项 | 值/用途 | 真相源 |
|---|---|---|
| 版本 | 1.7.2；脚本与许可证由仓库直接携带 | configs/rootfs/etc/systemd/system/log2ram.service:3；configs/rootfs/usr/share/licenses/log2ram/LICENSE:1 |
| RAM日志 | SIZE=256M，PATH_DISK=/var/log | configs/rootfs/etc/log2ram.conf:15-17 |
| 同步 | USE_RSYNC=true，JOURNALD_AWARE=true | 同文件:16-18 |
| zram | ZL2R=false；独立 swap 由 zram-generator 管理 | 同文件:19-20 |
| journal | Storage=persistent，SystemMaxUse/RuntimeMaxUse=64M，单文件16M | configs/rootfs/etc/systemd/journald.conf.d/10-log2ram.conf:2-7 |
| tmpfiles | 建 /var/hdd.log，0755 root:root | configs/rootfs/usr/lib/tmpfiles.d/log2ram.conf:1 |
| unit | start/stop；reload=write；oneshot+RemainAfterExit | configs/rootfs/etc/systemd/system/log2ram.service:11-20 |

## 首启注意

现象：降低 SIZE 后可能 RAM disk too small。根因：启动需回灌 /var/hdd.log，磁盘副本超过256M会拒绝挂载并回落磁盘日志。修法：先检查历史日志容量，现场决定归档或 journal vacuum，不能直接删审计日志。256M 是容量上限，不是开机立即占满。

unit 提供 reload 写盘与 stop 同步；不能保证异常断电前的 RAM 日志已经落盘，也不宣称有未配置的周期 timer。

## 验收（待设备验证）

以下设备命令本轮未执行；reload 会写回磁盘，须现场确认后执行。

```sh
systemctl status log2ram --no-pager
findmnt /var/log
du -sh /var/hdd.log
journalctl --disk-usage
journalctl -b -u log2ram --no-pager
sudo systemctl reload log2ram
```

| 检查 | 期望 | 状态 |
|---|---|---|
| 首启 | unit成功、/var/log 为256M tmpfs | 待设备验证 |
| 回灌 | 磁盘副本小于容量，无 RAM disk too small | 待设备验证 |
| 持久化 | reload 后副本含测试日志，正常关机后可读 | 待设备验证 |
| journal | 稳态受64M配置约束，轮转有开销，不是逐字节硬界 | 待设备验证 |

入口见 [rebuild](rebuild.md)，缺陷只在 [bug.md](../bug.md) 更新。
