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
/// Each rebuilt chapter track has exactly one chunk. Some readers ignore
/// co64 for text tracks, so use the smallest width that can hold its start.
fn chapter_offsets(at : Int64) -> (String, Bytes) raise Invalid {
  guard at >= 0L && at <= 9007199254740991L else {
    raise Input("章节块偏移超出安全整数范围")
  }
  let out = @buffer.Buffer()
  out.write_int_be(0)
  out.write_int_be(1)
  if at <= 4294967295L {
    out.write_int_be(at.to_int())
    ("stco", out.to_bytes())
  } else {
    out.write_int64_be(at)
    ("co64", out.to_bytes())
  }
}

///|
/// With a front moov, choosing co64 moves the chunk four bytes further.
/// Price the stco layout first, even if the draft needed a wide offset.
/// This also resolves cases where both widths are self-consistent.
fn front_movie_delta(draft_at : Int64, measured : Int64) -> Int64 {
  let narrow = measured - (if draft_at > 4294967295L { 4L } else { 0L })
  if draft_at + narrow <= 4294967295L {
    narrow
  } else {
    narrow + 4L
  }
}

///|
/// Audio and video always use co64, so moving their chunks never changes
/// the size of their tables.
fn relocated_offsets(
  raw : BytesView,
  width : Int32,
  layout : Relocation,
) -> Bytes raise Invalid {
  let out = @buffer.Buffer()
  let n = repair_count(raw, width)
  out.write_int_be(0)
  out.write_int_be(n)
  for i in 0..<n {
    out.write_int64_be(layout.media(mp_num(raw, 8 + width * i, width)))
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
      ("minf", "hdlr") => {
        guard b.length() >= 24 &&
          mp_num(b, 0, 4) == 0L &&
          mp_tag(b, 4) == "dhlr" else {
          raise Input("不支持的媒体数据处理器")
        }
        b
      }
      ("minf", "nmhd") => {
        guard b.length() == 4 && mp_num(b, 0, 4) == 0L else {
          raise Input("无效的空媒体头")
        }
        b
      }
      ("trak", "udta") => {
        let tags = mp_boxes(b, udta=true)
        for entry in tags.items {
          guard entry.0 == "name" || entry.0 == "titl" || entry.0 == "free" else {
            raise Input("不支持轨道元数据：" + entry.0)
          }
        }
        b
      }
      ("moov", "meta") => {
        guard b.length() >= 4 else { raise Input("影片元数据截断") }
        let meta = mp_boxes(b[4:])
        guard meta.need("hdlr").length() >= 24 &&
          meta.optional("ilst") is Some(_) else {
          raise Input("不支持该影片元数据")
        }
        rebuild_children(tag, b, chapter, data, layout)[:]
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
      ("stbl", "stco") | ("stbl", "co64") =>
        if chapter {
          let (kind, body) = chapter_offsets(layout.first + layout.shift)
          name = kind
          body[:]
        } else {
          name = "co64"
          relocated_offsets(b, if tag == "stco" { 4 } else { 8 }, layout)[:]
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
      ("trak", "tkhd") | ("edts", "elst") | ("mdia", "mdhd") =>
        if chapter && data.clock is Some(clock) {
          retime_chapter(tag, b, clock)[:]
        } else {
          b
        }
      ("moov", "mvhd") =>
        if data.create is Some(t) {
          let clock = @buffer.Buffer()
          clock.write_bytesview(b[:b.length() - 4])
          clock.write_int_be((t.id + 1L).to_int())
          clock.to_bytes()[:]
        } else {
          b
        }
      ("meta", "hdlr")
      | ("meta", "ilst")
      | ("meta", "keys")
      | ("tref", "chap")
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
  if data.create is Some(t) {
    if parent == "trak" {
      out.write_bytesview(atom("tref", [atom("chap", [words([t.id])])])[:])
    } else if parent == "moov" {
      out.write_bytesview(t.encode(data, layout.first + layout.shift)[:])
    }
    guard out.length() <= 33554432 else {
      raise Input("新增章节后索引超过 32 MiB")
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

///|
/// Sample bounds and AV disjointness have already been checked by repair_layout.
fn chapter_regions(samples : Array[MpSample]) -> Array[Mp4Range] raise Invalid {
  guard !samples.is_empty() else { raise Input("缺少章节样本") }
  let sorted = samples.map(fn(s) { s.span })
  sorted.sort_by_key(fn(s) { s.offset })
  let runs = [sorted[0]]
  for i in 1..<sorted.length() {
    let next = sorted[i]
    let j = runs.length() - 1
    let prev = runs[j]
    let end = prev.offset + prev.length.to_int64()
    guard end <= next.offset else { raise Input("章节样本重叠") }
    if end == next.offset {
      runs[j] = { ..prev, length: prev.length + next.length, }
    } else {
      runs.push(next)
    }
  }
  runs
}
