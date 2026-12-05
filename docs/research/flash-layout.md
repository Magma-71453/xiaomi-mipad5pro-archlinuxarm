# 刷写布局的当前结论

**结论：历史布局调查不授权扩大白名单；沿用boot_b+linux，dtbo_b仅门控erase。**

| 研究结论 | 操作含义 | 依据 |
|---|---|---|
| _b承载Linux boot | boot镜像只写boot_b，_a不动 | scripts/flash-elish.sh:1-22 |
| 独立linux标签 | 按PARTNAME寻址，不猜盘符 | configs/initramfs/init:57-78 |
| 厂商overlay冲突 | 首装确认dtbo_b清理，显式门控 | scripts/flash-elish.sh:116-134、339-349 |
| root/loop默认8GiB | 首启fsck门禁后扩至linux实际容量，设备待验 | scripts/make-f2fs-image-root.sh:17-18、49-57；configs/initramfs/init:158-211 |
| f2fs 4096-byte block | 镜像参数与目标匹配 | scripts/make-f2fs-image-root.sh:33-34、46-48 |

不保留super逻辑分区/全盘擦除/历史sde盘符写入教程。目标容量、面板、槽位查询**待设备验证**，本轮无设备操作。bash tests/run.sh的6步主机/mock测试通过不等于bootloader/USB验收。

实际放行需镜像存在、哈希、容量与人工确认；入口为 [flash-guide](../flash-guide.md)、[partitioning](../partitioning.md)。缺陷只在 [bug.md](../../bug.md) 维护。
