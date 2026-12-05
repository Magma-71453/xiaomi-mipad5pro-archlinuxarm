# HDR 调研记录（历史）

当前结论与用法见 [hdr.md](../hdr.md)。本文保留做这轮工作之前的调研过程与出处，其中"连接器没有 HDR 属性"之类的判断已被 `0005`/`0006` 补丁改变，不要按本文的旧结论下判断。

## 当时的基线

elish 为 SM8250，`DSI-1` 固定 1600×2560@120 Hz，127×203 mm，EDID 为空；connector 只暴露 `EDID`、`DPMS`、`link-status`、`non-desktop`、`TILE`、`panel orientation`，没有 `HDR_OUTPUT_METADATA` 与 `Colorspace`。plane 支持 `AR30`、`XR30`、`P010`，活动 FB 为 `XR30`。背光 KTZ8866，局部调光未知。

由此得出的判断（后两条已被补丁推翻）：

1. 面板按 8 bit 接收，DSI 上游配置 `.bpc = 8`、`MIPI_DSI_FMT_RGB888`、双 C-PHY。这是 8+2 FRC 面板的正常接法，不是"不可能 HDR"的证据。
2. ~~Mutter 看不到 BT2100，因为连接器没有色彩空间与元数据属性。~~ 补上属性后 Mutter 立刻报告 `[default, sdr-native, bt2100]`。
3. ~~因此原生 HDR 不可行。~~ 可行，只是 Mutter 51.2 不做内容转换、且强制拉满背光，所以默认留在 SDR。

## 仍然有效的方法论

- HDR10 = PQ EOTF + 静态元数据 + BT.2020 信令；对固定面板可以绕过 EDID 直接转换到面板工作空间，前提是有亮度/EOTF/基色实测。
- 验证分四层，缺一不可：活动 FB 格式 → 链路配置 → KMS 属性/atomic 状态 → 仪器读数。截图和 `dpms: On` 都只能证明"有输出"。
- 带宽：`1600×2560×120×24 ≈ 11.80 Gb/s`，`×30 ≈ 14.75 Gb/s`（未计消隐与编码）。XR24 与 XR30 同为 32 bpp，换 FB 格式不改变内存带宽量级。
- DSC 在上游可配，但 elish 未配置 `dsi->dsc`，要先证实面板能解压。
- 不要伪造 EDID、强开 10-bit 或 `DXVK_HDR=1` 当方案。

## 出处

- Mutter：`meta-monitor.c` 的 BT2100 门控、`meta-kms-connector.c` 的属性读取、`meta-onscreen-native.c` 的 10bpc 候选
- 内核：`dpu_crtc.c`（GAMMA_LUT/CTM）、`dpu_hw_dspp.c`、`catalog/dpu_6_0_sm8250.h`、`panel-novatek-nt36523.c` 的 `elish_boe_desc`/`elish_csot_desc`
- 规范：[DRM/KMS](https://docs.kernel.org/gpu/drm-kms.html)、[BBC HDR-TV FAQ](https://downloads.bbc.co.uk/rd/pubs/papers/HDR/BBC_HDRTV_FAQ.pdf)
- 相关提交：[DSI RGB101010](https://github.com/torvalds/linux/commit/cebf747abeebbde96a43ddd646d14b55a72673a7)、[DSPP GC 补丁](https://patchew.org/linux/20251019-dpu-add-dspp-gc-driver-v3-1-840491934e56@izzo.pro)、[DP/eDP HDR（不适用 DSI）](https://lwn.net/Articles/1097790)
