# elish（Xiaomi Pad 5 Pro）传感器 & 相机修复执行方案

## 0. 开工前必须确认的三件事

1. **设备身份**：elish = SM8250-AC（骁龙870）。5G 版 enuma 与它共用同一份
   `sm8250-xiaomi-elish-common.dtsi`，可直接借用其 DTS 写法。
2. **相机硬件**：后置主摄 OV13B10 + CN3927 对焦马达；前置 OV8856；
   景深副摄有 Hi556 与 S5K5E8YX 两种供应商变体 —— **先确认你手上机器是哪一种**。
3. **传感器不是内核 iio 驱动**：加速度计/陀螺仪/光感/指南针全部挂在 SLPI DSP 上，
   数据链是 `传感器 → SLPI → QRTR/QMI → libssc → iio-sensor-proxy → 桌面`。
   不要试图去写内核驱动，那是死路。

---

## 1. 传感器（自动旋转 / 自动亮度）

目标：把这条链在 Arch 上补齐并跑通：
物理传感器 --I2C--> SLPI (sensor_process) <--QRTR/QMI service 400--> libssc --> iio-sensor-proxy --> GNOME


### 执行步骤

1. 取出 elish 的 hexagon 固件（hexagonfs），放到系统固件目录。
   参考 `lujianhua/xiaomi-elish-firmware`（含 `hexagonfs/`）。
2. 编译安装 `hexagonrpc`，让它提供 `/dev/fastrpc-sdsp` 访问。
3. 编译安装**带 ssc 补丁的** `iio-sensor-proxy`（postmarketOS 有专门的 ssc 分支）。
4. 安装 `libssc`；创建 `fastrpc` 用户/组；写 udev 规则让该用户可打开 `/dev/fastrpc-sdsp`。
5. 用 systemd override 让 `hexagonrpcd` 指向 elish 固件目录；
   用 socinfo 软链接做 msm-id 映射。**完整模板照抄魅族 m2172 的 vendor-data/install.sh，把机型数据换成 elish。**
6. **关键**：从你自己机器 `/persist/sensors/registry/registry/` 抽取 registry 文件。
   这些文件按 msm-id/board-id 索引，**绝对不能从 nabu 或 m2172 复制**。
7. 启动顺序：`hexagonrpcd-sdsp` 先起 → `iio-sensor-proxy` 后起。
   用 `monitor-sensor` 验证：应能看到加速度计、光感事件。
8. 加固：给 hexagonrpcd 设 `Restart=always`。已知问题——suspend 后 QRTR 节点消失，
   `iio-sensor-proxy` 不会自动重新发现，需脚本在 resume 后重启它。

### 直接可抄的参考

- **nabu**（小米平板5，SM8150）：传感器栈已跑通，自动旋转/亮度可用，依赖 hexagonrpcd。
  `Kumar-Jy/xiaomi-nabu-ubuntu`
- **m2172**（魅族，SM8250）：栈与 elish 完全相同，有逐步安装说明。
  `meizu-m2172-mainline/vendor-data`
- **原理与四层栈**：`gts6l-mainline docs/SENSORS.md`

---

## 2. 相机

分两层做，**先驱动层点亮 RAW，再用户态成像，最后自动对焦**。

### 2.1 内核 / 驱动层

1. 以 **lmi（Redmi K30 Pro，同为 SM8250）** 为模板，目标是走通标准 V4L2 RAW RDI 链路：
OV13B10 -> CSIPHY1 -> CSID1 -> VFE1 RDI0 -> /dev/video3

验收标准：`/dev/video3` 输出 RAW10 Bayer，fourcc `pgAA` / `V4L2_PIX_FMT_SGRBG10P`。
2. 主线 `ov13b10` 驱动原本只匹配 ACPI，需改成设备树匹配（ARM 改法见
`nondescriptpointer.com/articles/fairphone-6-wide-camera-linux`）。
3. **重要限制**：SM8250 主线内核没有可用的 VFE480 processed YUV/RGB 输出，
`vfe480_yc_pp_chain_configured()` 保持关闭，不要浪费时间 attempting ISP 直出。
4. 从 elish 上游 DTS 核对 OV13B10 的 CSIPHY 通道和 I²C 地址——
nabu 是 SM8150，**传感器寄存器配置可借，CAMSS 驱动不能照搬**。
若发现 elish 的通道/地址与 lmi 不同，lmi 的链路配置需要改。

### 2.2 用户态（最接近可直接迁移）

主力参考 `proyy/xiaomi-nabu-camera`（模组与 elish 完全一致：OV8856 + OV13B10/CN3927）：

- 私有 libcamera 放 `/opt/.../runtime`，不替换系统 libcamera 共享库。
- 它用 `dpkg-divert` 替换 PipeWire 的 GStreamer provider —— **Arch 上改成 pacman hook
或直接放文件**，并注意 merged-usr（`/lib → usr/lib`）。
- systemd unit：`nabu-camera-prepare.service`（开机加载模块/权限/校准）、
`nabu-camera-bridge.service`。
- **把 EEPROM 校准数据换成 elish 自己的**，不能沿用 nabu 的。

自动对焦最后做：借 `DavidMastrenet/nabu-ubuntu` 的方案（基于 Robin Snyder 的
hotdog-linux-bringup adaptation）+ CN3927 固件。

### 2.3 执行顺序（不要跳步）

1. 点亮 OV13B10 RAW RDI，确认 `/dev/video3` 出 `pgAA`。
2. 移植 libcamera 用户态 + elish EEPROM 校准，先做前置 OV8856（固定焦点，简单）。
3. 做后置 OV13B10 预览/拍照。
4. 按实机模组给景深副摄选配置（Hi556 或 S5K5E8YX）。
5. 最后接 CN3927 自动对焦。

---

## 3. 最容易踩的坑（按踩中概率排序）

1. **固件按机型索引**：libssc registry 和相机 EEPROM 都必须是 elish 本机原件，
跨机复制直接失败。这是迁移中最高失败点。
2. **nabu 平台不同**：SM8150 vs SM8250，内核 CAMSS/CSIPHY 驱动不可复用。
3. **景深供应商变体**：先确认硬件再配，否则副摄起不来。
4. **Arch 打包差异**：Debian 的 dpkg-divert / 路径要改成 Arch 等价做法。
5. **suspend 后传感器消失**：QRTR 节点丢失后 iio-sensor-proxy 不会自动重发现。
6. **VFE480 死路**：别在这上面耗时间，主线目前只能走 RAW RDI。

---

## 4. 参考速查

- 平台/DTS：[pmOS elish wiki](https://wiki.postmarketos.org/wiki/Xiaomi_Mi_Pad_5_Pro_(xiaomi-elish)) · [enuma DTS patch](https://lists.freedesktop.org/archives/dri-devel/2026-August/586619.html) · [Armbian elish.conf](https://github.com/armbian/build/blob/main/config/boards/xiaomi-elish.conf)
- 硬件清单：[elish proprietary-files.txt](https://raw.githubusercontent.com/web1n/android_device_xiaomi_elish/lineage-23.2/proprietary-files.txt)
- 传感器：[gts6l SENSORS.md](https://raw.githubusercontent.com/Bentlybro/gts6l-mainline-linux/master/docs/SENSORS.md) · [m2172 vendor-data](https://github.com/meizu-m2172-mainline/vendor-data) · [Kumar-Jy nabu-ubuntu](https://github.com/Kumar-Jy/xiaomi-nabu-ubuntu) · [elish-firmware](https://github.com/lujianhua/xiaomi-elish-firmware)
- 相机：[proyy/xiaomi-nabu-camera](https://github.com/proyy/xiaomi-nabu-camera) · [DavidMastrenet/nabu-ubuntu](https://github.com/DavidMastrenet/nabu-ubuntu) · [lmi CAMERA_BRINGUP.md](https://github.com/ccc007ccc/linux-sm8250-xiaomi-lmi/blob/master/lmi/CAMERA_BRINGUP.md) · [Fairphone 6 OV13B10](https://nondescriptpointer.com/articles/fairphone-6-wide-camera-linux)
