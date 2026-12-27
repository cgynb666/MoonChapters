///|
priv struct ChapterData {
  hz : Int64
  clock : ChapterClock?
  create : NewTextTrack?
  samples : Bytes
  times : Bytes
  sizes : Bytes
  map : Bytes
  nero : Bytes?
  expected : Array[Entry]
  secondary : Array[Entry]?
}

///|
fn rebuild_header(name : String, payload : Int64) -> Bytes raise Invalid {
  guard payload >= 0L && payload <= 9007199254740991L - 16L else {
    raise Input("重建尺寸无效")
  }
  let out = @buffer.Buffer()
  let wide = payload > 4294967287L
  out.write_int_be(if wide { 1 } else { (payload + 8L).to_int() })
  out.write_string_utf8(name)
  if wide {
    out.write_int64_be(payload + 16L)
  }
  out.to_bytes()
}

///|
fn emit_box(
  out : @buffer.Buffer,
  tag : String,
  body : BytesView,
) -> Unit raise Invalid {
  guard tag.length() == 4 &&
    tag.all(fn(c) { c.to_int() >= 32 && c.to_int() <= 126 }) else {
    raise Input("无法重建非标准盒类型")
  }
  out.write_bytesview(rebuild_header(tag, body.length().to_int64())[:])
  out.write_bytesview(body)
}

///|
fn rebuild_ticks(t : Time, hz : BigInt) -> BigInt raise Invalid {
  guard t.d > 0N && t.n >= 0N && t.n * hz % t.d == 0N else {
    raise Input("章节时间无法用成片刻度精确表示")
  }
  t.n * hz / t.d
}

///|
/// Keep the target grid unless a long step needs an exact divisor.
/// Do not round a boundary to make the reference fit the target.
fn rebuild_data(
  a : Mp4Audit,
  r : Mp4Audit,
  unit : Time,
) -> ChapterData raise Invalid {
  guard r.source is QuickTime &&
    !r.quicktime.is_empty() &&
    r.zero_qt.is_empty() &&
    r.nonincreasing_nero.is_empty() &&
    r.pairing_error is None else {
    raise Input(
      "原件必须具有无冲突且起点递增的 QuickTime 章节",
    )
  }
  guard a.playback is Some(p) && r.playback is Some(q) && p.n * q.d == q.n * p.d else {
    raise Input(
      "重建要求原件与成片的播放时长均可确认且相等",
    )
  }
  guard a.quicktime.last() is Some(last) &&
    last.end is Some(tail) &&
    tail.n * p.d <= p.n * tail.d &&
    unit.n == 1N &&
    unit.d > 0N else {
    raise Input("成片章节轨不能超出播放时长")
  }
  build_chapter_tables(r.quicktime, p, unit, a.nero is Some(_))
}

///|
fn build_chapter_tables(
  entries : Array[Entry],
  p : Time,
  original : Time,
  dual : Bool,
) -> ChapterData raise Invalid {
  let n = entries.length()
  guard n <= 2000 && (!dual || n <= 255) else {
    raise Input("目标章数超过当前格式限制，Nero 最多 255 章")
  }
  let unit = chapter_unit(entries, original)
  let sizes = @buffer.Buffer()
  let times = @buffer.Buffer()
  let samples = @buffer.Buffer()
  let map = @buffer.Buffer()
  let nero = @buffer.Buffer()
  for v in [0, 0, n] {
    sizes.write_int_be(v)
  }
  for v in [0, n] {
    times.write_int_be(v)
  }
  for v in [0, 1, 1, n, 1] {
    map.write_int_be(v)
  }
  let expected = []
  let secondary = []
  if dual {
    nero.write_int_be(16777216)
    nero.write_int_be(0)
    nero.write_byte(n.to_byte())
  }
  let mut prev = 0N
  let mut prev_nero = -1N
  for i, e in entries {
    guard e.end is Some(end) else { raise Input("章节缺少终点") }
    let start = rebuild_ticks(e.start, unit.d)
    let stop = rebuild_ticks(end, unit.d)
    let step = stop - start
    guard start == prev && step > 0N && step < 2147483647N else {
      raise Input(
        "章节时间轴必须从零连续递增，且每章时长须在可表示范围内",
      )
    }
    prev = stop
    let title = @utf8.encode(e.title)
    guard title.length() <= 65535 &&
      (!dual || title.length() <= 255) &&
      mp_title(title[:]) == e.title else {
      raise Input(
        "第 \{i+1} 章标题无效或过长，Nero 最多 255 个 UTF-8 字节",
      )
    }
    guard samples.length() + 14 + title.length() <= 2097152 else {
      raise Input("新章节样本超过 2 MiB")
    }
    sizes.write_int_be(title.length() + 14)
    times.write_int_be(1)
    times.write_int_be(step.to_int64().to_int())
    samples.write_byte((title.length() / 256).to_byte())
    samples.write_byte((title.length() % 256).to_byte())
    samples.write_bytesview(title[:])
    samples.write_bytesview(b"\x00\x00\x00\x0cencd\x00\x00\x01\x00"[:])
    expected.push({ ..e, line: i + 1, scale: Some(unit), })
    if dual {
      let tick = (e.start.n * 20000000N + e.start.d) / (2N * e.start.d)
      guard tick > prev_nero && tick <= 9223372036854775807N else {
        raise Input("Nero 刻度冲突或溢出")
      }
      prev_nero = tick
      nero.write_int64_be(tick.to_int64())
      nero.write_byte(title.length().to_byte())
      nero.write_bytesview(title[:])
      secondary.push({
        ..e,
        line: i + 1,
        start: ratio(tick, 10000000N),
        end: None,
        scale: Some(ratio(1N, 10000000N)),
      })
    }
  }
  guard prev == rebuild_ticks(p, unit.d) else {
    raise Input("章节未覆盖到播放末尾")
  }
  {
    hz: unit.d.to_int64(),
    clock: None,
    create: None,
    samples: samples.to_bytes(),
    times: times.to_bytes(),
    sizes: sizes.to_bytes(),
    map: map.to_bytes(),
    nero: if dual {
      Some(nero.to_bytes())
    } else {
      None
    },
    expected,
    secondary: if dual {
      Some(secondary)
    } else {
      None
    },
  }
}
