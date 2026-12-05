# archlinux-gnome 唯一缺陷台账

**结论：本分支为 xiaomi-elish / SM8250 的 drzee Arch Linux aarch64 + GNOME 51.2 重写用户空间；沿用 main 的硬件修复，不沿用旧桌面验收结论。** main 保留范围为 configs/kernel 的 config、0001/0002 与 fragments；UCM/MAC/充电等有效硬件处置在新 rootfs 重新落仓。

实机已验收的项目（GDM→GNOME 51.2、面板与背光、色彩模式切换、Wi-Fi/BT 与派生 MAC、PipeWire 通路、日志 tmpfs 与 fstrim、首启 keyring、触摸键盘开关、iio-sensor-proxy）记录在 [docs/device-verification.md](docs/device-verification.md)；**仍未验收**：触摸键盘实际弹出、音频听感、自动旋转行为、GDM greeter、挂起恢复、性能续航。主机 bootstrap 验签/解析与六步测试不等于未验项已通过。旧台账压缩为仍有效的风险与修复索引，完整旧记录可从 Git 历史查阅；不复制3348行旧文、不复用旧编号。旧最大 B-148，新增从 B-149 起。本文是唯一状态源，docs/research/known-issues.md 仅索引。

## 状态口径

| 标记 | 含义 |
|---|---|
| 历史设备证据 | main 曾有实测，只说明旧硬件结论，不代表当前镜像通过 |
| 配置已落仓 | 当前代码/配置存在，可静态核对，不代表设备运行 |
| 主机已验证 | 明确给出当前主机命令与输出，不接设备 |
| 待设备验证 | 本分支设备侧未执行，不得写成已修复验收 |

## 仍有效的历史条目

| 编号（原义不变） | 现象 | 根因 | 当前处置/真相源 | 验证状态 |
|---|---|---|---|---|
| B-033 重启后 Wi-Fi 消失/全零 MAC | wlp1s0不能拉起 | ath11k提供全零MAC | wlp-mac.service在NM前调用elish-wlan-mac，按本机身份派生兜底；configs/rootfs/usr/local/bin/elish-wlan-mac:18-37 | 历史原因保留；配置已落仓；当前实际地址待设备验证 |
| B-034 扬声器只有左声道 | 8 amp全播左声道 | CS35L41 RX selector不是slot序号，未按左右组设置 | 左组0、右组2；configs/kernel/patches/0001-sm8250-per-codec-tdm-slots.patch:8-28 | main历史寄存器/听音证据；仓库分支错位由B-159纠正，2026-12-05设备声道寄存器复验通过 |
| B-036 扬声器音量偏小 | 手动增益开流后被覆盖，软件放大失真 | UCM启用重置旧增益822/18 | 8 amp Digital=913/Analog=20，DSP+DRE；configs/rootfs/usr/share/alsa/ucm2/Xiaomi/elish/HiFi.conf:1-75 | main历史声学证据；配置已落仓；本分支声学待设备验证 |
| B-047 BT无适配器 | hci0存在但bluetoothctl无controller | 无效BD_ADDR使mgmt不发布index | elish-bt-mac.service每次probe写合法派生地址；configs/rootfs/usr/local/bin/elish-bt-mac:1-30 | 历史原因保留；当前index/地址待设备验证 |
| B-050 BT外设不自动重连 | paired+trusted外设启动后未连接 | 部分键鼠不主动page主机 | root unit对trusted外设有界重试；configs/rootfs/usr/local/bin/elish-bt-autoconnect:20-42 | 配置已落仓；外设唤醒/重连待设备验证，不保证唤醒睡眠外设 |
| B-051 BT/Wi-Fi固定地址撞号 | 同镜像多设备地址相同，配对可能漂移 | 硬编码通用地址 | serial→SoC serial→machine-id；bt/wlan分域，本地管理单播；configs/rootfs/usr/local/bin/elish-mac-address:24-55 | 配置已落仓；多机唯一性/重启稳定待设备验证 |
| B-059 仓库rootfs漂移 | 重建丢修复，包括right_slot错误 | 仓库/设备/文档不一致 | rootfs是真相源，right_slot=2；configs/rootfs/etc/modprobe.d/50-snd-soc-sm8250.conf:3-6；pacman改为当前drzee，不能恢复旧源 | 当前静态配置核对；新镜像与设备一致性待设备验证 |
| B-097 EVIOCGRAB单节点防护不足 | KEY_POWER经未抓取节点触发真实关机 | 抓取一个节点不能保护所有电源键来源 | 保留logind HandlePowerKey策略；configs/rootfs/etc/systemd/logind.conf.d/10-power-key.conf:1-3；禁止远程注入KEY_POWER | 原义保留；GNOME电源键行为待设备验证；此号不是suspend问题 |
| B-121 充电功率被记录成一半 | 单包功率被当整机功率 | 双bq27z561电量计，只读一颗；PM8150B不含泵支路 | 枚举所有type=Battery，双包功率求和；电荷泵控制见configs/rootfs/usr/local/bin/elish-fastcharge:4-14 | main双包/库仑历史证据；GNOME电池显示、功率与温升待设备验证 |
| B-131 麦克风缺ADC独立开关 | capture全零，共享FE还可能冲突 | ADC1/ADC4未上电；播放与采集需独立FE | ADC开关+MultiMedia2，PCM capture device1；configs/rootfs/usr/share/alsa/ucm2/Xiaomi/elish/HiFi.conf:79-86、198-241；kernel 0002 | main历史合成音与真人语音证据；当前录音待设备验证 |
| B-132 PipeWire麦克风底噪 | 默认24位路径大量满量程噪声 | S24_32默认格式与该capture不适配，具体实现点未定位 | 仅Mic source强制S16LE；configs/rootfs/etc/wireplumber/wireplumber.conf.d/61-elish-mic-format.conf:1-10 | main历史硬件/声学对照；当前GNOME声学待设备验证 |
| B-145 sload损坏大文件导致黑屏 | 文件大小不变但ELF数据坏，PID1/桌面起不来 | sload路径曾损坏大文件；仅fsck不检内容 | 非零退出fail-closed；root+loop+tar替代路径，最终大型ELF逐文件比较并更新清单；scripts/build-rootfs.sh:1133-1149；scripts/make-f2fs-image-root.sh:2-10 | 历史损坏已知；当前主机测试通过不覆盖完整镜像数据，刷写放行待核验、实机待设备验证 |
| B-148 rootfs丢库导致PID1退出 | 首启扩容后库缺失、PID1失败 | 历史目录页及同一2MiB段数据损坏；损坏始于哪次写/读尚未判定，不能仅归因面板 | 保留扩容前只读预检，失败不扩容、不挂载；以完整归档核对内容；configs/initramfs/init:145-211 | 历史教训保留；当前完整镜像与设备启动待设备验证 |

**suspend/resume 从未验证**，不能把关屏当挂起；这不是B-097的旧含义，也不将其重新编号成“已修”。挂起前必须具备现场恢复路径，本轮不执行。详见 [电源](docs/power-charging.md)。

## 本分支新增：设备验收缺口

| 编号 | 现象/验收缺口 | 根因/当前认知 | 当前处置 | 验证状态 |
|---|---|---|---|---|
| B-149 GDM首启未实测 | 尚无真实Wayland自动登录证据 | 新rootfs/GDM装配未在设备启动，不断言已有崩溃根因 | GDM自动登录elish、graphical.target；查gdm日志与会话类型 | **待设备验证** |
| B-150 GNOME OSK未实测 | dconf=true但触摸输入未确认 | 配置值不能证明焦点/触摸输入链可用 | 用户会话查gsettings，实际触摸输入框和按键 | **待设备验证** |
| B-151 自动旋转未实测 | 无四方向画面/触摸一致性证据 | mount-matrix存在不等于sensor链启动；三仓无hexagonrpcd | 参见 B-160 的 FastRPC 服务与 SSC 后端装配 | **待设备验证** |
| B-152 stable-ssid与实际MAC未实测 | 同SSID稳定/不同SSID不同尚未确认 | NM本地秘密、profile显式设置与驱动兜底分层 | stable-ssid+scan random；分别核对初始/连接/扫描地址和BT index | **待设备验证** |
| B-153 keyring首启未实测 | 设备init/populate/add/lsign尚未运行 | 主机验bootstrap签名不等于设备keyring可用 | elish-pacman-keyring.service，成功才marker；核对指纹与日志 | **待设备验证** |
| B-154 GNOME音频声学未实测 | 新包组合的声道/音量/底噪/全双工无证据 | 保留硬件配置不等于新会话运行已通过 | 按audio.md低音量起测、S16LE录音、全双工与重启回归 | **待设备验证** |

## B-155 包内组所有权被拍平成0:0

**状态：已在主线修复；主机已验证（协调者提供，2026-12-04），设备待设备验证。**

| 项目 | 结论/证据 |
|---|---|
| 现象 | 旧镜像/usr/lib/dbus-daemon-launch-helper为root:root 4510，bootstrap原件为0/81（messagebus）4110；/usr/bin/wall、write由0/5（tty）变0/0；/etc/polkit-1/rules.d由0/102（polkitd）变0/0。全镜像只剩gid 0与1000 |
| 根因 | build-rootfs解包--no-same-owner，打包又以--uid 0 --gid 0 --uname root --gname root拍平；make-f2fs再chown -R 0:0。fakeroot本可承载正确属主，对照fakeroot -- bsdtar -xpf后stat为0:81 4110 |
| 影响 | messagebus身份的dbus-daemon因helper的other位为---而无法exec；DBus特权激活失败，按需启动的iio-sensor-proxy与自动旋转随之受影响 |
| 修法 | bootstrap与包的有效载荷解包均改--numeric-owner --same-owner；归档改bsdtar -c --numeric-owner；删除collect_special_modes、apply_special_modes、make_tree_readable及make-f2fs递归chown/特殊位补偿，净删约110行 |
| 当前源码 | scripts/build-rootfs.sh:465、478-479、941-970；scripts/make-f2fs-image-root.sh:37-40；d09a20b |
| 验证边界 | 下列归档/镜像采样与直方图为协调者报告的主机证据，本轮文档执行者未重新生成镜像；设备DBus激活和旋转仍待设备验证 |
| 限制 | 归档仍跳过xattrs/ACLs，文件capabilities不随镜像保留；旧0/0拍平归档必须重建，单改解包方式不能恢复丢失的组所有权 |

| 主机采样对象 | 修复后numeric owner / mode | 归档与挂载镜像 |
|---|---|---|
| /usr/lib/dbus-daemon-launch-helper | 0/81，4110 | 一致 |
| /usr/bin/wall、/usr/bin/write | 0/5，2755 | 一致 |
| /etc/polkit-1/rules.d | 0/102，0750 | 一致 |
| /home/elish | 1000/1000 | 一致 |
| 归档gid直方图 | 93284×0；12×1000；2×5；981/977/972/971/81各1 | 协调者报告与bootstrap的9个非零组条目一一对应；此直方图与上面的单文件采样分别保留，不推断未报告条目 |

## B-156 特殊位恢复表达式拼接错误

**状态：已修复，主机已验证；补偿逻辑随后随B-155整体删除，设备待设备验证。**

| 项目 | 结论/证据 |
|---|---|
| 现象 | 镜像suid文件18→16、sgid 4→2；唯一同时带两位的/usr/bin/unix_chkpwd与/usr/bin/mount.cifs两位全丢 |
| 根因 | awk直接拼接(suid?u+s:空)与(sgid?g+s:空)，两者命中生成非法u+sg+s；chmod错误被2>/dev/null及容错吞掉，前面的chown已清特殊位 |
| 先行修复 | 7c52140分支输出u+s,g+s / u+s / g+s，不吞错；核对期望N与实际M，不符列差异并非零退出 |
| 最终处置 | d09a20b随B-155删除整段补偿；正确所有权下tar --numeric-owner -xpf已还原mode，不再保留多余修复路径；scripts/make-f2fs-image-root.sh:37-40 |
| 主机验证 | 协调者提供：修复版提取20个特殊位文件，与树20个完全一致；unix_chkpwd/mount.cifs为u+s,g+s。缺文件时requested=20 failed=1并列路径 |
| 设备验证 | 本分支真实特权调用、DBus激活及旋转仍待设备验证；本轮文档执行者未重跑旧补偿实验 |

## B-157 rootfs误用initramfs裁剪集，缺少完整驱动模块

**状态：根因已定位，修复后镜像主机已验证；触屏、蓝牙、音频仍待设备验证。** 2026-12-04的用户现场反馈只确认GNOME能进入、显示正常及以下故障，不构成其他设备项目通过的证据。

| 项目 | 结论/证据 |
|---|---|
| 现象（用户现场反馈，2026-12-04） | GNOME能进入、显示正常，但触屏完全无反应；elish-bt-mac报错且无hci0；音频无输出 |
| 根因 | rootfs的/lib/modules/7.3.0只有4个模块：panel-novatek-nt36523、panel-novatek-nt36532、panel-samsung-amb655x、panel-samsung-amsa26zp01；同内核modules.tar.zst有606个。构建时把build-release生成的initramfs裁剪集.build/modstage传给rootfs的--modules；显示所需面板模块恰好在内，不能据此判定完整模块已装 |
| 影响 | 缺nt36523_ts导致触屏不可用；缺hci_uart/btqca影响蓝牙；缺snd-soc-sm8250、soundwire-qcom、snd-soc-wcd938x影响音频；传感器iio/libssc相关模块链也未完整装入 |
| 修法 | rootfs必须用kernel产出的完整modules.tar.zst，输入契约为build-rootfs.sh --modules output/<date>/kernel/modules.tar.zst；.build/modstage只供initramfs，禁止用于rootfs |
| 源码分工 | scripts/build-rootfs.sh:20-23、827-853接收模块树/归档；scripts/build-release.sh:131-170生成裁剪集，:224仅传给initramfs；路径合法不等于内容完整 |
| 主机验证（协调者提供） | 新镜像模块数606，nt36523_ts/hci_uart/btqca/snd-soc-sm8250/snd-soc-wcd938x/soundwire-qcom均在；fsck的[Fail]匹配数0。本轮文档执行者未重建或挂载镜像 |
| 设备复验 | 需在另行授权并重刷linux后现场复验触屏、蓝牙、音频与传感器，仍标待设备验证；本轮不执行刷写，不将显示正常推广为硬件已通过 |

## B-158 fakeroot长会话stale stat截断rootfs归档，zstd检查仍通过

**状态：交付级缺陷，归档发布门禁已修复、主机已验证；设备侧修复效果待设备验证。** 以下2026-12-04主机故障与对照实验由协调者提供，本轮文档执行者未复跑构建或镜像实验。

| 项目 | 结论/证据 |
|---|---|
| 现象 | 非root+fakeroot正常构建，已传完整modules.tar.zst、--headers、--overlay；打包报bsdtar: Read error: 是一个目录并非零退出，但已写出的归档通过zstd -t |
| 截断证据 | tar --use-compress-program=unzstd -tf返回2，报“归档文件中异常的 EOF”；归档105485条、树117846条，缺home/elish/*、usr/local/bin/*、root/.ssh、srv/*及usr/share之后大量内容（含图标/字体） |
| 根因 | fakeroot按(dev,ino)维护伪元数据；长构建中临时文件创建/删除造成inode复用，目录stat可能返回过期类型。bsdtar把目录当普通文件open得到EISDIR并中止；zstd把已收到的部分封为合法帧，只校验压缩层无法发现tar截断 |
| 对照 | 同树使用新启动的fakeroot -- bsdtar -c ...手工连续4次正常，指向长会话状态积累；不把此对照当所有fakeroot构建必坏的结论 |
| 影响 | 旧机制可把坏归档交付或继续装入f2fs，装机表现为缺工具/用户配置/字体图标；归档哈希正确或zstd -t通过均不证明内容齐全 |
| 修法 | 先写归档.part；打包流水线成功后，zstd -t及tar -tf都必须返回0，再比较tar条目数与find树计数；不符列前12条路径差异并删临时文件；仅全部通过才改为正式文件名 |
| 构建建议 | 推荐root上下文：sudo env FAKEROOTKEY=1 bash scripts/build-rootfs.sh [options]；[options]需替换真实输入，不是本轮已执行命令。FAKEROOTKEY=1用于跳过自动fakeroot封装，不能单独在非root上下文设置冒充root |
| 当前源码 | scripts/build-rootfs.sh:8-12、1020-1054；本条针对归档.part，不与f2fs临时镜像混淆 |

| 主机验证（协调者提供） | 预期/实测结果 | 设备边界 |
|---|---|---|
| 模拟截断流 | zstd -t通过而tar报EOF；构建退出1、输出目录为空 | 非设备 |
| tar结构有效但少一文件 | 报tree=2 archive=1并指出缺失路径，不发布归档 | 非设备 |
| 真实树 | rc=0，tree=93306 archive=93306 | 只验证该次主机归档完整性，不能代替设备启动/硬件验收 |

## B-159 扬声器只有左声道：B-034修复加在未执行的TDM分支

**状态：已修复并在设备验证（2026-12-05，协调者提供现场证据）。** 本轮文档执行者未操作设备；该验证只覆盖本条声道修复，不扩大为全部音频验收。

| 项目 | 内容 |
|---|---|
| 现象 | 播放时8颗CS35L41全部出左声道、右声道无声，用户现场实测报告 |
| 直接证据 | 修复前设备/sys/kernel/debug/regmap/<amp>/registers的0x4820全部为00000100；正确应为i2c1=00000102（右）、i2c3=00000100（左） |
| 根因 | 0001-sm8250-per-codec-tdm-slots.patch曾将snd_soc_dai_set_channel_map循环放在PRIMARY_TDM_RX_0；elish扬声器dai-link的sm8250-xiaomi-elish-common.dtsi中reg为TERTIARY_TDM_RX_0（协调者所查内核树第1339行）。sm8250_snd_startup实际执行TERTIARY分支，原先只有fmt/sysclk，不设置RX声道；left_slot/right_slot未生效，功放保持上电默认0x00 |
| 为何此前认为已修 | B-034“双扬声器正常”来自当时本地树；提交的补丁却放进PRIMARY分支。历史设备结论不能证明仓库补丁会被执行，是B-059仓库↔设备漂移的又一实例；B-034原义不变，由本条纠正仓库修复状态 |
| 修法 | 将for_each_rtd_codec_dais循环从PRIMARY移至TERTIARY，含rx_slot = (amp_slot_mode == 1) ? j : ((j < 4) ? left_slot : right_slot)及snd_soc_dai_set_channel_map(codec_dai, 0, NULL, 1, &rx_slot)；PRIMARY保留fmt/sysclk。参数名与rootfs modprobe配置一致：tdm_slots/tdm_width/rx_mask/left_slot/right_slot/tx_mask/amp_slot_mode |
| 当前源码 | configs/kernel/patches/0001-sm8250-per-codec-tdm-slots.patch:73-102；configs/rootfs/etc/modprobe.d/50-snd-soc-sm8250.conf:3-6。DTS第1339行是所查内核源码树定位，不是仓库补丁文件行号 |
| 设备验证（2026-12-05，重启后） | 播放2秒立体声后读回：1-0040..1-0043=00000102，3-0040..3-0043=00000100，与历史正确值一致。snd_soc_sm8250为=m；仅更新模块文件，旧模块备份/tmp/old-sm8250.ko.zst后重启，未刷boot |
| 教训 | 先从DTS的reg确认实际case，再放机器驱动修复；补丁合入不等于分支执行。snd_soc_sm8250=m时修复只改变模块，Image.gz哈希不变不代表没编入 |

## B-163 Wi-Fi/BT 地址：稳定派生与分发适配

**状态：已解决。** 现象是「随机 MAC、Wi-Fi 与蓝牙时好时坏」。两块网卡的原因不同。

| 项目 | 现象 → 根因 → 处置 → 验证 |
|---|---|---|
| 蓝牙 | `rfkill` 显示 `Soft blocked: yes`，`bluetoothctl` 无可用控制器 | `systemd-rfkill` 把软封锁状态持久化在 `/var/lib/systemd/rfkill/`，某次控制器未就绪时被记成 `1`，之后每次启动都恢复封锁 | `elish-bt-mac` 在配置 BD_ADDR 前执行 `rfkill unblock bluetooth`；设备上的状态文件纠正为 `0` | 重启后 `Soft blocked: no`、`Powered: yes`、BD_ADDR `02:73:A7:E2:95:40`、0 个失败单元 |
| Wi-Fi 地址（分发缺陷） | 路由器侧看到同一设备地址会变 | 镜像默认 `wifi.cloned-mac-address=stable-ssid`，按 `SSID + /var/lib/NetworkManager/secret_key` 生成；secret_key 每次装机重新生成，且 GNOME 界面新建的连接不带显式 MAC，全部落到该策略 | 全局改为 `permanent`：直接使用接口自身地址，而该地址由 `wlp-mac` 从序列号派生 | 清掉 profile 里的显式 MAC 后重启 NetworkManager，链路保持 `02:7e:d6:a7:1d:f5`、连接正常、地址不变 |
| 分发适配判据 | 同一镜像刷到不同机器、同一机器重刷、不同 SSID 三种情况 | 需地址唯一且稳定 | 序列号派生 → 每机唯一；`permanent` → 跨网络/跨重刷不变 | 本机实测；多机唯一性由序列号派生逻辑保证（派生为本地管理地址） |
| 保留项 | 扫描期随机地址 | 只影响扫描，不进入关联链路，也不泄露已分配地址 | 保持 `wifi.scan-rand-mac-address=yes` | — |
| 同步核对 | 74 个 overlay 文件逐一比对 | 需仓库/设备一致 | — | 仅 2 个构建期产物在设备上不存在（`packages.list`、`locale.gen.wanted`）；`resolv.conf` 为运行时生成、`locale.conf` 为本机自定义 |

## B-160 SDSP传感器栈与CAMSS RAW链路的实机结论

**状态：新镜像环境光与加速度计均已可用；前后相机RAW链路可连续出帧，且连续抓帧未引起重启（早前"抓帧后自发重启"的结论已由协调者复核推翻，见下表更正行）。** 以下均为协调者提供的2026-12-05设备实测，不记录连接地址；本轮文档执行者未复跑设备操作。本条更新已有B-160服务链条目，不重复分配编号。

### 传感器：新镜像环境光与加速度计均可用

| 项目 | 结果/现象→根因→处置→验证 |
|---|---|
| DSP崩溃（原症状） | PDM: service 'sensor_process' crash: SNS_REG_INIT:0x62:sns_registry_sensor.c:94:SNS_RC_SUCCESS == rc，随后qcom_q6v5_pas 5c00000.remoteproc: fatal error。sns_reg.conf读取hw_platform/platform_subtype/platform_subtype_id/platform_version四个socinfo属性，而主线socinfo仅暴露family/machine/soc_id/revision/serial_number |
| 修法 | 使用lujianhua/xiaomi-elish-firmware的hexagonfs作为hexagonrpcd served root，再以本机persist registry覆盖；含socinfo/hw_platform=ELISH、platform_subtype_id=2、platform_version=589824、40个sensors/config、155个registry以及dsp/、acdb/。固定提交51e9ac8cd91d88de43fb016530b9421a2713467a；现场数据28MB、289文件；固件不入库，由scripts/fetch-hexagonfs.sh:14-16、29-38抓取 |
| 服务修复后 | hexagonrpcd-sdsp active，NRestarts=0；自编静态qrtr-lookup探得SNS service=400 instance=1 node=9 port=12。QRTR socket创建后以getsockname取得本地节点，sq_port=QRTR_PORT_CTRL；不要显式bind，现场会EINVAL |
| iio-sensor-proxy 不再自启（新镜像回归，已修） | 重建后的镜像上 `iio-sensor-proxy` 为 `static/failed`，D-Bus 报 `The name is not activatable`，GNOME 看不到任何传感器。根因两条：该包**只提供 static 单元、不带 D-Bus 激活文件**，早先是别的路径把它拉起来的；而它被拉起时又曾因与 DSP 竞争而 SEGV 一次 | 构建器为它建立 `multi-user.target.wants` 链接（`scripts/build-rootfs.sh`），drop-in 加 `Restart=on-failure`/`RestartSec=5`/`StartLimitIntervalSec=0` | 新镜像实测：单元 `enabled/active`，`HasAccelerometer=true`、`HasAmbientLight=true`，无需人工干预 |
| iio-sensor-proxy（旧镜像历史） | SSC枚举到tcs3701 ambient_light（available yes）与Vector rotv（yes）。D-Bus为HasAmbientLight=true、HasAccelerometer=false、HasProximity=false、AccelerometerOrientation=undefined；CPU 0.9%。修复前曾100% CPU空转29分钟并被systemd超时SIGKILL，修复后不再空转 |
| 加速度计新镜像验收 | hexagonrpcd真正启动后，SSC注册lsm6dso；D-Bus实测HasAccelerometer=true、HasAmbientLight=true。无客户端claim时AccelerometerOrientation=undefined属正常，GNOME会claim；不再以该值判断加速度计不可用。此前“加速度计未解决”结论作废；旧镜像仅返回rotv/light的排查过程作为历史保留 |
| 历史排查已排除：列表与覆盖 | 固件版/persist版sensors_list.txt均含accel；不用persist、只用固件registry结果相同 |
| 已排除：registry/config | lsm6dso_0.accel、.accel.config、_platform.accel.fac_cal（144B）均在；sns_reg_config已登记lsm6dso_0.json与sm8250_lsm6dso_0.json |
| 已排除：地址/版本缓存 | slave_config地址104/106/107均无变化；sns_reg_version从version=4升到5被DSP接受，结果不变 |
| 历史调查方向（现已被新镜像结果取代） | 当时拟抓SNS diag/QMI或对照Android首次开机registry生成；mainline DTS无lsm6dso节点，该I2C由DSP独占。新镜像已证实SSC能注册，不能继续把旧排查方向写成当前阻塞 |
| 原服务链工作 | 保留此前AArch64 daemon构建/QEMU帮助、systemd单元verify及persist只读导入的主机验证背景；当前可用性以本表设备结果为准 |

### 相机：RAW可出帧，连续抓帧未触发重启

| 项目 | 结果/修法与验证 |
|---|---|
| 后置驱动绑定 | configs/kernel/patches/0003-ov13b10-dt-match.patch:7-18增加ovti,ov13b10 OF匹配，媒体图出现ov13b10 20-0010 |
| 景深链路 | configs/kernel/patches/0004-elish-depth-detach.patch:7-14、23-33、41-49将Hi556 camera@20置disabled并摘除两侧endpoint；仅disable节点仍会让未绑定远端阻塞CAMSS async完成。两款面板共享该dtsi；景深并未因此可用 |
| 后置RAW | /dev/video3（msm_vfe1_video0），pgAA，4208×3120，抓帧16423680B |
| 前置RAW | /dev/video0（msm_vfe0_video0），pgAA，3280×2464，抓帧10131968B；ov8856绑定csiphy4 |
| EPIPE来源一 | media_pipeline_start返回-32可因pad Bayer顺序不匹配：传感器为SGRBG10_1X10，不能写成SGBRG10_1X10 |
| EPIPE来源二 | 视频节点自身仍保留UYVY 1080p默认，需v4l2-ctl --set-fmt-video=...pixelformat=pgAA；只改subdev pad不够。此处省略号说明参数要求，不是可直接执行的命令 |
| 工具 | configs/rootfs/usr/local/bin/elish-cam-raw:10-19声明输入参数，从media graph解析csiphy/csid/rdi/video，自动设置格式/连链路/抓帧；协调者已用elish-cam-raw -s ov8856 -d 3280x2464抓前置 |
| 验收边界 | 已证实前后传感器RAW链路输出；不将其扩大为ISP处理、色彩/曝光质量、视频通话应用或景深相机已验收 |

### 新镜像验收结果

| 项目 | 本轮设备结果（协调者提供） | 结论/边界 |
|---|---|---|
| 同启动连续抓帧 | 前置ov8856 3280×2464输出10131968B，后置ov13b10 4208×3120输出16423680B；前置→后置、后置→前置两种顺序均实测 | RAW链路可出帧；不是相机日常可用验收 |
| 抓帧后自发重启（**结论已推翻**） | 起初把两次重启（现场04:01与04:02）归因于相机抓帧。复核`journalctl --list-boots`与`/proc/uptime`：04:03起连续运行至今，无第三次重启 | 两次重启均为人为因素：04:01为协调者主动`systemctl reboot`重置媒体图，04:02为旧版工具在流水线活跃时拆链路导致的camss崩溃。**相机连续抓帧本身不引起重启**，不要据此限制相机使用 |
| 活跃流水线拆链路（危险操作已验证） | 流水线活跃时用media-ctl拆链路会触发camss use-after-free并立即重启 | 禁止靠拆活跃链路恢复采集；工具已改为失败拒绝、不拆链路。configs/rootfs/usr/local/bin/elish-cam-raw:82-99记录原因与busy时退出 |
| 排障日志缺口 | 本轮/var/log由log2ram放在tmpfs，重启后上一轮journal全部丢失，现场无法回溯崩溃 | 这是本轮持久化结果，不代表配置声明的正常stop同步已实测有效；后续排障需在另行授权后临时落日志到持久分区，本轮文档任务不改日志配置 |

### 新镜像Wi-Fi冷启动缺陷：已修复部署

| 项目 | 现象→根因→修法→验证 |
|---|---|
| 现象 | 首启没有Wi-Fi开关；重启后正常 |
| 根因 | elish-wlan-mac只等10秒，冷启动ath11k加载amss.bin耗时更长；脚本退出1，wlp1s0保持全零，NetworkManager完全忽略该设备 |
| 修法 | 等待窗口10s→60s，设置地址后nmcli device set managed yes及reapply；新增wlp-mac.timer幂等重试并加入build-rootfs启用列表；提交fe71cca |
| 设备验证 | 协调者已部署并实测timer active/enabled，脚本幂等；不把此验证扩大为stable-ssid跨SSID、扫描空口或其他无线场景全部通过 |
| timer参数证据分层 | 协调者提供的现场参数为OnBootSec=45s、OnUnitInactiveSec=120s；本轮读取当前仓库生成段为OnBootSec=60s、OnUnitInactiveSec=120s（scripts/build-rootfs.sh:872-873）。保留现场与仓库两个来源，不把45s写成当前源码值；wlp-mac.timer位于生成逻辑，不存在静态overlay同名文件 |
| 当前实现 | configs/rootfs/usr/local/bin/elish-wlan-mac:23-43；scripts/build-rootfs.sh:888启用wlp-mac.timer |

## B-162 加速度计被枚举但零样本：SLPI 不产数据

**状态：已解决。加速度计本身一直是好的（约 3 Hz、模长 9.9 m/s²），坏在两处：`iio-sensor-proxy` 的 claim 竞态使它从不启用加速度计驱动，以及 udev 里的挂载矩阵只做 180° 翻转而没交换轴。两处修好后 `net.hadess.SensorProxy` 正常输出 `AccelerometerOrientation`/`AccelerometerTilt`。** 以下为协调者 2026-12-05 设备实测。

| 项目 | 现象 → 根因 → 处置 → 验证 |
|---|---|---|
| 现象 | `HasAccelerometer=true`、会话内 `ClaimAccelerometer` 返回成功，但 `AccelerometerOrientation`/`AccelerometerTilt` 恒为 `undefined`；会话内 `monitor-sensor` 只有 light/compass 事件，无任何 Orientation changed | 加速度计无样本 | 未修复 | 无法转屏 |
| GNOME 侧已排除 | `chassis-type=tablet`、`orientation-lock=false`、Wayland 会话 active、`libmutter-51.so` 含 `meta-orientation-manager.c`/`net.hadess.SensorProxy`/`AccelerometerOrientation` | 前置条件全部满足 | — | 问题不在 GNOME 配置 |
| 关键实测（推翻了早前结论） | 用 `ssccli --sensor accelerometer` 直接读：稳定输出 `X=6.70 Y=0.22 Z=7.30 m/s²`（模长≈9.9，即重力），约 3 Hz；同一时刻 `iio-sensor-proxy` 对同一个 suid 仍是 **0 条**消息 | **传感器与 DSP 正常，故障在被 iio-sensor-proxy 消费的那一层** | 绕开该层：`elish-autorotate` 直接读 libssc 的样本并驱动 mutter | 见下条 |
| 自动旋转实现 | 新增 `elish-autorotate`（Python，用户级 systemd 服务）：`ssccli` 采样 → 按 SSC `orient`（x=-y, y=-x, z=-z）换到设备坐标 → 带 settle 时间判定 transform → 调 `elish-rotate` 应用 | 需要一条不依赖 iio-sensor-proxy 的通路 | 已 enable 进 `graphical-session.target`，构建器用 `enable_user_unit_link` 固化 | 设备实测：真实姿态下保持 transform 0；用 `--invert-y` 制造倒置读数后屏幕真的转到 2，再跑一次转回 0；服务 `enabled/active` |
| 已排除的设备侧改动 | accel/gyro 的 `is_dri` 1→0（改轮询）；`slave_config` 试 104/105/106/107；`num_rail` 1→0；每次改后提升 `sns_reg_version` 让 DSP 重读 | 全部无效 | 均已回滚（`elish-qcom-rootfs` 重新生成 served root） | 结果不变 |
| 姊妹机型研究结论 | 上游 libssc 0.4.4 在 open/close 失败时 `g_task_return_boolean(task,FALSE)` **吞掉错误**，调用方无法得知失败原因（main 分支已改为 `g_task_return_error`）；研究同时给出 CMA/regulator/AP 侧 SPI 接管等候选 | 错误不可见是真实缺陷，但不是 accel 无样本的根因（打完补丁后无任何 open 错误） | 见下条 | 补丁后仍无样本 |
| 本地包与锁定 | 用 `packages/local/libssc/`（PKGBUILD + 12 处错误回传补丁）构建 `libssc 0.4.4-2`，设备 `pacman -U` 装入 | 需要锁定以免被源里 0.4.4-1 覆盖 | `configs/rootfs/etc/pacman.conf` 加 `IgnorePkg = libssc`；`scripts/build-local-pkgs.sh` 可复现构建 | 设备 `pacman -Q libssc` = 0.4.4-2；`pacman -Syu --print-format` 的升级计划中不出现 libssc |
| 替代方案（已实现并验证） | 由于自动旋转依赖不存在的样本，改为**手动旋转**：`/usr/local/bin/elish-rotate`（Python + GObject，调用 mutter `DisplayConfig.ApplyMonitorsConfig`，支持 next/normal/left/inverted/right/status） | 自动旋转短期不可得 | 已装到设备，并绑快捷键 `<Control><Alt>r`；系统级 dconf 见 `configs/rootfs/etc/dconf/db/local.d/10-elish-rotate` | 设备实测：`status` 读到 transform=0，`left` 后变为 1，`normal` 复位到 0；用户会话内 `gsettings get ... binding` 返回 `<Control><Alt>r` |
| 决定性证据（本轮新增） | 自写探针 `ssc-accel-probe` 复刻两条调用序列：单次 open 得 102 帧/4s；先 new+close 再 new+open（iio-sensor-proxy 的序列）同样得 102 帧；root 与普通用户都一样 | **libssc 与 DSP 完全正常，缺陷在 iio-sensor-proxy 内部** | — | 探针输出 `RESULT fresh samples=102` / `RESULT discover samples=102` |
| 加日志重建后定位 | 用源码重建 iio-sensor-proxy（ssc-support=enabled）并加分支日志：claim 到达时 `driver_exists=0 ht_size=0`（发现阶段尚未完成）→ 直接回成功、什么都不启用；稍后再 claim 得 `driver_exists=1 ht_size=1`，但驱动的 `set_polling` 始终没被调用（无 libssc `Enabling sensor` 日志） | 存在 claim 早于发现的竞态；且已发现设备后仍未走到 enable | 未修：需改 iio-sensor-proxy 的 claim/refcount 流程 | `SSCDBG ClaimAccelerometer driver_exists=0 ht_size=0` / `driver_exists=1 ht_size=1` |
| 当前可用交付 | `elish-accel-status` 一条命令打印：DSP 实时样本、设备系换算、样本推断的 transform、面板实际 transform、自动旋转与代理服务状态 | 让「加速度计在工作」可被直接看到 | 已装设备并实测 | 输出 `3 sample(s)`、`|g| = 9.89 m/s2`、`implies transform 0 = normal (landscape)`、`panel using transform=0`、`autorotate active` |
| 根因一：claim 竞态 | 重建并加日志后看到 claim 早于发现完成（`driver_exists=0`），客户端被记进表却从不启用传感器；此后任何 claim 都因 `g_hash_table_size(ht) != 1` 走「已激活」分支，**整段会话再也点不亮** | `iio-sensor-proxy` 把「已有客户端」当成「传感器已启动」 | 补丁：在该分支无条件调用 `driver_set_polling(sensor_device, TRUE)`（各驱动内已幂等） | 修后日志出现 `Enabling sensor (2286538866409242278 11115320498015681092) in 'continuous' mode` 与 `Accel sent by driver (quirk applied)` |
| 根因二：挂载矩阵 | 姿态恒为 `right-up` 而设备实际横放 | udev 里是 `diag(-1,-1,-1)`，只翻转不换轴；这块屏是横向原生而 IMU 旋转 90° 安装（SSC orient: x=-y, y=-x, z=-z） | 规则改为 `0, -1, 0; -1, 0, 0; 0, 0, -1` | 驱动收到 `0, -7, -6`，`AccelerometerOrientation` 由 `right-up` 变为 `normal`（与物理姿态一致） |
| 交付形式 | 两个补丁以本地 pacman 包分发 | 滚动源的 3.9-1 与 0.4.4-1 都含缺陷 | `packages/local/iio-sensor-proxy`（`-Dssc-support=enabled` + claim 补丁）、`packages/local/libssc`；`IgnorePkg = libssc iio-sensor-proxy` | 设备 `pacman -Q` 显示 `3.9-2` / `0.4.4-2`；`pacman -Syu --print-format` 不列出二者 |
| 竖屏方向（已由用户实机确认） | 换轴后横屏正确，但竖屏仍差 90° | 设备 x 轴符号应为 `+y` 而非固件 orient 字面的 `-y`；横屏只用 y 轴，因此这个错误只在竖屏暴露 | 矩阵改为 `0, 1, 0; -1, 0, 0; 0, 0, -1`，`elish-autorotate` 的 `to_device()` 同步 | 用户转竖屏确认方向正确 |
| 守护进程健壮性 | 数据流一静默，面板就停在错误角度；`ssccli` 卡住也不自愈 | 原先用阻塞 `readline()`，看门狗永不触发 | 改 `select` 带 1 秒超时；静默 10 秒重起 `ssccli` | 服务 `enabled`+`active`，失败单元 0 |
| 最终验收 | 一条命令同时看到三个视角 | — | `elish-accel-status` | 输出 `|g| = 9.90 m/s2`、`device frame Y=-7.585`、`implies transform 0 = normal (landscape)`、`panel using transform=0`、`proxy says normal`——三者一致 |
| 历史遗留问句（已澄清） | DSP 为何不产样本：怀疑 IMU 供电轨（`vddio_rail=/pmic/client/sensor_vddio`，主线缺对应 PMIC 通路）或 SLPI 无法访问该 I2C SE | 未证实 | 需要 DSP 侧可见性或板级电源证据 | 尚无判据 |

## B-161 libcamera取帧：CMA太小，system堆启用后内核无法启动

**状态：采用cma=256M路线，前后摄libcamera单帧取帧已在设备验证，堆别名改用tmpfiles并已实测生效；system堆路线已放弃。** 以下为协调者提供的2026-12-05设备实测，本轮文档执行者未复跑。单帧成功不撤销B-160记录的抓帧后自发重启风险；相机仍不写成日常可用。

| 项目 | 现象→根因→处置→验证 |
|---|---|
| libcamera已装但不能取帧 | cam -c N --capture=1报DmaBufAllocator: dma-heap allocation failure及Unable to create buffer。libcamera 0.7.2只探测/dev/dma_heap/system和/dev/dma_heap/linux,cma；本内核未开CONFIG_DMABUF_HEAPS_SYSTEM，QCOM CMA堆实际名为default_cma_region。候选为system堆或现有CMA堆；软链将后者暴露为识别名后，分配路径变为Using /dev/dma_heap/linux,cma，system路线最终放弃 |
| CMA容量不足 | 内核报cma: __cma_alloc_frozen: alloc failed, req-size: 8008 pages, ret: -16，可用仅+7680@512（约30MB）；软件ISP单帧3280×2464约需32MB缓冲。原池合计40MB，即CONFIG_CMA_SIZE_MBYTES=32加adsp-rpc-remote-heap 8MB carveout；elish DTS无linux,cma节点。boot cmdline加cma=256M（无DT默认区域时cmdline生效），并发布libcamera认得的堆别名；设备CmaTotal=270336 kB、/proc/cmdline含cma=256M；前置52715520B、后置32800768B各单帧抓取成功 |
| CONFIG_DMABUF_HEAPS_SYSTEM=y无法启动 | 三次尝试均只亮背光、无网络并回落fastboot，含一次单一工具链全量干净重编。scripts/config修改.config仅1行且无olddefconfig连带；去掉该符号的同配置全量重编可约16秒进入系统，说明失败跟随符号，不只是合并churn。已撤fragment（24aee65），改CMA；不带该符号镜像连续多次启动成功 |
| 堆别名（两版方案） | ①udev：SYMLINK+=dma_heap/linux,cma 实际生成linux_cma（逗号被当值分隔符），转义成linux\,cma后又完全不生成；②改用tmpfiles `L+ /dev/dma_heap/linux,cma - - - - default_cma_region` | udev无法携带逗号，tmpfiles确定且可预测 | 设备上 `systemd-tmpfiles --create` 后出现 `linux,cma -> default_cma_region`，libcamera日志显式打印 `Using /dev/dma_heap/linux,cma`，前后摄单帧仍成功 |
| 用户态运行 | cam -l列出前后摄，id顺序随探测变化，取帧前必须先查列表，不固定N；前后均Capture 1 frames，软件ISP有AGC日志。libcamera、libcamera-tools、pipewire-libcamera已入包清单；协调者现场端到端检查为0失败单元、音频sink/source正常、HasAccelerometer=true、pacman -Sy可用。此处只记录已跑事实，不将单独同步数据库作为推荐日常升级流程 |
| 当前源码依据 | configs/rootfs/packages.list:84-86；configs/rootfs/usr/lib/tmpfiles.d/elish-dmaheap.conf:1-6；scripts/make-bootimg.py:46-51；configs/kernel/config-postmarketos-qcom-sm8250.aarch64:6517、8734 |

**操作教训：本仓库修改kernel config后不要增量重编，一律--rebuild全量重编。** .build/kbuild73/obj中的旧目标由Alpine clang 23.1.3产生，增量会混入host clang 23.1.5目标，现场曾产生不可启动内核；同工具链干净重编用于排除此混编因素。scripts/build-kernel.sh:58-60、405定义--rebuild清理目标树、模块树和日志后重编。该要求不表示干净重编能修复system堆符号本身的启动失败，也不授权本轮执行构建、刷写或重启。

## 本轮主机证据与后续入口

| 检查 | 命令/结果 | 证明范围 |
|---|---|---|
| bootstrap历史构建日志复核 | .build/rootfs/.state/build.log：144127187B；SHA256 3631c82e15fe7bbd3472f4e383bb19e14a88c87b40c10e968fd1c452f5f8ac10；126条记录 | 本地已有验签/解析记录，不是本轮重下bootstrap |
| 解析日志复核 | .build/rootfs/.state/resolve.log：SUMMARY packages=451 csize_bytes=1191704764；交接记录52直接包缺失0 | 依赖可解析，不证明完整镜像/设备通过 |
| 主机回归 | 本轮bash tests/run.sh：6 step(s), 0 failed；ALL TESTS PASSED | 静态、resolver、boot、flash mock、hygiene、initramfs模拟 |
| 写入边界 | 仅bug.md与docs；不commit、不碰设备 | 文档清理，不制造实机证据 |

专题入口：[重建](docs/rebuild.md)、[刷写](docs/flash-guide.md)、[音频](docs/audio.md)、[网络](docs/network-mac.md)、[GNOME](docs/gnome-desktop.md)、[日志](docs/log2ram.md)、[交接](docs/handoff-gnome-branch.md)。所有设备状态需在获准且恢复可达后用现场证据更新本表；不另建台账。

## B-164 GNOME「关于」页处理器显示空白

**状态：已解决。arm64 的 `/proc/cpuinfo` 没有 `model name`/`Processor`/`Hardware` 字段，`gnome-control-center` 经 libgtop 取这四个键全部落空，于是渲染为空行。本地补丁版 libgtop 在解析后回退到 `lscpu --parse=cpu,modelname` 回填，设备实测返回 `Kryo-4XX-Silver`。**

| 项目 | 现象 → 根因 → 处置 → 验证 |
|---|---|
| 现象 | 设置 → 系统 → 关于 →「处理器」为空白；同机 `lscpu` 能显示 `Model name: Cortex-A77` | GNOME 侧取不到字段 | 未修复 | 空白 |
| 数据链路 | `cc-about-page.c` 调 `glibtop_get_sysinfo()`，在 `cpuinfo[].values` 里依次查 `model name`/`cpu`/`Processor`/`Model Name`；libgtop 2.41.4 只解析 `/proc/cpuinfo`，不做任何回退 | 缺字段即空白 | — | 已用上游源码确认，非猜测 |
| 为何 arm64 没有该字段 | 主线 arm64 `c_print_register()`/`c_show()` 只输出 processor/BogoMIPS/Features/CPU implementer/architecture/variant/part/revision，不输出 `model name` | 平台差异，非缺陷 | 不打算改内核 | `grep -c '^model name' /proc/cpuinfo` = 0 |
| 修法 | 新增 `packages/local/libgtop`：解析完 cpuinfo 后若没有模型名，调用 `lscpu --parse=cpu,modelname` 逐核回填 `model name`（util-linux 已内置 MIDR part→名称表） | 需要不改内核即可显示 | `pkgrel=2`，纳入 `build-local-pkgs.sh` 默认列表并加入 `IgnorePkg` 防仓库升级覆盖 | 设备 `pacman -Q libgtop` = 2.41.4-2、`-Qkk` 0 altered；`glibtop_get_sysinfo()` 实测 `cpu0 model name = Kryo-4XX-Silver` |
| 注意 | `lscpu --parse=cpu,MODELNAME` 大写列名不输出数据行，必须用小写 `modelname` | 容易踩空 | 补丁固定用小写 | 大写实测只打印注释行 |

