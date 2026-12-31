# 单文件找回丢失的长章

[项目首页](../README.md) · [实现](../nero_recovery.mbt) · [API 接入](library.md#从同一文件恢复长章) · [自动复核](../web/verify_recovery.py)

本功能使用此分支的源码，尚未包含在 Mooncakes 0.3.0。适用场景是有声书重新封装后，QuickTime 轨丢失了长章，但同一文件的 Nero 目录仍在。输入只有受损文件。程序不会从声音猜测分章，也无法判断仅存的标题是否符合录音内容。

## 先试一次

在仓库根目录执行 `moon build --target js --release` 和 `node web/build.mjs`，打开 `_build/site/index.html`。

1. 点「单文件找回」。内置[待修样本](../web/sample/tide.m4b)是 22 分钟的合成静音，QuickTime 只剩中间两分钟。保留下来的标题应该位于第 10 分钟。
2. 核对 00:00、10:00、12:00 三个起点，展开「为什么能找回？」。此时只生成预览。下载的依据带有标题和原始整数刻度。
3. 确认后生成新副本。检查页面是否显示 10,314 个 AAC 包一致，再下载副本。重新导入这份副本应当停止，因为它已经不符合丢章条件。
4. 可拖入本地文件或从「章节核对」的冲突提示进入。更换文件或关闭窗口会撤销原有链接。全部处理都在本地，核验需要完整读取文件。请给下载副本选择新路径。

也可以在安装了原生编译环境的机器上操作。以下命令使用仓库工作区，先预览、人工确认，再显式运行写入命令。

```sh
moon update
cd examples/media_batch
moon run . --target native --release -- --preview-nero ../../web/sample/tide.m4b
moon run . --target native --release -- --recover-nero ../../web/sample/tide.m4b restored.m4b
```

第二条操作只新建文件。已存在的路径会被拒绝。仅在输出 `verified: true` 并核对输入和副本的音频后使用结果。若写入中断或失败，丢弃未验证的副本。预览中的 `planned.requires_aac` 标记借用外部原件时的要求。这里不借用原件，但始终要验证副本音频。

## 怎样确定每个起点

文件中有两套时钟。Nero 每秒 10,000,000 个刻度，只记起点。QuickTime 记录按本轨时钟计数的样本时长。假定原章节连续，从零开始，末章到可确认的音频末尾。将非负时间按最近的 100 纳秒记录，正好一半时向上取整。

给出 Nero 刻度 `t` 与原章节时钟 `H`，能舍入到该值的原始整数刻度 `x` 满足下式。

```text
(2t − 1) × H ≤ 2 × x × 10⁷ < (2t + 1) × H
```

下界取上整，上界严格排除。用 BigInt 找出最小和最大可取整数，两者相等才接受。例如录音中第二章起点为 19,650,192,290 个 Nero 刻度。在 4,410,000 Hz 时钟上唯一可取值是 8,665,734,800，对应 21,664,337/11,025 秒。界面显示到毫秒，写入采用这个精确分数。[枚举测试](../nero_recovery_wbtest.mbt)覆盖无解、多解、半刻度和大整数。

还需满足以下约束。

- 只有一条可核验的 AAC 音轨，满足[重建的容器限制](media.md#按原件重建全部章节实验性)。影片与原章节时钟相同。播放末尾、影片时长与编辑范围能够相互验证。
- 至少有一条 QuickTime 残留章。Nero 表严格更长，最多 254 章。唯一标题长度不超过 251 个 UTF-8 字节，拒绝重复、空白更改和接近截断上限的记录。原始 Nero 盒要求可按规范形式逐字节重现。
- 缺失样本须对应时长大于 2,147,483,647 刻度的长章，等于该值时停止。其余样本的标题、顺序和时长须吻合。仅允许[代码中明确校验](../nero_recovery.mbt)的两种单刻度情况，包括下一个保留章与当前样本之间隔着缺章时的时长压缩，以及唯一残留章移至零点后样本时长比显示时长多一刻度。
- 新时钟必须精确表示每个端点，单章步长严格小于上述上限。逐段检查写入字节，重新审计副本和音频。拒绝自动覆盖文件，原件核验失败也不会自动切换到本功能。

**唯一性只限于这些假设下的起点。** 如果另一个工具人为改过缺失章的标题，可能没有独立信息能揭示这种改动。完整 Nero 表也可能来自不同编辑版本。请核对内容，必要时改用独立原件或文字目录。

## 只改书名也会丢章吗？

我们用 [LibriVox 的公开录音](https://archive.org/details/usconstitution_1610_librivox)做了一组对照。请使用[这个 M4B](https://archive.org/download/usconstitution_1610_librivox/usconstitution_1610_librivox.m4b)。原书完好，故障是在副本中复现的。没有收集用户的私有文件。

[实验脚本](../web/verify_retag.py)用 Mutagen 1.48.1 分别保存两份副本，只从对照组去掉封面。核对其余标签和章节后，分别运行同一条改名命令，不指定时钟。

```sh
ffmpeg -nostdin -v error -i input.m4b -c copy -metadata "title=New Title" out.m4b
```

| FFmpeg 9.0.1 本机实验 | 自动选择的影片时钟 | QuickTime 实际样本 | 无效时长诊断 | 退出码 |
| --- | ---: | ---: | ---: | ---: |
| 去掉封面再改书名 | 44,100 Hz | 3 | 0 | 0 |
| 保留原封面再改书名 | 4,410,000 Hz | 1 | 2 | 0 |

带封面的副本只剩第二章。原来的 Nero 目录仍有三条。用受损文件单独恢复后，三章的标题、起点、终点都和原书相同，新书名和原封面 JPEG 字节都保留下来。把这份受损件直接用 `-c copy -movie_timescale 44100` 再封装一次，虽然章节轨有了三个样本，第一章却使用了第二章的标题。只比较这条命令与这份文件。读者也可以用独立原件或手工整理的目录。

完成[浏览器依赖安装与构建](cli.md#验证离线体验与媒体修复)后，在仓库根目录运行下列命令。需要兼容的封装器。若未复现丢章，脚本会停止，不把完整文件算作恢复成功。另见 [FFmpeg 关于封面与时钟的讨论](https://mail-archive.com/ffmpeg-devel%40ffmpeg.org/msg191419.html)。

```sh
python -B web/verify_retag.py original.m4b --capture retag-evidence --keep-input
```

`--capture` 要求新目录，不指定时使用临时目录。`--keep-input` 另存受损件。可加 `--native` 复核已构建的原生示例。结果中的 `comparison.json` 对比原书、两份预处理文件、两份改名文件、直接重封装件和恢复件。七份文件的 145,316 个 AAC 包、时间戳、大小及编码配置全部吻合。

## 显式指定时钟的对照

使用 LibriVox 的 [United States Constitution and Amendments](https://archive.org/details/usconstitution_1610_librivox)，文件为[这一版 M4B](https://archive.org/download/usconstitution_1610_librivox/usconstitution_1610_librivox.m4b)。原录音是好的。我们人为改变封装时钟以复现丢章，未获得任何报障用户的私有文件。

| 只比较这一份录音 | QuickTime 实际样本 | 首章标题 | 与健康录音逐章一致 |
| --- | ---: | --- | --- |
| 健康录音 | 3 | 01 - United States Constitution | 比对基准 |
| 受控丢章 | 1 | 02 - Amendments 1-10: the Bill of Rights | 否 |
| 直接重封装受损件，时钟设为 44,100 | 3 | 02 - Amendments 1-10: the Bill of Rights | 否，前两章同名 |
| 用受损件自身的 Nero 表重建 | 3 | 01 - United States Constitution | 是，三个标题及起止分数全部一致 |

本地使用 FFmpeg 9.0.1。以下两条命令分别制造受损副本和运行直接重封装对照。只用于实验，第一条可能报告两个无效时长。请使用临时目录与新文件名。

```sh
ffmpeg -n -i original.m4b -map 0:a -c copy -map_chapters 0 -metadata "title=Test Copy" -movie_timescale 4410000 damaged.m4b
ffmpeg -n -i damaged.m4b -map 0:a -map_chapters 0 -c copy -movie_timescale 44100 direct.m4b
```

单看 `ffprobe -show_chapters`，连受损件也可能出现三行，因为读取器可能同时使用两张表。因此测试还读取文字轨的 `stsz` 样本数和原始 `chpl`。上表只比较这两条具体命令。提供健康原件、显式重建目录或使用其他工具，可以得到不同结果。对照 [FFmpeg 9.0.1 的章节写入代码](https://github.com/FFmpeg/FFmpeg/blob/n9.0.1/libavformat/movenc.c#L7727-L7762)和[后续限制章节时钟的实现](https://github.com/FFmpeg/FFmpeg/blob/a838fb300cea0cccba3acf7fe557bd6780aeb1fe/libavformat/movenc.c#L8942-L8978)。新版本可能不再产生这种受损件。

### 复跑

完成[浏览器依赖安装与构建](cli.md#验证离线体验与媒体修复)后，在仓库根目录运行。第一条无需外部音频。第二条使用已下载的上述录音，结果写入新的 `evidence` 目录。已构建 Native 示例时可加 `--native`，比较浏览器和 Native 输出的完整文件与记录。

```sh
python -B web/verify_recovery.py
python -B web/replay_recording.py original.m4b --capture evidence
```

[复现脚本](../web/replay_recording.py)校验下载件的 SHA-256，仅使用该录音的 AAC 数据、已有章节样本、音频样本长度表与[存档的容器信息](../web/sample/constitution.json)拼出受控损坏件。容器信息共 2,191 字节，不含音频。拼好后再次核对整文件哈希。相同的 FFmpeg 构建可另加 `--check-muxer` 现场重封装，要求输出逐字节相同。其他构建可能仅因编码器标签不同而不匹配。

浏览器恢复阶段只接收受损件。下载完成后，独立脚本才用健康录音的章节作为判定基准。三个文件的 145,316 个 AAC 包、时间戳、大小与编码配置全部相符。还对副本完整解码，逐字节比较受损件与副本的影片头、Nero 表及元数据。Mutagen 1.47.0 的起点显示受影片时钟影响，故另外按 100 纳秒直接解读原始 Nero 字节。比较结果见 `comparison.json` 和 `evidence.json`。

### 扩展实验

可在兼容的 FFmpeg 9.0.1 环境下执行 `python -B web/verify_loss_patterns.py --report patterns.json`。它枚举 2 至 6 章的全部长短混合排列，共 114 组。每组都比较原始预设、下载副本、音频包、容器头和完整解码结果。另有一组编辑列表与媒体时长矛盾的输入必须拒绝。若本机封装器没有产生预期的丢章，实验会提示前提不满足。合成数据不能推算真实用户文件的成功率。
