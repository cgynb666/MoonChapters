///|
/// Ordered disjoint edits in input coordinates. Copy all gaps unchanged.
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
/// Exact output tables, including the actual rounded Nero starts.
pub fn ChapterRebuild::preview_json(self : ChapterRebuild) -> Json {
  {
    "chapter_regions": self.regions,
    "extended_tail": self.extended,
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
  verify_repair_entries(self.target, self.nero, actual)
}

///|
pub struct ChapterRebuildReader {
  priv probe : Mp4Probe
  priv mut raw : Bytes?
  priv mut movie_start : Int64
  priv mut media_start : Int64
}

///|
pub fn ChapterRebuildReader::new(
  size : Int64,
) -> ChapterRebuildReader raise Invalid {
  {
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
        guard p.phase is Titles(plan, _) else {
          raise Input("重建需要现有 QuickTime 章节轨")
        }
        ignore(repair_layout(bytes[:], at, plan, p.media, replace_table=true))
        self.raw = Some(bytes)
      }
      Titles(_, _) => {
        let n = mp_num(bytes[:], 0, 2).to_int()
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
  guard p.phase is Complete(plan, _) &&
    self.raw is Some(raw) &&
    p.movie is Some(movie) &&
    self.movie_start >= 0L &&
    self.media_start >= 0L else {
    raise Input("成片读取未完成")
  }
  let a = p.audit()
  let tables = rebuild_data(a, original, plan.unit)
  let data = { ..tables, clock: chapter_clock(raw[:], a, plan.unit), }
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
  guard !identical else { raise Input("两份章节已相同，无需重建") }
  // Pack all new samples in the last physical run. Clear earlier runs
  // without shifting any gap or leaving abandoned title text in the copy.
  let regions = chapter_regions(plan.samples)
  let last = regions[regions.length() - 1]
  let first = last.offset
  let end = first + last.length.to_int64()
  let delta = data.samples.length().to_int64() - (end - first)
  let (lo, hi) = p.media[0]
  let new_header = rebuild_header("mdat", hi - lo + delta)
  let header_delta = new_header.length().to_int64() - (lo - self.media_start)
  let old_movie = movie.offset - self.movie_start + movie.length.to_int64()
  let layout : Relocation = { first, end, delta, shift: header_delta, }
  let draft = rebuild_movie(raw[:], data, layout)
  let movie_delta = draft.length().to_int64() - old_movie
  let finished = if self.movie_start < self.media_start && movie_delta != 0L {
    rebuild_movie(raw[:], data, { ..layout, shift: header_delta + movie_delta, })
  } else {
    draft
  }
  let output_size = p.size + delta + header_delta + movie_delta
  guard draft.length() == finished.length() && output_size <= 9007199254740991L else {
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
  for i in 0..<(regions.length() - 1) {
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
    extended: data.clock is Some(_),
    size: p.size,
    output_size,
    changes,
    target: data.expected,
    nero: data.secondary,
    duration,
  }
}
