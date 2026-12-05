# 音频：硬件修复与 GNOME 验收

**结论：沿用 main 的 TDM 右声道、UCM2 增益和 WCD938x capture 修复；B-159的TDM分支修正已于2026-12-05设备复验声道寄存器；其余声学、底噪、全双工仍待设备验证。**

| 问题 | 根因 | 当前修法 | 真相源 |
|---|---|---|---|
| B-034 / B-159 仅左声道 | RX selector未按左右组设置；仓库修复曾错放PRIMARY而实际执行TERTIARY | 循环移入TERTIARY，左组0、右组2；2026-12-05重启后设备寄存器复验通过 | configs/kernel/patches/0001-sm8250-per-codec-tdm-slots.patch:73-102 |
| B-036 音量小 | amp增益初始化不足 | 8 amp Digital=913/Analog=20，DSP preload+DRE | configs/rootfs/usr/share/alsa/ucm2/Xiaomi/elish/HiFi.conf:1-75 |
| B-059 重建回归 | 设备/仓库配置漂移 | UCM、modprobe和内核修复均装配自仓库 | configs/rootfs/etc/modprobe.d/50-snd-soc-sm8250.conf:3-6 |
| B-131 录音全零 | 缺ADC1/ADC4独立上电开关；共享FE冲突 | 开关=1，捕获独立MultiMedia2，PCM device 1 | configs/rootfs/usr/share/alsa/ucm2/Xiaomi/elish/HiFi.conf:79-86、198-241 |
| B-132 底噪大 | 默认采样格式不适合capture | 只对Mic source指定S16LE，不改播放格式 | configs/rootfs/etc/wireplumber/wireplumber.conf.d/61-elish-mic-format.conf:1-10 |

| amp | Digital PCM Volume | Analog PCM Volume | DSP / DRE |
|---|---|---|---|
| TLH / TLL / TRH / TRL | 913 | 20 | 开启 |
| BLH / BLL / BRH / BRL | 913 | 20 | 开启 |

HiFi.conf:167-174 将8 amp PCM Source设为DSP；不要绕开保护或盲目加大增益。0002补丁提供模拟路由与独立MultiMedia2（configs/kernel/patches/0002-sm8250-xiaomi-elish-wcd938x-capture.patch:8-46）。

## UCM映射与声道验证边界

**conf.d/sm8250/sm8250.conf是硬件卡必需映射；不要添加conf.virt.d/Pro.conf。** 真实入口名为ucm.conf（不是umc.conf），它按CardDriver寻找conf.d下的卡名/driver回退映射；当前硬件卡Pro、driver sm8250由configs/rootfs/usr/share/alsa/ucm2/conf.d/sm8250/sm8250.conf:1-12指向/Xiaomi/elish/HiFi.conf。conf.virt.d/Pro.conf会使WirePlumber走虚拟分支、只出dummy sink，不能用来替代硬件映射。

现场实测记录的2026-12-05设备证据：修正TERTIARY分支、更新snd_soc_sm8250模块并重启后，播放2秒立体声，i2c1四颗0x4820均为00000102、i2c3四颗均为00000100；未刷boot。该结果覆盖RX声道选择，不能代替麦克风底噪、全双工、完整增益与声学验收。问题状态与完整根因只在 [bug.md](../bug.md) B-159维护；未来改驱动先核对DTS的reg实际对应哪个case，模块=m时不要求Image.gz哈希变化。

## TX研究的有效结论

旧payload静态对比不能证明“厂商ADSP不支持主线录音”。最终有效链为模拟ADC → WCD938x → TX_CODEC_DMA → 独立MultiMedia2，不是VA macro数字麦路径；旧假设不再作为调参建议。当前基线是B-131开关与B-132格式修复，历史号只维护于 [bug.md](../bug.md)。

## 设备命令（待设备验证）

下列本次未在设备执行；wpctl在elish会话运行。先读-l确认卡号，amixer的0是诊断模板而非固定枚举；录音只放设备/tmp，不入库。

```sh
aplay -l
arecord -l
wpctl status
journalctl --user -b -u pipewire -u wireplumber --no-pager
amixer -c 0 contents
speaker-test -c 2 -t wav
arecord -f S16_LE -r 48000 -c 2 -d 5 /tmp/elish-mic.wav
aplay /tmp/elish-mic.wav
```

| 验收 | 通过判据 | 状态 |
|---|---|---|
| 声道 | B-159重启后播放2秒立体声，i2c1=00000102、i2c3=00000100；进一步听音按现场验收 | 2026-12-05设备RX选择复验通过；完整声学待设备验证 |
| 增益 | 8 amp读回913/20；低音量起测，无削顶/爆音/异常发热 | 待设备验证 |
| 录音 | 波形随环境声变化，非全零/纯底噪，实际S16LE | 待设备验证 |
| 全双工 | 播放+录音同时运行，无q6asm error 0x9 | 待设备验证 |
| 重启 | sink/source和路由恢复，无人工amixer依赖 | 待设备验证 |
