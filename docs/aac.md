# 参考文件与成片的 AAC 核验

MoonChapters 0.3.0 提供的 `AacVerifier` 适用于只有一条 AAC 音轨的有声书。给文件换过封面或章节后，比较两侧的编码音频、包边界和有效时间线。章节、封面和标题本来就可能变化，仍应另用 `compare_media` 和元数据工具核对。

## 什么时候会自动核验

在「双文件对照」中按原件恢复等长标题或重建全部章节时，如果两侧启用的音视频轨各只有一条音轨，就必须先逐包核验。文件扩展名和时基不影响判定。仅查看章节差异不会触发整段音频读取。核验可能读完两份文件的全部编码音频，取消或换片会作废当前预览。

- 只有 `equal` 才继续展示改动。即便录音听起来一样，重新编码或不支持的封装也可能导致中止。仍需人工确认章节含义。
- 普通含视频或多音轨的组合会提示未核验音画。若参考重建需要降低时基或写入宽时长字段，仍强制要求核验通过。文字目录写入、同一文件内的双表同步没有外部参照。
- Native 的 `--preview-rebuild` 和 `--rebuild` 在成功的 JSON 中返回 `reference_audio`。核验通过时包含 `status: equal` 和包数，未核验时为 `status: not_checked` 并说明原因。必需的核验失败会退出 2，且不会创建输出文件。
- 调用库的程序应读取 `TitleRepair::requires_aac()` 或 `ChapterRebuild::requires_aac()`。若返回真，宿主必须用生成计划时的同一对不可变文件运行 `AacVerifier` 并取得 `Equal`，再允许应用改动。计划自身不读取音频载荷。

## 从源码试跑

在具备 Native 编译环境的仓库根目录执行以下命令，路径相对于示例目录。

```sh
moon update
cd examples/media_batch
moon run . --target native --release -- --verify-aac ../../web/sample/take-b.m4b ../../web/sample/damaged.m4b
```

随附样片应返回 `equal` 和 131 个包。将 `take-b.m4b` 换成 `take-a.m4b` 可复测同长异音。

直接执行编译出的 `media_batch --verify-aac ../../web/sample/take-b.m4b ../../web/sample/damaged.m4b` 会打印一行 JSON。此命令只读，没有生成副本的步骤。

| status | 退出码 | 如何使用 |
|---|---|---|
| equal | 0 | 所有受支持的音频检查一致，packets 为两侧各自的包数。章节标题与时间是否适合仍由使用者确认 |
| different | 1 | 检出了编码配置、时间或包差异。重编码也可能触发此结果，不能据此断言作品不同或文件损坏 |
| unverifiable | 2 | 输入、结构、支持范围或读取失败导致证据不足。停止依赖这次核验的操作 |

全局原因 configuration、presentation、count 分别指配置、播放起点或时长、包数。volume 表示 tkhd 轨音量字段变化。MoonBit 调用方可匹配 AacDiffKind 枚举，code() 给出对应的 JSON 字符串。它们优先于逐包扫描，packet 和 time_s 为 null。逐包原因 duration、size、payload 分别表示时长、大小、内容不同。packet 从 1 开始，time_s 是参考音轨中该包开始的位置，以精确分数秒给出。编码器预卷可能让第一个包的时间为负。若多个条件同时失败，仅报告先遇到的一项。

## 接入

纯 MoonBit 接口见 [AacVerifier](../aac_compare.mbt) 和 [Native 读取循环](../examples/media_batch/audio.mbt)。创建时传入参考与目标的字节数。重复调用 request，严格按 side、offset、length 从同一个不可变文件快照读取，随后 feed。没有下一次请求时取 finish。提前 finish 会返回证据不足。取消或 I/O 失败时调用 cancel 并丢弃实例，禁止在两次读取之间替换文件。Native 示例对两个已打开文件复查长度和修改时间，无法识别保留时间戳的等长改写或路径替换，请使用稳定副本。

下面的函数适合用小型内存样片试跑。按[库接入说明](library.md#在-moonbit-中调用)导入 `cgynb666/moonchapters`。大文件请按上面的 Native 示例分段读盘，不要把整个文件装入内存。

```moonbit
fn check_recordings(
  reference : Bytes,
  target : Bytes,
) -> @moonchapters.AacVerdict raise @moonchapters.Invalid {
  let verifier = @moonchapters.AacVerifier::new(
    reference.length().to_int64(),
    target.length().to_int64(),
  )
  while verifier.request() is Some(r) {
    let file = if r.side is Reference { reference } else { target }
    let i = r.offset.to_int()
    verifier.feed(r.side, r.offset, file[i:i+r.length].to_owned())
  }
  verifier.finish()
}
```

JS 示例需要先在根目录执行 `moon build --target js --release`。下面的输入为两个浏览器 File。可以把模块和调用方打包到本地应用。

```js
import { open_aac } from './_build/js/release/build/probe_js/probe_js.js'

async function verify(reference, target) {
  const files = [reference, target]
  const feed = open_aac(reference.size, target.size)
  let q = JSON.parse(feed(-1, -1, new Uint8Array()))
  while (!q.status) {
    const {side, offset, length} = q
    const data = await files[side].slice(offset, offset + length).arrayBuffer()
    q = JSON.parse(feed(side, offset, new Uint8Array(data)))
  }
  return q
}
```

读取异常会让上述 Promise 拒绝，调用方应显示无法核实。取消时停止读取并丢弃闭包。耗时较长的扫描建议放到 Worker 中。

## 证据边界

- 仅非分片、单个非空本地 mdat、一条启用的 mp4a 音轨，允许文字轨。视频、章节配图视频轨、多音轨、外部媒体、加密、未知采样表、复杂编辑、逆序或重叠音频块会中止。对文字轨不做章节核验。
- 检查版本 0 样本描述、AAC-LC 基本配置、完整 AudioSpecificConfig 字节与声道和采样字段。忽略 ES 编号、缓冲区与码率提示。只接受无分组或两侧相同的常见统一 roll 分组。无编辑或一段正向 1 倍速编辑，比较编辑起点和播放长度，再按各自时基精确比较每包时长。验证全部编码包，包括被编辑表裁掉的部分。同时比较 tkhd 轨音量。未核验声道平衡、影片音量、ReplayGain 等增益标签，也没有解码或验证音频码流的有效性。
- 物理偏移、stco 与 co64、stsc 分块和时基允许不同。逐包按解码顺序比较，连续请求合并到最多 256 KiB，单包超过该值即停止。首次字节差异由当前批次的游标快照回放定位。没有把整条音轨或全部包对象保存在内存中。
- 每侧 moov 上限 32 MiB，最多 1,000 万包、100 万数据块。索引占用与两侧 moov 大小有关，额外音频缓存与批次上限有关。运行时、文件读取层及 JS 复制另占内存。最坏情况需要读两份文件的全部音频，过于零散的布局会产生更多 I/O。
- 这项核验不证明文件来源、作者、作品归属、听感或章节语义。不得据此绕开既有容器写入防护。

## 复测

安装 FFmpeg、Chrome 与 Python Playwright 后运行 `python -B verify_aac.py --large`。可用 `--pair a.m4b b.m4b` 添加已知一致的本地对照，路径与内容不会写入测试报告。先跑 `python -B examples/media_batch/verify.py` 构建独立示例，再加 `--native` 比对 Native 与浏览器。测试里的 FFprobe 对照使用相同时基的样本，等价时基和不同分块由 [结构测试](../aac_wbtest.mbt) 覆盖。

浏览器记录读取后的 JS 堆采样最大值，包含运行时，并非进程内存峰值。Linux Native 记录单次进程耗时与最大常驻内存。默认无需下载媒体。PR 正文中加入 `[aac-public-sample]` 可另行请求 CI 下载固定校验值的 [LibriVox 公开朗读](https://librivox.org/united-states-constitution-and-amendments-by-united-states-government/) 作同一文件双读性能对照。下载不可用时日志会标明跳过，不计入实测。
