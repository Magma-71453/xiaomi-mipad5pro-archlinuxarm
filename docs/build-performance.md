# 设备端makepkg配置

**结论：只记录保留的makepkg参数，不沿用旧桌面性能或调度器结论；GNOME性能/温升待设备验证。**

| 参数 | 值 | 真相源 |
|---|---|---|
| 架构 | aarch64 / aarch64-unknown-linux-gnu | configs/rootfs/etc/makepkg.conf:38-39 |
| CPU | armv8.2-a公共扩展，mtune=cortex-a77 | 同文件:47-54 |
| 并发 | MAKEFLAGS=-j$(nproc) | 同文件:64 |
| LTO | -flto=4，仅包开启时生效 | 同文件:62 |
| 缓存 | BUILDENV启用ccache | 同文件:83 |
| 包格式 | .pkg.tar.zst | 同文件:171 |
| Fortran/Rust | 分文件参数 | configs/rootfs/etc/makepkg.conf.d/fortran.conf:1；configs/rootfs/etc/makepkg.conf.d/rust.conf:1 |

这是设备端构包参数，不是宿主内核命令或GNOME帧率承诺。长时构包需现场确认温度/内存/双包功率，本次无设备性能测试。不提供已移除线程放置服务的操作。

见 [rebuild](rebuild.md)、[power-charging](power-charging.md)。
