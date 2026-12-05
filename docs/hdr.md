# 屏幕与 HDR

面板按 8 bit 接收（8+2 FRC，观感 10 bit），DPU 有 1024 级 GAMMA_LUT 与 CTM，GNOME 已经在用 XR30 10-bit 帧缓冲。缺的一直是软件：DSI 连接器没有色彩空间与 HDR 元数据属性，Mutter 因此永不提供 BT.2100。内核补丁把这两处补上了，系统级色彩模式已可在实机切换。

| 能力 | 现状 |
|---|---|
| HDR10 片源播放 | mpv `gpu-next` + libplacebo 在渲染端 tone map 到 SDR，画质可接受 |
| 系统级 BT.2100 | 已实现：`[default, sdr-native, bt2100]` 可双向切换，KMS `Colorspace=9` |
| PQ→面板曲线 | 已实现（未标定），`msm.hdr_tone_map` 可运行时旁路 |
| 杜比视界输出 | 做不到：mainline 无 DV 显示通路，上限是解码后 tone map |
| 面板标定 | 未做，缺峰值亮度/EOTF/基色实测，当前用 400 nit 保守值 |

## 使用

```sh
elish-hdr status   # 当前与可选色彩模式
elish-hdr on       # 切 BT.2100（HDR 片源、HDR 游戏）
elish-hdr off      # 回 SDR 默认（日常桌面）
```

GNOME 设置里没有色彩模式界面；脚本包的就是 `gdctl set -L -M DSI-1 --primary --color-mode …`。真相源 `configs/rootfs/usr/local/bin/elish-hdr`。

杜比视界：直接用 mpv 播放，解码与 RPU 重塑由 libplacebo 完成。

```sh
mpv 'Dolby Vision 片源.mkv'
mpv --vf=format=dolbyvision=no 'a.mkv'    # 对照：关掉 RPU 重塑
```

P5 没有可靠的 HDR10 回退，必须靠 RPU 重塑；P7 多数构建走 HDR10 基础层。切到 `elish-hdr on` 后 DV 内容以 HDR10 形态输出。

## 已知取舍

**Mutter 51.2 的 bt2100 模式没有真正的 HDR 效果，只有副作用。** 实测截图与原图逐像素一致（Mutter 不把 SDR 内容编码成 PQ），而背光被强制拉满 2047/2047——发白的原因是背光，不是色彩变换。

因此默认仍是 `default`。内核曲线按 100 nit 参考白生成（PQ 解出的 100 nit 输出约 94% 白，以上用指数软拐点压到 1.0）；按 400 nit 峰值归一会让 SDR 白只剩 54% 灰，整体发暗。

- bt2100 模式下 SDR 桌面会偏暗（SDR 白只剩峰值 1/4），这是 HDR 显示的正常行为，但不适合日常桌面。
- 峰值 400 nit 是保守估值；面板真实峰值、EOTF、基色需色度计测后替换 LUT 与矩阵。
- 降刷新率不是必需项：10-bit @90Hz 比 8-bit @120Hz 少约 6.25% 带宽。DSC 在上游可配，但 elish 未配置 `dsi->dsc`，要先证实面板能解压。

## 实现

| 步骤 | 落点 |
|---|---|
| 连接器发布 HDR 能力 | `configs/kernel/patches/0005-drm-msm-dsi-publish-hdr-capabilities.patch` |
| PQ→面板映射 | `configs/kernel/patches/0006-drm-msm-dpu-tone-map-pq-for-bt2020.patch` |
| 用户入口 | `configs/rootfs/usr/local/bin/elish-hdr` |

补丁要点：合成 256 字节 EDID（原生时序 1600×2560@120 + CTA 扩展含 ST2084/type 1 与 BT2020RGB），挂 `HDR_OUTPUT_METADATA` 与 `Colorspace`（`Default`/`BT2020_RGB`），并让 DPU 在连接器处于 BT2020 且用户没自定义 LUT 时自动编程 DSPP GC（1024 项 PQ→sRGB）与 PCC（BT.2020→BT.709）。

两个踩过的坑：EDID 的 Colorimetry 块只写 1 字节负载会被 libdisplay-info 判为空块，必须 2 字节；只建 Colorspace 属性不够，还要 `drm_connector_attach_colorspace_property()` 挂到连接器，否则 Mutter 读不到。Mutter 用属性名匹配枚举，顺序无关。

## 验证

```sh
modetest -M msm -c | grep -E 'Colorspace|HDR_OUTPUT_METADATA'
gdctl show --verbose | grep -i color          # 期望含 bt2100
elish-hdr on && modetest -M msm -c            # Colorspace value: 9
mpv -v /tmp/hdr10.mp4 2>&1 | grep 'wayland\] transfer'   # 期望 gamma2.2 / bt.709
```

实机结果：`di-edid-decode` 报 EDID conformity PASS，三项能力齐全；切换色彩模式后画面保持输出、无 DPU/atomic 报错、无失败单元。

## 不建议

伪造 EDID/HDR 元数据、强开 10-bit、编造刷新率选项，或把 `DXVK_HDR=1` 当显示方案。能力必须按活动 FB、链路配置、仪器读数依次验证。面板与链路细节的调研记录见 [research/hdr-support.md](research/hdr-support.md)。
