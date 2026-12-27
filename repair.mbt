///|
/// Titles only. Each source must match the processed chapter timeline.
pub(all) enum TitleBasis {
  Original(Mp4Audit)
  UseQuickTime
  UseNero
}

///|
pub struct TitlePatch {
  table : ChapterTable
  chapter : Int32
  offset : Int64
  old_title : String
  new_title : String
}

///|
/// Snapshot of the requested edits. The caller owns file I/O.
pub struct TitleRepair {
  size : Int64
  priv check_reference : Bool
  priv edits : Array[TitlePatch]
  priv expected : Array[Entry]
  priv nero : Array[Entry]?
}

///|
/// Classify by enabled tracks, never by filename. An unsupported audio
/// description in this class must fail verification, not silently opt out.
fn single_audio_pair(a : Mp4Audit, b : Mp4Audit) -> Bool {
  fn single(x : Mp4Audit) -> Bool {
    x.track_times.length() == 1 && x.track_times[0].kind == "soun"
  }
  single(a) && single(b)
}

///|
/// The host must obtain Equal on the same input snapshots before writing.
pub fn TitleRepair::requires_aac(self : TitleRepair) -> Bool {
  self.check_reference
}

///|
pub fn TitleRepair::patches(self : TitleRepair) -> Array[TitlePatch] {
  self.edits.copy()
}

///|
/// Unlike the read-only reader this also checks media placement.
pub struct Mp4RepairReader {
  priv probe : Mp4Probe
  priv mut nero_offsets : Array[Int64]?
}

///|
pub fn Mp4RepairReader::new(size : Int64) -> Mp4RepairReader raise Invalid {
  { probe: Mp4Probe::new(size), nero_offsets: None, }
}

///|
pub fn Mp4RepairReader::request(self : Mp4RepairReader) -> Mp4Range? {
  self.probe.request()
}

///|
pub fn Mp4RepairReader::feed(
  self : Mp4RepairReader,
  offset : Int64,
  data : Bytes,
) -> Unit raise Invalid {
  let p = self.probe
  let phase = p.phase
  // Never allow a failed extra validation to leave a reusable reader.
  try {
    p.feed(offset, data)
    match phase {
      Movie(_) => {
        guard p.phase is Titles(plan, _) else {
          raise Input("成片需要 QuickTime 章节轨")
        }
        self.nero_offsets = Some(repair_layout(data[:], offset, plan, p.media))
      }
      Titles(_, _) => {
        let n = mp_num(data[:], 0, 2).to_int()
        let raw = data[2:2 + n]
        guard raw.equal_to_bytes(@utf8.encode(mp_title(raw))) else {
          raise Input(
            "QuickTime 标题包含额外空白或字节标记，拒绝修复",
          )
        }
      }
      _ => ()
    }
  } catch {
    Input(msg) => {
      p.phase = Failed
      raise Input(msg)
    }
  }
}

///|
fn same_boundaries(x : Entry, y : Entry) -> Bool {
  x.start.n == y.start.n &&
  x.start.d == y.start.d &&
  (match (x.end, y.end) {
    (Some(a), Some(b)) => a.n == b.n && a.d == b.d
    (None, None) => true
    _ => false
  })
}

///|
fn repair_source(
  a : Mp4Audit,
  basis : TitleBasis,
) -> Array[Entry] raise Invalid {
  let qt = a.quicktime
  guard !qt.is_empty() &&
    a.zero_qt.is_empty() &&
    a.nonincreasing_nero.is_empty() else {
    raise Input("缺少章节或章节时间异常，不能仅修复标题")
  }
  if a.nero is Some(n) {
    guard qt.length() == n.length() else {
      raise Input("成片两套表章数不同，不能仅修复标题")
    }
    for i, q in qt {
      guard q.scale is Some(unit) &&
        mp_close(q.start, n[i].start.n * 10000000N / n[i].start.d, unit) else {
        raise Input(
          "成片第 \{i + 1} 章起点不一致，不能仅修复标题",
        )
      }
    }
  }
  match basis {
    Original(r) => {
      guard r.source is QuickTime &&
        r.zero_qt.is_empty() &&
        r.nonincreasing_nero.is_empty() &&
        r.quicktime.length() == qt.length() else {
        raise Input("原件章节不足、存在冲突或章数不同")
      }
      if r.playback is Some(original) &&
        a.playback is Some(processed) &&
        original.n * processed.d != processed.n * original.d {
        raise Input(
          "原件与成片的播放时长不同，请核实剪辑版本并重新选择原件",
        )
      }
      for i, e in qt {
        guard same_boundaries(e, r.quicktime[i]) else {
          raise Input(
            "原件与成片第 \{i + 1} 章起止时间不同，不能按位置恢复",
          )
        }
      }
      r.quicktime
    }
    UseQuickTime => qt
    UseNero => {
      guard a.nero is Some(rows) else {
        raise Input("成片没有 Nero 章节表")
      }
      rows
    }
  }
}

///|
pub fn Mp4RepairReader::plan(
  self : Mp4RepairReader,
  basis : TitleBasis,
) -> TitleRepair raise Invalid {
  let p = self.probe
  guard p.phase is Complete(plan, _) && self.nero_offsets is Some(nero_offsets) else {
    raise Input("成片的写入范围尚未核实")
  }
  let a = p.audit()
  let source = repair_source(a, basis)
  let edits = []
  fn update(
    e : Entry,
    table : ChapterTable,
    offset : Int64,
    title : String,
  ) -> Entry raise Invalid {
    if e.title != title {
      let old = @utf8.encode(e.title).length()
      let len = @utf8.encode(title).length()
      guard old == len else {
        raise Input(
          "第 \{e.line} 章标题从 \{old} 变为 \{len} 个 UTF-8 字节，本版仅支持等长修复",
        )
      }
      edits.push({
        table,
        chapter: e.line,
        offset,
        old_title: e.title,
        new_title: title,
      })
    }
    { ..e, title, }
  }
  let expected = []
  let secondary = []
  for i, row in source {
    expected.push(
      update(
        a.quicktime[i],
        TextTrack,
        plan.samples[i].span.offset + 2L,
        row.title,
      ),
    )
    if a.nero is Some(n) {
      secondary.push(update(n[i], ChapterList, nero_offsets[i], row.title))
    }
  }
  guard !edits.is_empty() else {
    raise Input("所选依据与现有标题一致，无需生成副本")
  }
  edits.sort_by_key(fn(e) { e.offset })
  {
    size: p.size,
    check_reference: match basis {
      Original(r) => single_audio_pair(a, r)
      _ => false
    },
    edits,
    expected,
    nero: if a.nero is None {
      None
    } else {
      Some(secondary)
    },
  }
}

///|
/// Reparse a candidate with a fresh reader. Validate every title and both
/// timelines, including untouched entries. Also check unchanged byte ranges
/// in the host when assembling the copy.
pub fn TitleRepair::verify(
  self : TitleRepair,
  copy : Mp4Audit,
) -> Unit raise Invalid {
  verify_repair_entries(self.expected, self.nero, copy)
}

///|
fn verify_repair_entries(
  expected : Array[Entry],
  nero : Array[Entry]?,
  copy : Mp4Audit,
) -> Unit raise Invalid {
  fn check(rows : Array[Entry], actual : Array[Entry]) -> Unit raise Invalid {
    guard rows.length() == actual.length() else {
      raise Input("副本章数校验失败")
    }
    for i, e in rows {
      guard e.title == actual[i].title && same_boundaries(e, actual[i]) else {
        raise Input("副本第 \{i+1} 章标题或时间校验失败")
      }
    }
  }
  guard copy.source is QuickTime && (copy.nero is None) == (nero is None) else {
    raise Input("副本章节来源校验失败")
  }
  check(expected, copy.quicktime)
  check(nero.unwrap_or([]), copy.nero.unwrap_or([]))
}

///|
/// The host must copy gaps from the very same file and never write in place.
pub fn TitlePatch::replacement(
  self : TitlePatch,
  old : Bytes,
) -> Bytes raise Invalid {
  guard old == @utf8.encode(self.old_title) else {
    raise Input("标题原始字节已变化，请重新选择成片")
  }
  let bytes = @utf8.encode(self.new_title)
  guard bytes.length() == old.length() else {
    raise Input("标题长度不一致")
  }
  bytes
}

///|
pub fn TitlePatch::length(self : TitlePatch) -> Int32 {
  @utf8.encode(self.old_title).length()
}
