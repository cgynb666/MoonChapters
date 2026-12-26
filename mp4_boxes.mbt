// File positions stay 64-bit. Only bounded in-memory slices use Int32 indices.

///|
fn mp_num(b : BytesView, at : Int32, width : Int32) -> Int64 raise Invalid {
  guard at >= 0 && at <= b.length() - width else {
    raise Input("MP4 字段截断")
  }
  guard width != 8 || b[at].to_int() < 128 else {
    raise Input("MP4 字段超出有符号 64 位范围")
  }
  let mut n = 0L
  for i in 0..<width {
    n = n * 256L + b[at + i].to_int64()
  }
  n
}

///|
fn mp_tag(b : BytesView, at : Int32) -> String raise Invalid {
  guard at >= 0 && at <= b.length() - 4 else { raise Input("MP4 类型截断") }
  String::from_array([
    b[at].to_char(),
    b[at + 1].to_char(),
    b[at + 2].to_char(),
    b[at + 3].to_char(),
  ])
}

///|
fn mp_header(
  b : BytesView,
  left : Int64,
) -> (String, Int32, Int64) raise Invalid {
  let raw = mp_num(b, 0, 4)
  let tag = mp_tag(b, 4)
  let header = if raw == 1L { 16 } else { 8 }
  let size = match raw {
    0L => left
    1L => mp_num(b, 8, 8)
    _ => raw
  }
  guard size >= header.to_int64() && size <= left else {
    raise Input("MP4 盒长度无效或超出边界")
  }
  (tag, header, size)
}

///|
priv struct MpBoxes {
  items : Array[(String, BytesView)]
}

///|
fn mp_boxes(b : BytesView, udta~ : Bool = false) -> MpBoxes raise Invalid {
  let items = []
  let mut at = 0
  while at < b.length() {
    // A QuickTime user-data list may end with a zero word between atoms.
    // Never strip zeroes from the payload of the final child.
    if udta && b.length() - at == 4 && mp_num(b, at, 4) == 0L {
      break
    }
    guard items.length() < 1024 else { raise Input("MP4 子盒过多") }
    let (name, header, len) = mp_header(b[at:], (b.length() - at).to_int64())
    let end = at + len.to_int()
    items.push((name, b[at + header:end]))
    at = end
  }
  { items, }
}

///|
fn MpBoxes::optional(self : MpBoxes, name : String) -> BytesView? raise Invalid {
  let mut found = None
  for item in self.items {
    if item.0 == name {
      guard found is None else { raise Input("MP4 盒重复：" + name) }
      found = Some(item.1)
    }
  }
  found
}

///|
fn MpBoxes::need(self : MpBoxes, name : String) -> BytesView raise Invalid {
  guard self.optional(name) is Some(b) else {
    raise Input("缺少 MP4 盒：" + name)
  }
  b
}

///|
fn mp_width(b : BytesView) -> Int32 raise Invalid {
  match mp_num(b, 0, 1) {
    0L => 4
    1L => 8
    _ => raise Input("不支持该 MP4 时间字段版本")
  }
}

///|
fn mp_clock(b : BytesView) -> (Int64, Int64) raise Invalid {
  let w = mp_width(b)
  let hz = mp_num(b, 4 + 2 * w, 4)
  guard hz > 0L else { raise Input("MP4 时间刻度为零") }
  (hz, mp_num(b, 8 + 2 * w, w))
}

///|
fn mp_time(n : Int64, d : Int64) -> Time {
  ratio(BigInt::from_int64(n), BigInt::from_int64(d))
}

///|
priv struct MpTrack {
  id : Int64
  enabled : Bool
  kind : String
  refs : BytesView?
  media : MpBoxes
  hz : Int64
  raw : Int64
  shown : Int64
  edits : BytesView?
}

///|
fn mp_track(b : BytesView) -> MpTrack raise Invalid {
  let boxes = mp_boxes(b)
  let tk = boxes.need("tkhd")
  let w = mp_width(tk)
  let media = mp_boxes(boxes.need("mdia"))
  let (hz, raw) = mp_clock(media.need("mdhd"))
  let refs = match boxes.optional("tref") {
    Some(r) => mp_boxes(r).optional("chap")
    None => None
  }
  let edits = match boxes.optional("edts") {
    Some(e) => Some(mp_boxes(e).need("elst"))
    None => None
  }
  {
    id: mp_num(tk, 4 + 2 * w, 4),
    enabled: mp_num(tk, 3, 1) % 2L == 1L,
    kind: mp_tag(media.need("hdlr"), 8),
    refs,
    media,
    hz,
    raw,
    shown: mp_num(tk, 12 + 2 * w, w),
    edits,
  }
}

// elst duration is in movie ticks, media_time is in track ticks.
// Never substitute movie duration: an overlong text track may extend it.

///|
fn MpTrack::duration(
  self : MpTrack,
  scale : Int64,
  chapter : Bool,
) -> Time? raise Invalid {
  if self.shown == 0L || self.raw == 0L {
    return None
  }
  let mut origin = 0L
  let mut edited = false
  if self.edits is Some(e) {
    let w = mp_width(e)
    let count = mp_num(e, 4, 4)
    guard e.length().to_int64() == 8L + count * (2 * w + 4).to_int64() else {
      raise Input("MP4 编辑表截断")
    }
    if count != 1L ||
      mp_num(e, 8 + 2 * w, 4) != 65536L ||
      e[8 + w].to_int() >= 128 {
      return None
    }
    if mp_num(e, 8, w) != self.shown {
      return None
    }
    origin = mp_num(e, 8 + w, w)
    edited = true
  }
  if origin >= self.raw || (chapter && origin != 0L) {
    return None
  }
  if self.kind == "vide" {
    let grid = self.video_grid(scale, origin) catch { Input(_) => Some(false) }
    if grid is Some(valid) {
      return if valid { Some(mp_time(self.shown, scale)) } else { None }
    }
  }
  let remaining = BigInt::from_int64(self.raw - origin) *
    BigInt::from_int64(scale)
  let displayed = BigInt::from_int64(self.shown) * BigInt::from_int64(self.hz)
  let tick = BigInt::from_int64(self.hz)
  if displayed > remaining + tick ||
    ((!edited || chapter) && remaining > displayed + tick) {
    return None
  }
  Some(mp_time(self.shown, scale))
}
