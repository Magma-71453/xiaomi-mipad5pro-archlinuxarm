# Rootfs：验签解析与离线组装

从验签 bootstrap 加依赖闭包组装，不复制任何旧设备桌面。

| 阶段 | 行为 | 真相源 |
|---|---|---|
| 信任 | bootstrap 下载、公钥与签名校验（含指纹） | `scripts/build-rootfs.sh` |
| 数据库/闭包 | core/extra/forge；`packages.list` 直接包交给 resolver | `configs/rootfs/packages.list` |
| 组装 | 解 bootstrap 与依赖，记录 pacman 数据库 | 同上脚本 |
| 定制 | overlay、用户、systemd、dconf、模块/固件、本地补丁包 | `configs/rootfs/` |
| 首启 | `elish-pacman-keyring.service` | 同上脚本 |
| 产物 | 归档 → `.part` 门禁 → f2fs → 清单与哈希 | 同上脚本 |

`--resolve-only` 在解析完成后返回，覆盖不到包脚本、GDM、udev 与声学。

主机复核：

```sh
grep -E 'bootstrap package records|signature verified|SUMMARY' .build/rootfs/.state/build.log
grep SUMMARY .build/rootfs/.state/resolve.log
bash tests/run.sh
```

历史记录：bootstrap 144,127,187 B，SHA256 `3631c82e…f8ac10`（latest 会变）；bootstrap 126 条包记录，待装 451 包，直接 52 包缺失 0。源更新后必须重跑，不能拿历史数字当本次结果。

## 首启 keyring

```sh
systemctl status elish-pacman-keyring --no-pager
journalctl -b -u elish-pacman-keyring --no-pager
sudo test -f /etc/pacman.d/gnupg/.elish-initialized
sudo pacman-key --finger 9B2C213B21883BB65CE2FB900CF25682E6BA0751
```

须见 unit 成功、marker 与指纹正确。oneshot 成功后 unit 可以 inactive。不得关闭签名绕过故障。完整契约见 [rebuild](../rebuild.md)，仓库/设备漂移见 bug.md B-059。

## 所有权与扩容

归档与镜像保留包内 numeric UID/GID 与 mode，不再拍平为 root:root（B-155 / B-156）。旧 0:0 归档必须重建；xattrs/ACLs 与文件 capabilities 仍不保留。

| 项 | 当前值 |
|---|---|
| 默认小镜像 | SIZE=8G（8,589,934,592 B），RESIZE_TARGET 为空 |
| 首启 | 挂载前离线 fsck 通过 → `resize.f2fs -f -F` 扩到 linux 实际容量；失败不挂载 |
| 显式全容量 | SIZE 与 RESIZE_TARGET 同设为已核对容量 |

主机 loop 验证（2026-12-04）：8 GiB 镜像（block_count=2097152）接入 64 GiB loop，`checking f2fs before growing from 2097152 to 16777216 blocks`，fsck_rc=0、resize_rc=0，最终 16777216 块（68,719,476,736 B）。这是主机证据；设备镜像已启动，首启扩容日志未单独采集。
