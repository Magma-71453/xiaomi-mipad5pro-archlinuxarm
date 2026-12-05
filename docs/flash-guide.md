# 刷写与放行顺序

`scripts/flash-elish.sh` 是唯一刷写入口。它默认 dry-run，只打印将要执行的 fastboot 命令；真实写入需要 `--execute`，并自动核对镜像存在、SHA256 与目标分区容量。

| 分区 | 唯一允许的操作 | 前提 |
|---|---|---|
| boot_b | flash 面板匹配的 boot 镜像 | 面板确认、SHA256、尺寸核对 |
| linux | flash `linux-rootfs-f2fs.img` | 内容、尺寸、MANIFEST 核对；覆盖数据 |
| dtbo_b | 仅 erase，禁止 flash | `--allow-dtbo-erase` + 执行时二次确认 |
| 其它 | 禁止写/擦 | boot_a、super、system_b、userdata、vendor_boot、persist、modem 等 |

脚本拒绝任何其它 erase、`flashall`、`format`、`wipe`，并在 `output/<date>/FLASH-LOG` 留审计记录（`scripts/audit-hygiene.sh` 会检查）。切槽不是 flash/erase，不由该脚本执行。

## 放行顺序

| 步骤 | 操作 | 判据 |
|---|---|---|
| 1 | 备份数据，确认面板与 linux 真实容量 | CSOT/BOE 不能混；容量以 getvar 为准 |
| 2 | 大镜像内容核验 | 关键 ELF 与归档一致；fsck 通过不证明数据无损（B-145） |
| 3 | 清单一致 | 最终 MANIFEST / SHA256SUMS 与产物对应；替换镜像后重算 |
| 4 | 先 dry-run 再人工确认 | 只含白名单操作、可恢复条件下执行 |
| 5 | 首启检查 | GDM、keyring、网络、音频、日志，见 [device-verification.md](device-verification.md) |

```sh
bash scripts/flash-elish.sh --help
bash tests/run.sh                      # 6 步主机回归，刷写测试为 mock
```

归档 `*.tar.zst` 不能直接 flash；`*.part` 不是可交付产物。

## 尺寸与标签

- boot/root 分区由 bootloader 解析标签，脚本里不存在可写的块设备路径。
- `linux` 分区容量必须 ≥ 镜像大小；默认 8 GiB 小镜像首启扩到分区末尾，见 [partitioning.md](partitioning.md)。
- 换机型或改过分区表必须重新核对容量，历史 195 GiB 不是通用值。

## 回 Android

```sh
sudo /usr/local/bin/qbootctl -s 0 && sudo systemctl reboot   # 设备本机，需 aarch64 qbootctl
fastboot --set-active=a && fastboot reboot                   # Linux 起不来时
```

无需重写 Android、不恢复 dtbo_b；a 槽使用自己的 dtbo_a。厂商双槽恢复不在本项目范围。
