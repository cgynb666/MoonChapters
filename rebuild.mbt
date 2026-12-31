///|
/// Ordered disjoint edits in input coordinates. Copy all gaps unchanged.
/// A zero remove_bytes inserts bytes without consuming the source.
pub struct RebuildEdit {
  offset : Int64
  remove_bytes : Int64
  replacement : Bytes
}

///|
pub struct ChapterRebuild {
  size : Int64
  output_size : Int64
  priv changes : Array[RebuildEdit]
  priv target : Array[Entry]
  priv nero : Array[Entry]?
  priv regions : Int32
  priv check_reference : Bool
  priv old_hz : Int64
  priv hz : Int64
  priv extended : Bool
  priv duration : Time
}

///|
pub fn ChapterRebuild::edits(self : ChapterRebuild) -> Array[RebuildEdit] {
  self.changes.copy()
}

///|
pub fn ChapterRebuild::chapters(self : ChapterRebuild) -> Array[Entry] {
  self.target.copy()
}

///|
/// Required for single audio pairs and reference plans with a clock change or wide duration.
/// Hosts that borrow a reference must verify the audio before applying it.
pub fn ChapterRebuild::requires_aac(self : ChapterRebuild) -> Bool {
  self.check_reference
}

///|
/// Exact output tables, including the actual rounded Nero starts.
pub fn ChapterRebuild::preview_json(self : ChapterRebuild) -> Json {
  {
    "new_track": self.regions == 0,
    "chapter_regions": self.regions,
    "extended_tail": self.extended,
    "requires_aac": self.requires_aac(),
    "previous_hz": self.old_hz.to_double(),
    "chapter_hz": self.hz.to_double(),
    "output_size": self.output_size.to_double(),
    "quicktime": audit_entries(self.target),
    "nero": match self.nero {
      Some(entries) => Json::array(audit_entries(entries))
      None => Json::null()
    },
  }
}

///|
pub fn ChapterRebuild::verify(
  self : ChapterRebuild,
  actual : Mp4Audit,
) -> Unit raise Invalid {
  guard actual.playback is Some(t) &&
    t.n * self.duration.d == self.duration.n * t.d &&
    actual.zero_qt.is_empty() &&
    actual.nonincreasing_nero.is_empty() &&
    actual.pairing_error is None else {
    raise Input("重建副本播放时长或章节结构未通过复核")
  }
  for e in actual.quicktime {
    guard e.scale is Some(s) && s.n == 1N && s.d == BigInt::from_int64(self.hz) else {
      raise Input("副本章节时基与计划不符")
    }
  }
  verify_repair_entries(self.target, self.nero, actual)
}

///|
struct ChapterRebuildReader {
  allow_new : Bool
  mut canonical_titles : Bool
  probe : Mp4Probe
  mut raw : Bytes?
  mut movie_start : Int64
  mut media_start : Int64
}

///|
pub fn ChapterRebuildReader::new(
  size : Int64,
) -> ChapterRebuildReader raise Invalid {
  {
    allow_new: false,
    canonical_titles: true,
    probe: Mp4Probe::new_audit(size),
    raw: None,
    movie_start: -1L,
    media_start: -1L,
  }
}

///|
pub fn ChapterRebuildReader::request(self : ChapterRebuildReader) -> Mp4Range? {
  self.probe.request()
}

///|
/// Use diagnostic reads so a zero step can be replaced. Untrusted offsets
/// or malformed sample tables must still abort the entire operation.
pub fn ChapterRebuildReader::feed(
  self : ChapterRebuildReader,
  at : Int64,
  bytes : Bytes,
) -> Unit raise Invalid {
  let p = self.probe
  let phase = p.phase
  try {
    p.feed(at, bytes)
    match phase {
      Header(_) => {
        // A large-size box is read twice. Record it only on the complete header.
        if bytes.length() == 8 && mp_num(bytes[:], 0, 4) == 1L {
          return
        }
        match mp_tag(bytes[:], 4) {
          "ftyp" | "free" | "skip" => ()
          "moov" => self.movie_start = at
          "mdat" => {
            guard self.media_start < 0L else {
              raise Input("暂不支持重建多个媒体数据区")
            }
            self.media_start = at
          }
          tag => raise Input("重建不支持顶层盒：" + tag)
        }
      }
      Movie(_) => {
        match p.phase {
          Titles(plan, _) =>
            ignore(
              repair_layout(bytes[:], at, plan, p.media, replace_table=true),
            )
          Complete(plan, _) if self.allow_new && plan.nero is None => ()
          _ =>
            raise Input(
              "重建需要现有 QuickTime 章节轨，暂不支持仅含 Nero 表的文件",
            )
        }
        self.raw = Some(bytes)
      }
      Titles(_, _) => {
        let n = mp_num(bytes[:], 0, 2).to_int()
        let title = bytes[2:2 + n]
        if !title.equal_to_bytes(@utf8.encode(mp_title(title))) {
          self.canonical_titles = false
        }
        let extra = bytes[2 + n:]
        guard extra.is_empty() ||
          extra.equal_to_bytes(b"\x00\x00\x00\x0cencd\x00\x00\x01\x00") else {
          raise Input("不支持含扩展格式的章节样本")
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
pub fn ChapterRebuildReader::plan(
  self : ChapterRebuildReader,
  original : Mp4Audit,
) -> ChapterRebuild raise Invalid {
  let p = self.probe
  guard p.phase is Complete(plan, _) && !plan.samples.is_empty() else {
    raise Input("成片读取未完成")
  }
  let a = p.audit()
  self.assemble(rebuild_data(a, original, plan.unit), reference=Some(original))
}

///|
fn ChapterRebuildReader::assemble(
  self : ChapterRebuildReader,
  tables : ChapterData,
  reference~ : Mp4Audit? = None,
) -> ChapterRebuild raise Invalid {
  let p = self.probe
  guard p.phase is Complete(plan, _) &&
    self.raw is Some(raw) &&
    p.movie is Some(movie) &&
    self.movie_start >= 0L &&
    self.media_start >= 0L else {
    raise Input("成片读取未完成")
  }
  let a = p.audit()
  let data = if tables.create is Some(_) {
    tables
  } else {
    { ..tables, clock: chapter_clock(raw[:], a, plan.unit, tables.hz), }
  }
  guard a.playback is Some(duration) else {
    raise Input("无法确认播放时长")
  }
  // Compare the actual output tables, not source availability. A QT-only
  // target stays QT-only even when its reference also contains Nero.
  let identical = try {
    verify_repair_entries(data.expected, data.secondary, a)
    true
  } catch {
    Input(_) => false
  }
  guard !identical || data.clock is Some(_) else {
    raise Input("两份章节已相同，无需重建")
  }
  // Pack all new samples in the last physical run. Clear earlier runs
  // without shifting any gap or leaving abandoned title text in the copy.
  let (lo, hi) = p.media[0]
  let regions = if data.create is Some(_) {
    []
  } else {
    chapter_regions(plan.samples)
  }
  let last : Mp4Range = regions.last().unwrap_or({ offset: lo, length: 0, })
  let first = last.offset
  let end = first + last.length.to_int64()
  let delta = data.samples.length().to_int64() - (end - first)
  let new_header = rebuild_header("mdat", hi - lo + delta)
  let header_delta = new_header.length().to_int64() - (lo - self.media_start)
  let old_movie = movie.offset - self.movie_start + movie.length.to_int64()
  let layout : Relocation = { first, end, delta, shift: header_delta, }
  let draft = rebuild_movie(raw[:], data, layout)
  let front = self.movie_start < self.media_start
  let measured = draft.length().to_int64() - old_movie
  let movie_delta = if front {
    front_movie_delta(first + header_delta, measured)
  } else {
    measured
  }
  let finished = if front && movie_delta != 0L {
    rebuild_movie(raw[:], data, { ..layout, shift: header_delta + movie_delta, })
  } else {
    draft
  }
  let output_size = p.size + delta + header_delta + movie_delta
  guard finished.length().to_int64() == old_movie + movie_delta &&
    output_size <= 9007199254740991L else {
    raise Input("重建后的文件大小超限")
  }
  let changes : Array[RebuildEdit] = [
    {
      offset: self.movie_start,
      remove_bytes: old_movie,
      replacement: finished,
    },
    {
      offset: self.media_start,
      remove_bytes: lo - self.media_start,
      replacement: new_header,
    },
    { offset: first, remove_bytes: end - first, replacement: data.samples, },
  ]
  for i in 0..<(regions.length() - 1).max(0) {
    let r = regions[i]
    changes.push({
      offset: r.offset,
      remove_bytes: r.length.to_int64(),
      replacement: Bytes::make(r.length, 0),
    })
  }
  changes.sort_by_key(fn(e) { e.offset })
  {
    regions: regions.length(),
    check_reference: reference is Some(r) &&
    (
      single_audio_pair(a, r) ||
      (match data.clock {
        Some(c) =>
          BigInt::from_int64(c.hz) != plan.unit.d ||
          c.movie_ticks >= 4294967295L ||
          c.track_ticks >= 4294967295L
        None => false
      })
    ),
    old_hz: match data.create {
      Some(t) => t.scale
      None => plan.unit.d.to_int64()
    },
    hz: data.hz,
    extended: data.clock is Some({ extend_tail: true, .. }),
    size: p.size,
    output_size,
    changes,
    target: data.expected,
    nero: data.secondary,
    duration,
  }
}
