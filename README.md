# MoonChapters · 发布前章节核对与导出

[打开在线演示](https://cgynb666.github.io/MoonChapters/) · 无需安装，核对与导出在浏览器本地完成。

对照课程目录和成片里的章节，查出漏章、额外章节、时间偏移和需要人工判断的同名章节。网页可以直接读取部分 MP4、M4B、M4A 的内嵌章节，也可以与命令行一样核对 FFmetadata 章节表。支持将课程目录或音频 CUE 导出为 FFmetadata，不改写原稿。

## 在浏览器里体验

1. 打开「漏章与偏移」示例，点击结果中的「目录第 3 行」，定位缺失的「练习」。再看「总结」，它在章节表里晚了 5 秒。
2. 切到「同名歧义」，观察两个「练习」候选。再点「完全匹配」，核对四节都能按顺序配对的情形。
3. 点击「用左侧目录导出」，带入左侧原文，填写总时长后生成章节表。这个操作会清空时长，不会自动修改标题或时间。
4. 在「格式转换」中选择 CUE 分轨表，下载示例生成的章节表。导入文件或编辑示例会清空示例时长，请按 FILE 顺序重新填写帧数。

### 原件与成片对照

重新封装后，成片的 QuickTime 和 Nero 都写着「习题」，但原件两套表都写着「例题」。单独检查任一文件，两套记录都一致。打开「双文件对照」，左侧选择原件，右侧选择成片，两个来源各自会列出第 2 章的标题变化。是否符合这次编辑的意图，由你判断。

也可以一次拖入两份文件。先核实左右文件名，必要时按交换按钮。交换用已读的记录重新计算，无需重新读取文件。下载的 JSON 包含章节标题和时间，不写入文件名或路径。网页仅检查支持的章节和时长元数据，不验证音画内容，不修改文件。

### 修复成片标题（仓库源码，实验性）

在「双文件对照」把待修复文件放在右侧「成片」栏。选择可信依据，点「预览改动」，核对章号、表名、旧标题、新标题和字节范围。确定后点「确认改动并校验副本」。校验成功才能下载。下载时保留新文件名，勿覆盖源文件。

- **按原件恢复**。将正确版本放在左侧。如果两份文件都有可读 QuickTime 章节，原件没有表间冲突，且双方各章的起点和终点精确相等，可以同步修复成片的两张表。例如原件第 2 章为「例题」，成片两表均为「习题」。这两个标题各占 6 个 UTF-8 字节。
- **只用成片**。可只选择右侧文件。若成片两表章数、起点一致但标题有分歧，选 QuickTime 或 Nero 为准，另一张表的不同标题将被替换。起点沿用单文件审计的精度容差。工具不判断标题内容对错或音视频是否相同。
- **适用范围**。需要非分片 MP4、M4B 或 M4A，单个本地媒体数据区、一个受支持的 QuickTime text 章节轨和可验证的音视频样本表。拒绝其他轨道类型、未启用轨上的章节引用、范围重叠、异常时间、标题前后空白、字节数变化等。每条音视频轨上限 1,000 万个样本、100 万个数据块。限定等长，不增删章节、不调整时间、不重排容器。复杂封装请保留原件并用其他工具处理。
- **验证范围**。预览按需读取，确认后用切片拼成独立 Blob，以 4 MiB 为一块读取整份成片与副本，验证预览以外的字节未变，再用新探针回读两个来源的标题和时间。大文件耗时随体积增长。浏览器不自带 FFprobe，逐包差分仅在自动化测试中执行。

#### 在 MoonBit 中复用

[Mp4RepairReader](repair.mbt) 的 `new(size)`、`request()`、`feed(offset, bytes)` 与只读探针采用相同的文件读取约定。使用同一份不可变输入，读取完成后调用 `plan(Original(audit))`、`plan(UseQuickTime)` 或 `plan(UseNero)`。保存选用的依据并向用户展示 `plan.patches()`。每条记录的 `offset` 为从 0 开始的绝对位置，`length()` 为字节数，章号从 1 开始。

确认后按偏移顺序将间隙和末尾原样复制，对每条记录调用 `patch.replacement(old_bytes)` 检查原值并取得替换字节。写入新文件，独立比对全部字节，再对新文件执行 `plan.verify(copy_audit)`。该方法只校验章节，宿主需自行负责输入不变、文件复制及其他字节的验证。[网页实现](web/repair.mjs) 展示了完整流程。

### 只有成片时检查内部记录

无需填写目录。在「章节核对」中选择一个成片，展开「成片内的章节记录」。同一文件可能同时带 QuickTime 文本轨和 Nero 章节表。假如第 2 章「例题」在前者从 8 秒开始，在后者从 11 秒开始，页面会标明「Nero 晚 3 秒」，保留两边的值。不会替你决定采用哪一份。

有冲突、仅有 Nero 或时间异常时，可下载独立的审计 JSON，目录核对和草稿复制暂不可用。仅有 QuickTime 时仍可使用原有功能。报告含章节标题，请勿公开私人素材的信息。即使两套记录完全相符，也可能同时写错，仍需独立目录或原片确认。

### 只有成片时复制目录草稿

在「章节核对」中拖入一个带有可读 QuickTime 章节的 MP4、M4B 或 M4A。无需填写左侧目录，点「预览草稿」可查看每行一个时间和标题的纯文本，也可以直接点「复制目录草稿」。浏览器拒绝剪贴板访问时，手动复制选中的预览即可。草稿不包含文件名、报告或路径，也不会覆盖左侧输入。

草稿沿用「时间取整」选项，默认向下取整。若两章落在同一秒，请检查提示中的章号并尝试另一种取整方式。标题含换行时保留原列表并暂停复制。通用编号会原样保留，建议按内容补充名称。把草稿粘回去核对同一份文件只能检查格式，不能证明标题与画面或声音相符。

### 拖入成片核对

在「章节核对」左侧填写自己的目录，例如每行写 `00:00 开场`、`00:05 正文`。将一个 MP4、M4B 或 M4A 拖进页面，也可点「拖入或选择成片」。导入成功会自动核对。如果先选了成片，粘贴目录后点「开始核对」。点击报告中的「成片第 2 章」可定位章节。点「返回文本」恢复原来的 FFmetadata 草稿。

浏览器通过 `File.slice` 按需读取文件，MoonBit 解析章节并直接用分数时间匹配。播放时长与末章终点单独核对，标题和起点都匹配也可能出现末章越界。时间戳显示到毫秒，截去更小的部分。下载的 JSON 在 `media` 下保留章节、播放时长和末章差值的精确分数秒，未知为 `null`。此时报告的 `ff_line` 和章节表一侧的 `line` 都表示从 1 开始的章号。报告含标题，请注意隐私。

仅支持下文所述的 QuickTime 文本章节轨。没有内嵌章节时无法从画面或声音自动分章。只有 Nero 章节、两套章节冲突或封装不受支持时，请先确认章节来源。若已有可信的章节表，点「返回文本」即可核对。对 MKV/MKA 等文件，也可用 `ffmpeg -n -i "成片.mkv" -f ffmetadata "章节.ffmeta"` 提取后导入。请先检查提取结果中是否含有章节及私人标签。

文本支持粘贴或拖入 UTF-8 文件，单份上限 2 MiB。媒体文件不受该文本上限限制。页面不会上传文件或保存编辑历史，请在刷新前下载结果。

**离线使用**　运行下方的 JS 构建命令，再运行 `node web/build.mjs`。双击生成的 `_build/site/index.html` 即可使用，也可以单独复制到其他电脑。

**浏览器回归测试**　在安装了 Chrome 和 Python Playwright 的环境运行 `python web/verify.py`。再运行 `python -B web/verify_media.py`，它会先执行下方 FFmpeg 媒体验证，再测试真实拖放事件、读取量、报告、换片取消、窄屏和网络隔离。另安装 Mutagen（CI 使用 `mutagen==1.47.0`）并运行 `python -B web/verify_repair.py`。该测试用 FFmpeg 生成合成素材，经网页生成新副本，逐轨比较时间基和编解码配置哈希，逐包比较 SHA-256、PTS、DTS、时长与大小，用 FFprobe 读回章节，有 Nero 时再用 Mutagen 复核。Playwright 和 Mutagen 仅用于测试。

## 快速开始

在项目根目录运行 `moon build --target js --release`，再用 Node.js 24 运行下列命令。Windows 也可使用下方的一键验证脚本。

```powershell
node chapters.mjs check examples/课程目录.txt examples/发布前章节表.ffmeta
node chapters.mjs check examples/同名目录.txt examples/同名章节.ffmeta --json
node chapters.mjs check examples/同名目录.txt examples/同名完整章节.ffmeta
```

第一组会报告下面的结果。前两组故意含有问题，命令退出码为 1，第三组退出码为 0。文件、参数或格式错误返回 2。

```text
缺章  目录第 3 行「练习」
偏移  目录第 4 行「总结」 ↔ 章节表第 12 行，晚 5 秒
正常 2 节。按标题顺序匹配后，目录未配对 1 节，章节表未配对 0 节。
```

## 判断规则

- 目录每行按 `MM:SS 标题` 或 `HH:MM:SS 标题` 书写，起点严格递增。跳过空行，行号保留。章节表以 `;FFMETADATA1` 开头，每个 `[CHAPTER]` 需要 START、END、title，未指定 TIMEBASE 时按纳秒计算。章节表行号指向块开头。工具只核对这些字段，不验证其他标签。
- 只去掉标题首尾空白。按顺序尽量多地配对同名章，检查每一对能否出现在某个最优结果里。同一位置存在多种配对时列为 AMBIGUOUS。不同位置的候选可能互相制约，不能随意组合。
- 如果两边在同一个空缺处都恰好剩一章，显示时间相同，且空缺两端都是唯一匹配或文件边界，就提示疑似标题冲突。首章、末章及单章文件也适用。
- 两份输入中连续至少两章唯一匹配且偏移量完全相同，报告会在 `shift_runs` 标出目录行号范围、章数和精确偏移。遇到缺章、多余章、正常章或配对歧义就断开统计。具体剪辑原因需要人工确认。
- 默认向下取整显示时间，因此 60.4 秒与 01:00 一致。加 `--nearest` 改为最近整秒，半秒向上。JSON 的 `delta_s` 是章节表起点减目录时间，保留整数或精确分数。负数表示提前。即使显示相符，原始差值也照常提供。
- `unmatched_toc` 和 `unmatched_ff` 分别为总章数减最多配对数，含疑似标题冲突及尚不确定是哪一章的缺口。只有可以定位的缺章与多余章才分别进入 `missing` 和 `extra`。
- 每份最多 2000 章，两份章数乘积最多 100 万，候选最多 2 万对。时间输入分量限定在非负有符号 64 位范围，内部运算使用大整数分数。核对只比较标题和起点，无法判断末章是否覆盖到媒体结尾，也无法检查视频内容。

## 导出章节表

先确定哪份原稿可信。下列命令各自创建一个文件，输出路径已存在时会失败。不会根据核对结果自动补章、改标题或合并有歧义的匹配。

```powershell
node chapters.mjs export toc examples/课程目录.txt 目录导出.ffmeta --seconds 210
node chapters.mjs check examples/课程目录.txt 目录导出.ffmeta
node chapters.mjs export cue examples/两段课程.cue 分轨导出.ffmeta --frames 76,149
```

- 目录导出需要总时长。`--seconds` 可接整数秒、`MM:SS` 或 `HH:MM:SS`，上例的 `210` 也可写作 `03:30`。末章结束于总时长，其余章节结束于下一章起点。上例导出后再核对，四节都应正常。
- 音频 CUE 按每秒 75 帧计算。`--frames` 依次填写每个 FILE 的时长，单位是帧，与曲目数量无关。示例的第二章始于 76/75 秒，结束于 225/75 秒。结果可与 [预期.ffmeta](examples/预期.ffmeta) 对照。
- 只支持大写指令、递增的 AUDIO 曲号、每轨 TITLE 和 INDEX 01，可选 INDEX 00。章节分界采用 INDEX 01，保留 INDEX 00 供查询。遇到 PREGAP、POSTGAP、其他索引或数据轨会报错。文件名仅作标签，时长由使用者提供。
- 导出只包含章节标题和时间，不保留全局标签、流标签、专辑、作者、注释或其他附加字段。标题内的等号、分号、井号、反斜杠和换行按 [FFmpeg 规范](https://ffmpeg.org/ffmpeg-formats.html#Metadata-1) 转义。FFmpeg 9.0.1 可能把以反斜杠结尾的标题与下一行合并，遇到这种标题会停止导出并标明行号。

## 在 MoonBit 中调用

本仓库的 `render_toc(entries, nearest)` 可从解析后的章节生成整秒目录。传入 `false` 向下取整，传入 `true` 四舍五入。无章节、空标题、标题含换行或取整后起点未递增时抛出 `Invalid`。该接口尚未包含在 Mooncakes 0.1.0 中。

在自己的 MoonBit 模块根目录运行 `moon add cgynb666/moonchapters`，然后在使用它的包的 `moon.pkg` 中引入核心库。

```moonbit
import {
  "cgynb666/moonchapters",
}
```

[公开接口](pkg.generated.mbti) 提供类型化结果。`Entry.start` 和 `Entry.end` 用约分后的分数秒表示，`scale` 表示一个时间刻度的秒数。目录尚未指定结束时间时，`end` 为 `None`。以下用法见 [公共接口测试](api_test.mbt)。

```moonbit
let toc = @moonchapters.parse_toc("00:00 开场\n01:00 例题")
let text = @moonchapters.render_ffmeta(toc, total_seconds=120N)
let chapters = @moonchapters.parse_ffmeta(text)
let report = @moonchapters.align(toc, chapters, false)
println(@moonchapters.render_report(report))
```

`align` 左侧需要整秒目录，第三个参数控制就近舍入。解析、核对与导出发生输入错误时抛出 `Invalid`。`parse_cue` 返回文件内帧位置，`cue_timeline` 接受各文件时长组成的数组。传入 `[Some(76N), None]` 时第二段起点已知，末章终点未知。传入 `[None, Some(149N)]` 时第二段的全局起点也未知。`cue_chapters` 只在边界完整时返回可导出的章节。参见 [时间轴测试](timeline_test.mbt)。

## 构建和验证

开发和测试使用 MoonBit CLI 0.1.20261207。Windows 运行 `.\verify.cmd` 优先使用本地 `.tools/sdk`，找不到时使用 PATH 里的工具链，其他机器需预装兼容版 MoonBit 和 Node.js 24。没有 npm 包依赖。下列命令可在已有工具链的终端逐条运行。

```powershell
moon check
moon test --target wasm-gc
moon test --target js
moon build --target js --release
node --test check.test.mjs export.test.mjs probe_js/bridge.test.mjs
```

解析、时间计算、匹配、中文报告与 FFmetadata 导出均在 MoonBit 中完成。Node.js 处理本地文件、参数和退出码。集成测试从其他目录读取中文文件，以穷举配对校验 3844 组短序列的所有候选，并检查导出失败时不会覆盖文件。

可选的独立验证使用 Python 3、FFmpeg 和 ffprobe。先完成 JS 构建，再运行 `python verify_ffmpeg.py`。脚本在临时目录生成三秒静音，检查实际导出的章节表和封装后的 M4B、MKA。原始文件要求精确的 1/75 秒时间基和整数帧。封装后按各自刻度检查，刻度不得粗于 1 毫秒，误差不得超过半个刻度。日常运行无需这些验证工具。

## 实验性 MP4/M4B 只读接口

源码提供 MoonBit 核心接口，已接入网页。`chapters.mjs` 仍仅处理文本，已发布的 0.1.0 不含此接口。要在源码目录复测，先执行 `moon build --target js --release`，再运行 `python verify_mp4.py`。测试需要带 libx264 的 FFmpeg 和 ffprobe，会在临时目录生成样例。也可运行 `node probe_js/read.mjs "成片.m4b"` 查看本地文件的测试输出。这个测试工具会打印章节标题，请勿公开私人素材的输出。

宿主为每个文件创建一个 `Mp4Probe::new(size)`，循环调用 `request()`。若返回区间，精确读取从 `offset` 开始的 `length` 个字节并调用 `feed(offset, bytes)`。返回空时调用 `finish()`。换文件时丢弃旧实例。短读、越界、无法映射的章节编辑和不支持的封装会抛出 `Invalid::Input`。核心不打开文件、不联网，读取整个受限的 moov 和定位到的章节样本，跳过其余媒体负载。

| 结果 | 如何使用 |
| --- | --- |
| `QuickTime` | 将 `chapters` 交给 `align`。条目行号代表从 1 开始的章节序号。 |
| `NoChapters` | 未找到支持的内嵌章节，无法进行双源核对。 |
| `NeroOnly` | 仅检测到 Nero 起点。没有独立的末章终点，暂不生成章节。 |
| `Conflicting` | 两表的章数、标题或起点不一致，或双表中 Nero 起点未严格递增。暂不选择来源。 |

`playback` 根据启用的音视频轨展示时长、原始时长和单段正常速度编辑表交叉核对。遇到复杂编辑或多轨时长不一致时返回未知。顶层时长可能被章节轨拉长，原始媒体时长可能包含裁剪前的素材。`tail_delta` 是末章终点减播放时长的精确秒数。正数表示越界，负数表示留白，缺少可靠依据时返回未知。结果只描述元数据，不判断内容是否缺失。

部分带 B 帧的视频存在显示顺序偏移。若无法核实编辑表中的时间范围，仍可读取章节，但 `playback` 和 `tail_delta` 为空，表示尚未核对末尾。此时请单独确认成片时长。

范围限非分片、具有 ftyp 和本地 mdat 的文件，需由启用的音视频轨通过 chap 引用 UTF-8 text 章节轨。遇到未启用轨或非音视频轨上的章节引用、sbtl/tx3g 章节轨、Nero 章节盒的未解析尾部数据时，接口会明确报错。支持 stco、co64、普通和扩展盒长度。最多 64 条轨道、每层 1024 个盒、2000 章、32 MiB 的 moov、2 MiB 的章节样本。测试中的大文件含人工填充，只用于检查读取量。

### 只读审计 API（仓库源码）

用 `Mp4Probe::new_audit(size)` 创建探针，按前述 `request()` 和 `feed()` 循环供给数据，最后调用 `audit()` 取得 [Mp4Audit](mp4_audit.mbt)。普通 `new` 仍在读到零时长时立即拒绝。审计模式仅在样本数量、总时长和位置等结构校验都成立时保留零时长记录，`finish()` 仍会拒绝它。截断、未知偏移或超出读取预算时终止，不能把部分结果当成完整审计。CLI 和 Mooncakes 0.1.0 均未提供此接口。

- `quicktime` 与 `nero` 按原始顺序保存章号、去掉首尾空白的标题、起点和刻度。时间均为分数秒。Nero 没有独立终点，缺少 chpl 与存在空表分别表示为 `None` 和 `Some([])`。
- 审计的 `source` 只描述来源及两表间的差异。请同时检查 `zero_qt`、`nonincreasing_nero` 和 `pairing_error`。网页 JSON 将 QuickTime 单表与双表相符细分为 `qt-only` 和 `both`。即使每个起点都在精度容差内，只要 Nero 记录重复或倒序，严格导入和网页都会拦截，审计仍保留两边的值。
- Nero 标题的长度字段最多表示 255 字节。封装器若在 UTF-8 字符中间截断标题，读取会中止，不尝试猜测残缺的字符。若截断后仍是有效文本，按实际存储的标题比较。
- `pairs` 通过两侧从 1 开始的章号引用原记录。差值为 Nero 起点减 QuickTime 起点。非零差值在一个 Nero 刻度或半个 QuickTime 刻度之内时标为 `WithinPrecision`。这个容差只用于解释精度，不会改写时间。
- 冲突时按标题顺序找最长公共子序列，保留全部最优候选。同一非空 `group` 内的配对是互斥选项。时间严格递增时，在唯一匹配围出的空档内再按相同起点比较不同标题。空档两侧都只有一章时也接受刻度内微差。未落入任何配对的记录列在 `unpaired_qt` 和 `unpaired_nero`。超过 20,000 对候选时只保留两表及错误信息，不推测缺章。
- `track_times` 列出启用的音视频轨和可核实的播放时长。当轨道时长有分歧或编辑范围不明时，`playback` 为空，不根据章节推算真实片尾。

### 比较两份审计结果与批量处理（仓库源码）

[compare_media(original, processed)](media_diff.mbt) 接收两份 `Mp4Audit`，返回 `MediaDiff`。用 `report.to_json()` 取得和网页相同的报告。无需先生成文字目录，精确时间不会经过整秒取整。

- `original` 和 `processed` 各自保留原有单文件审计格式。`tables` 分别对照双方共有的 QuickTime 或 Nero 记录。双方都能读到章节但没有共同来源时才跨来源对照。表的出现或消失会标明 `sources_changed`。
- 每组 `pairs` 中的 `before` 和 `after` 是各自从 1 起算的章号。`delta_s`、`end_delta_s` 和 `playback_delta_s` 均为成片减原件的分数秒，未知为 `null`。Nero 没有独立终点。同刻度下任何非零差都是偏移。不同刻度相差不超过较粗刻度的一半时保留差值并标明 `within-precision`。例如 1 Hz 的 10 秒与 1000 Hz 的 10.5 秒正好相差半个粗刻度，报告保留 0.5 秒差值，仅此一项不会触发 `changed`。
- 标题序列相同可直接按顺序核对。否则沿用审计的候选算法，两个表的章数乘积不得超过 100 万。超限时查看 `pairing_error`，原始记录仍可查。即使无法逐章配对，章数不同或有序标题列表不同仍可确认，此时 `changed` 和 `needs_review` 同为真。空的配对和未配对列表均不能用于推断具体增删。`tables[].pairs[].group` 为数字或 `null`。同一张表内同一组的配对互斥，不能逐条累计为已确认变化。`unmatched_before` 与 `unmatched_after` 只列没有任何配对的章号。
- `changed` 表示来源、可比时长、标题序列或可比时间有变化。仅有刻度内微差时不置位。`needs_review` 独立标记证据不足、来源变化、表内异常或候选歧义。两者可同时成立。即使两者都为假，也只能说明可比字段未发现明确变化。

[Native 批量示例](examples/media_batch/main.mbt) 是独立 MoonBit 模块。它通过 `moon.work` 使用仓库中的核心库，仅示例依赖 `moonbitlang/x` 做本地文件分段读取。需具备 Native 编译环境。以下命令在仓库根目录开始，进入示例目录后请使用相对于该目录的路径或绝对路径。

```sh
moon update
python -B examples/media_batch/verify.py
cd examples/media_batch
moon run . --target native --release -- "原件.m4b" "成片.m4b" "原件2.mp4" "成片2.mp4"
```

验证脚本使用 FFmpeg 生成临时测试文件。批量程序本身无需 FFmpeg。每两个参数为一对，按次序每行输出一个 JSON 对象，含 `pair` 和 `report`，失败时给出 `side` 与 `error` 并继续处理下一对。直接执行构建出的程序时，退出码 0 表示没有明确变化或待复核项，1 表示有变化或待复核，2 表示参数错误或至少一对读取失败。CI 在 Ubuntu 上构建并执行该程序。

[同章数异常测试](media_diff_wbtest.mbt) 使用合成的 28 章时间轴模拟首章时长为零、002 缺失和 028 重复的情形，未使用事故原件。

## 许可

[MIT](LICENSE)。使用或分发时请保留版权和许可声明。
