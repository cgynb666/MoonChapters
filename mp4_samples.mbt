// Sample table counts are untrusted. Validate the encoded size before expansion.

///|
fn mp_count(
  b : BytesView,
  stride : Int32,
  base~ : Int32 = 8,
) -> Int32 raise Invalid {
  let n = mp_num(b, base - 4, 4)
  guard mp_num(b, 0, 4) == 0L &&
    n > 0L &&
    n <= 2000L &&
    b.length() == base + n.to_int() * stride else {
    raise Input("MP4 章节表数量无效、超过 2000 或数据截断")
  }
  n.to_int()
}

///|
priv struct MpSample {
  span : Mp4Range
  start : Time
  end : Time
}

///|
fn mp_times(
  table : BytesView,
  track : MpTrack,
  count : Int32,
  audit~ : Bool,
) -> Array[Time] raise Invalid {
  let runs = mp_count(table, 8)
  let times = [mp_time(0L, track.hz)]
  let mut tick = 0L
  for i in 0..<runs {
    let n = mp_num(table, 8 + i * 8, 4)
    let step = mp_num(table, 12 + i * 8, 4)
    guard n > 0L &&
      n <= (count + 1 - times.length()).to_int64() &&
      (audit || step > 0L) else {
      raise Input("MP4 章节时间表无效")
    }
    for _ in 0..<n.to_int() {
      tick += step
      times.push(mp_time(tick, track.hz))
    }
  }
  guard times.length() == count + 1 && tick == track.raw else {
    raise Input("MP4 章节时间表与轨道不一致")
  }
  times
}

// Expand stsc runs once, in sample order. Each returned read must stay inside
// a local mdat payload, even for a malicious co64 offset or chunk size.

///|
fn mp_samples(
  track : MpTrack,
  media : Array[(Int64, Int64)],
  audit~ : Bool,
) -> Array[MpSample] raise Invalid {
  let minf = mp_boxes(track.media.need("minf"))
  let dref = mp_boxes(minf.need("dinf")).need("dref")
  guard mp_num(dref, 4, 4) == 1L &&
    mp_num(mp_boxes(dref[8:]).need("url "), 0, 4) == 1L else {
    raise Input("不支持外部 MP4 章节数据")
  }
  let st = mp_boxes(minf.need("stbl"))
  let desc = st.need("stsd")
  guard mp_num(desc, 4, 4) == 1L &&
    mp_tag(desc, 12) == "text" &&
    mp_num(desc, 8, 4) == (desc.length() - 8).to_int64() &&
    mp_num(desc, 22, 2) == 1L &&
    st.optional("ctts") is None else {
    raise Input("不支持该 MP4 章节样本描述或时间映射")
  }
  let sizes = st.need("stsz")
  let fixed = mp_num(sizes, 4, 4)
  let count = mp_count(sizes, if fixed == 0L { 4 } else { 0 }, base=12)
  let times = mp_times(st.need("stts"), track, count, audit~)
  let (offsets, width) = match (st.optional("stco"), st.optional("co64")) {
    (Some(a), None) => (a, 4)
    (None, Some(b)) => (b, 8)
    _ => raise Input("MP4 章节偏移表缺失或重复")
  }
  let chunks = mp_count(offsets, width)
  let map = st.need("stsc")
  let runs = mp_count(map, 12)
  let mut first = 1
  let mut budget = 2097152L
  let samples : Array[MpSample] = []
  for i in 0..<runs {
    let at = 8 + 12 * i
    let n = mp_num(map, at + 4, 4)
    let next = if i + 1 < runs {
      mp_num(map, at + 12, 4)
    } else {
      (chunks + 1).to_int64()
    }
    guard mp_num(map, at, 4) == first.to_int64() &&
      next > first.to_int64() &&
      next <= (chunks + 1).to_int64() &&
      n > 0L &&
      n <= count.to_int64() &&
      mp_num(map, at + 8, 4) == 1L else {
      raise Input("MP4 章节块映射无效")
    }
    for chunk in first..<next.to_int() {
      let mut pos = mp_num(offsets, 8 + width * (chunk - 1), width)
      for _ in 0..<n.to_int() {
        let j = samples.length()
        guard j < count else { raise Input("MP4 章节样本过多") }
        let len = if fixed == 0L { mp_num(sizes, 12 + j * 4, 4) } else { fixed }
        guard len >= 2L &&
          len <= budget &&
          media.any(fn(r) { pos >= r.0 && pos <= r.1 - len }) else {
          raise Input("MP4 章节样本越界或总大小超过 2 MiB")
        }
        samples.push({
          span: { offset: pos, length: len.to_int(), },
          start: times[j],
          end: times[j + 1],
        })
        pos += len
        budget -= len
      }
    }
    first = next.to_int()
  }
  guard samples.length() == count else { raise Input("MP4 章节样本不足") }
  samples
}

///|
fn mp_title(b : BytesView) -> String raise Invalid {
  guard !b.is_empty() else { raise Input("MP4 章节标题为空") }
  let s = @utf8.decode(b) catch {
    _ => raise Input("不支持非 UTF-8 的 MP4 章节标题")
  }
  guard !s.contains("\u0000") && !s.trim().is_empty() else {
    raise Input("MP4 章节标题为空或含 NUL")
  }
  s.trim().to_owned()
}

// Nero carries starts but no independent final boundary. Use only as a cross-check.

///|
fn mp_nero(b : BytesView) -> Array[(BigInt, String)] raise Invalid {
  let mut p = match mp_num(b, 0, 1) {
    0L => 4
    1L => 8
    _ => raise Input("不支持该 Nero 章节版本")
  }
  let n = mp_num(b, p, 1).to_int()
  p += 1
  let result = []
  for _ in 0..<n {
    let t = mp_num(b, p, 8)
    let len = mp_num(b, p + 8, 1).to_int()
    p += 9
    guard len <= b.length() - p else { raise Input("Nero 章节标题截断") }
    result.push((BigInt::from_int64(t), mp_title(b[p:p + len])))
    p += len
  }
  guard p == b.length() else {
    raise Input("Nero 章节盒存在未解析数据")
  }
  result
}
