# Kernel：main硬件基线

**结论：仅沿用main的configs/kernel（config、0001/0002、fragments）。桌面切换不构成新的硬件验证。**

| 文件 | 用途 | 行号 |
|---|---|---|
| configs/kernel/config-postmarketos-qcom-sm8250.aarch64 | postmarketOS SM8250配置 | 1 |
| configs/kernel/patches/0001-sm8250-per-codec-tdm-slots.patch | TDM左右声道、可调slot | 8-44 |
| configs/kernel/patches/0002-sm8250-xiaomi-elish-wcd938x-capture.patch | WCD938x模拟capture、MultiMedia2 | 8-46 |
| configs/kernel/fragments/50-f2fs-builtin.config | root挂载前可用f2fs | 1 |
| configs/kernel/fragments/60-bluetooth-full.config | BT/HID支持 | 1 |

scripts/build-kernel.sh:23-28默认tag为sm8250-7.2.0_git20261010，可环境覆盖；**本地kbuild73缓存不是发布版本证明**。以config-*、模块版本和MANIFEST.kernel为准。补丁幂等见同脚本:140-149，模块归档见:215-228。

| 验证层 | 状态 |
|---|---|
| 主机静态/模拟 | bash tests/run.sh：6步通过，包含initramfs模块测试 |
| 构建一致性 | 正式构建核对Image.gz/DTB/modules同源 |
| 设备运行 | uname、模块、音频、无线、挂起恢复：待设备验证 |

本轮不重编或刷内核。见 [audio](../audio.md)、[boot](boot.md)、[bug.md](../../bug.md)。
