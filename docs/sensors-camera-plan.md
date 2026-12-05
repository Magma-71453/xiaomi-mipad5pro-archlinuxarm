# 传感器与相机

传感器与相机都已实机跑通，但只到"能出数据"这一层：自动旋转可用，相机只有 RAW 抓帧与 libcamera 单帧/live 取帧，没有自动对焦，也没有应用级拍照链路。

## 传感器

数据链：物理传感器 → SLPI（`sensor_process`）→ QRTR/QMI service 400 → libssc → iio-sensor-proxy → GNOME。加速度计/陀螺仪/光感都在 DSP 上，没有内核 iio 驱动可写。

| 组件 | 作用 | 位置 |
|---|---|---|
| hexagonfs | DSP 需要的 socinfo、sensors/config、registry | `scripts/fetch-hexagonfs.sh` → `/usr/share/qcom/sm8250/Xiaomi/elish` |
| hexagonrpcd | FastRPC 守护进程，暴露 `/dev/fastrpc-sdsp` | `scripts/build-hexagonrpcd.sh` |
| libssc | 用户态 SSC 库（本地补丁版） | `packages/local/libssc` |
| iio-sensor-proxy | D-Bus SensorProxy（本地补丁版） | `packages/local/iio-sensor-proxy` |
| elish-autorotate | 读 libssc 样本判定方向并调 elish-rotate | `configs/rootfs/usr/local/bin/elish-autorotate`，用户级 unit |

关键约定：

- hexagonfs 固定提交 `51e9ac8`（`lujianhua/xiaomi-elish-firmware`），现场数据 28 MB / 289 文件，由脚本抓取，固件不入库。
- registry 必须用本机 `/persist` 数据覆盖固件默认值：它按 msm-id/board-id 索引，跨机复制直接失败。
- iio-sensor-proxy 只有 static unit、不带 D-Bus 激活文件，构建器必须显式建 `multi-user.target.wants` 链接，否则传感器对 GNOME 不可见。
- 排障时 QRTR socket 建好后用 `getsockname` 取本地节点，不要显式 bind（现场 EINVAL）。

检查：

```sh
systemctl status hexagonrpcd-sdsp iio-sensor-proxy
monitor-sensor
elish-accel-status      # DSP 样本、设备系换算、推断/实际 transform
```

实机结果：`HasAccelerometer=true`、`HasAmbientLight=true`，加速度计约 3 Hz、模长 ≈ 9.9 m/s²，四方向旋转与触摸方向一致。根因链（claim 竞态、udev 挂载矩阵、竖屏符号）记录在 bug.md B-162。

## 相机

硬件：后置主摄 OV13B10（CSIPHY1 → CSID1 → VFE1 RDI0 → `/dev/video3`），前置 OV8856（csiphy4 → `/dev/video0`）。景深副摄（Hi556 / S5K5E8YX 两种供应商变体）在 DTS 中 disabled，并摘除两侧 endpoint——只 disable 节点仍会让未绑定远端阻塞 CAMSS async 完成。

| 步骤 | 说明 |
|---|---|
| 驱动匹配 | `0003-ov13b10-dt-match.patch` 增加 OF 匹配，媒体图出现 `ov13b10 20-0010` |
| 景深摘除 | `0004-elish-depth-detach.patch`；两款面板共享该 dtsi，景深并未因此可用 |
| 抓帧 | `elish-cam-raw` 按 media graph 解析 csiphy/csid/rdi/video，自动设格式、连链路、抓帧 |
| libcamera | 需 `cma=256M` cmdline + `/dev/dma_heap/linux,cma` 别名（tmpfiles 建） |

```sh
elish-cam-raw -s ov8856 -d 3280x2464     # 前置
elish-cam-raw -s ov13b10 -d 4208x3120    # 后置
cam -l                                   # 列表顺序随探测变化，取帧前先查
```

**EPIPE 的两个来源**：传感器 pad 是 `SGRBG10_1X10`，写成 `SGBRG10_1X10` 会失败；视频节点默认仍是 UYVY，必须 `--set-fmt-video=pixelformat=pgAA`，只改 subdev pad 不够。

**危险操作**：流水线活跃时用 media-ctl 拆链路会触发 camss use-after-free 并立即重启。工具已改为 busy 时拒绝、不拆链路。

实机结果：前置 3280×2464 输出 10,131,968 B，后置 4208×3120 输出 16,423,680 B，前后任选顺序连续抓帧均成功，连续抓帧本身不引起重启。

## 限制

- 自动对焦（CN3927 马达）与视频通话链路未做。
- 景深副摄不可用；SM8250 主线没有可用的 VFE480 processed YUV/RGB 输出，不要在这条路上耗时间。
- `CONFIG_DMABUF_HEAPS_SYSTEM=y` 会导致内核无法启动（三次尝试均只亮背光并回落 fastboot），已改用 CMA + 堆别名。
- 相机不是"日常可用"：没有自动曝光/对焦调优，只有 RAW 与 libcamera 取帧。

## 参考

- 设备树与固件：[pmOS elish](https://wiki.postmarketos.org/wiki/Xiaomi_Mi_Pad_5_Pro_(xiaomi-elish))、[elish-firmware](https://github.com/lujianhua/xiaomi-elish-firmware)
- 传感器栈：[m2172 vendor-data](https://github.com/meizu-m2172-mainline/vendor-data)、[gts6l SENSORS.md](https://raw.githubusercontent.com/Bentlybro/gts6l-mainline-linux/master/docs/SENSORS.md)
- 相机：[proyy/xiaomi-nabu-camera](https://github.com/proyy/xiaomi-nabu-camera)、[lmi CAMERA_BRINGUP](https://github.com/ccc007ccc/linux-sm8250-xiaomi-lmi/blob/master/lmi/CAMERA_BRINGUP.md)

注意 nabu 是 SM8150：传感器寄存器配置可借，CAMSS/CSIPHY 驱动不能照搬。
