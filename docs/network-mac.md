# 网络地址：每 SSID 随机与全零兜底

**结论：Wi-Fi 联网采用 NetworkManager stable-ssid，扫描随机化独立开启；驱动全零 MAC 和 BT 无效 BD_ADDR 以本机派生地址兜底。实际行为待设备验证。**

| 层次 | 现象/根因 | 当前修法 | 真相源 |
|---|---|---|---|
| Wi-Fi 驱动/B-033 | ath11k 上报全零，接口不能拉起 | wlp-mac.service 提供合法初始地址 | configs/rootfs/usr/local/bin/elish-wlan-mac:18-37 |
| Wi-Fi 连接 | 避免对所有 AP 暴露同地址 | [connection] wifi.cloned-mac-address=stable-ssid | configs/rootfs/etc/NetworkManager/conf.d/10-mac-random.conf:1-2 |
| 扫描 | 扫描与连接地址策略不同 | [device] wifi.scan-rand-mac-address=yes | 同文件:4-5 |
| BT/B-047 | 无效 BD_ADDR 导致内核不发布 mgmt index | 每次 probe 后写本机派生 BD_ADDR | configs/rootfs/usr/local/bin/elish-bt-mac:1-30 |
| B-051 唯一性 | 固定地址导致分发撞号 | bootloader serial → SoC serial → machine-id；bt/wlan 分域，首字节02 | configs/rootfs/usr/local/bin/elish-mac-address:24-55 |
| BT/B-050 | 部分 trusted 外设不主动连接 | root unit 有界重试，默认6轮、间隔5秒 | configs/rootfs/usr/local/bin/elish-bt-autoconnect:20-42 |

派生 WLAN 只解决初始化；激活连接后 NM 可更换地址。stable-ssid 不承诺跨重装不变，本地秘密与 profile 显式设置会影响结果；BT 不按 SSID 随机。machine-id 回退要求每台设备独立初始化，不能克隆已初始化状态。禁止手写一个公共固定 BD_ADDR。

## 验收（待设备验证）

以下设备命令本轮未执行；采集到的真实 SSID、对端地址、凭据不得发布。

```sh
systemctl status wlp-mac elish-bt-mac elish-bt-autoconnect --no-pager
journalctl -b -u wlp-mac -u elish-bt-mac -u elish-bt-autoconnect --no-pager
/usr/local/bin/elish-mac-address wlan
/usr/local/bin/elish-mac-address bt
ip link show wlp1s0
bluetoothctl list
btmgmt info
NetworkManager --print-config
```

| 检查 | 通过判据 | 状态 |
|---|---|---|
| Wi-Fi 冷启动 | 非全零，NM 可用，不需人工改地址 | 待设备验证 |
| 同 SSID 重连/重启 | 实际连接地址稳定；本地比较不入库 | 待设备验证 |
| 不同 SSID | 地址不同且为本地管理单播 | 待设备验证 |
| 扫描 | 配置生效，空口扫描地址另行观察 | 待设备验证 |
| BT 重启/外设唤醒 | index 发布、派生地址稳定、配对与重连可用 | 待设备验证 |

休眠外设/配对广播窗口不保证可连接。不得在唯一无线远程通道上切 radio；先准备独立救援通道。缺陷只维护于 [bug.md](../bug.md)。
