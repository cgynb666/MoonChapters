///|
/// Author chapters from a text outline. Unlike new(), this reader also
/// accepts a supported plain AV movie with no existing chapter track.
pub fn ChapterRebuildReader::for_toc(
  size : Int64,
) -> ChapterRebuildReader raise Invalid {
  { ..ChapterRebuildReader::new(size), allow_new: true, }
}

///|
fn toc_for_duration(
  text : String,
  duration : Time,
) -> Array[Entry] raise Invalid {
  guard text.length() <= 2097152 && @utf8.encode(text).length() <= 2097152 else {
    raise Input("文字目录不能超过 2 MiB")
  }
  let toc = parse_toc(text)
  guard toc.length() <= 2000 else { raise Input("文字目录最多 2000 章") }
  guard toc[0].start.n == 0N else {
    raise Input("首章必须从 00:00 开始")
  }
  let rows = []
  for i, e in toc {
    guard e.start.before(duration) else {
      raise Input("目录第 \{e.line} 行起点必须早于成片结尾")
    }
    guard !e.title.contains("\u0000") else {
      raise Input("目录第 \{e.line} 行标题包含 NUL")
    }
    let end = if i + 1 < toc.length() { toc[i + 1].start } else { duration }
    rows.push({ ..e, end: Some(end), })
  }
  rows
}

///|
/// Use the verified playback end directly. No rounded wall-clock value
/// or user-supplied total duration participates in the write.
pub fn ChapterRebuildReader::plan_toc(
  self : ChapterRebuildReader,
  text : String,
) -> ChapterRebuild raise Invalid {
  let p = self.probe
  guard p.phase is Complete(plan, _) && self.raw is Some(raw) else {
    raise Input("成片读取未完成")
  }
  guard plan.playback is Some(duration) else {
    raise Input("无法核实播放时长，不能确定末章结束位置")
  }
  let entries = toc_for_duration(text, duration)
  if plan.samples.is_empty() {
    guard self.allow_new && plan.nero is None else {
      raise Input("不支持该章节结构")
    }
    let t = new_text_track(raw[:], p.media, duration)
    let tables = build_chapter_tables(
      entries,
      duration,
      mp_time(1L, t.scale),
      false,
    )
    self.assemble({ ..tables, create: Some(t), })
  } else {
    self.assemble(
      build_chapter_tables(entries, duration, plan.unit, plan.nero is Some(_)),
    )
  }
}
