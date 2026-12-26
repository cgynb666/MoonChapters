// Equal length alone is not enough: a forged chapter offset could alias a
// real audio/video sample. Prove disjointness before offering any edits.

///|
fn repair_count(
  b : BytesView,
  stride : Int32,
  base~ : Int32 = 8,
) -> Int32 raise Invalid {
  let n = mp_num(b, base - 4, 4)
  guard mp_num(b, 0, 4) == 0L &&
    n > 0L &&
    n <= 10000000L &&
    b.length().to_int64() == base.to_int64() + n * stride.to_int64() else {
    raise Input("无法验证音视频样本表的长度或数量")
  }
  n.to_int()
}

///|
fn repair_guard_chunk(
  start : Int64,
  end : Int64,
  chapters : Array[Mp4Range],
  media : Array[(Int64, Int64)],
) -> Unit raise Invalid {
  guard start < end && media.any(fn(r) { start >= r.0 && end <= r.1 }) else {
    raise Input("音视频数据块超出本地媒体范围")
  }
  let mut lo = 0
  let mut hi = chapters.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    if chapters[mid].offset < end {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  if lo > 0 {
    let prev = chapters[lo - 1]
    guard prev.offset + prev.length.to_int64() <= start else {
      raise Input("章节样本与音视频数据重叠，拒绝修复")
    }
  }
}

///|
fn repair_track(
  t : MpTrack,
  chapters : Array[Mp4Range],
  media : Array[(Int64, Int64)],
) -> Unit raise Invalid {
  let minf = mp_boxes(t.media.need("minf"))
  let dref = mp_boxes(minf.need("dinf")).need("dref")
  guard mp_num(dref, 4, 4) == 1L &&
    mp_num(mp_boxes(dref[8:]).need("url "), 0, 4) == 1L else {
    raise Input("修复仅支持内嵌媒体数据")
  }
  let st = mp_boxes(minf.need("stbl"))
  let desc = st.need("stsd")
  guard mp_num(desc, 4, 4) == 1L &&
    mp_num(desc, 22, 2) == 1L &&
    mp_num(desc, 8, 4) == (desc.length() - 8).to_int64() &&
    mp_tag(desc, 12) != "encv" &&
    mp_tag(desc, 12) != "enca" &&
    st.optional("stz2") is None &&
    st.optional("saio") is None &&
    st.optional("senc") is None else {
    raise Input("不支持加密、紧凑表或复杂的音视频样本描述")
  }
  let sizes = st.need("stsz")
  let fixed = mp_num(sizes, 4, 4)
  let count = repair_count(sizes, if fixed == 0L { 4 } else { 0 }, base=12)
  let (offsets, width) = match (st.optional("stco"), st.optional("co64")) {
    (Some(a), None) => (a, 4)
    (None, Some(b)) => (b, 8)
    _ => raise Input("无法确认音视频数据块位置")
  }
  let chunks = repair_count(offsets, width)
  guard chunks <= count && chunks <= 1000000 else {
    raise Input("音视频数据块数量异常或超出限制")
  }
  let map = st.need("stsc")
  let runs = repair_count(map, 12)
  let mut first = 1
  let mut sample = 0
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
      raise Input("音视频数据块映射无效")
    }
    for chunk in first..<next.to_int() {
      guard n.to_int() <= count - sample else {
        raise Input("音视频样本过多")
      }
      let start = mp_num(offsets, 8 + width * (chunk - 1), width)
      guard start <= 9007199254740991L else {
        raise Input("音视频数据块位置无效")
      }
      let mut length = fixed * n
      if fixed == 0L {
        for j in sample..<(sample + n.to_int()) {
          length += mp_num(sizes, 12 + 4 * j, 4)
        }
      }
      repair_guard_chunk(start, start + length, chapters, media)
      sample += n.to_int()
    }
    first = next.to_int()
  }
  guard sample == count else { raise Input("音视频样本不足") }
}

///|
/// Called only after mp_plan validated the chapter reference and chpl.
fn repair_layout(
  b : BytesView,
  base : Int64,
  plan : MpPlan,
  replace_table~ : Bool = false,
  media : Array[(Int64, Int64)],
) -> Array[Int64] raise Invalid {
  guard !plan.samples.is_empty() && media.length() == 1 else {
    raise Input("修复需要 QuickTime 章节轨和单个媒体数据区")
  }
  let spans = plan.samples.map(fn(x) { x.span })
  spans.sort_by_key(fn(r) { r.offset })
  for i in 1..<spans.length() {
    let prev = spans[i - 1]
    guard prev.offset + prev.length.to_int64() <= spans[i].offset else {
      raise Input("章节样本重叠，拒绝修复")
    }
  }
  let movie = mp_boxes(b)
  let mut texts = 0
  for item in movie.items {
    if item.0 == "trak" {
      let t = mp_track(item.1)
      match t.kind {
        "text" => texts += 1
        "vide" | "soun" => repair_track(t, spans, media)
        _ =>
          raise Input("成片包含尚未验证的其他轨道，拒绝修复")
      }
    }
  }
  guard texts == 1 else { raise Input("修复仅支持一个章节轨") }
  let offsets = []
  // Byte offsets are only needed for in-place-sized patches. Rebuilding
  // replaces the entire validated chpl, including any outer title whitespace.
  if !replace_table && plan.nero is Some(rows) {
    let c = mp_boxes(movie.need("udta"), udta=true).need("chpl")
    let mut pos = if c[0] == 0 { 5 } else { 9 }
    for row in rows {
      let len = c[pos + 8].to_int()
      pos += 9
      guard c[pos:pos + len].equal_to_bytes(@utf8.encode(row.1)) else {
        raise Input(
          "Nero 标题包含额外空白或字节标记，拒绝修复",
        )
      }
      offsets.push(
        base + (c.start_offset() - b.start_offset() + pos).to_int64(),
      )
      pos += len
    }
  }
  offsets
}
