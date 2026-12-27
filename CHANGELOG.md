# MoonChapters 版本变更

## 0.3.0（候选）

在 [Mooncakes](https://mooncakes.io/docs/cgynb666/moonchapters) 出现 0.3.0 之前，可在本仓库通过 `moon.work` 验证候选版本。不要用 0.2.0 的包运行新增接口。

### 从 0.2.0 迁移

1. 在借用原件的修复和重建流程中，取得计划后检查 `TitleRepair::requires_aac()` 或 `ChapterRebuild::requires_aac()`。旧代码即使还能编译，也可能跳过这项核验。
2. 若返回真，在展示预览、创建输出文件或应用编辑前，用同一对稳定的输入运行 [`AacVerifier`](docs/aac.md)。仅 `Equal` 可继续。遇到 `Different`、`Unverifiable`、取消、读取失败或输入发生变化时，停止并丢弃计划。核验可能读取两份文件的全部编码音频，需允许用户取消。
3. 若返回假，不能推断音画相同。普通视频或多轨参考件仍需人工确认剪辑版本。独立文字目录与同一文件内的双表同步没有外部参考。写入后仍须校验副本实际字节和章节。

### 新增接口与行为

- [#28](https://github.com/cgynb666/MoonChapters/pull/28) 提供单音轨 AAC 的流式核验。使用 `request` 和 `feed` 分段读取，比较编码配置、轨音量、时间线、包边界与编码字节。重新编码、声道字段或预卷分组差异都可能阻止继续，不能据此断定作品不同。
- [#30](https://github.com/cgynb666/MoonChapters/pull/30) 调整长章写入。单章步长须为正且小于 2,147,483,647。必要时精确降低章节时基，按需扩展章节轨时长字段。无法精确保留边界时拒写。重建预览增加 `requires_aac`、`previous_hz` 和 `chapter_hz`。
- [#32](https://github.com/cgynb666/MoonChapters/pull/32) 将参考音频核验扩展到普通单音轨文件的等长标题恢复和章节重建。Native 示例的参考重建预览和写入成功时返回 `reference_audio`，未核验的组合会明确标出 `not_checked`。
- [#34](https://github.com/cgynb666/MoonChapters/pull/34) 增加[音频验源演练](docs/media.md#音频验源演练)。三份 6 秒合成音频用于复现错源拦截和长章数值边界，不用来推算长书性能。
