# MoonChapters

用文字目录核对视频、播客和有声书的章节，找出漏章、错位和同名歧义。对支持的 MP4、M4B 和 M4A，可以把正确目录写进新副本，保留原文件，音视频不转码。

**[打开在线演示](https://cgynb666.github.io/MoonChapters/)**　·　[复现课程目录核对](#复现课程目录核对)　·　[浏览器操作指南](docs/media.md)　·　[文本 CLI](docs/cli.md)　·　[MoonBit API 与 Native 示例](docs/library.md)　·　[测试记录](https://github.com/cgynb666/MoonChapters/actions/workflows/test.yml)

从原件借用章节时，如果两边都是单音轨且无视频，网页和 Native 重建示例会先[逐包核对 AAC 和播放时间线](docs/aac.md)。选错同样时长的录音或无法核验时，会停止生成副本。从 0.2.0 升级时，请先阅读 [0.3.0 迁移说明](CHANGELOG.md)。

## 同样长的两份录音，选哪份恢复章节？

打开 **音频验源演练**，任选一份原件。三份 M4B 都是 6 秒合成测试音，待修文件只剩一章。选错时会显示首个差异，选对后浏览器会重建三章，再逐包核对副本。可以下载三份输入和现场生成的副本，用 [FFprobe 独立复核](docs/media.md#音频验源演练)。

## 用 12 秒样片试一次

点击页面标题旁的 **月相修复体验**，无需上传文件。短片《月相手记》每 3 秒切换一幅画面。我们特意删掉了「上弦月」的章节记录，又把「下弦月」从第 9 秒推迟到第 10 秒。点击表格里的时间，看看章节和画面在哪里错开。

[![月相手记现场核对结果。补回第 3 秒的上弦月，将下弦月从第 10 秒移回第 9 秒，四章均通过校验。](docs/sample.png)](https://cgynb666.github.io/MoonChapters/)

月相体验只内嵌[待修视频](web/sample/moon.mp4)和[文字目录](web/sample/moon.txt)。修复副本在本机生成。下载目录和副本，放进「章节核对」，应看到 **标题和起点匹配 4**。还可以在「双文件对照」里比较原样片与副本。

## 换成自己的文件

| 手头有什么 | 选择哪个工具 | 可以检查或得到什么 |
| --- | --- | --- |
| 课程目录和剪辑后的成片 | 章节核对 | 定位缺章、多章和偏移。多个同名章节无法唯一配对时，列出候选供确认 |
| 一份带章节的成片 | 章节核对 | 检查内部两套记录，复制整秒目录草稿。由同一文件生成的草稿不能作为独立证据 |
| 重新封装前后的两个文件 | 双文件对照 | 分别比较各来源的标题与起止时间。确认原件可信后可预览修复 |
| 确认过的整秒目录和成片 | 写入章节 | 首次添加章节，或替换全部旧章节。末章结束位置取自核实后的播放时长 |
| 文字目录或音频 CUE 分轨表 | 格式转换 | 导出 FFmetadata 章节表。CUE 使用每秒 75 帧的精确时间 |

**写入前请核对整份目录。** 整秒目录会替换旧章节的亚秒起点。首次写入只创建 QuickTime 章节轨，部分播放器可能不显示。工具不会从音画内容推断正确分章。文件在浏览器本地处理，下载时请使用新文件名。

### 为什么要检查两套章节记录？

同一份 MP4 可能同时有 QuickTime 章节轨和 Nero 章节表。假设第 2 章原名「例题」，一次修改后会遇到两种情况。

| 成片的 QuickTime 轨 | 成片的 Nero 表 | 怎样发现问题 |
| --- | --- | --- |
| 例题 | 习题 | 单文件审计会显示冲突。两套记录都保留，由你确认可信来源 |
| 习题 | 习题 | 文件内部一致。与原件对照，才能发现两个来源都改了标题 |

[可复现测试](web/verify_repair.py) 用合成文件覆盖以上情况。程序能确认发生了什么变化，改动是否符合剪辑意图仍需要人判断。

## 在自己的项目里使用

核心库用 MoonBit 实现[分数时间](time.mbt)、[按顺序匹配并保留全部最优候选](align.mbt)、[容器审计](mp4_audit.mbt)与[重建计划](rebuild.mbt)。宿主按请求读取字节、生成副本并校验。核心库不调用 FFmpeg。

### 安装 MoonBit 库

在自己的 MoonBit 模块根目录运行下列命令，安装 [MoonChapters 0.3.0](https://mooncakes.io/docs/cgynb666/moonchapters)。

```sh
moon add cgynb666/moonchapters@0.3.0
```

0.3.0 增加流式 AAC 核验与长章节时基处理。使用库借用原件章节时，须先检查 `plan.requires_aac()`，如果返回真，只有对同一对文件取得 `Equal` 后才可继续。调用方负责文件读写、核验和副本校验。参见[可运行的测试](docs/library.md#在-moonbit-中调用)与[公开接口](pkg.generated.mbti)。

以下 CLI 和 Native 示例使用仓库内的脚本与样片，请在克隆仓库后运行。

### 复现课程目录核对

在仓库根目录使用 MoonBit 工具链和 Node.js 24，无需安装 npm 依赖。先核对一份故意漏章的[示例](examples/README.md)。**这次预期返回 1**，表示发现差异。目录第 3 行的「练习」缺失，第 4 行的「总结」晚了 5 秒。

```sh
moon build --target js --release
node chapters.mjs check examples/课程目录.txt examples/发布前章节表.ffmeta
```

假设你已确认文字目录正确，成片总长为 3 分 30 秒。用它生成一份新章节表，再核对一次。这次应显示「正常 4 节」并返回 0。

```sh
node chapters.mjs export toc examples/课程目录.txt course.ffmeta --seconds 03:30
node chapters.mjs check examples/课程目录.txt course.ffmeta
```

这里核对的是新章节表，原表和成片都没有改动。若 `course.ffmeta` 已存在，请在两条命令中换用同一个新文件名。返回 2 表示输入或运行错误。另见[多文件 CUE 导出示例](docs/cli.md#导出章节表)。

执行 `node web/build.mjs` 可生成单文件离线版 `_build/site/index.html`。

### 用 Native 命令行重做样片

需要 Native 编译环境。以下命令从仓库根目录开始。先看预览的 `before` 和 `planned`，再写入新文件。示例通过 `moon.work` 使用本地核心库。

```sh
moon update
cd examples/media_batch
moon run . --target native --release -- --preview-toc ../../web/sample/moon.txt ../../web/sample/moon.mp4
moon run . --target native --release -- --write-toc ../../web/sample/moon.txt ../../web/sample/moon.mp4 fixed.mp4
```

输出应包含 `"verified":true` 和 `"chapters":4`。已有同名文件会被拒绝。失败或中断时请勿使用残留副本。详见 [Native 消费端](examples/media_batch) 和 [批量对照](docs/library.md#比较两份审计结果与批量处理)。

## 如何验证无损修复

写入会改变章节、容器索引及文件大小。网页和 Native 程序按计划逐段核对副本，再重新读取章节和播放时长。独立测试还会用 FFprobe 检查音视频包的数据哈希、时间戳、时长、大小与编码参数，用 Mutagen 检查 Nero 表。

| 验证对象 | 验证结果与范围 |
| --- | --- |
| [音频验源演练](web/verify_listening.py) | 三份 6 秒合成音频，交换 A、B 后核验结论随之反转。恢复 1 章至 3 章，131 个音频包逐包一致 |
| [内置合成样片](web/verify_sample.py) | 两套表均从 3 章改为 4 章。144 个视频包、564 个静音音频包逐包一致，FFmpeg 完整解码通过 |
| [完整 CC0 视频](docs/media.md#按原件重建全部章节实验性) | 本地用修改首章标题的参照做重建，600 个视频包、939 个音频包逐包一致，完整解码通过 |
| 4 份有声书稀疏缓存 | 共 59 章，核验索引、标题、时间和交错布局。缺少音频主体，未验证音频完整性与播放效果 |

媒体写入仍为实验功能，仅限通过结构检查的非分片、单个本地 `mdat` 文件。仅含 Nero、时长无法核实、数据区重叠或时间刻度无法精确表示时会停止。4 GiB 边界只做过模拟测试。上表不能推算任意文件或播放器的兼容率。

[构建和测试](docs/cli.md#构建和验证)　·　[媒体支持范围](docs/library.md#实验性-mp4m4b-只读接口)　·　[MIT 许可证](LICENSE)
