# Rootfs：drzee解析与离线组装

**结论：从验签bootstrap加依赖闭包组装，不复制旧设备桌面。126条bootstrap记录与451包解析已验证，GNOME镜像实机未验。**

| 阶段 | 行为 | 真相源 |
|---|---|---|
| 信任 | bootstrap/签名/公钥，校验指纹与签名 | scripts/build-rootfs.sh:168-198 |
| 数据库/闭包 | core/extra/forge，52直接包，451待装包 | configs/rootfs/packages.list:1-52；scripts/build-rootfs.sh:202-291 |
| 组装 | 解bootstrap、依赖，记录包数据库 | scripts/build-rootfs.sh:454-488 |
| 定制 | overlay、用户、systemd、模块/固件、缓存；保留包内所有权与mode | scripts/build-rootfs.sh:941-958 |
| 缓存 | 动态链接与dconf | scripts/build-rootfs.sh:506-510、916-917 |
| 首启 | elish-pacman-keyring.service | scripts/build-rootfs.sh:771-798 |
| 产物 | tar→归档清单→f2fs临时文件→验证后发布→完整清单/哈希 | scripts/build-rootfs.sh:1294-1308 |

--resolve-only在解析后返回（scripts/build-rootfs.sh:1275-1278），不覆盖包脚本、GDM、udev、声学。主机复核命令已执行：

```sh
grep -E 'bootstrap package records|signature verified|SUMMARY' .build/rootfs/.state/build.log
grep SUMMARY .build/rootfs/.state/resolve.log
bash tests/run.sh
```

结果：bootstrap 144127187B，SHA256 3631c82e15fe7bbd3472f4e383bb19e14a88c87b40c10e968fd1c452f5f8ac10；126条记录；SUMMARY packages=451 csize_bytes=1191704764；tests 6步通过。缓存不是发布输入承诺。

## 首启keyring（待设备验证）

以下设备命令本轮未执行：

```sh
systemctl status elish-pacman-keyring --no-pager
journalctl -b -u elish-pacman-keyring --no-pager
sudo test -f /etc/pacman.d/gnupg/.elish-initialized
sudo pacman-key --finger 9B2C213B21883BB65CE2FB900CF25682E6BA0751
```

须见unit成功、marker与指纹正确；首次耗时/失败恢复待设备验证。不得关闭签名绕过故障。B-145要求按内容验大型ELF，sload非零终止不代表所有输出都可信。完整契约见 [rebuild](../rebuild.md)，仓库/设备漂移见 [bug.md](../../bug.md) B-059。

## 包内所有权与首启扩容

归档/镜像不再把所有包拍平成root:root。bootstrap和软件包在fakeroot内按numeric owner解包（scripts/build-rootfs.sh:461、478-479），归档保留numeric UID/GID（同脚本:964-970）；root/loop路径直接tar --numeric-owner -xpf（scripts/make-f2fs-image-root.sh:37-40），删除递归chown及特殊位补偿。B-155影响DBus特权激活及按需启动的iio-sensor-proxy，B-156是已删除补偿中双特殊位表达式错误，唯一状态见 [bug.md](../../bug.md)。旧0/0归档需重建；xattrs/ACLs仍未保留，文件capabilities不随镜像保留。

| root/loop镜像策略 | 当前值/证据 |
|---|---|
| 默认 | SIZE=8G（8589934592 B），RESIZE_TARGET为空；主机不预扩 |
| 首启 | initramfs在挂载前通过离线fsck门禁，resize.f2fs扩至linux实际容量；失败不挂载 |
| 显式主机全容量 | SIZE与RESIZE_TARGET同时设置已核对目标容量 |
| 主机loop实测（协调者提供，2026-12-04） | 8 GiB block_count=2097152置于64 GiB loop；checking f2fs before growing from 2097152 to 16777216 blocks；fsck_rc=0 resize_rc=0；最终16777216块=68719476736 B |
| 设备侧 | 首启扩容、DBus特权激活和旋转仍待设备验证 |

对应实现：scripts/make-f2fs-image-root.sh:17-18、49-57；configs/initramfs/init:158-211。上述loop结果不是设备实测，本轮文档执行者未重跑。build-rootfs的sload路径默认仍16G，与root/loop默认8G分别说明。
