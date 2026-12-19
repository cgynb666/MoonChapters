///|
fn label(title : String) -> String {
  let quoted = @json.ToJson::to_json(title).stringify()
  quoted[1:quoted.length() - 1].to_owned()
}

///|
fn shift_label(delta : String) -> String {
  match delta.strip_prefix("-") {
    Some(rest) => "早 \{rest}"
    None => "晚 \{delta}"
  }
}

///|
pub fn render_report(r : Report) -> String {
  let lines : Array[String] = []
  for span in r.shift_runs {
    lines.push(
      "目录第 \{span.first_line} 至 \{span.last_line} 行，连续 \{span.count} 章均\{shift_label(span.delta_s)} 秒。请检查这段之前是否有剪辑。",
    )
  }
  for x in r.missing {
    lines.push("缺章  目录第 \{x.line} 行「\{label(x.title)}」")
  }
  for x in r.extra {
    lines.push("多余  章节表第 \{x.line} 行「\{label(x.title)}」")
  }
  for x in r.title_conflicts {
    lines.push(
      "疑似标题冲突  目录第 \{x.toc.line} 行「\{label(x.toc.title)}」与章节表第 \{x.ff.line} 行「\{label(x.ff.title)}」显示时间相同",
    )
  }
  let mut ok = 0
  for group in r.groups {
    if group.kind == "OK" {
      ok += 1
      continue
    }
    let shift = group.kind == "SHIFT"
    let prefix = if shift {
      "偏移"
    } else {
      lines.push("匹配有歧义，以下候选需人工确认")
      "  候选"
    }
    for c in group.candidates {
      let delta = c.delta_s
      let when = if shift {
        shift_label(delta)
      } else if delta.has_prefix("-") || delta == "0" {
        "相差 \{delta}"
      } else {
        "相差 +\{delta}"
      }
      lines.push(
        "\{prefix}  目录第 \{c.toc_line} 行「\{label(c.title)}」 ↔ 章节表第 \{c.ff_line} 行，\{when} 秒",
      )
    }
  }
  lines.push(
    "正常 \{ok} 节。按标题顺序匹配后，目录未配对 \{r.unmatched_toc} 节，章节表未配对 \{r.unmatched_ff} 节。",
  )
  lines.join("\n")
}

///|
pub fn check_text(toc : String, ff : String, nearest : Bool) -> String {
  try {
    let r = align(parse_toc(toc), parse_ffmeta(ff), nearest)
    let issue = r.unmatched_toc > 0 ||
      r.unmatched_ff > 0 ||
      r.groups.any(fn(g) { g.kind != "OK" })
    let response : Json = {
      "issue": @json.ToJson::to_json(issue),
      "text": @json.ToJson::to_json(render_report(r)),
    }
    response.stringify()
  } catch {
    Input(msg) => {
      let failure : Json = { "error": @json.ToJson::to_json(msg) }
      failure.stringify()
    }
  }
}
