///|
/// Only extend a short text track. Never alter mvhd or audio/video timing.
priv struct ChapterClock {
  movie_ticks : Int64
  track_ticks : Int64
}

///|
fn chapter_clock(
  raw : BytesView,
  a : Mp4Audit,
  unit : Time,
) -> ChapterClock? raise Invalid {
  guard a.quicktime.last() is Some(last) &&
    last.end is Some(tail) &&
    a.playback is Some(p) else {
    raise Input("无法确定章节与播放末尾")
  }
  if tail.n * p.d == p.n * tail.d {
    return None
  }
  guard tail.n * p.d < p.n * tail.d else {
    raise Input("成片章节超出播放末尾，拒绝自动截短")
  }
  let (scale, duration) = mp_clock(mp_boxes(raw).need("mvhd"))
  let n = rebuild_ticks(p, unit.d)
  guard rebuild_ticks(p, BigInt::from_int64(scale)) ==
    BigInt::from_int64(duration) &&
    n > 0N &&
    n < 9223372036854775807N else {
    raise Input("影片与播放时长不一致或章节时间超限")
  }
  Some({ movie_ticks: duration, track_ticks: n.to_int64(), })
}

///|
fn retime_chapter(
  tag : String,
  b : BytesView,
  c : ChapterClock,
) -> Bytes raise Invalid {
  let w = mp_width(b)
  let value = if tag == "mdhd" { c.track_ticks } else { c.movie_ticks }
  guard value > 0L && (w == 8 || value < 4294967295L) else {
    raise Input("章节轨时长字段超限")
  }
  let start = match tag {
    "mdhd" => 8 + 2 * w
    "tkhd" => 12 + 2 * w
    "elst" => {
      guard b.length() == 12 + 2 * w &&
        mp_num(b, 4, 4) == 1L &&
        mp_num(b, 8 + w, w) == 0L &&
        mp_num(b, 8 + 2 * w, 4) == 65536L else {
        raise Input("章节编辑表不能安全延长")
      }
      8
    }
    _ => raise Input("未知时长字段")
  }
  guard b.length() >= start + w else { raise Input("章节时长字段截断") }
  let out = @buffer.Buffer()
  out.write_bytesview(b[:start])
  if w == 4 {
    out.write_int_be(value.to_int())
  } else {
    out.write_int64_be(value)
  }
  out.write_bytesview(b[start + w:])
  out.to_bytes()
}
