///|
/// Stay on the input grid. All endpoints must already be exact there.
/// Divide the original clock by a divisor common to the clock and all
/// endpoints. The resulting grid is exact for every boundary, including EOF.
fn chapter_unit(entries : Array[Entry], original : Time) -> Time raise Invalid {
  guard original.n == 1N && original.d > 0N && original.d <= 4294967295N else {
    raise Input("章节时间刻度无效")
  }
  let hz = original.d
  let mut common = hz
  let mut longest = 0N
  let mut prev = 0N
  for e in entries {
    guard e.end is Some(t) else { raise Input("章节缺少终点") }
    let end = rebuild_ticks(t, hz)
    guard rebuild_ticks(e.start, hz) == prev && end > prev else {
      raise Input("章节时间轴必须从零连续递增")
    }
    if end - prev > longest {
      longest = end - prev
    }
    prev = end
    let mut b = end % common
    while b != 0N {
      let r = common % b
      common = b
      b = r
    }
  }
  // A following DTS delta of INT_MAX can be rejected by MOV muxers.
  if longest < 2147483647N {
    return original
  }
  let minimum = hz / common
  guard longest / common < 2147483647N else {
    raise Input(
      "无法精确保留章节边界并缩短单章刻度，拒绝舍入",
    )
  }
  // Prefer a conventional audio or millisecond clock when it divides
  // the input grid and is itself a multiple of the minimum exact grid.
  for candidate in [22050N, 1000N, 48000N, 44100N, 90000N] {
    if hz % candidate == 0N &&
      candidate % minimum == 0N &&
      longest / (hz / candidate) < 2147483647N {
      return ratio(1N, candidate)
    }
  }
  ratio(1N, minimum)
}

///|
priv struct ChapterClock {
  movie_ticks : Int64
  track_ticks : Int64
  hz : Int64
  extend_tail : Bool
}

///|
fn chapter_clock(
  raw : BytesView,
  a : Mp4Audit,
  old : Time,
  hz : Int64,
) -> ChapterClock? raise Invalid {
  guard a.quicktime.last() is Some(last) &&
    last.end is Some(tail) &&
    a.playback is Some(p) else {
    raise Input("无法确定章节与播放末尾")
  }
  guard !p.before(tail) else {
    raise Input("成片章节超出播放末尾，拒绝自动截短")
  }
  let extend_tail = tail.before(p)
  if !extend_tail && old.d == BigInt::from_int64(hz) {
    return None
  }
  let (scale, duration) = mp_clock(mp_boxes(raw).need("mvhd"))
  let n = rebuild_ticks(p, BigInt::from_int64(hz))
  guard rebuild_ticks(p, BigInt::from_int64(scale)) ==
    BigInt::from_int64(duration) &&
    n > 0N &&
    n < 9223372036854775807N else {
    raise Input("影片与播放时长不一致或章节时间超限")
  }
  Some({ movie_ticks: duration, track_ticks: n.to_int64(), hz, extend_tail, })
}

///|
/// Widen creation/modification dates by zero extension. Never downcast v1.
/// Keep the track id, flags, language, matrix and all trailing fields.
fn retime_chapter(
  tag : String,
  b : BytesView,
  c : ChapterClock,
) -> Bytes raise Invalid {
  guard b.length() >= 4 else { raise Input("章节时长字段截断") }
  let w = mp_width(b)
  let value = if tag == "mdhd" { c.track_ticks } else { c.movie_ticks }
  guard value > 0L && c.hz > 0L && c.hz <= 4294967295L else {
    raise Input("章节轨时长字段超限")
  }
  let wide = w == 8 || value >= 4294967295L
  let out = @buffer.Buffer()
  out.write_byte(if wide { 1 } else { 0 })
  out.write_bytesview(b[1:4])
  fn write_tick(n : Int64) -> Unit {
    if wide {
      out.write_int64_be(n)
    } else {
      out.write_int_be(n.to_int())
    }
  }
  if tag == "elst" {
    guard b.length() == 12 + 2 * w &&
      mp_num(b, 1, 3) == 0L &&
      mp_num(b, 4, 4) == 1L &&
      mp_num(b, 8 + w, w) == 0L &&
      mp_num(b, 8 + 2 * w, 4) == 65536L else {
      raise Input("章节编辑表不能安全改写")
    }
    out.write_int_be(1)
    write_tick(value)
    write_tick(0L)
    out.write_int_be(65536)
  } else {
    guard tag == "tkhd" || tag == "mdhd" else {
      raise Input("未知时长字段")
    }
    let fields = 4 + 2 * w
    let suffix = fields + (if tag == "mdhd" { 4 } else { 8 }) + w
    guard b.length() >= suffix else { raise Input("章节时长字段截断") }
    for i in 0..<2 {
      if wide && w == 4 {
        out.write_int_be(0)
      }
      out.write_bytesview(b[4 + i * w:4 + (i + 1) * w])
    }
    if tag == "mdhd" {
      out.write_int_be(c.hz.to_int())
    } else {
      out.write_bytesview(b[fields:fields + 8])
    }
    write_tick(value)
    out.write_bytesview(b[suffix:])
  }
  out.to_bytes()
}
