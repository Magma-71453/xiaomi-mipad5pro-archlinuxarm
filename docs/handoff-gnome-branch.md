# archlinux-gnome交接

**结论：重写GNOME rootfs与构建，仅保留main的configs/kernel硬件基线。主机解析/测试有证据；无DEV_HOST，所有实机结论仍待设备验证。**

| 决策 | 当前值 | 入口 |
|---|---|---|
| 目标 | Xiaomi Mi Pad 5 Pro / xiaomi-elish / SM8250（骁龙870），aarch64+GNOME51.2 | [versions](research/versions.md) |
| 包源 | drzee非官方端口，仅core/extra/forge | configs/rootfs/etc/pacman.conf:12-19 |
| 内核 | main config+0001/0002+fragments | [kernel](findings/kernel.md) |
| 桌面 | GDM Wayland，自动登录elish，dconf OSK | [GNOME](gnome-desktop.md) |
| 网络 | stable-ssid+扫描随机，Wi-Fi全零/BT派生兜底 | [network-mac](network-mac.md) |
| 日志 | vendored1.7.2，256M/64M | [log2ram](log2ram.md) |
| 台账 | bug.md唯一，旧编号不复用 | [bug.md](../bug.md) |

## 提交顺序

| 顺序 | commit | 内容 |
|---|---|---|
| 1 | 608c2f6 | audio：8amp增益、Mic S16LE |
| 2 | 0ad53ec | net：stable-ssid、全零兜底 |
| 3 | c0970ba | rootfs：GNOME51、GDM自动登录 |
| 4 | 7435bfa | log2ram：vendored1.7.2、256M/64M |
| 5 | d0ac056 | build：drzee、新rootfs管线 |

以上为GNOME迁移初始提交顺序，已核对；后续所有权/小镜像修复见下文。本轮文档执行者不commit、不改代码配置。

| 入口/产物 | 契约 |
|---|---|
| 组装 | scripts/build-rootfs.sh --modules <dir-or-tar.zst> --firmware <dir> [--overlay <qbootctl-dir>] |
| 仅解析 | bash scripts/build-rootfs.sh --resolve-only：bootstrap126条+451包 |
| 测试 | bash tests/run.sh：本轮重跑6步0失败 |
| 归档 | output/YYYYMMDD/gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst |
| 镜像/清单 | 同目录linux-rootfs-f2fs.img；OUT_ROOT/MANIFEST.rootfs和SHA256SUMS |
| 刷写 | boot_b/linux；dtbo_b仅门控erase，本轮不执行 |

输入准备与B-145见 [rebuild](rebuild.md)，白名单见 [flash-guide](flash-guide.md)。产物只放output/YYYYMMDD/、不入库，不记录真实IP/SSID/口令。

| 下一轮验收 | 状态/判据 |
|---|---|
| GDM | 待设备验证：Wayland自动进入elish，无循环 |
| OSK | 待设备验证：触摸聚焦、按键输入、焦点切换 |
| 旋转 | 待设备验证：画面/触摸方向一致，无SDSP自启动承诺 |
| MAC/BT | 待设备验证：同SSID稳定、异SSID不同、BT index/重连 |
| keyring | 待设备验证：unit成功、marker、指纹 |
| 音频 | 待设备验证：左右声道、音量、底噪、全双工、重启 |
| 电源/日志 | 待设备验证：双电池/温升、log2ram回灌/持久化；suspend从未验证 |

不能把规则存在、构建成功或main历史写成GNOME实机通过；设备恢复后回填bug.md证据。

## 所有权修复与小镜像交接

| 后续提交/策略 | 当前结论 |
|---|---|
| 7c52140 | 修复特殊位补偿表达式与核对（B-156）；补偿随后删除 |
| d09a20b | 保留包内numeric所有权/mode，删除拍平与补偿（B-155）；root/loop默认SIZE=8G，RESIZE_TARGET为空 |
| 0e24348 | 记录小镜像与首启扩容流程 |
| 主机全容量 | 仅显式SIZE+RESIZE_TARGET同设为核对容量时启用，不默认195GiB |
| 首启 | initramfs挂载前离线fsck门禁通过才扩至linux实际容量；设备待验 |

协调者提供的2026-12-04主机loop证据：8 GiB f2fs（block_count=2097152）接入报告64 GiB的loop；真实maybe_resize_root输出 checking f2fs before growing from 2097152 to 16777216 blocks → fsck_rc=0 resize_rc=0；最终block_count=16777216，即68719476736 B。这是主机验证，**不是设备验收**，本轮文档执行者未重跑loop。

所有权主机采样与限制见 [bug.md](../bug.md) B-155/B-156；旧拍平归档必须重建，xattrs/ACLs/capabilities仍不保留。首启 DBus 与 iio-sensor-proxy 已在实机上确认（服务 active、3 个 iio 设备），旋转行为仍未验收；见 [device-verification.md](device-verification.md)。来源为scripts/build-rootfs.sh:461、478-479、964-970；scripts/make-f2fs-image-root.sh:17-18、37-40、49-57；configs/initramfs/init:158-211。
