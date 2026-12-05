# 重建 rootfs

rootfs 从 drzee 非官方 Arch Linux aarch64 端口（core/extra/forge）的验签 bootstrap 加依赖闭包离线组装，不复制任何现成设备桌面。

| 项 | 值 |
|---|---|
| 包源 | `https://arch-linux-repo.drzee.net/arch/$repo/os/aarch64` |
| bootstrap | `…/arch/tarballs/os/aarch64/archlinux-bootstrap-latest-aarch64.tar.zst`（latest 滚动，不锁哈希） |
| 签名指纹 | `9B2C213B21883BB65CE2FB900CF25682E6BA0751` |
| 签名策略 | Required DatabaseOptional（数据库签名可选不等于包签名关闭） |
| 直接包清单 | `configs/rootfs/packages.list`，依赖交给 resolver |

不混装 Arch Linux ARM 官方源，也不混其它端口。

## 流程

```sh
bash scripts/build-rootfs.sh --resolve-only     # 只验签与解析
bash scripts/build-rootfs.sh --help
bash tests/run.sh

# 完整组装
OUT_DIR="$PWD/output/$DATE/gnome-rootfs" OUT_ROOT="$PWD/output/$DATE" \
  sudo env FAKEROOTKEY=1 bash scripts/build-rootfs.sh \
  --modules "output/$DATE/kernel/modules.tar.zst" \
  --firmware .build/firmware/elish-rootfs
```

阶段：解 bootstrap → 装依赖闭包 → 覆盖 `configs/rootfs` overlay → 生成用户/systemd/dconf/keyring → 装模块、固件、hexagonfs、hexagonrpcd → 装本地补丁包 → 打包归档与 f2fs。

## 模块必须分开

| 消费者 | 输入 | 为什么 |
|---|---|---|
| rootfs | kernel 产出的完整 `modules.tar.zst`（或等价模块树） | 触屏、蓝牙、音频、传感器驱动都在这里 |
| initramfs | `.build/modstage` 面板模块裁剪集 | 只覆盖早期显示与挂载 |

错用裁剪集会让触屏、蓝牙、音频全缺（bug.md B-157）。传入目录通过结构检查也不证明驱动完整。

## 归档发布门禁

`sload.f2fs` 有写坏大文件的历史，长 fakeroot 会话也可能因 inode 复用返回过期 stat，把目录当文件读取并截断 tar 流——`zstd -t` 仍会通过。所以打包先写 `.part`，全部检查通过才改名：

1. 打包流水线非零 → 删 `.part` 退出
2. `zstd -t` 返回 0
3. `tar -tf` 返回 0，无异常 EOF
4. tar 条目数与 `find` 树计数一致（不符列出差异路径）

`.part` 不是可交付产物，不能拿去制作 f2fs 或刷写。上述门禁的记录见 bug.md B-158。

## 所有权与模式

包内 numeric UID/GID 与 mode 原样穿过解包、归档和 root/loop 解包（`--numeric-owner --same-owner`），不做递归 `chown -R 0:0`。旧的全 0:0 归档必须重建：GID 拍平会让 `dbus-daemon-launch-helper` 这类 helper 无法被 messagebus 身份执行，连带 DBus 特权激活与按需启动的传感器服务失效（bug.md B-155 / B-156）。

限制：xattrs/ACLs 仍跳过，文件 capabilities 不随镜像保留。

## 产物

| 产物 | 位置 |
|---|---|
| 归档 | `output/YYYYMMDD/gnome-rootfs/ArchLinux-aarch64-elish-gnome-rootfs.tar.zst` |
| f2fs 镜像 | 同目录 `linux-rootfs-f2fs.img` |
| 清单 | `OUT_ROOT/MANIFEST.rootfs`、`OUT_ROOT/SHA256SUMS` |

归档不能直接 fastboot flash。镜像用 root/loop 路径重建（`scripts/make-f2fs-image-root.sh`，默认 8 GiB，首启扩容），重建后必须刷新清单。

## 首启 keyring

`elish-pacman-keyring.service` 在首启执行 `pacman-key --init` → `--populate archlinux` → `--add drzee.key` → `--lsign-key`，成功写 `/etc/pacman.d/gnupg/.elish-initialized`，并排在 NetworkManager/GDM/sshd 之前。oneshot 成功后 unit 可以 inactive，判断要结合 journal 与 marker，不只看 active。失败时修时钟/导入根因，不要关闭签名检查。

## 本地源码构建

| 脚本 | 用途 | 前置 |
|---|---|---|
| `scripts/build-hexagonrpcd.sh` | 传感器 DSP 的 FastRPC 守护进程 | aarch64 chroot、qemu binfmt、`/tmp/hexagonrpc` 克隆 |
| `scripts/fetch-hexagonfs.sh` | 抓取 elish hexagonfs（固定提交） | git、rsync |
| `scripts/build-local-pkgs.sh` | 构建 libssc / iio-sensor-proxy / libgtop | aarch64 chroot |

`build-rootfs.sh` 会自动调用它们，产物缺失时给出警告并继续。
