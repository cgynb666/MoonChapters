# 文本命令行、匹配规则与测试

[项目首页](../README.md) · [在线演示](https://cgynb666.github.io/MoonChapters/) · [媒体写入](media.md) · [Native 批量示例](library.md#比较两份审计结果与批量处理)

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
- 音频 CUE 按每秒 75 帧计算。`--frames` 依次填写每个 FILE 的时长，单位是帧，与曲目数量无关。示例的第二章始于 76/75 秒，结束于 225/75 秒。结果可与 [预期.ffmeta](../examples/预期.ffmeta) 对照。
- 只支持大写指令、递增的 AUDIO 曲号、每轨 TITLE 和 INDEX 01，可选 INDEX 00。章节分界采用 INDEX 01，保留 INDEX 00 供查询。遇到 PREGAP、POSTGAP、其他索引或数据轨会报错。文件名仅作标签，时长由使用者提供。
- 导出只包含章节标题和时间，不保留全局标签、流标签、专辑、作者、注释或其他附加字段。标题内的等号、分号、井号、反斜杠和换行按 [FFmpeg 规范](https://ffmpeg.org/ffmpeg-formats.html#Metadata-1) 转义。FFmpeg 9.0.1 可能把以反斜杠结尾的标题与下一行合并，遇到这种标题会停止导出并标明行号。

## 构建和验证

本分支用 `moonc 1.0.0-rc3` 和 Node.js 24 验证。执行 `moon version --all` 查看编译器版本。Windows 的 `.\verify.cmd` 依次查找 `MOON_HOME`、项目本地 `.tools/sdk` 和 PATH。建议显式指向当前工具链，避免旧缓存。无需安装 npm 包。其他系统也可逐条运行下列命令。

```powershell
moon version --all
moon fmt --check
moon check --deny-warn
moon test --target wasm-gc
moon test --target js
moon build --target js --release
node --test check.test.mjs export.test.mjs probe_js/bridge.test.mjs
```

解析、时间计算、匹配、中文报告与 FFmetadata 导出均在 MoonBit 中完成。Node.js 处理本地文件、参数和退出码。集成测试从其他目录读取中文文件，以穷举配对校验 3844 组短序列的所有候选，并检查导出失败时不会覆盖文件。

可选的独立验证使用 Python 3、FFmpeg 和 ffprobe。先完成 JS 构建，再运行 `python verify_ffmpeg.py`。脚本在临时目录生成三秒静音，检查实际导出的章节表和封装后的 M4B、MKA。原始文件要求精确的 1/75 秒时间基和整数帧。封装后按各自刻度检查，刻度不得粗于 1 毫秒，误差不得超过半个刻度。日常运行无需这些验证工具。

### 验证离线体验与媒体修复

在仓库根目录完成上述 JS 构建。另需 Chrome、Python 3.10 或以上、Playwright、Mutagen、FFmpeg（含 libx264）和 ffprobe。可在独立 Python 虚拟环境中运行下列命令。

```sh
python -m pip install playwright==1.61.0 mutagen==1.47.0
node web/build.mjs
python -B web/verify.py
python -B web/verify_media.py
python -B web/verify_repair.py
python -B web/verify_rebuild.py
python -B web/verify_write.py
python -B web/verify_sample.py
python -B verify_aac.py --large
python -B web/verify_long.py
python -B web/verify_reference.py
python -B web/verify_listening.py
python -B web/verify_recovery.py
```

网页测试在断网 Chrome 中生成并下载月相样片和音频演练的修复副本，同时检查篡改拦截、下载保护和关闭体验后的编辑状态。Native 用法另见[独立消费端](library.md#比较两份审计结果与批量处理)。
