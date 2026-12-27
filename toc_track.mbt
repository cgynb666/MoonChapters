///|
priv struct NewTextTrack {
  id : Int64
  scale : Int64
  ticks : Int64
}

///|
/// Require an unambiguous movie clock and local enabled AV tracks only.
/// Reserve the next id declared by the movie. Never reuse a dormant track.
fn new_text_track(
  raw : BytesView,
  media : Array[(Int64, Int64)],
  duration : Time,
) -> NewTextTrack raise Invalid {
  let boxes = mp_boxes(raw)
  let mv = boxes.need("mvhd")
  let (scale, ticks) = mp_clock(mv)
  guard mv.length() == 88 + 3 * mp_width(mv) &&
    media.length() == 1 &&
    ticks > 0L &&
    rebuild_ticks(duration, BigInt::from_int64(scale)) ==
    BigInt::from_int64(ticks) else {
    raise Input(
      "影片头时长与播放时长不符或超出新增章节轨限制",
    )
  }
  let id = mp_num(mv, mv.length() - 4, 4)
  guard id > 0L && id < 4294967294L else {
    raise Input("影片没有可用的新轨道编号")
  }
  let mut count = 0
  for item in boxes.items {
    if item.0 != "trak" {
      continue
    }
    count += 1
    let t = mp_track(item.1)
    guard t.enabled &&
      t.id < id &&
      (t.kind == "vide" || t.kind == "soun") &&
      mp_boxes(item.1).optional("tref") is None else {
      raise Input(
        "新增章节轨只支持无轨道引用、编号有效且已启用的音视频轨",
      )
    }
    repair_track(t, [], media)
  }
  guard count > 0 && count < 64 else {
    raise Input("无法新增章节轨，轨道数量无效")
  }
  { id, scale, ticks, }
}

///|
fn atom(tag : String, parts : Array[Bytes]) -> Bytes raise Invalid {
  let body = @buffer.Buffer()
  for b in parts {
    body.write_bytesview(b[:])
  }
  let out = @buffer.Buffer()
  emit_box(out, tag, body.to_bytes()[:])
  out.to_bytes()
}

///|
fn words(xs : Array[Int64]) -> Bytes {
  let out = @buffer.Buffer()
  for n in xs {
    out.write_int_be(n.to_int())
  }
  out.to_bytes()
}

///|
/// An untrimmed, disabled QuickTime text track. The sample
/// data is inserted before the first old mdat byte. Track offsets use co64.
fn NewTextTrack::encode(
  t : NewTextTrack,
  data : ChapterData,
  at : Int64,
) -> Bytes raise Invalid {
  let matrix = words([65536L, 0L, 0L, 0L, 65536L, 0L, 0L, 0L, 1073741824L])
  let n = rebuild_ticks(mp_time(t.ticks, t.scale), BigInt::from_int64(data.hz))
  let clock : ChapterClock = {
    movie_ticks: t.ticks,
    track_ticks: n.to_int64(),
    hz: data.hz,
    extend_tail: false,
  }
  let tk = atom("tkhd", [
    retime_chapter("tkhd", words([2L, 0L, 0L, t.id, 0L, 0L])[:], clock),
    Bytes::make(16, 0),
    matrix,
    Bytes::make(8, 0),
  ])
  let md = atom("mdhd", [retime_chapter("mdhd", Bytes::make(24, 0)[:], clock)])
  let h = atom("hdlr", [
    Bytes::make(8, 0),
    b"text",
    Bytes::make(12, 0),
    b"Chapters\x00",
  ])
  let gm = atom("gmhd", [
    atom("gmin", [words([0L, 4227072L, 2147516416L, 0L])]),
    atom("text", [matrix]),
  ])
  let di = atom("dinf", [
    atom("dref", [words([0L, 1L]), atom("url ", [words([1L])])]),
  ])
  let desc = atom("text", [
    words([0L, 1L, 1L]),
    Bytes::make(18, 0),
    b"\x00\x01",
    Bytes::make(6, 0),
    atom("ftab", [b"\x00\x01\x00\x01\x00"]),
  ])
  let st = atom("stbl", [
    atom("stsd", [words([0L, 1L]), desc]),
    atom("stts", [data.times]),
    atom("stsc", [data.map]),
    atom("stsz", [data.sizes]),
    atom("co64", [words([0L, 1L]), at.reinterpret_as_uint64().to_be_bytes()]),
  ])
  atom("trak", [tk, atom("mdia", [md, h, atom("minf", [gm, di, st])])])
}
