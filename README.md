# MoonChapters · 发布前章节核对

对照老师写的课程目录和剪辑软件导出的 FFmetadata 章节表，查出漏章、额外章节、时间偏移和需要人工判断的同名章节。只读两个 UTF-8 文本文件，原稿和视频都不会被修改。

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
- 只去掉标题首尾空白。按顺序尽量多地配对同名章，检查每一对能否出现在某个最优结果里。同一位置存在多种配对时列为 AMBIGUOUS。不同位置的候选可能互相制约，不能随意组合。两对确定匹配之间各有一节未配对、显示时间相同，单列为疑似标题冲突。
- 默认向下取整显示时间，因此 60.4 秒与 01:00 一致。加 `--nearest` 改为最近整秒，半秒向上。JSON 的 `delta_s` 是章节表起点减目录时间，保留整数或精确分数。负数表示提前。即使显示相符，原始差值也照常提供。
- `unmatched_toc` 和 `unmatched_ff` 分别为总章数减最多配对数，含疑似标题冲突及尚不确定是哪一章的缺口。只有可以定位的缺章与多余章才分别进入 `missing` 和 `extra`。
- 每份最多 2000 章，两份章数乘积最多 100 万，候选最多 2 万对。时间输入分量限定在非负有符号 64 位范围，内部运算使用大整数分数。该工具无法检查视频中的实际讲课内容。当前没有写回、CUE 导入和导出功能。

## 构建和验证

开发和测试使用 MoonBit CLI 0.1.20261207。Windows 运行 `.\verify.cmd` 优先使用本地 `.tools/sdk`，找不到时使用 PATH 里的工具链，其他机器需预装兼容版 MoonBit 和 Node.js 24。没有 npm 包依赖。下列命令可在已有工具链的终端逐条运行。

```powershell
moon check
moon test --target wasm-gc
moon test --target js
moon build --target js --release
node --test check.test.mjs
```

MoonBit 库入口为 `check_json(toc, ff, nearest)`。解析、时间计算、候选匹配和 JSON 编码都在 MoonBit 中完成。Node.js 负责本地文件读取、命令行参数和报告显示。单元测试覆盖格式和时间边界，集成测试从其他目录读取中文文件，并以穷举配对校验 3844 组短序列的所有候选。
