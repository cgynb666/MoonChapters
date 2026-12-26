///|
fn draft_digits(n : BigInt) -> String {
  if n < 10N {
    "0\{n}"
  } else {
    n.to_string()
  }
}

///|
/// Render a one-line-per-chapter draft using the same rounding as align.
/// Keep titles intact and reject ambiguous output instead of adjusting times.
pub fn render_toc(
  entries : Array[Entry],
  nearest : Bool,
) -> String raise Invalid {
  guard !entries.is_empty() else { raise Input("没有可复制的章节") }
  let buf = StringBuilder()
  let mut previous = -1N
  for i, entry in entries {
    let title = entry.title
    guard !title.trim().is_empty() else {
      raise Input("第 \{i + 1} 章标题为空。")
    }
    guard !title.contains("\n") &&
      !title.contains("\r") &&
      !title.contains("\u2028") &&
      !title.contains("\u2029") else {
      raise Input(
        "第 \{i + 1} 章标题含换行，无法生成单行目录。",
      )
    }
    let t = entry.start.display(nearest)
    guard t > previous else {
      raise Input(
        "第 \{i}、\{i + 1} 章取整后起点未递增，请检查时间或切换取整方式。",
      )
    }
    previous = t
    if i > 0 {
      buf.write_char('\n')
    }
    if t >= 3600N {
      buf.write_string(draft_digits(t / 3600N))
      buf.write_char(':')
    }
    buf.write_string(draft_digits(t / 60N % 60N))
    buf.write_char(':')
    buf.write_string(draft_digits(t % 60N))
    buf.write_char(' ')
    buf.write_string(title)
  }
  buf.to_string()
}
