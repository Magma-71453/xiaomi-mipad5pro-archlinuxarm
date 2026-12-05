# 日志：log2ram

`/var/log` 放在 256M tmpfs，磁盘副本在 `/var/hdd.log`，journald 有 64M 上限。这样可以减少 eMMC 写入，代价是异常断电前的 RAM 日志可能丢失。

| 项 | 值 | 真相源 |
|---|---|---|
| 版本 | vendored log2ram 1.7.2（脚本与许可证随仓库携带） | `configs/rootfs/etc/systemd/system/log2ram.service` |
| RAM 日志 | SIZE=256M，PATH_DISK=/var/log | `configs/rootfs/etc/log2ram.conf` |
| 同步 | USE_RSYNC=true，JOURNALD_AWARE=true | 同上 |
| zram | ZL2R=false；独立 swap 由 zram-generator 管理 | 同上 |
| journal | Storage=persistent，SystemMaxUse/RuntimeMaxUse=64M，单文件 16M | `configs/rootfs/etc/systemd/journald.conf.d/10-log2ram.conf` |
| tmpfiles | 建 `/var/hdd.log`，0755 root:root | `configs/rootfs/usr/lib/tmpfiles.d/log2ram.conf` |
| unit | oneshot + RemainAfterExit；`reload` 写盘、`stop` 同步 | `configs/rootfs/etc/systemd/system/log2ram.service` |

## 首启注意

启动时要把 `/var/hdd.log` 回灌进 tmpfs；磁盘副本超过 256M 会拒绝挂载并回落到磁盘日志。遇到这种情况先检查历史日志容量，现场决定归档或 `journalctl --vacuum-size`，不要直接删审计日志。256M 是上限，不是开机立即占满。

unit 提供 reload/stop 的写回，但不能保证异常断电前已落盘，也没有额外的周期 timer。

## 验证

```sh
systemctl status log2ram --no-pager
findmnt /var/log                     # 期望 256M tmpfs
du -sh /var/hdd.log
journalctl --disk-usage
sudo systemctl reload log2ram        # 会把 RAM 日志写回磁盘，现场确认后执行
```

| 检查 | 期望 | 状态 |
|---|---|---|
| 首启 | unit 成功，/var/log 为 256M tmpfs | 实机通过 |
| 回灌 | 磁盘副本小于容量，无 "RAM disk too small" | 实机通过 |
| journal | 稳态受 64M 配置约束 | 配置已落仓 |

排障取舍：日志在 tmpfs 意味着重启后上一轮 journal 丢失。需要回溯崩溃时，经授权临时把日志落到持久分区，不要为此改默认配置。
