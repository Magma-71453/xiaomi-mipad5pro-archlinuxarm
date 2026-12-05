# 软件版本与信任快照

**结论：drzee三仓解析快照不是永久锁版；GNOME目标51.2，不要求每个组件同号。**

| 组件 | 版本/值 | 来源/限制 |
|---|---|---|
| gnome-shell | 1:51.2-1 | 当前交接解析快照，含epoch |
| gdm | 51.2-1 | 同上 |
| mutter | 51.2-1 | 依赖闭包带入 |
| gnome-session | 51.0-1 | 不误写51.2 |
| pipewire | 1.6.12 | 交接解析快照 |
| wireplumber | 0.5.19 | 同上 |
| alsa-ucm-conf | 1.2.16.1 | 设备UCM由仓库overlay提供 |
| log2ram | vendored 1.7.2 | configs/rootfs/etc/systemd/system/log2ram.service:3 |
| 架构/仓库 | aarch64；core/extra/forge | configs/rootfs/etc/pacman.conf:3-19 |
| 默认内核tag | sm8250-7.2.0_git20261010，可覆盖 | scripts/build-kernel.sh:23-28；非设备uname证据 |

包清单真相源configs/rootfs/packages.list:1-52；本轮未下载全量包。动态解析用已跑通的bash scripts/build-rootfs.sh --resolve-only，见 [rebuild](../rebuild.md)。不把本地旧kernel缓存当发布版本。

| bootstrap快照 | 值 |
|---|---|
| URL | https://arch-linux-repo.drzee.net/arch/tarballs/os/aarch64/archlinux-bootstrap-latest-aarch64.tar.zst |
| 大小 | 144,127,187 B |
| SHA256 | 3631c82e15fe7bbd3472f4e383bb19e14a88c87b40c10e968fd1c452f5f8ac10 |
| 指纹 | 9B2C213B21883BB65CE2FB900CF25682E6BA0751 |
| 解析 | bootstrap126条；待装451包；直接52包缺失0 |

latest滚动更新后重新验签与记录摘要，不关签名、不混源。设备安装版本与首启keyring均**待设备验证**。
