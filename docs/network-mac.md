# Wi-Fi 与蓝牙地址

两块网卡上电时都没有可用地址：ath11k 报全零 MAC，BT 无有效 BD_ADDR（内核因而不发布 mgmt index）。修法是启动时按设备身份派生地址，而不是写死一个公共值。

| 层次 | 现象 | 修法 | 真相源 |
|---|---|---|---|
| Wi-Fi 初始化（B-033） | 全零 MAC，接口拉不起来 | `wlp-mac.service` 在 NM 前写派生地址；冷启动窗口 60s，另有 `wlp-mac.timer` 幂等重试 | `configs/rootfs/usr/local/bin/elish-wlan-mac` |
| Wi-Fi 连接（B-163） | 同一设备地址会变，MAC 绑定 DHCP 失效 | `cloned-mac-address=permanent`：用接口自身地址（即序列号派生值） | `configs/rootfs/etc/NetworkManager/conf.d/10-mac-random.conf` |
| Wi-Fi 扫描 | 空闲时泄露已分配地址 | `scan-rand-mac-address=yes`（只影响扫描，不进关联链路） | 同上 |
| 蓝牙（B-047） | `bluetoothctl` 无 controller | 每次 probe 前 `rfkill unblock bluetooth` 并写派生 BD_ADDR | `configs/rootfs/usr/local/bin/elish-bt-mac` |
| 蓝牙重连（B-050） | 部分 trusted 外设不主动连 | root unit 有界重试（默认 6 轮 / 5 秒） | `configs/rootfs/usr/local/bin/elish-bt-autoconnect` |
| 唯一性（B-051） | 固定地址分发撞号 | bootloader serial → SoC serial → machine-id；bt/wlan 分域，本地管理单播地址 | `configs/rootfs/usr/local/bin/elish-mac-address` |

历史做法 `stable-ssid` 已弃用：它把 SSID 与每次装机重新生成的 `secret_key` 一起哈希，导致同机重刷地址变、换网络也变，而且只覆盖 `elish-wifi-setup` 创建的连接，GNOME 网络菜单新建的连接根本不受控。

派生地址只解决初始化；激活连接后 NM 仍可更换地址，profile 里的显式 MAC 设置优先级更高。machine-id 回退要求每台设备独立初始化，不能克隆已初始化状态。禁止手写公共固定 BD_ADDR。

## 验证

```sh
systemctl status wlp-mac elish-bt-mac elish-bt-autoconnect --no-pager
/usr/local/bin/elish-mac-address wlan
/usr/local/bin/elish-mac-address bt
ip link show wlp1s0
bluetoothctl list
btmgmt info
NetworkManager --print-config
```

| 检查 | 判据 | 状态 |
|---|---|---|
| Wi-Fi 冷启动 | 非全零，NM 可用，无需人工改地址 | 实机通过 |
| 重启/重连 | 链路地址保持不变 | 实机通过（B-163 修复后） |
| 不同 SSID | 地址不变（permanent 的预期） | 逻辑保证，未逐网络对照 |
| 扫描 | 配置生效 | 配置已落仓 |
| BT | index 发布、派生地址稳定、外设可连 | 实机通过 |

采集到的真实 SSID、对端地址、凭据不得入库。不要在唯一的无线远程通道上切 radio，先准备独立救援通道。
