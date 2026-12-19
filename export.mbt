///|
fn escape_title(title : String) -> String raise Invalid {
  guard !title.contains("\u0000") && !title.contains("\r") else {
    raise Input("标题含有不支持的控制字符")
  }
  let buf = StringBuilder()
  for ch in title {
    if ch == '=' || ch == ';' || ch == '#' || ch == '\\' || ch == '\n' {
      buf.write_char('\\')
    }
    buf.write_char(ch)
  }
  buf.to_string()
}

///|
fn ticks(t : Time, scale : Time, line : Int32) -> BigInt raise Invalid {
  let n = t.n * scale.d
  let d = t.d * scale.n
  guard n % d == 0N && n / d <= 9223372036854775807N else {
    raise Input("第 \{line} 行时间无法用当前时间基精确表示")
  }
  n / d
}

///|
/// Render only title and timing fields. Discontinuities with explicit ends are retained.
/// total_seconds supplies a missing final boundary for whole-second TOCs.
pub fn render_ffmeta(
  entries : Array[Entry],
  total_seconds? : BigInt,
) -> String raise Invalid {
  guard !entries.is_empty() else { raise Input("没有可导出的章节") }
  let buf = StringBuilder()
  buf.write_string(";FFMETADATA1\n")
  for i, x in entries {
    let next = if i + 1 < entries.length() {
      Some(entries[i + 1].start)
    } else {
      total_seconds.map(fn(n) { ratio(n, 1N) })
    }
    let stop = match (x.end, next) {
      (Some(end), Some(limit)) => {
        guard !limit.before(end) else {
          raise Input("第 \{x.line} 行章节重叠或超过总时长")
        }
        end
      }
      (Some(end), None) | (None, Some(end)) => end
      _ => raise Input("末章缺少终点，请提供总时长")
    }
    guard x.start.before(stop) else {
      raise Input("第 \{x.line} 行章节结束时间须晚于起点")
    }
    let scale = x.scale.unwrap_or(ratio(1N, 1N))
    guard scale.n <= 2147483647N && scale.d <= 2147483647N else {
      raise Input("第 \{x.line} 行时间基超过 FFmpeg 整数范围")
    }
    let a = ticks(x.start, scale, x.line)
    let z = ticks(stop, scale, x.line)
    // FFmpeg 9.0.1 treats even a doubled trailing backslash as a
    // continuation and may consume the following [CHAPTER] header.
    guard !x.title.has_suffix("\\") else {
      raise Input(
        "第 \{x.line} 行标题以反斜杠结尾，FFmpeg 可能吞掉下一章，请修改标题后再导出",
      )
    }
    let title = escape_title(x.title)
    buf.write_string(
      "[CHAPTER]\nTIMEBASE=\{scale.n}/\{scale.d}\nSTART=\{a}\nEND=\{z}\ntitle=\{title}\n",
    )
  }
  buf.to_string()
}

///|
fn duration_seconds(text : String) -> BigInt raise Invalid {
  let value = if text.contains(":") {
    clock_value(text[:], "总时长")
  } else {
    unsigned_value(text[:], "总时长（秒）")
  }
  guard value <= 9223372036854775807N else {
    raise Input("总时长超出 64 位整数范围")
  }
  value
}

///|
/// JS bridge. "toc" accepts seconds or a clock, "cue" accepts CD frame counts.
pub fn export_json(source : String, text : String, duration : String) -> String {
  try {
    let ff = match source {
      "toc" =>
        render_ffmeta(parse_toc(text), total_seconds=duration_seconds(duration))
      "cue" => {
        let lengths : Array[BigInt?] = []
        for part in duration.split(",") {
          let index = lengths.length() + 1
          lengths.push(
            if part == "?" {
              None
            } else {
              Some(unsigned_value(part, "第 \{index} 个 FILE 的帧数"))
            },
          )
        }
        render_ffmeta(cue_chapters(parse_cue(text), lengths))
      }
      _ => raise Input("来源需要 toc 或 cue")
    }
    let result : Json = { "text": @json.ToJson::to_json(ff) }
    result.stringify()
  } catch {
    Input(msg) => {
      let failure : Json = { "error": @json.ToJson::to_json(msg) }
      failure.stringify()
    }
  }
}
