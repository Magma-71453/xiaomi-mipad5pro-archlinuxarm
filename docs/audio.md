# 音频

扬声器与麦克风均已在实机确认可用（听感由维护者确认，声学指标未量化）。硬件契约由内核补丁 + UCM2 组成，不要用通用桌面设置覆盖。

| 问题 | 根因 | 修法 | 真相源 |
|---|---|---|---|
| 仅左声道（B-034 / B-159） | RX selector 未按左右组设置；补丁曾放在未执行的 PRIMARY 分支 | 循环移入 TERTIARY，左组 0、右组 2 | `configs/kernel/patches/0001-sm8250-per-codec-tdm-slots.patch` |
| 音量偏小（B-036） | amp 增益初始化不足 | 8 amp Digital=913 / Analog=20，DSP preload + DRE | `configs/rootfs/usr/share/alsa/ucm2/Xiaomi/elish/HiFi.conf` |
| 录音全零（B-131） | 缺 ADC1/ADC4 独立上电；共享 FE 冲突 | ADC 开关 + 独立 MultiMedia2，PCM device 1 | 同上；`0002-…wcd938x-capture.patch` |
| 底噪大（B-132） | 默认采样格式不适配 capture | 仅 Mic source 强制 S16LE | `configs/rootfs/etc/wireplumber/wireplumber.conf.d/61-elish-mic-format.conf` |
| 重建后回归（B-059） | 仓库/设备配置漂移 | UCM、modprobe、内核修复均装配自仓库 | `configs/rootfs/etc/modprobe.d/50-snd-soc-sm8250.conf` |

8 颗 CS35L41（TLH/TLL/TRH/TRL/BLH/BLL/BRH/BRL）统一 913/20，PCM Source 设为 DSP。不要绕开保护或盲目加大增益。

## UCM 映射

`conf.d/sm8250/sm8250.conf` 是硬件卡必需的映射，按卡名/driver 回退指向 `/Xiaomi/elish/HiFi.conf`。不要添加 `conf.virt.d/Pro.conf`：虚拟分支只出 dummy sink，不能替代硬件映射。

## 验证

命令在 elish 会话内运行，先读 `-l` 确认卡号；录音只放设备 `/tmp`，不入库。

```sh
aplay -l
arecord -l
wpctl status
systemctl --user status wireplumber pipewire
speaker-test -c 2 -t wav
arecord -f S16_LE -r 48000 -c 2 -d 5 /tmp/elish-mic.wav && aplay /tmp/elish-mic.wav
```

| 验收 | 判据 | 状态 |
|---|---|---|
| 声道 | 播放 2 秒立体声后 i2c1 四颗读回 00000102、i2c3 四颗 00000100 | 2026-12-05 设备复验通过 |
| 听感 | 扬声器与麦克风实际可用 | 维护者确认 |
| 增益 | 低音量起测，无削顶/爆音/异常发热 | 未量化 |
| 全双工 | 播放+录音同时运行，无 q6asm error 0x9 | 未单独验证 |

调驱动前先核对 DTS 里 `reg` 对应的实际 case：补丁合入不等于分支会被执行，这是 B-159 的教训。`snd_soc_sm8250=m` 时修复只改模块，`Image.gz` 哈希不变不代表没编入。
