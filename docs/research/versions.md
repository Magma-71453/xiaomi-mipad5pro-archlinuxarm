# 软件版本与信任快照

drzee 是滚动源，下表是某次解析的快照，不是锁版。GNOME 目标为 51.2，不要求每个组件同号。

| 组件 | 版本 |
|---|---|
| gnome-shell | 1:51.2-1 |
| gdm | 51.2-1 |
| mutter | 51.2-1 |
| gnome-session | 51.0-1 |
| pipewire | 1.6.12 |
| wireplumber | 0.5.19 |
| alsa-ucm-conf | 1.2.16.1（设备 UCM 由仓库 overlay 提供） |
| log2ram | vendored 1.7.2 |
| 架构/仓库 | aarch64；core/extra/forge |
| 默认内核 tag | `sm8250-7.2.0_git20261010`，可覆盖；设备运行 7.3.0 |

包清单真相源 `configs/rootfs/packages.list`。动态解析用 `bash scripts/build-rootfs.sh --resolve-only`，见 [rebuild](../rebuild.md)。不把本地旧内核缓存当发布版本。

| bootstrap 快照 | 值 |
|---|---|
| URL | https://arch-linux-repo.drzee.net/arch/tarballs/os/aarch64/archlinux-bootstrap-latest-aarch64.tar.zst |
| 大小 | 144,127,187 B |
| SHA256 | 3631c82e15fe7bbd3472f4e383bb19e14a88c87b40c10e968fd1c452f5f8ac10 |
| 指纹 | 9B2C213B21883BB65CE2FB900CF25682E6BA0751 |
| 解析 | bootstrap 126 条；待装 451 包；直接 52 包缺失 0 |

latest 滚动更新后重新验签并记录摘要，不关签名、不混源。
