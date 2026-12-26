///|
/// A host should provide exactly these bytes from the same local file.
pub struct Mp4Range {
  offset : Int64
  length : Int32
}

///|
pub(all) enum Mp4Source {
  NoChapters
  NeroOnly
  QuickTime
  Conflicting
}

///|
/// Only QuickTime has trusted entries. Line numbers are 1-based chapter ordinals.
/// tail_delta is the chapter end minus the presentation duration, in seconds.
pub struct Mp4Info {
  source : Mp4Source
  chapters : Array[Entry]
  playback : Time?
  tail_delta : Time?
}

///|
/// Duration evidence per enabled audio/video track, in movie time.
/// None means the edit or duration could not be verified.
pub struct Mp4TrackTime {
  id : Int64
  kind : String
  duration : Time?
}

///|
priv struct MpPlan {
  track_times : Array[Mp4TrackTime]
  playback : Time?
  nero : Array[(BigInt, String)]?
  samples : Array[MpSample]
  unit : Time
}

///|
fn mp_plan(
  b : BytesView,
  media : Array[(Int64, Int64)],
  audit~ : Bool = false,
) -> MpPlan raise Invalid {
  let movie = mp_boxes(b)
  guard movie.optional("mvex") is None else {
    raise Input("暂不支持分片 MP4")
  }
  let (scale, _) = mp_clock(movie.need("mvhd"))
  let tracks : Array[MpTrack] = []
  let mut reference = None
  let mut playback : Time? = None
  let mut uncertain = false
  let track_times : Array[Mp4TrackTime] = []
  for item in movie.items {
    if item.0 != "trak" {
      continue
    }
    let track = mp_track(item.1)
    guard tracks.length() < 64 &&
      track.id != 0L &&
      !tracks.any(fn(t) { t.id == track.id }) else {
      raise Input("MP4 轨道过多或编号无效")
    }
    tracks.push(track)
    if !track.enabled || (track.kind != "vide" && track.kind != "soun") {
      guard track.refs is None else {
        raise Input(
          "不支持位于未启用轨或非音视频轨的 MP4 章节引用",
        )
      }
      continue
    }
    let duration = track.duration(scale, false)
    track_times.push({ id: track.id, kind: track.kind, duration, })
    if track.refs is Some(r) {
      guard r.length() == 4 else {
        raise Input("不支持多个 MP4 章节引用")
      }
      let id = mp_num(r, 0, 4)
      guard id != 0L && (reference is None || reference == Some(id)) else {
        raise Input("MP4 章节轨引用冲突")
      }
      reference = Some(id)
    }
    match duration {
      None => uncertain = true
      Some(t) => {
        if playback is Some(old) && (old.n != t.n || old.d != t.d) {
          uncertain = true
        }
        playback = Some(t)
      }
    }
  }
  guard !track_times.is_empty() && !media.is_empty() else {
    raise Input("MP4 没有可用的音视频轨或媒体数据")
  }
  if uncertain {
    playback = None
  }
  let mut nero = None
  if movie.optional("udta") is Some(u) &&
    mp_boxes(u, udta=true).optional("chpl") is Some(c) {
    nero = Some(mp_nero(c))
  }
  guard reference is Some(id) else {
    return { track_times, playback, nero, samples: [], unit: mp_time(1L, 1L), }
  }
  guard tracks.search_by(fn(t) { t.id == id }) is Some(index) else {
    raise Input("MP4 章节引用指向缺失的轨道")
  }
  let ch = tracks[index]
  guard ch.kind == "text" else {
    raise Input(
      "暂不支持该 MP4 章节轨，仅支持 QuickTime text（不含 sbtl/tx3g）",
    )
  }
  guard ch.duration(scale, true) is Some(_) else {
    raise Input("无法确定 MP4 章节编辑后的时间轴")
  }
  {
    track_times,
    playback,
    nero,
    samples: mp_samples(ch, media, audit~),
    unit: mp_time(1L, ch.hz),
  }
}

///|
/// Agreement between sources is separate from validity within each source.
fn MpPlan::source(self : MpPlan, entries : Array[Entry]) -> Mp4Source {
  if entries.is_empty() {
    if self.nero is Some(n) && !n.is_empty() {
      return NeroOnly
    }
    return NoChapters
  }
  if self.nero is Some(n) {
    if n.length() != entries.length() {
      return Conflicting
    }
    for i, x in n {
      // Compare at the coarser precision. Older muxers round QuickTime
      // samples to milliseconds but keep Nero times in 100 ns units.
      if entries[i].title != x.1 || !mp_close(entries[i].start, x.0, self.unit) {
        return Conflicting
      }
    }
  }
  QuickTime
}

///|
fn MpPlan::finish(self : MpPlan, entries : Array[Entry]) -> Mp4Info {
  let playback = self.playback
  let source = self.source(entries)
  guard source is QuickTime else {
    return { source, playback, chapters: [], tail_delta: None, }
  }
  // Adjacent half-tick windows touch. Even matching starts can coincide.
  if self.nero is Some(rows) {
    for i = 1; i < rows.length(); i = i + 1 {
      if rows[i].0 <= rows[i - 1].0 {
        return {
          source: Conflicting,
          playback,
          chapters: [],
          tail_delta: None,
        }
      }
    }
  }
  let tail_delta = match (playback, entries[entries.length() - 1].end) {
    (Some(t), Some(z)) => Some(ratio(z.n * t.d - t.n * z.d, z.d * t.d))
    _ => None
  }
  { source: QuickTime, playback, chapters: entries, tail_delta, }
}

///|
priv enum MpPhase {
  Header(Mp4Range)
  Movie(Mp4Range)
  Titles(MpPlan, Array[Entry])
  Complete(MpPlan, Array[Entry])
  Failed
}

///|
/// Single-file scanner. The host controls I/O and can discard a probe to cancel.
pub struct Mp4Probe {
  priv size : Int64
  priv auditing : Bool
  priv mut phase : MpPhase
  priv mut headers : Int32
  priv mut ftyp : Bool
  priv mut movie : Mp4Range?
  priv media : Array[(Int64, Int64)]
}

///|
pub fn Mp4Probe::new(size : Int64) -> Mp4Probe raise Invalid {
  Mp4Probe::init(size, false)
}

///|
/// Opt-in inspection. Zero durations may be read as evidence only.
/// Use audit() for observations. finish() still rejects zero durations.
pub fn Mp4Probe::new_audit(size : Int64) -> Mp4Probe raise Invalid {
  Mp4Probe::init(size, true)
}

///|
fn Mp4Probe::init(size : Int64, auditing : Bool) -> Mp4Probe raise Invalid {
  guard size >= 8L && size <= 9007199254740991L else {
    raise Input("MP4 文件长度无效")
  }
  {
    size,
    auditing,
    phase: Header({ offset: 0L, length: 8, }),
    headers: 0,
    ftyp: false,
    movie: None,
    media: [],
  }
}

///|
pub fn Mp4Probe::request(self : Mp4Probe) -> Mp4Range? {
  match self.phase {
    Header(range) | Movie(range) => Some(range)
    Titles(plan, entries) => Some(plan.samples[entries.length()].span)
    Complete(_, _) | Failed => None
  }
}

///|
fn Mp4Probe::header(
  self : Mp4Probe,
  range : Mp4Range,
  b : BytesView,
) -> MpPhase raise Invalid {
  let offset = range.offset
  let left = self.size - offset
  if range.length == 8 && mp_num(b, 0, 4) == 1L {
    guard left >= 16L else { raise Input("MP4 长盒头截断") }
    return Header({ offset, length: 16, })
  }
  let (tag, h, len) = mp_header(b, left)
  self.headers += 1
  guard self.headers <= 1024 else { raise Input("MP4 顶层盒过多") }
  let start = offset + h.to_int64()
  let end = offset + len
  match tag {
    "ftyp" => {
      guard !self.ftyp && end - start >= 8L else {
        raise Input("MP4 文件类型盒无效")
      }
      self.ftyp = true
    }
    "mdat" => if end > start { self.media.push((start, end)) }
    "moov" => {
      guard self.movie is None && end > start && end - start <= 33554432L else {
        raise Input("MP4 moov 重复、为空或超过 32 MiB")
      }
      self.movie = Some({ offset: start, length: (end - start).to_int(), })
    }
    "moof" => raise Input("暂不支持分片 MP4")
    _ => ()
  }
  if end == self.size {
    guard self.ftyp && self.movie is Some(movie) else {
      raise Input("MP4 缺少 ftyp 或 moov")
    }
    return Movie(movie)
  }
  guard self.size - end >= 8L else { raise Input("MP4 尾部盒头截断") }
  Header({ offset: end, length: 8, })
}

///|
/// Supply one requested interval. A failed read invalidates the probe.
pub fn Mp4Probe::feed(
  self : Mp4Probe,
  offset : Int64,
  bytes : Bytes,
) -> Unit raise Invalid {
  let phase = self.phase
  let need = self.request()
  self.phase = Failed
  guard need is Some(r) && offset == r.offset && bytes.length() == r.length else {
    raise Input("MP4 读取位置或长度不匹配")
  }
  self.phase = match phase {
    Header(range) => self.header(range, bytes[:])
    Movie(_) => {
      let plan = mp_plan(bytes[:], self.media, audit=self.auditing)
      if plan.samples.is_empty() {
        Complete(plan, [])
      } else {
        Titles(plan, [])
      }
    }
    Titles(plan, entries) => {
      let sample = plan.samples[entries.length()]
      let len = mp_num(bytes[:], 0, 2).to_int()
      guard len <= bytes.length() - 2 else {
        raise Input("MP4 标题长度超过样本")
      }
      let title = mp_title(bytes[2:2 + len])
      entries.push({
        title,
        line: entries.length() + 1,
        start: sample.start,
        end: Some(sample.end),
        scale: Some(plan.unit),
      })
      if entries.length() == plan.samples.length() {
        Complete(plan, entries)
      } else {
        Titles(plan, entries)
      }
    }
    _ => raise Input("MP4 读取状态无效")
  }
}

///|
pub fn Mp4Probe::finish(self : Mp4Probe) -> Mp4Info raise Invalid {
  guard self.phase is Complete(plan, entries) else {
    raise Input("MP4 读取尚未完成或已失败")
  }
  guard !self.auditing || !entries.any(mp_zero) else {
    raise Input("MP4 章节时间表无效")
  }
  plan.finish(entries.copy())
}
