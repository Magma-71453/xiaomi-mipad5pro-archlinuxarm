# 屏幕 HDR 与杜比视界：现状与开启方法

**结论：硬件具备 HDR10 的显示条件——面板是 10-bit（8bit+2bit FRC）、DPU 有 1024 级 GAMMA_LUT 与 CTM、合成器已经在用 XR30 10-bit 帧缓冲。缺的全是软件：DSI 连接器没有色彩空间与 HDR 元数据属性，Mutter 因此永不提供 BT.2100；而即便提供，上游也没有把 PQ 映射到面板的自动 LUT 编程。杜比视界在 mainline 没有显示通路，能做到的上限是解码后 tone map。**

> 修正记录：本文早期版本把面板描述符里的 `.bpc = 8` 当成面板上限，据此断言“原生 HDR 不可能”。该结论错在因果——`.bpc = 8` 只描述 DSI 线上位深，而 8bit+2bit FRC 面板正是以 8 bit 输入、在面板内部抖动出 10 bit 观感。硬件规格（HDR10 + Dolby Vision，10-bit 面板）与驱动里的 RGB888 并不矛盾。

## 一、硬件已经具备什么

| 能力 | 证据 | 状态 |
|---|---|---|
| 10-bit 帧缓冲 | `/sys/kernel/debug/dri/0/framebuffer`：gnome-shell 的活动 FB 为 `XR30` | 已在用 |
| 每通道 gamma 整形 | `modetest -M msm`：CRTC 92 暴露 `GAMMA_LUT` 且 `GAMMA_LUT_SIZE = 1024` | 已暴露并实现 |
| 3x3 色彩矩阵 | 同上暴露 `CTM`；`dpu_crtc.c:796-815` 用 `CONVERT_S3_15` 写入 DSPP | 已实现 |
| DSPP 硬件层 | `dpu_hw_dspp.c:78` `dpu_setup_dspp_gc()` 写 `GC_C0/C1` 寄存器 | 已实现 |
| 抖动到 8 bit | 面板 8bit+2bit FRC + DSI `MIPI_DSI_FMT_RGB888`（`elish_{boe,csot}_desc`） | 硬件行为 |

也就是说：`10-bit FB → DPU CTM/GAMMA_LUT → 8-bit DSI → 面板 FRC` 这条链在硅片层面是通的，SDR 下已经在跑前两段。

**因此路径 B 不需要改 DSI 位深**：面板按 8 bit 接收、内部抖动才是这颗 8+2 FRC 面板的工作方式，硬改成 RGB101010 反而要求面板支持 10 bit 输入（真机无资料证明）。同一驱动里其它机型是用 DCS `0x3A` 配 `0x9a`/`0xc3`/`0x08`/`0x5d`/`0x75` 这些厂商码，而 elish 的两个初始化序列里没有这类调用——维持 RGB888 是正确起点。

## 二、缺的三处软件

### 缺口 1：连接器没有 HDR 属性（Mutter 的门控在此失败）

Mutter 51.2 `meta-monitor.c:235-243` 只在这一条件成立时提供 BT2100：

```c
if ((output_info->supported_color_spaces & (1 << META_OUTPUT_COLORSPACE_BT2020)) &&
    (output_info->supported_hdr_eotfs  & (1 << META_OUTPUT_HDR_METADATA_EOTF_PQ)))
        → META_COLOR_MODE_BT2100
```

而这两个标志来自 KMS 连接器是否带 `Colorspace` 与 `HDR_OUTPUT_METADATA` 属性（`meta-kms-connector.c:205-216`）。实测 `DSI-1` 只有 `EDID`/`DPMS`/`link-status`/`non-desktop`/`TILE`/`panel orientation`——两样都没有，所以 `gdctl show --verbose` 里根本没有 color mode 字段。

### 缺口 2：没有人把 PQ 映射到面板

Mutter 选中 BT2100 后只做两件事：按 PQ/BT.2020 合成 10-bit，并把静态元数据写进 `HDR_OUTPUT_METADATA` blob。DSI 没有 infoframe 通道，这个 blob 对面板是惰性的。真正的 PQ→面板映射必须由 CRTC 的 `GAMMA_LUT`/`CTM` 完成，而上游 `msm` 只提供“可编程”的通道（`dpu_crtc.c:825` 读 `state->gamma_lut`、`:1406` 为 CTM/GAMMA 预留 DSPP），不会替你算这条曲线。

### 缺口 3：面板标定数据

PQ→面板的映射需要三样实测值：峰值亮度、原生基色/白点、EOTF。没有色度计就没有可信数，只能用保守的“BT.709 目标 + 峰值按规格下限”近似，观感会偏暗。

## 三、三条路径

| 路径 | 做法 | 现在能否做 | 产出 |
|---|---|---|---|
| A 渲染端 tone map | mpv `gpu-next` + libplacebo 在渲染阶段把 PQ/BT.2020 映射到 SDR | **已实现** | HDR/DV 片源可正常观看 |
| B 系统级 HDR10 | 内核补连接器属性 + 自动编程 CTM/GAMMA_LUT；Mutter 侧即可选 BT2100 | 需写内核、需面板标定 | 全系统 HDR，含桌面与游戏 |
| C 杜比视界输出 | 把 DV RPU 送到面板的 DV 引擎 | **做不到**：mainline 无 DV 显示通路，DV 引擎是厂商私有 | 无 |

### 路径 B 的实施进度

**第 1 步已完成并实机验证**（`configs/kernel/patches/0005-drm-msm-dsi-publish-hdr-capabilities.patch`）：

| 项 | 实现 | 验证 |
|---|---|---|
| EDID | 256 字节合成 EDID：原生时序 1600x2560@120 + CTA 扩展含 HDR 静态元数据（SMPTE ST2084、type 1）与 Colorimetry（BT2020RGB） | 设备 `di-edid-decode`：`EDID conformity: PASS`，三项齐全 |
| HDR_OUTPUT_METADATA | `drm_connector_attach_hdr_output_metadata_property()` | `modetest -M msm -c` 可见 |
| Colorspace | `drm_mode_create_dp_colorspace_property(BIT(DEFAULT)\|​BIT(BT2020_RGB))` + `drm_connector_attach_colorspace_property()` | `modetest` 显示 `enums: Default=0 BT2020_RGB=9` |
| Mutter 门控 | — | `gdctl show --verbose`：`supported-color-modes ⇒ [default, sdr-native, bt2100]` |
| 实际切换 | `gdctl set -L -M DSI-1 --primary --color-mode bt2100` | `color-mode ⇒ bt2100`，KMS 读回 `Colorspace value: 9` |

踩过的两个坑（都已修正）：

1. EDID 的 Colorimetry 块只写 1 字节负载时，libdisplay-info 报 `Empty Data Block with length 1`，`bt2020_rgb=false`，Mutter 的 AND 条件失败；改成 2 字节负载（`0xE3,0x05,0x80,0x00`）后 `EDID conformity: PASS`。
2. 只建 Colorspace 属性不够，必须 `drm_connector_attach_colorspace_property()` 把它挂到连接器上，否则 `modetest` 看不到、Mutter 也读不到。

**Mutter 的匹配方式**（决定了内核不必按某种顺序暴露枚举）：`update_prop_enum_value()` 用**属性名**匹配 KMS 枚举并记录其 DRM 值，支持位 `1 << i` 用的是 Mutter 自己表的索引。所以只要列表里有名为 `BT2020_RGB` 的项即可，顺序无关。

**第 2 步已实现**（`configs/kernel/patches/0006-drm-msm-dpu-tone-map-pq-for-bt2020.patch`）：

`dpu_crtc` 检测到 CRTC 上的连接器处于 `BT2020_RGB` 且用户没有自己设置 `gamma_lut`/`ctm` 时，自动编程：

| 硬件块 | 内容 |
|---|---|
| DSPP GC（1024 项 gamma） | PQ(ST2084) → sRGB 的 1024 项查找表，按 400 nit 面板峰值归一 |
| DSPP PCC（3×3） | BT.2020 → BT.709 (D65)，S31.32 定标 |

设备实测：切到 `bt2100` 后 `Colorspace value: 9`，`dmesg` 无 DPU/atomic 报错，画面保持输出（`dpms: On`）、无失败单元。色调是否可接受需要人眼确认，见下。

**实测结论：Mutter 51.2 的 bt2100 模式在这台机器上没有 HDR 效果，只有副作用。**

| 测量项 | default | bt2100 | 说明 |
|---|---|---|---|
| 合成输出像素（截图，2560x1600） | 与原图一致 | **与原图完全一致**（128→128、64→64、192→192、255→255、纯色不变） | Mutter 没有把 SDR 内容编码成 PQ |
| 背光亮度 | 1486 / 2047（73%） | **2047 / 2047（100%）** | Mutter 在 HDR 模式强制把 sysfs 背光拉满（`meta-output-kms.c` 注释：HDR 下必须重置为 100%） |

发白发灰的真正原因是**背光被拉到 100%**，不是色彩变换。所以旁路内核曲线毫无变化，而套上 PQ 曲线反而二次变换、更灰。

曲线按 **100 nit 参考白**生成，而不是 400 nit 峰值：PQ 解出 100 nit 时输出接近白（`61741/65535` ≈ 94%），100 nit 以上用指数软拐点压到 1.0。

两次修正记录：

1. 第一版按 400 nit 峰值归一，SDR 白只剩 54% 灰 → 整体发暗/发灰。
2. 第二版误以为 Mutter 在 bt2100 下不转换内容，把触发条件改成「有 HDR 元数据」，结果曲线被彻底旁路，PQ 原样上屏 → 更白。

运行时用 `/sys/module/msm/parameters/hdr_tone_map`（0/1）可以整条旁路，便于对照。

**已知取舍**

- 曲线把 PQ 的 0–10000 nit 压到面板的 400 nit，所以 **bt2100 模式下 SDR 桌面会偏暗**（SDR 白 ≈ 100 nit 只剩峰值的 1/4）。这是 HDR 显示的正常行为，但对日常桌面不合适——因此默认仍是 `default`。
- 峰值 400 nit 是保守估值，没有实测量；面板真实峰值、EOTF、基色需要用色度计测得后替换表与矩阵。

### 路径 B 的实施记录与回滚

| 步骤 | 落点 | 状态 |
|---|---|---|
| 连接器属性 + EDID | `configs/kernel/patches/0005-drm-msm-dsi-publish-hdr-capabilities.patch` | 已实现并刷入 `boot_b` |
| PQ→面板映射 | `configs/kernel/patches/0006-drm-msm-dpu-tone-map-pq-for-bt2020.patch` | 已实现并刷入 `boot_b` |
| 面板标定 | 需要色度计 | 未做，当前用 400 nit 保守值 |

回滚路径：`elish-hdr off` 回 SDR（无需改内核）；需要连能力一起撤掉时，把 `boot_b` 刷回 `.build/rollback/boot_b-before-hdr.img`（sha256 `52619844…`，设备刷前备份），或删掉两个 patch 重编内核。

### 带宽与刷新率取舍

8→10 bpc 的有效载荷是 `1600×2560×120×24 ≈ 11.80 Gb/s` → `×30 ≈ 14.75 Gb/s`；按上游 BOE/CSOT 总时序折算，双 C-PHY 每 trio 约 `1.00→1.25` 与 `1.10→1.37 Gsym/s`。90 Hz 的 10-bit 比 120 Hz 的 8-bit 少约 6.25% 带宽——**所以降刷新率不是必需项**。DSC 在上游可配（`dsi_update_dsc_timing()`、DPU 可分配双 INTF/双 DSC），但 elish 没有配置 `dsi->dsc`，要先证实面板能解压再谈。

### 路径 C：杜比视界能做到什么

| 层 | 现状 | 证据 |
|---|---|---|
| 解码 | HEVC 主层 + DV RPU 元数据可解析 | `libavcodec` 含 `AV_FRAME_DATA_DOVI_METADATA`/`dovi_meta` |
| 重塑与映射 | libplacebo 支持 DV 的 reshaping 与 RPU→HDR 元数据 | `pl_shader_dovi_reshape`、`pl_hdr_metadata_from_dovi_rpu`、`dovi_parse_unspec62_nalu` |
| 显示端 | 无通路 | DV 引擎在厂商固件/DSP 内，mainline 无接口 |

结论：DV 片源可以正确**播放**（经 libplacebo 重塑后 tone map），但永远不会是“DV 输出”。这与 HDR10 路径 B 不冲突——B 做好后 DV 内容也能以 HDR10 形态输出。

细节补充：P5 没有可靠的 HDR10 回退，必须靠 RPU 重塑；P7 多数构建会走 HDR10 基础层；新版 mpv + 兼容的 FFmpeg 可以合并 FEL，用 `--vf=format=enhancement-layer=yes` 并在日志里看 BL/EL 拆分与 `el_pair`。对照实验用 `--vf=format=dolbyvision=no` 关掉 RPU，确认重塑是否真的在起作用。

## 四、怎么用

```sh
elish-hdr status   # 当前与可选色彩模式
elish-hdr on       # 切 BT.2100（HDR 片源、HDR 游戏）
elish-hdr off      # 切回 SDR 默认（日常桌面）
```

GNOME 设置里没有色彩模式的界面，这个脚本包的就是 `gdctl set -L -M DSI-1 --primary --color-mode …`。设备上已安装 `/usr/local/bin/elish-hdr`，真相源在 `configs/rootfs/usr/local/bin/elish-hdr`。

**杜比视界**：用 mpv 播放 DV 片源即可，解码与重塑由 libplacebo 完成。

```sh
mpv 'Dolby Vision 片源.mkv'                  # 默认：渲染端 tone map 成 SDR
mpv --vf=format=dolbyvision=no 'a.mkv'       # 对照：关掉 RPU 重塑
```

日志里能看到 BL/EL 拆分与 `el_pair`；P5 没有可靠 HDR10 回退，必须靠 RPU 重塑，P7 多数走 HDR10 基础层。切到 `elish-hdr on` 后 DV 内容会以 HDR10 形态输出（经内核 PQ→面板曲线）。

## 五、验证方法

```sh
# 1. 属性是否挂上（缺口 1 的判据）
modetest -M msm -c | grep -E 'Colorspace|HDR_OUTPUT_METADATA'
gdctl show --verbose | grep -i color

# 2. CRTC 色彩是否被真正编程（缺口 2 的判据）
modetest -M msm | sed -n '/^CRTCs:/,/^Encoders:/p' | grep -A2 -E 'CTM|GAMMA_LUT'
sudo cat /sys/kernel/debug/dri/0/state | grep -A3 -i 'gamma\|ctm'

# 3. 渲染端路径（已实现）是否生效
mpv -v /tmp/hdr10.mp4 2>&1 | grep 'wayland\] transfer'   # 期望 gamma2.2 / bt.709
```

生成测试素材的方法见下文；上游出处与第一轮调研见 [research/hdr-support.md](research/hdr-support.md)。

## 六、现状小结

| 能力 | 状态 | 判据 |
|---|---|---|
| HDR 片源可看 | 已具备 | mpv + gpu-next，日志 `transfer: gamma2.2, primaries: bt.709` |
| 系统级 BT.2100 | 已具备 | `supported-color-modes ⇒ [default, sdr-native, bt2100]`；切换后 `Colorspace value: 9` |
| PQ→面板映射 | 已具备（未标定） | 仅在连接器**带有 HDR 元数据**时生效；`msm.hdr_tone_map=0` 可运行时关闭 |
| 杜比视界输出 | 不具备 | mainline 无 DV 显示通路；上限是解码后 tone map |
| 面板标定 | 未做 | 缺峰值亮度、EOTF、基色实测；当前用 400 nit 保守值 |

