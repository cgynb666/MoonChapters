// A validated view over moov, not a per-packet object graph.

///|
priv struct AacIndex {
  config : BytesView
  layout : BytesView
  volume : Int64
  roll : Bool
  hz : Int64
  origin : Int64
  duration : Time
  count : Int32
  sizes : BytesView
  fixed : Int32
  times : BytesView
  chunks : BytesView
  offsets : BytesView
  width : Int32
}

///|
/// MPEG-4 descriptor lengths use up to four 7-bit groups, including padded
/// encodings. Both the payload and the remainder stay within the parent.
fn aac_descriptor(
  b : BytesView,
  tag : Int32,
) -> (BytesView, BytesView) raise Invalid {
  guard b.length() >= 2 && b[0].to_int() == tag else {
    raise Input("缺少 AAC 描述符")
  }
  let mut n = 0
  for i in 1..<5 {
    guard i < b.length() else { raise Input("AAC 描述符截断") }
    let v = b[i].to_int()
    n = n * 128 + v % 128
    if v < 128 {
      let end = i + 1 + n
      guard end <= b.length() else { raise Input("AAC 描述符越界") }
      return (b[i + 1:end], b[end:])
    }
  }
  raise Input("AAC 描述符长度无效")
}

///|
/// Ignore ES_ID, buffer capacity and bitrate hints, not DecoderSpecificInfo.
/// An identical sample entry alone is insufficient without the actual ASC.
fn aac_config(desc : BytesView) -> BytesView raise Invalid {
  guard desc.length() >= 44 &&
    mp_tag(desc, 12) == "mp4a" &&
    mp_num(desc, 0, 4) == 0L &&
    mp_num(desc, 24, 2) == 0L else {
    raise Input("仅支持版本 0 的 mp4a 音频描述")
  }
  let boxes = mp_boxes(desc[44:])
  for item in boxes.items {
    guard item.0 == "esds" || item.0 == "btrt" else {
      raise Input("未知 AAC 扩展或受保护音频")
    }
  }
  let b = boxes.need("esds")
  guard mp_num(b, 0, 4) == 0L else { raise Input("esds 版本无效") }
  let (es, tail) = aac_descriptor(b[4:], 3)
  guard tail.is_empty() && es.length() >= 3 && es[2].to_int() < 32 else {
    raise Input("不支持外部或依赖音频流")
  }
  let (decoder, sl) = aac_descriptor(es[3:], 4)
  guard (sl.is_empty() || aac_descriptor(sl, 6) is (b"\x02", b"")) &&
    decoder.length() >= 13 &&
    decoder[0] == 0x40 &&
    decoder[1] == 0x15 else {
    raise Input("不是可核验的 MPEG-4 音频流")
  }
  let (asc, rest) = aac_descriptor(decoder[13:], 5)
  guard rest.is_empty() && asc.length() >= 2 && asc[0].to_int() / 8 == 2 else {
    raise Input("仅核验含明确 AAC-LC 配置的音轨")
  }
  // Explicit frequencies, PCE channel layouts and extended GASpecificConfig
  // need more parsing than the two-byte LC header. Do not infer defaults.
  let frequency = asc[0].to_int() % 8 * 2 + asc[1].to_int() / 128
  let channels = asc[1].to_int() / 8 % 16
  guard frequency <= 12 &&
    channels >= 1 &&
    channels <= 7 &&
    asc[1].to_int() % 8 == 0 else {
    raise Input("未支持的 AAC 采样率、声道或帧配置")
  }
  asc
}

///|
fn aac_index(
  bytes : Bytes,
  media : Array[(Int64, Int64)],
) -> AacIndex raise Invalid {
  let movie = mp_boxes(bytes[:])
  guard media.length() == 1 && movie.optional("mvex") is None else {
    raise Input("仅核验非分片、单一媒体数据区")
  }
  let (scale, _) = mp_clock(movie.need("mvhd"))
  let mut sound = None
  let ids : Array[Int64] = []
  for item in movie.items {
    if item.0 != "trak" {
      continue
    }
    let t = mp_track(item.1)
    guard t.id > 0L && !ids.contains(t.id) && ids.length() < 64 else {
      raise Input("轨道编号异常")
    }
    ids.push(t.id)
    if t.kind == "text" {
      continue
    }
    guard t.kind == "soun" && t.enabled && sound is None else {
      raise Input(
        "只支持单条已启用的 AAC 音轨和可选文字章节，不核验视频或多音轨",
      )
    }
    let tk = mp_boxes(item.1).need("tkhd")
    let volume = mp_num(tk, 24 + 3 * mp_width(tk), 2)
    sound = Some((t, volume))
  }
  guard sound is Some((t, volume)) && t.duration(scale, false) is Some(shown) else {
    raise Input("音轨缺失或无法解释播放时间线")
  }
  let origin = match t.edits {
    None => 0L
    Some(e) => {
      let w = mp_width(e)
      guard mp_num(e, 1, 3) == 0L else { raise Input("未知编辑表标记") }
      mp_num(e, 8 + w, w)
    }
  }
  // Reuse the local-data, sample count, stsc and mdat bounds checks.
  repair_track(t, [], media)
  let minf = mp_boxes(t.media.need("minf"))
  let dref = mp_boxes(minf.need("dinf")).need("dref")
  guard dref.length() == 20 && mp_num(dref, 0, 4) == 0L else {
    raise Input("复杂的数据引用")
  }
  let st = mp_boxes(minf.need("stbl"))
  for item in st.items {
    match item.0 {
      "stsd" | "stts" | "stsc" | "stsz" | "stco" | "co64" | "sbgp" | "sgpd" =>
        ()
      _ => raise Input("不支持的音频样本表：" + item.0)
    }
  }
  let desc = st.need("stsd")
  let config = aac_config(desc)
  let sizes = st.need("stsz")
  let fixed = mp_num(sizes, 4, 4)
  let count = mp_num(sizes, 8, 4).to_int()
  guard fixed <= 262144L else { raise Input("AAC 样本超过 256 KiB") }
  let times = st.need("stts")
  let runs = repair_count(times, 8)
  let mut samples = 0L
  let mut ticks = 0L
  for i in 0..<runs {
    let n = mp_num(times, 8 + 8 * i, 4)
    let step = mp_num(times, 12 + 8 * i, 4)
    samples += n
    guard n > 0L && samples <= count.to_int64() && step > 0L else {
      raise Input("AAC 样本时间表无效")
    }
    // repair_count caps total samples (also fixed stsz) at 10^7.
    // Thus sum(n * uint32_step) <= 42,949,672,950,000,000 < Int64.max.
    ticks += n * step
  }
  guard samples == count.to_int64() && ticks == t.raw else {
    raise Input("AAC 样本数或时长矛盾")
  }
  // Only the common uniform roll-recovery mapping is understood.
  let roll = match (st.optional("sgpd"), st.optional("sbgp")) {
    (None, None) => false
    (Some(g), Some(m)) => {
      guard g.equal_to_bytes(
          b"\x01\x00\x00\x00roll\x00\x00\x00\x02\x00\x00\x00\x01\xff\xff",
        ) &&
        m.length() == 20 &&
        mp_num(m, 0, 4) == 0L &&
        mp_tag(m, 4) == "roll" &&
        mp_num(m, 8, 4) == 1L &&
        mp_num(m, 12, 4) == samples &&
        mp_num(m, 16, 4) == 1L else {
        raise Input("无法验证 AAC 样本分组")
      }
      true
    }
    _ => raise Input("AAC 样本分组不完整")
  }
  let (offsets, width) = match st.optional("stco") {
    Some(b) => (b, 4)
    None => (st.need("co64"), 8)
  }
  {
    config,
    volume,
    layout: desc[32:44],
    roll,
    hz: t.hz,
    origin,
    duration: if t.edits is None {
      mp_time(t.raw, t.hz)
    } else {
      shown
    },
    count,
    sizes,
    fixed: fixed.to_int(),
    times,
    chunks: st.need("stsc"),
    offsets,
    width,
  }
}
