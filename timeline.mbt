///|
/// Both values are absolute CD frames, or None if a FILE duration is missing.
pub struct CuePosition {
  track : Track
  start_frame : BigInt?
  end_frame : BigInt?
}

///|
/// Durations correspond to FILE directives, including repeated paths.
/// An unknown duration makes every later file's absolute origin unknown.
pub fn cue_timeline(
  tracks : Array[Track],
  lengths : Array[BigInt?],
) -> Array[CuePosition] raise Invalid {
  guard !tracks.is_empty() else { raise Input("没有可用的 CUE 曲目") }
  guard lengths.length() <= tracks[tracks.length() - 1].file_index + 1 else {
    raise Input("提供的帧数多于 FILE 数量")
  }
  let mut origin = Some(0N)
  let mut prev = -1
  let mut last = 0
  let mut duration : BigInt? = None
  let starts : Array[BigInt?] = []
  for t in tracks {
    if t.file_index != prev {
      guard t.file_index == prev + 1 else {
        raise Input("CUE 文件顺序不连续")
      }
      if prev >= 0 {
        origin = match (origin, duration) {
          (Some(a), Some(n)) => Some(a + n)
          _ => None
        }
      }
      prev = t.file_index
      duration = if prev < lengths.length() { lengths[prev] } else { None }
    }
    guard t.track > last else { raise Input("CUE 曲号未递增") }
    last = t.track
    if duration is Some(n) && n <= t.index01 {
      raise Input("CUE 第 \{t.line} 行 INDEX 01 不在文件时长内")
    }
    starts.push(origin.map(fn(base) { base + t.index01 }))
  }
  let total = match (origin, duration) {
    (Some(a), Some(n)) => Some(a + n)
    _ => None
  }
  let result = []
  for i, track in tracks {
    let end_frame = if i + 1 < starts.length() { starts[i + 1] } else { total }
    result.push({ track, start_frame: starts[i], end_frame, })
  }
  result
}

///|
/// Only turn a fully known timeline into exportable chapters.
pub fn cue_chapters(
  tracks : Array[Track],
  lengths : Array[BigInt?],
) -> Array[Entry] raise Invalid {
  let positions = cue_timeline(tracks, lengths)
  let rows = []
  for p in positions {
    guard p.start_frame is Some(a) else {
      raise Input(
        "CUE 第 \{p.track.line} 行全局起点未知，请补前序 FILE 时长",
      )
    }
    guard p.end_frame is Some(z) else {
      if rows.length() + 1 < tracks.length() {
        raise Input("下一曲全局起点未知，请补前序 FILE 时长")
      }
      raise Input("末章终点未知，请补最后一个 FILE 时长")
    }
    rows.push({
      title: p.track.title,
      line: p.track.line,
      start: ratio(a, 75N),
      end: Some(ratio(z, 75N)),
      scale: Some(ratio(1N, 75N)),
    })
  }
  rows
}
