# 安全刷写与刷前验收

**结论：只向boot_b写boot.img、向linux写rootfs；dtbo_b只允许显式门控erase。本轮无设备操作，不宣称GNOME镜像开机通过。**

| 分区 | 唯一允许操作 | 前提 |
|---|---|---|
| boot_b | flash boot.img或对应面板boot镜像 | CSOT/BOE、SHA256、尺寸核对 |
| linux | flash linux-rootfs-f2fs.img | 内容、尺寸、MANIFEST核对；覆盖数据 |
| dtbo_b | 仅erase，禁止flash | --allow-dtbo-erase及执行时二次确认 |
| 其他 | 禁止写/擦 | boot_a、super、system、userdata等均禁止 |

历史硬件结论：Android遗留dtbo_b overlay与本项目DTB冲突，首次安装需确认已擦除；不是每次无条件erase。真相源 scripts/flash-elish.sh:1-22、116-134、339-349；布局见 [partitioning](partitioning.md)。

## 主机安全检查

以下命令本次已运行，均不接设备：

```sh
bash scripts/flash-elish.sh --help
bash tests/run.sh
```

tests为6步、0失败；刷写测试为mock。脚本默认dry-run，不执行fastboot；真实执行需--execute，并核对文件存在、SHA256、目标容量。参数契约为--boot FILE --root FILE --manifest FILE（scripts/flash-elish.sh:74-92）。必须指向同批日期目录产物；这里不提供本轮未执行的真实刷写命令。

| 放行顺序 | 操作/判据 | 限制 |
|---|---|---|
| 1 | 备份、确认面板与linux真实容量 | 历史195GiB不是通用值 |
| 2 | 镜像大型ELF与归档/构建树内容比对 | B-145：fsck不证明无损 |
| 3 | 最终MANIFEST/SHA256SUMS一致；先审dry-run | 替换镜像须重算哈希 |
| 4 | 人工确认、可恢复条件下仅做白名单操作 | tar.zst不能直接flash |
| 5 | 首启 GDM/keyring/网络/音频/日志 | GDM、keyring、网络、日志已在实机确认；音频通路在位，听感未验收（见 [device-verification.md](device-verification.md)） |

B-145与root挂载替代入口见 [rebuild](rebuild.md)。本轮不切槽、不读写分区；真实放行后在 [bug.md](../bug.md) 回填证据。
