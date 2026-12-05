# Kernel：硬件基线

内核沿用 main 分支的 `configs/kernel`：postmarketOS SM8250 config、六个本地补丁与三个 fragment。桌面切换不构成新的硬件验证，改桌面不要动内核契约。

| 文件 | 用途 |
|---|---|
| `config-postmarketos-qcom-sm8250.aarch64` | postmarketOS SM8250 基线 config |
| `patches/0001-sm8250-per-codec-tdm-slots.patch` | TDM 左右声道、可调 slot（B-034 / B-159） |
| `patches/0002-sm8250-xiaomi-elish-wcd938x-capture.patch` | WCD938x 模拟 capture、独立 MultiMedia2（B-131） |
| `patches/0003-ov13b10-dt-match.patch` | OV13B10 设备树匹配 |
| `patches/0004-elish-depth-detach.patch` | 摘除景深副摄节点与 endpoint |
| `patches/0005-drm-msm-dsi-publish-hdr-capabilities.patch` | 连接器发布 Colorspace / HDR_OUTPUT_METADATA + 合成 EDID |
| `patches/0006-drm-msm-dpu-tone-map-pq-for-bt2020.patch` | BT2020 下自动编程 DSPP GC/PCC |
| `fragments/50-f2fs-builtin.config` | root 挂载前可用 f2fs |
| `fragments/60-bluetooth-full.config` | BT/HID 支持 |
| `fragments/70-thp-madvise.config` | THP madvise 策略 |

补丁按文件名顺序以 `-p1` 应用，fragments 按文件名顺序合并。

## 构建约定

- 默认 tag `sm8250-7.2.0_git20261010`，可用 `KERNEL_TAG` 覆盖；设备当前运行 7.3.0。以 `config-*`、模块版本与 `MANIFEST.kernel` 为准，本地 kbuild 缓存不是发布版本证明。
- 修改 config 后一律 `--rebuild`：增量编译会混入不同工具链产生的目标文件，曾导致内核无法启动。
- 模块归档必须与 boot 内核版本一致；rootfs 用完整 `modules.tar.zst`，initramfs 用裁剪集。

## 验证层

| 层 | 内容 |
|---|---|
| 主机静态/模拟 | `bash tests/run.sh` 六步，含 initramfs 模块测试 |
| 构建一致性 | `Image.gz`、DTB、modules 同源 |
| 设备运行 | `uname -r`、`systemctl --failed`、音频/无线/旋转实测，见 [device-verification](../device-verification.md) |

见 [audio](../audio.md)、[hdr](../hdr.md)、[boot](boot.md)、[bug.md](../../bug.md)。
