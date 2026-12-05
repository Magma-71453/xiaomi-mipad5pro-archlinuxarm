# 重建 drzee GNOME rootfs

**结论：只使用 drzee 非官方 Arch Linux aarch64 端口 core/extra/forge。bootstrap 验签与依赖解析有主机证据；不等价于完整镜像和首启验收。**

| 项 | 当前值 | 真相源/证据 |
|---|---|---|
| Server | https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64 | configs/rootfs/etc/pacman.conf:12-19 |
| bootstrap | https://arch-linux-repo.drzee.net/arch/tarballs/os/aarch64/archlinux-bootstrap-latest-aarch64.tar.zst | scripts/build-rootfs.sh:61-62 |
| 已验大小 | 144,127,187 B | 本地 build.log |
| 已验SHA256 | 3631c82e15fe7bbd3472f4e383bb19e14a88c87b40c10e968fd1c452f5f8ac10 | 同上；latest 会变，不当永久锁版 |
| 签名指纹 | 9B2C213B21883BB65CE2FB900CF25682E6BA0751 | scripts/build-rootfs.sh:64 |
| 签名策略 | Required DatabaseOptional | configs/rootfs/etc/pacman.conf:9 |
| --modules | **必须使用kernel产出的完整modules.tar.zst**，或其等价完整模块树；禁止.build/modstage | scripts/build-rootfs.sh:20-23 |
| --firmware | qcom 树或含 usr/lib/firmware 的 overlay | scripts/build-rootfs.sh:24-25 |
| --overlay | 可选额外根目录树，用于 qbootctl，不混入旧系统配置 | scripts/build-rootfs.sh:27；scripts/make-device-overlay.sh:1-25 |

不混装其他端口；数据库签名可选不表示包签名关闭。内核仅沿用 main 的 configs/kernel，见 [kernel](findings/kernel.md)。

## 已跑主机入口

仓库根目录执行；--resolve-only 已有日志，本轮重新执行 tests，均不操作设备。

```sh
bash scripts/build-rootfs.sh --resolve-only
bash tests/run.sh
```

| 检查 | 结果 | 边界 |
|---|---|---|
| bootstrap | 126个包记录，以上大小/摘要/指纹验签通过 | 不是首启 keyring 证据 |
| 依赖闭包 | SUMMARY packages=451 csize_bytes=1191704764 | 不等于已经安装/运行 |
| 直接清单 | packages.list 52包名，三仓缺失0（交接解析记录） | 不承诺未来滚动仓库不变 |
| tests | 6 step(s), 0 failed；ALL TESTS PASSED | 不覆盖设备触摸/声学 |

本轮复核已有日志的命令：

```sh
grep -E 'bootstrap package records|signature verified|SUMMARY' .build/rootfs/.state/build.log
grep SUMMARY .build/rootfs/.state/resolve.log
```

.build 是本地缓存，不入库。完整组装契约为 scripts/build-rootfs.sh --modules <dir-or-tar.zst> --firmware <dir> [--overlay <qbootctl-dir>]；尖括号是待提供的真实输入，不是本轮已执行的完整构建。模块必须与内核匹配。qbootctl overlay 用 scripts/make-device-overlay.sh --bin-dir DIR 准备。

## rootfs与initramfs模块必须分开

**rootfs的--modules必须是完整modules.tar.zst，不是.build/modstage。** 推荐输入为output/<date>/kernel/modules.tar.zst；<date>需替换为与boot内核一致的真实构建日期，这是输入契约，不是本轮已执行的构建命令。即使传入目录满足脚本结构检查，也不能证明驱动完整。

| 消费者 | 应用输入 | 不可混用的原因 |
|---|---|---|
| rootfs / build-rootfs.sh --modules | kernel构建的完整modules.tar.zst（或等价完整模块树） | 提供触屏、蓝牙、音频、传感器等日常驱动；scripts/build-rootfs.sh:20-23、827-853 |
| initramfs / build-release | .build/modstage内面板模块及依赖裁剪集 | 仅早期显示/挂载需要；scripts/build-release.sh:131-170、224 |

B-157现场反馈为GNOME可显示但触屏无反应、无hci0、音频无输出；旧rootfs仅4个面板模块而完整归档为606个。协调者报告修复后镜像有606模块，nt36523_ts/hci_uart/btqca/snd-soc-sm8250/snd-soc-wcd938x/soundwire-qcom均在，fsck [Fail]=0。该数字是2026-12-04这一内核构建的主机证据，不是未来所有内核的固定模块数量；验收应与匹配内核的完整归档比较。设备触屏/蓝牙/音频须另行授权刷写linux后复验，**仍待设备验证**；本轮文档执行者未重建镜像或操作设备。完整状态见 [bug.md](../bug.md) B-157。

## rootfs打包与.part发布门禁

**推荐以root构建；归档校验必须包含tar流完整性，不能只看zstd -t。** 当前脚本建议的调用契约是sudo env FAKEROOTKEY=1 bash scripts/build-rootfs.sh [options]（scripts/build-rootfs.sh:8-12）。[options]需替换完整--modules、匹配--firmware及实际需要的--headers/--overlay等输入；这是构建建议，不是本轮文档执行者已运行的命令。FAKEROOTKEY=1只在真实root上下文用于跳过自动fakeroot封装，不是在普通用户下获得所有权权限的办法。

| 阶段 | 发布条件 | 失败处理 |
|---|---|---|
| 打包 | bsdtar numeric-owner流经zstd先写ArchLinux-aarch64-elish-gnome-rootfs.tar.zst.part | 流水线非零则删.part并退出，不发布正式归档 |
| 压缩层 | zstd -t返回0 | 失败删.part；通过也不代表tar完整 |
| tar流 | tar --use-compress-program=unzstd -tf返回0，无异常EOF | 失败删.part并退出 |
| 条目数量 | tar列表数量与find树计数相同 | 不符报告tree/archive数量，列前12条路径差异，删.part |
| 正式发布 | 上述全部通过才将.part改成正式归档名，后续记录清单 | .part不是可交付产物，不应拿去制作f2fs或刷写 |

实现见scripts/build-rootfs.sh:1020-1054。B-158的长fakeroot会话可因inode复用返回stale stat，令bsdtar把目录当文件读取并截断流；zstd仍可封成合法帧。协调者提供的主机验证包括：截断流zstd通过但tar EOF时退出1且输出目录为空；有效tar少一文件时tree=2 archive=1并列缺失路径；真实树rc=0、tree=93306 archive=93306。这些是主机证据，设备侧仍待设备验证；完整台账见 [bug.md](../bug.md) B-158。

## 产物与限制

| 产物 | 默认位置 | 限制 |
|---|---|---|
| 归档 | output/YYYYMMDD/gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst | 不能直接 fastboot flash |
| f2fs | output/YYYYMMDD/gnome-rootfs/linux-rootfs-f2fs.img | 受 B-145 约束，刷前核对大型ELF内容 |
| 清单/哈希 | OUT_ROOT/MANIFEST.rootfs、OUT_ROOT/SHA256SUMS | OUT_ROOT 默认 output/当天日期；替换镜像后须更新 |

scripts/build-rootfs.sh:1314-1342 写清单及校验哈希。产物仅放 output/YYYYMMDD/，不跟踪二进制。sload.f2fs 非零已 fail-closed（同脚本:1133-1149），但 fsck 成功不证明文件数据无损。替代入口 scripts/make-f2fs-image-root.sh:2-10 使用 root+mkfs+loop mount+tar，**本轮未运行**；默认 SIZE=8G（8,589,934,592 B）、RESIZE_TARGET 为空，不在主机预扩（scripts/make-f2fs-image-root.sh:17-18、49-57）。首启 initramfs 在挂载 linux 前通过离线 fsck 门禁后，resize.f2fs 扩到实际分区；显式 SIZE 与 RESIZE_TARGET 同设为已核对容量，才恢复主机全容量生成。build-rootfs.sh 的 sload 路径仍默认 --size 16G，不与 root/loop 替代脚本的8G默认值混淆。重建镜像后要更新最终 MANIFEST/哈希，不能沿用旧清单。

首启 elish-pacman-keyring.service 执行 init → populate archlinux → add drzee.key → lsign 指纹，成功才写 marker，排在 NetworkManager/GDM/sshd 前（scripts/build-rootfs.sh:775-802）。**首启 keyring 待设备验证**，禁止用主机验签替代。见 [rootfs](findings/rootfs.md)、[GNOME](gnome-desktop.md)、[flash-guide](flash-guide.md)。

boot/release 只构建 boot/initramfs 并打包已有 rootfs，不代替上述 rootfs 组装。可复制的完整安装与清单刷新流程见 [INSTALL](../INSTALL.md)，具体命令仍需按实际输入执行。

## 所有权与扩容验收

包内 numeric UID/GID 与 mode 必须原样穿过 fakeroot 解包、归档和 root/loop 解包：scripts/build-rootfs.sh:465、478-479 使用 --numeric-owner --same-owner，:1020-1054 使用 bsdtar -c --numeric-owner；scripts/make-f2fs-image-root.sh:37-40 使用 tar --numeric-owner -xpf，不再 chown -R 0:0。旧拍平归档必须重新构建；xattrs/ACLs 仍跳过，文件 capabilities 不随镜像保留。B-155/B-156 的完整现象与主机验证只记录于 [bug.md](../bug.md)。

| 首启扩容主机证据（协调者提供，2026-12-04） | 结果 | 边界 |
|---|---|---|
| 8 GiB f2fs 接入报告64 GiB的 loop | 初始 block_count=2097152；真实 maybe_resize_root 输出 checking f2fs before growing from 2097152 to 16777216 blocks | 主机 loop，不是平板 |
| fsck 门禁与扩容 | fsck_rc=0 resize_rc=0；最终 block_count=16777216，68,719,476,736 B | 设备首启仍待设备验证 |

门禁实现见 configs/initramfs/init:158-211；预检失败不扩容、不挂载linux。日志由/tmp/resize.log在根可写后持久化到/var/log/resize.log。该主机实测由协调者报告，本轮文档执行者未重跑 loop 或设备操作。
