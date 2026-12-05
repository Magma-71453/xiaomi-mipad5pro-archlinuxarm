# Xiaomi Mi Pad 5 Pro（elish）HDR 支持研究

近期目标是在 mpv 渲染阶段把 HDR 转成 SDR。原生 HDR 须先核实 DSI 链路和实装面板的光学能力，再评估 GNOME 输出路径。下文以用户提供的实测与出处为依据。命令均为待验证示例，设备侧步骤只供将来获准后在本地执行。

**实测基线。** elish 为 SM8250／骁龙 870，运行 Arch Linux aarch64、GNOME／Mutter 51.2、GDM Wayland。pmOS sm8250 Linux 7.3.0 内建 `DRM_MSM=y`、`DRM_MSM_DPU=y`。`DSI-1` 只有 `1600×2560@120 Hz`，127×203 mm，orientation 值为 `3`，EDID 为空。connector 仅列出 `EDID`、`DPMS`、`link-status`、`non-desktop`、`TILE`、`panel orientation`，未暴露 `HDR_OUTPUT_METADATA`、`Colorspace` 或 `max bpc`。plane 列出 `AR30`、`XR30`、`P010` 等格式。背光为 KTZ8866，局部调光未知。已有 `modetest` 和 `edid-decode`，未装 `drm_info`、`powertop`。

## A. 区分 plane 输入、活动 FB 与面板输出

| 层级 | 证据与查询 | 收益、风险及验证 |
|---|---|---|
| KMS plane 输入 | 实测已确立 plane 支持 10-bit 格式。用 `modetest -M msm -p` 复核相关 plane 和 `IN_FORMATS`，有 blob 时核对 format/modifier 对。 | 可选 XR30 等候选格式。格式列表仅给出能力，指定模式下能否扫描输出仍需核对实际分配和 atomic 检查。 |
| 活动 FB | 当前格式待查。按 E 节把 `DSI-1` 追到 CRTC、primary plane、活动 FB。 | 可确认 GNOME 当前扫描输出的 FB 格式与布局。ARGB/XRGB 10-bit FB 可承载 SDR，FB 格式也无法给出 DSI 线上位深。 |
| DSI 链路与面板 | 上游 elish 的配置是双 DSI C-PHY、RGB888（每色 8 bit）。结论适用于配置与上游相同的运行树，目标机的确切内核和运行 DTB 待核对（见 C、E）。 | KMS connector 数量无法确定物理 DSI 链路数。驱动 descriptor 说明配置的传输位深，面板原生位深、色域、HDR EOTF 与亮度范围须分别取证。 |

HDR10 使用 PQ EOTF 和静态元数据（mastering display 等），并约定 BT.2020 色域信令。HLG 无需内容依赖的元数据，仍须正确标明信号的 HLG 传递函数和色域。DRM 的 `HDR_OUTPUT_METADATA` 是 connector blob，HDMI helper 可据此生成 HDR InfoFrame。当前 DSI-1 没有暴露这条上游 HDR 信令。对固定、已知的面板，主机原则上可以依据可信描述直接转换到面板工作空间，无需 EDID 或 HDMI InfoFrame。前提是掌握实装面板的色域、EOTF、亮度范围和经核实的链路配置。缺少这些证据时采用本地 SDR tone mapping。可选 CRTC 色彩属性见 C 节。[BBC HDR-TV FAQ](https://downloads.bbc.co.uk/rd/pubs/papers/HDR/BBC_HDRTV_FAQ.pdf) · [DRM/KMS 文档](https://docs.kernel.org/gpu/drm-kms.html)

## B. 核对 Mutter 的 HDR 门控与缓冲格式

- **门控。** Mutter 51.2 的 KMS 输出检查设备 `SUPPORTS_COLOR_MODES`、EDID `BT2020_RGB` 及 KMS `Colorspace` 枚举。HDR 还需 `connector_state->hdr.supported` 和 EDID Static Metadata Type 1，再读取 PQ／HLG 能力。作为对照，上游 `main` 的 connector 代码依据属性是否存在判断 HDR 支持，monitor 代码要求 BT.2020 与 PQ 同时成立才报告 BT2100，始终提供 `default`，`sdr-native` 依赖 EDID gamma、基色及白点。按实测推断，此机的原生 KMS 路径为 `default` SDR，即使活动 FB 为 XR30。[51.2 KMS 输出](https://raw.githubusercontent.com/GNOME/mutter/51.2/src/backends/native/meta-output-kms.c) · [main connector](https://raw.githubusercontent.com/GNOME/mutter/main/src/backends/native/meta-kms-connector.c) · [main monitor](https://raw.githubusercontent.com/GNOME/mutter/main/src/backends/meta-monitor.c)
- **查询。** 在当前 GNOME Wayland 用户会话内运行 `gdctl show --verbose` 和 `gsettings get org.gnome.mutter experimental-features`，核对 color mode 及记录实验设置。`gsettings get` 只有读操作，该键无法补足上述能力。`MUTTER_DEBUG=kms` 即使经对应源码核实可用也只作诊断，本报告不给未经核实的启动命令。初查保持 GDM 与会话运行。收益是直接看到 Mutter 暴露的选项，风险是把实验设置、历史 MR 或界面选项误当作显示能力。历史线索为 Mutter !4192（Configure HDR via ApplyMonitors）及 GNOME 控制中心 !2991（Add HDR configuration），两页取文失败，标题及旧实验选项被替代的历史由报道交叉核对。!2879 属历史方案，不推荐使用。[Mutter !4192](https://gitlab.gnome.org/GNOME/mutter/-/merge_requests/4192) · [控制中心 !2991](https://gitlab.gnome.org/GNOME/gnome-control-center/-/merge_requests/2991) · [历史报道](https://www.phoronix.com/news/GNOME-48-HDR) · [历史 MR !2879](https://gitlab.gnome.org/GNOME/mutter/-/merge_requests/2879)
- **条件验证。** 仅当后续 `gdctl show --verbose` 明确给 `DSI-1` 列出 BT2100，先记录完整布局、当前 scale、transform、mode，再按本机 `gdctl set --help` 补齐这些参数，用 `gdctl set --verify --logical-monitor --primary --monitor DSI-1 --color-mode bt2100` 做配置校验。`--verify` 只校验，实际应用另需授权及恢复路径。校验通过只说明配置获接受，输出验证仍走 E 节。风险是实际写入时遗漏布局参数或因色彩路径不匹配导致错色、黑屏。[gdctl 手册](https://manpages.ubuntu.com/manpages/plucky/man1/gdctl.1.html)
- **缓冲格式。** 原生 Mutter 的 atomic KMS 路径要求 GBM/EGL 分配与 plane format、modifier、FB 匹配。上游 `main` 的 onscreen 代码优先考虑无 alpha 的 10bpc 候选，并提供 fallback。收益是知道深色 FB 如何被选中，包括 SDR 场景。风险是用候选顺序推断出实际分配或 wire 位深。验证应查 E 节的活动 FB 和链路证据。[main onscreen](https://raw.githubusercontent.com/GNOME/mutter/main/src/backends/native/meta-onscreen-native.c)

## C. 核对 MSM DPU、DSI 与面板链路

- **DPU 色彩处理。** 用 `modetest -M msm -p` 查看实机 plane 是否暴露 `COLOR_ENCODING`／`COLOR_RANGE`，并核对 CRTC 属性。上游 plane 源码可见 AR30／XR30／P010、线性与 Qualcomm modifier 候选，以及 YUV 的 SSPP CSC／CSC_10BIT 路径与 601L 预设。常规 scanout 优先使用已在渲染端转换的 RGB，以免采用错误的 YUV 矩阵。上游 DPU CRTC 从 DSPP PCC 暴露 `CTM`，catalog 的 GC 大小非零才暴露 `GAMMA_LUT`／`GAMMA_LUT_SIZE`，degamma size 为 0 时不暴露 `DEGAMMA`。LUT/CTM 适合校准或固定转换，无法据此建立通用 HDR tone mapper。上游 SM8250 DSPP 引用 `sdm845_dspp_sblk`，其中 `sdm845_dspp_sblk` 定义了 PCC 和 GC。Gamma 驱动补丁与 DSPP_2／_3 拓扑补丁分别记录色彩处理和资源拓扑的变更。收益是确定可用的硬件色彩环节，风险是把上游 catalog 当作部署配置，验证以对应内核树与实机属性为准。[DPU plane](https://raw.githubusercontent.com/torvalds/linux/master/drivers/gpu/drm/msm/disp/dpu1/dpu_plane.c) · [DPU CRTC](https://raw.githubusercontent.com/torvalds/linux/master/drivers/gpu/drm/msm/disp/dpu1/dpu_crtc.c) · [SM8250 catalog](https://raw.githubusercontent.com/torvalds/linux/master/drivers/gpu/drm/msm/disp/dpu1/catalog/dpu_6_0_sm8250.h) · [`sdm845_dspp_sblk` 定义](https://raw.githubusercontent.com/torvalds/linux/master/drivers/gpu/drm/msm/disp/dpu1/dpu_hw_catalog.c) · [drm/msm/dpu: Add DSPP GC driver to provide GAMMA_LUT DRM property](https://patchew.org/linux/20251019-dpu-add-dspp-gc-driver-v3-1-840491934e56@izzo.pro) · [DSPP 拓扑补丁](https://patchew.org/linux/20241220-dpu-fix-catalog-v2-0-38fa961ea992@linaro.org)
- **面板与拓扑。** Linux 主线 NT36523 驱动的 `elish_boe_desc` 和 `elish_csot_desc` 均为 `.bpc = 8`、`.lanes = 3`、`.format = MIPI_DSI_FMT_RGB888`、`.is_dual_dsi = true`。上游设备树与 Jianhua Lu 的邮件支持双 DSI C-PHY。运行树采用相同配置时，DSI 以 8bpc 传输。实装面板的原生位深须另取规格或测量证据，物理链路数应按设备树和驱动核对。目标设备的确切运行内核和 DTB（含实装 `compatible`）待确认。[NT36523 主线驱动](https://github.com/torvalds/linux/blob/master/drivers/gpu/drm/panel/panel-novatek-nt36523.c) · [elish 共用设备树](https://raw.githubusercontent.com/torvalds/linux/master/arch/arm64/boot/dts/qcom/sm8250-xiaomi-elish-common.dtsi) · [Jianhua Lu 的邮件](https://lkml.indiana.edu/hypermail/linux/kernel/2303.2/09296.html)
- **对应源码。** 在研究机上把 `K` 指向与设备镜像对应的内核 Git 源码树，读取 revision、补丁记录、DTS 和驱动。pmOS 包定义列有 BOE／CSOT 两个变体。结合运行 DT 和驱动核对双路拓扑、host/PHY revision、lane/trio、cmd／video 模式、`mipi_dsi_device.format`、DSC `bits_per_component` 与 `bits_per_pixel`，并把面板 DCS 设置对照厂商资料。Linux 主线已有 `drm/msm/dsi: Add support for RGB101010 pixel format` 提交。部署状态待查。下方 `merge-base` 返回 0 表示该主线提交是 `HEAD` 的祖先，返回 1 表示该提交不是祖先。仍须检查对应源码中的 host revision 门控、cmd／video 与 DSC 路径，识别 SHA 不同的 backport，并确认源码与实际镜像及运行 DTB 对应。[pmOS elish APKBUILD](https://gitlab.com/postmarketOS/pmaports/-/raw/master/device/testing/device-xiaomi-elish/APKBUILD) · [RGB101010 主线提交](https://github.com/torvalds/linux/commit/cebf747abeebbde96a43ddd646d14b55a72673a7) · [RGB101010 v4](https://lists.infradead.org/pipermail/linux-amlogic/2026-March/026806.html) · [v3 DSC timing](https://patchew.org/linux/20260319-dsi-rgb101010-support-v3-0-85b99df2d090@pm.me/20260319-dsi-rgb101010-support-v3-3-85b99df2d090@pm.me) · [邮件反馈](https://lkml.iu.edu/2603.2/15454.html)
- **DP／eDP 补丁系列。** Xilin Wu 在 2026-09-30 的邮件中报告在 X1E 上测试 HDR10 + BT.2020。该系列仅适用于 DP／eDP，elish 的 DSI 能力须另行验证。系列合入状态未核实。[drm/msm/dp: Add static HDR support for DP and eDP（LWN 邮件原文镜像）](https://lwn.net/Articles/1097790)

```sh
git -C "$K" rev-parse HEAD
git -C "$K" log --oneline --grep=RGB101010
git -C "$K" merge-base --is-ancestor cebf747abeebbde96a43ddd646d14b55a72673a7 HEAD
rg -n -A22 'static const struct panel_desc elish_(boe|csot)_desc' "$K/drivers/gpu/drm/panel/panel-novatek-nt36523.c"
rg -n 'elish|csot|boe|MIPI_DSI_FMT_RGB101010|bits_per_component|bits_per_pixel|data-lanes|dual.dsi|\.lanes\s*=|\.format\s*=' \
  "$K/drivers/gpu/drm/msm/dsi" "$K/drivers/gpu/drm/panel" "$K/arch/arm64/boot/dts/qcom"
```

- **带宽与模式。** 活跃像素未压缩聚合下限为 `1600 × 2560 × 120 × 24 ≈ 11.80 Gb/s` 或 `× 30 ≈ 14.75 Gb/s`，未计消隐、封包、链路编码。用它估算未压缩有效负载，实际 DSC lane rate 需按 PPS、时序、拓扑及实际 PHY 算，C-PHY 与 D-PHY 分开。XR24 与 XR30 都是 32 bpp，FB 更换不能据此推算内存带宽增幅，实际取决于 DDR、互连、布局、合成路数与 DSC 配置。以 `modetest -M msm -c` 复核可用模式，并用 E 节日志对照 underflow。实测只有 120 Hz，避免强制降到 60 Hz 或试换 DCS 命令，以免黑屏或链路失稳。

## D. 验证本地 SDR tone mapping 与 Wayland 路径

### mpv 基线与 Vulkan 对照

在 GNOME Wayland 用户会话把 `clip` 设为本地已知 HDR10 或 HLG 文件的绝对路径。先运行 `mpv --list-options`、`mpv --vo=help` 确认本机接受这些参数。日志应显示源为 PQ／HLG，目标为 BT.709/sRGB，在播放中按 `i` 检查 dropped frames。收益是明确地在渲染阶段做 HDR→SDR，可比较高光、暗部与色偏。风险包括错标源、合成二次转换、掉帧或负载上升。

```sh
mpv --no-config --vo=gpu-next --target-colorspace-hint=no \
  --target-prim=bt.709 --target-trc=srgb --tone-mapping=auto -v -- "$clip"
mpv --no-config --vo=gpu-next --target-colorspace-hint=no \
  --target-prim=bt.709 --target-trc=srgb --tone-mapping=auto \
  --gpu-api=vulkan --gpu-context=waylandvk -v -- "$clip"
```

保持片段、场景、亮度和窗口状态一致，核对两次日志实际选用的 API/context。若基线已是 Vulkan/waylandvk，这两次无法构成 A/B，可在本机确认支持后用 OpenGL/Wayland 作对照。Vulkan 切换只改变渲染路径，下游 HDR 能力须独立验证。`--target-colorspace-hint=auto`／`yes` 仅用于相容 WSI／Wayland 配合，必要时用 `WAYLAND_DEBUG=client` 前缀观察 surface image description。提示成功仅说明 surface 描述，输出与直扫仍要查 E 节。当前避免强逼 `pq`／BT.2020。退出播放器或移除临时参数即可回滚。[mpv 手册](https://mpv.io/manual/master/)

### GStreamer 与 Vulkan／DXVK 检查

- **GStreamer。** 先用 `gst-inspect-1.0 waylandsink` 检查本机插件，再在 Wayland 会话用 `GST_DEBUG=waylandsink:6 gst-launch-1.0 -v playbin uri=file:///ABS video-sink=waylandsink`，其中 URI 换为本地片段的绝对文件 URI。观察协商出的 `P010`、`colorimetry`、`mastering-display-info`、`content-light-level`，从解码器到 sink 逐跳核对字段是否保留。1.28 发布说明记录 `waylandsink` 元数据改动，实装插件能力及协商结果仍待查。收益是定位元数据丢在哪一段，风险是把 `videoconvert`、改 caps 或 P010 当成 tone mapping。只有证实管线中有显式 tone-map element 且其输入输出正确后才使用该方案，否则用 mpv 基线。停止临时进程即可回滚。[GStreamer 1.28 发布说明](https://gstreamer.freedesktop.org/releases/1.28)
- **Vulkan／DXVK。** 用 `vulkaninfo` 核对实际 Wayland surface 的 format/colorspace pair，以及 `VK_EXT_swapchain_colorspace`／`VK_EXT_hdr_metadata` 的支持。若输出无 Wayland surface 记录，能力仍待查。`VK_EXT_hdr_metadata` 提供元数据，像素编码仍由应用与 swapchain 选择。`DXVK_HDR=1`／`dxgi.enableHDR=True` 只改变应用看到的 HDR 能力，需查实装 DXVK 版本、实际 WSI 和应用日志。收益是定位应用与 WSI 的能力差异，风险是强开后输出错色或过亮。当前仅做能力查询。若将来获准在相容端到端链路上试验，用一次性环境变量或临时配置，退出后移除变量或恢复配置。[Vulkan HDR 元数据扩展](https://docs.vulkan.org/refpages/latest/refpages/source/VK_EXT_hdr_metadata.html) · [DXVK 配置](https://github.com/doitsujin/dxvk/raw/refs/heads/master/dxvk.conf)

## E. 从只读观察到隔离验证

1. **先读 connector、plane 和桌面状态。** 在设备本地 GNOME Wayland 会话用以下命令。若查询因权限不足而失败，只在本机获准后提升权限读取。用 sysfs 中匹配的实际 connector 名替换 `cardX-DSI-1`。EDID 长度以读出的字节计，sysfs 虚拟文件的 `test -s` 不可靠。收益是核实当前基线，风险是读错卡或把 EDID 空当成面板物理能力结论。

   ```sh
   modetest -M msm -c -e -p -f
   gdctl show --verbose
   ls /sys/class/drm
   edid=/sys/class/drm/cardX-DSI-1/edid
   if [ -e "$edid" ]; then
       wc -c < "$edid"
       edid-decode "$edid"
   fi
   ```

   `wc` 为 0 时，解码无数据属预期。期望对照实测的 connector 属性、唯一模式和 Mutter 报告的 color mode。

2. **追踪活动 FB。** 从 `/sys/class/drm` 确认 DSI 所在卡，读取 debugfs 各候选目录的 `name` 并匹配设备后，将 `N` 设为对应目录号，勿猜卡号。以有权限的本机 Bash 执行 `sudo cat /sys/kernel/debug/dri/$N/{name,state,framebuffer}`。若节点不存在或无权读取，记录缺口。依 `state` 顺序跟踪 connector → CRTC → primary plane → 活动 FB ID，在 `framebuffer` 对应条目核对 format/modifier，`modetest -f` 可能缺格式。收益是直接验证扫描输出所用缓冲。风险是把 overlay 或截图当作活动 primary FB。对截图用 `file`／`identify -verbose` 只可验证截图封装。以 `journalctl -k -b | grep -Ei 'dpu|dsi|underrun|underflow|timeout|vblank|bandwidth'` 对照测量时段的内核日志。

3. **维护窗口隔离测试 XR24 与 XR30。** 仅在未来获准的维护窗口，已退出图形会话并具备现场恢复通道时进行。先读 `modetest -h` 确认本机语法，按实际 KMS 数据填 `conn`、`crtc` ID，核对 mode 名。用 `sudo modetest -M msm -a -s "$conn@$crtc:1600x2560@XR24"` 做基线，再用 `sudo modetest -M msm -a -s "$conn@$crtc:1600x2560@XR30"`，必要时用本机确切 mode 名替换示例。保持同一时序与测试条件。在测试仍活动时读取上一步的 FB 和日志。atomic 成功、活动 FB 为 XR30 且观测期无 underflow，可证该组合能扫描输出 XR30 FB。`EINVAL` 按 allocator → AddFB2 → atomic 的失败阶段拆查，`busy` 优先查 DRM master 是否仍被会话占用。风险为黑屏或会话中断。结束每次测试释放 master，恢复原图形会话并复查 120 Hz 和显示正常。

4. **验证 wire 与光学输出。** 在有厂商资料和测量条件时，按实装变体核对 DSI host 配置、DSC PPS 与面板 DCS 寄存器，取得可解释的寄存器读回或链路分析，确认线上格式与有效位深。用光度计／色度仪测峰值、黑位、EOTF、色域。固定曝光 RAW／高速实拍只辅助观察断阶、FRC、闪烁。收益是直接验证物理输出，风险是把相机处理、测试图或截图当成测量。需记录测试图编码、亮度设置和链路条件，尤其勿因测试擅改 panel DCS。

## F. 按收益与风险排序并保留回滚

只读基线以 Mutter 51.2 源码为版本对照。用 monitor 的 color mode 门控解释 `gdctl` 输出，用 GBM／EGL 的候选格式及回退逻辑对照活动 FB。`MUTTER_DEBUG=kms,color` 选择 KMS 与色彩诊断 topic，当前会话先用 E 节的只读查询。[51.2 monitor](https://raw.githubusercontent.com/GNOME/mutter/51.2/src/backends/meta-monitor.c) · [51.2 原生 GBM／EGL](https://raw.githubusercontent.com/GNOME/mutter/51.2/src/backends/native/meta-onscreen-native.c) · [51.2 debug topic 源码](https://raw.githubusercontent.com/GNOME/mutter/51.2/src/core/util.c) · [Mutter 调试文档](https://github.com/GNOME/mutter/blob/main/doc/debugging.md)

| 顺序 | 命令／配置 | 收益 | 风险与验证 | 回滚 |
|---|---|---|---|---|
| 1. 只读基线 | `modetest -M msm -c -e -p -f`、`gdctl show --verbose`、E 节 EDID／debugfs 查询 | 确认 connector、桌面 color mode 和活动 FB。 | 低风险。匹配同一卡和活动 FB ID，权限不足时记录缺口。 | 停止查询，退出临时提权会话（如有），无显示状态需恢复。 |
| 2. mpv SDR | 用 D 节 `--no-config` 基线与 SDR 目标参数。 | 用现有面板观看 HDR 片源，保留可读的高光与暗部。 | 核对源 PQ／HLG、BT.709/sRGB 目标、掉帧与观感。 | 退出 mpv，恢复原启动参数。 |
| 3. Wayland／Vulkan A/B | 同片段临时加 `--gpu-api=vulkan --gpu-context=waylandvk`。 | 比较两条渲染路径的稳定性、掉帧和颜色。 | 可能发生 context 不可用或性能回退。核实实际 API，再比日志与画面。 | 退出并移除两项 API/context 参数，重开 SDR 基线。 |
| 4. 维护窗口 XR24／XR30 | 按 E 节隔离执行 `modetest -a -s` 两种格式。 | 确认指定模式的深色 FB 能否成功扫描输出。 | 可中断显示。确认 atomic 结果、活动 FB/modifier 与 underflow 日志。 | 退出测试释放 DRM master，恢复原图形会话及原模式，核对画面。 |
| 5. 资料齐全后再评估原生 HDR | 先按 C 节核对目标设备的确切内核、运行 DTB 与面板身份，再查 DSI／DSC 实况和面板亮度／EOTF／色域。只在 Mutter 列出 BT2100 后按 B 节 `gdctl set --verify`。 | 确定原生 HDR 是否具备端到端验证条件。 | 实际应用有错色或黑屏风险。配置校验、KMS 状态、链路与仪器读数各自验收。 | 校验本身无状态变化。若另获授权实际应用，按事前保存的完整布局恢复 `default`、原 mode/scale/transform，并重查会话。 |

**当前不建议**伪造 EDID／HDR 元数据、强开 10-bit 或编造 60 Hz 等刷新选项，也不建议把 `DXVK_HDR=1` 当成显示输出方案。能力验证依次采用活动 FB、链路配置和仪器读数。
