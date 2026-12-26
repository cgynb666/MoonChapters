///|
priv struct Relocation {
  first : Int64
  end : Int64
  shift : Int64
  delta : Int64
}

///|
fn Relocation::media(self : Relocation, at : Int64) -> Int64 raise Invalid {
  guard at < self.first || at >= self.end else {
    raise Input("音视频偏移落入旧章节区域")
  }
  let moved = at + self.shift + (if at >= self.end { self.delta } else { 0L })
  guard moved >= 0L && moved <= 9007199254740991L else {
    raise Input("重定位超出安全整数范围")
  }
  moved
}

///|
/// Always emit co64. This fixes the width before calculating the moov size,
/// so crossing 4 GiB never causes another change in the layout.
fn relocated_offsets(
  raw : BytesView,
  width : Int32,
  chapter : Bool,
  layout : Relocation,
) -> Bytes raise Invalid {
  let out = @buffer.Buffer()
  let n = if chapter { 1 } else { repair_count(raw, width) }
  out.write_int_be(0)
  out.write_int_be(n)
  if chapter {
    out.write_int64_be(layout.first + layout.shift)
  } else {
    for i in 0..<n {
      out.write_int64_be(layout.media(mp_num(raw, 8 + width * i, width)))
    }
  }
  out.to_bytes()
}

///|
fn rebuild_children(
  parent : String,
  raw : BytesView,
  chapter : Bool,
  data : ChapterData,
  layout : Relocation,
) -> Bytes raise Invalid {
  let out = @buffer.Buffer()
  let offset = if parent == "meta" { 4 } else { 0 }
  if offset == 4 {
    guard mp_num(raw, 0, 4) == 0L else {
      raise Input("不支持该元数据布局")
    }
    out.write_int_be(0)
  }
  let children = mp_boxes(raw[offset:], udta=parent == "udta")
  for item in children.items {
    let (tag, b) = item
    let mut name = tag
    let value : BytesView = match (parent, tag) {
      ("moov", "trak") => {
        let t = mp_track(b)
        rebuild_children(tag, b, t.kind == "text", data, layout)[:]
      }
      ("moov", "udta")
      | ("udta", "meta")
      | ("trak", "mdia")
      | ("trak", "tref")
      | ("trak", "edts")
      | ("mdia", "minf")
      | ("minf", "stbl")
      | ("minf", "dinf") => rebuild_children(tag, b, chapter, data, layout)[:]
      ("udta", "chpl") => {
        guard data.nero is Some(nero) else {
          raise Input("缺少 Nero 重建内容")
        }
        nero[:]
      }
      ("stbl", "stco") | ("stbl", "co64") => {
        name = "co64"
        relocated_offsets(b, if tag == "stco" { 4 } else { 8 }, chapter, layout)[:]
      }
      ("stbl", "stts") => if chapter { data.times[:] } else { b }
      ("stbl", "stsc") => if chapter { data.map[:] } else { b }
      ("stbl", "stsz") => if chapter { data.sizes[:] } else { b }
      ("stbl", "stss")
      | ("stbl", "ctts")
      | ("stbl", "sgpd")
      | ("stbl", "sbgp")
      | ("stbl", "sdtp") => {
        guard !chapter else {
          raise Input("章节附带其他样本表，拒绝重建")
        }
        b
      }
      ("moov", "mvhd")
      | ("meta", "hdlr")
      | ("meta", "ilst")
      | ("meta", "keys")
      | ("trak", "tkhd")
      | ("edts", "elst")
      | ("tref", "chap")
      | ("mdia", "mdhd")
      | ("mdia", "hdlr")
      | ("minf", "gmhd")
      | ("minf", "vmhd")
      | ("minf", "smhd")
      | ("dinf", "dref")
      | ("stbl", "stsd")
      | (_, "free") => b
      _ => raise Input("不支持的容器结构：" + parent + "/" + tag)
    }
    emit_box(out, name, value)
    guard out.length() <= 33554432 else {
      raise Input("新索引超过 32 MiB")
    }
  }
  out.to_bytes()
}

///|
fn rebuild_movie(
  raw : BytesView,
  data : ChapterData,
  layout : Relocation,
) -> Bytes raise Invalid {
  let out = @buffer.Buffer()
  emit_box(out, "moov", rebuild_children("moov", raw, false, data, layout)[:])
  out.to_bytes()
}
