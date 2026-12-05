# USB gadget：受限救援入口

**结论：只保留USB ECM脚本与网络配置，不沿用已不存在的自动停用unit教程；实际USB连接待设备验证。**

| 对象 | 当前状态 | 真相源 |
|---|---|---|
| ECM helper | ConfigFS、ECM、首个UDC绑定、拉起usb0 | configs/rootfs/usr/local/bin/usb-net-up.sh:5-25 |
| usb0配置 | 保留.network文件 | configs/rootfs/etc/systemd/network/10-usb0.network:1 |
| 网络管理 | 默认NetworkManager，移除networkd默认启用链接 | scripts/build-rootfs.sh:806-819 |
| 自动服务 | 不宣称存在gadget-off/debug unit自动启动 | 只按现有入口说明 |

脚本内调试网段不是当前真实连接信息，不在文档复制；.network存在不等于networkd运行。脚本多处容错，exit0不证明UDC绑定或主机枚举。

## 验收（待设备验证）

以下设备只读命令本次未执行；启用helper需现场另行确认，不盲改唯一远程链路。

```sh
ls /sys/class/udc/
cat /sys/kernel/config/usb_gadget/g1/UDC
ip link show usb0
systemctl is-active NetworkManager systemd-networkd
```

| 判据 | 状态 |
|---|---|
| UDC非空，主机确实枚举ECM | 待设备验证 |
| usb0地址/路由匹配现场规划、不冲突 | 待设备验证 |
| 拔线后确认UDC/地址/路由，不假定自动清理 | 待设备验证 |

见 [network-mac](network-mac.md)、[flash-guide](flash-guide.md)。
