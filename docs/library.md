# MoonBit 核心库与 Native 批量处理

[项目首页](../README.md) · [在线演示](https://cgynb666.github.io/MoonChapters/) · [媒体写入与副本校验](media.md) · [命令行与构建](cli.md)

## 在 MoonBit 中调用

0.2.0 新增的 `render_toc(entries, nearest)` 可从解析后的章节生成整秒目录。传入 `false` 向下取整，传入 `true` 四舍五入。无章节、空标题、标题含换行或取整后起点未递增时抛出 `Invalid`。

在自己的 MoonBit 模块根目录运行 `moon add cgynb666/moonchapters@0.3.0`。仓库内的 Native 示例通过 `moon.work` 引用本地核心库。下面的独立测试在 `moon.pkg` 中只为测试引入核心库。在正式代码中使用时，去掉 `for "test"` 限定。

```moonbit
import {
  "cgynb666/moonchapters",
} for "test"
```

[公开接口](../pkg.generated.mbti) 提供类型化结果。`Entry.start` 和 `Entry.end` 用约分后的分数秒表示，`scale` 表示一个时间刻度的秒数。目录尚未指定结束时间时，`end` 为 `None`。下面的测试可放入使用方的 `chapters_test.mbt`，在模块目录执行 `moon test --target js`。另见 [公共接口测试](../api_test.mbt)。

```moonbit
test "course outline" {
  let toc = @moonchapters.parse_toc("00:00 开场\n01:00 例题")
  let text = @moonchapters.render_ffmeta(toc, total_seconds=120N)
  let chapters = @moonchapters.parse_ffmeta(text)
  let report = @moonchapters.align(toc, chapters, false)
  assert_true(@moonchapters.render_toc(chapters, false) == "00:00 开场\n01:00 例题")
  assert_true(report.groups.length() == 2)
  assert_true(report.groups[1].kind == "OK")
}
```

`align` 左侧需要整秒目录，第三个参数控制就近舍入。解析、核对与导出发生输入错误时抛出 `Invalid`。`parse_cue` 返回文件内帧位置，`cue_timeline` 接受各文件时长组成的数组。传入 `[Some(76N), None]` 时第二段起点已知，末章终点未知。传入 `[None, Some(149N)]` 时第二段的全局起点也未知。`cue_chapters` 只在边界完整时返回可导出的章节。参见 [时间轴测试](../timeline_test.mbt)。

## 参考文件核验

0.3.0 增加 [AAC 核验接口和示例](aac.md#接入)。外部原件用于修复或重建时，先检查 `plan.requires_aac()`。返回真时必须对同一对输入取得 `Equal`，再展示预览或写入文件。返回假也不代表音画一致。详见[版本迁移说明](../CHANGELOG.md)。

## 实验性 MP4/M4B 只读接口

下列只读接口自 0.2.0 起提供。网页和 Native 示例可读取媒体，`chapters.mjs` 仅处理文本。要在源码目录复测，先执行 `moon build --target js --release`，再运行 `python verify_mp4.py`。测试需要带 libx264 的 FFmpeg 和 ffprobe，会在临时目录生成样例。也可运行 `node probe_js/read.mjs "成片.m4b"` 查看本地文件的测试输出。这个测试工具会打印章节标题，请勿公开私人素材的输出。

宿主为每个文件创建一个 `Mp4Probe::new(size)`，循环调用 `request()`。若返回区间，精确读取从 `offset` 开始的 `length` 个字节并调用 `feed(offset, bytes)`。返回空时调用 `finish()`。换文件时丢弃旧实例。短读、越界、无法映射的章节编辑和不支持的封装会抛出 `Invalid::Input`。核心不打开文件、不联网，读取整个受限的 moov 和定位到的章节样本，跳过其余媒体负载。

| 结果 | 如何使用 |
| --- | --- |
| `QuickTime` | 将 `chapters` 交给 `align`。条目行号代表从 1 开始的章节序号。 |
| `NoChapters` | 未找到支持的内嵌章节，无法进行双源核对。 |
| `NeroOnly` | 仅检测到 Nero 起点。没有独立的末章终点，暂不生成章节。 |
| `Conflicting` | 两表的章数、标题或起点不一致，或双表中 Nero 起点未严格递增。暂不选择来源。 |

`playback` 根据启用的音视频轨展示时长、原始时长和单段正常速度编辑表交叉核对。遇到复杂编辑或多轨时长不一致时返回未知。顶层时长可能被章节轨拉长，原始媒体时长可能包含裁剪前的素材。`tail_delta` 是末章终点减播放时长的精确秒数。正数表示越界，负数表示留白，缺少可靠依据时返回未知。结果只描述元数据，不判断内容是否缺失。

部分带 B 帧的视频存在显示顺序偏移。对于不超过 200 万帧、单一固定帧间隔、版本 0 的 `ctts`，会结合 `stts`、`stsz` 与编辑表起点检查全部显示位置。只有恰好覆盖完整时间轴且没有重复、空缺或越界，才能据此确认时长。若无法核实编辑表中的时间范围，仍可读取章节，但 `playback` 和 `tail_delta` 为空，表示尚未核对末尾。此时请单独确认成片时长。

范围限非分片、具有 ftyp 和本地 mdat 的文件，需由启用的音视频轨通过 chap 引用 UTF-8 text 章节轨。遇到未启用轨或非音视频轨上的章节引用、sbtl/tx3g 章节轨、Nero 章节盒的未解析尾部数据时，接口会明确报错。支持 stco、co64、普通和扩展盒长度。最多 64 条轨道、每层 1024 个盒、2000 章、32 MiB 的 moov、2 MiB 的章节样本。测试中的大文件含人工填充，只用于检查读取量。

### 只读审计 API

用 `Mp4Probe::new_audit(size)` 创建探针，按前述 `request()` 和 `feed()` 循环供给数据，最后调用 `audit()` 取得 [Mp4Audit](../mp4_audit.mbt)。普通 `new` 仍在读到零时长时立即拒绝。审计模式仅在样本数量、总时长和位置等结构校验都成立时保留零时长记录，`finish()` 仍会拒绝它。截断、未知偏移或超出读取预算时终止，不能把部分结果当成完整审计。

- `quicktime` 与 `nero` 按原始顺序保存章号、去掉首尾空白的标题、起点和刻度。时间均为分数秒。Nero 没有独立终点，缺少 chpl 与存在空表分别表示为 `None` 和 `Some([])`。
- 审计的 `source` 只描述来源及两表间的差异。请同时检查 `zero_qt`、`nonincreasing_nero` 和 `pairing_error`。网页 JSON 将 QuickTime 单表与双表相符细分为 `qt-only` 和 `both`。即使每个起点都在精度容差内，只要 Nero 记录重复或倒序，严格导入和网页都会拦截，审计仍保留两边的值。
- Nero 标题的长度字段最多表示 255 字节。封装器若在 UTF-8 字符中间截断标题，读取会中止，不尝试猜测残缺的字符。若截断后仍是有效文本，按实际存储的标题比较。
- `pairs` 通过两侧从 1 开始的章号引用原记录。差值为 Nero 起点减 QuickTime 起点。非零差值在一个 Nero 刻度或半个 QuickTime 刻度之内时标为 `WithinPrecision`。这个容差只用于解释精度，不会改写时间。
- 冲突时按标题顺序找最长公共子序列，保留全部最优候选。同一非空 `group` 内的配对是互斥选项。时间严格递增时，在唯一匹配围出的空档内再按相同起点比较不同标题。空档两侧都只有一章时也接受刻度内微差。未落入任何配对的记录列在 `unpaired_qt` 和 `unpaired_nero`。超过 20,000 对候选时只保留两表及错误信息，不推测缺章。
- `track_times` 列出启用的音视频轨和可核实的播放时长。当轨道时长有分歧或编辑范围不明时，`playback` 为空，不根据章节推算真实片尾。

### 比较两份审计结果与批量处理

[compare_media(original, processed)](../media_diff.mbt) 接收两份 `Mp4Audit`，返回 `MediaDiff`。用 `report.to_json()` 取得和网页相同的报告。无需先生成文字目录，精确时间不会经过整秒取整。

- `original` 和 `processed` 各自保留原有单文件审计格式。`tables` 分别对照双方共有的 QuickTime 或 Nero 记录。双方都能读到章节但没有共同来源时才跨来源对照。表的出现或消失会标明 `sources_changed`。
- 每组 `pairs` 中的 `before` 和 `after` 是各自从 1 起算的章号。`delta_s`、`end_delta_s` 和 `playback_delta_s` 均为成片减原件的分数秒，未知为 `null`。Nero 没有独立终点。同刻度下任何非零差都是偏移。不同刻度相差不超过较粗刻度的一半时保留差值并标明 `within-precision`。例如 1 Hz 的 10 秒与 1000 Hz 的 10.5 秒正好相差半个粗刻度，报告保留 0.5 秒差值，仅此一项不会触发 `changed`。
- 标题序列相同可直接按顺序核对。否则沿用审计的候选算法，两个表的章数乘积不得超过 100 万。超限时查看 `pairing_error`，原始记录仍可查。即使无法逐章配对，章数不同或有序标题列表不同仍可确认，此时 `changed` 和 `needs_review` 同为真。空的配对和未配对列表均不能用于推断具体增删。`tables[].pairs[].group` 为数字或 `null`。同一张表内同一组的配对互斥，不能逐条累计为已确认变化。`unmatched_before` 与 `unmatched_after` 只列没有任何配对的章号。
- `changed` 表示来源、可比时长、标题序列或可比时间有变化。仅有刻度内微差时不置位。`needs_review` 独立标记证据不足、来源变化、表内异常或候选歧义。两者可同时成立。即使两者都为假，也只能说明可比字段未发现明确变化。

[Native 批量示例](../examples/media_batch/main.mbt) 是独立 MoonBit 模块。它通过 `moon.work` 使用仓库中的核心库，仅示例依赖 `moonbitlang/x` 做本地文件分段读取。需具备 Native 编译环境。以下命令在仓库根目录开始，进入示例目录后请使用相对于该目录的路径或绝对路径。

```sh
moon update
python -B examples/media_batch/verify.py
cd examples/media_batch
moon run . --target native --release -- "原件.m4b" "成片.m4b" "原件2.mp4" "成片2.mp4"
```

验证脚本使用 FFmpeg 生成临时测试文件。批量程序本身无需 FFmpeg。每两个参数为一对，按次序每行输出一个 JSON 对象，含 `pair` 和 `report`，失败时给出 `side` 与 `error` 并继续处理下一对。直接执行构建出的程序时，退出码 0 表示没有明确变化或待复核项，1 表示有变化或待复核，2 表示参数错误或至少一对读取失败。CI 在 Ubuntu 上构建并执行该程序。

[同章数异常测试](../media_diff_wbtest.mbt) 使用合成的 28 章时间轴模拟首章时长为零、002 缺失和 028 重复的情形，未使用事故原件。

### 从 0.3.0 升级阅读器

本分支将 `AacVerifier`、`Mp4Probe`、`Mp4RepairReader` 和 `ChapterRebuildReader` 的接口声明从只有私有字段的 `pub struct` 改成不透明类型。使用现有构造方法取得实例，再通过 `request` 和 `feed` 驱动。公开的方法签名未变。请勿依赖生成接口文件中的结构体表示形式。可用 `moon test --target js` 运行 [包外调用测试](../api_test.mbt)。

### 从同一文件恢复长章

本分支新增 [`ChapterRebuildReader::recover_nero()`](../nero_recovery.mbt)。Mooncakes 0.3.0 尚无该接口。使用 `ChapterRebuildReader::new`，按请求提供文件范围，读完后调用 `recover_nero()`。保留返回的 `NeroRecovery`，用 `boundaries()` 查看每个 Nero 起点、反推的原始刻度和残留样本号，用 `preview_json()` 交由用户确认。

确认后按 `rebuild().edits()` 生成新文件。调用者负责检查未修改区间、写入范围和文件稳定性。对新副本重新审计，使用同一输入和副本完整执行 `AacVerifier`，将实际的审计和音频结论传入 `NeroRecovery::verify`。此处没有外部参考件，故 `requires_aac()` 为假。**副本音频核验仍为必做步骤**。库不持有文件句柄，无法证明调用者提供的核验结果来自哪一份文件。

参见[可运行消费端](../examples/media_batch/rebuild.mbt)与[适用范围和复现命令](recovery.md)。
