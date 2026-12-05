# USB gadget（救援入口）

保留一个最小的 USB 网络入口，用于桌面起不来时的救援。没有自动启停的服务，也没有常驻调试 unit。

| 对象 | 状态 | 真相源 |
|---|---|---|
| ECM helper | ConfigFS + ECM，绑定首个 UDC，拉起 usb0 | `configs/rootfs/usr/local/bin/usb-net-up.sh` |
| usb0 配置 | 保留 `.network` 文件 | `configs/rootfs/etc/systemd/network/10-usb0.network` |
| 网络栈 | 默认 NetworkManager；构建器移除 networkd 的默认启用链接并 mask | `scripts/build-rootfs.sh`（apply_systemd） |

脚本内部有调试网段，不是当前真实连接信息，不在文档复制。`.network` 文件存在不等于 networkd 在运行。脚本多处容错，退出 0 不证明 UDC 已绑定或主机已枚举。

## 验证

```sh
ls /sys/class/udc/
cat /sys/kernel/config/usb_gadget/g1/UDC
ip link show usb0
systemctl is-active NetworkManager systemd-networkd
```

| 判据 | 说明 |
|---|---|
| UDC 非空 | 主机确实枚举出 ECM 网卡 |
| usb0 地址/路由 | 与现场规划一致、不冲突 |
| 拔线后 | 手动确认 UDC 与路由状态，不假定自动清理 |

启用 helper 前现场确认，不要盲改唯一的远程链路。见 [network-mac.md](network-mac.md)、[flash-guide.md](flash-guide.md)。
