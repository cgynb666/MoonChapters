///|
/// File-local offsets are measured in CD frames (75 frames per second).
pub struct Track {
  file : String
  file_index : Int32
  line : Int32
  track : Int32
  title : String
  index00 : BigInt?
  index01 : BigInt
}

///|
priv struct Pending {
  line : Int32
  track : Int32
  mut title : String?
  mut gap : BigInt?
  mut start : BigInt?
}

///|
fn cue_field(s : StringView) -> (String, StringView) {
  let text = s.trim().to_owned()
  match text.find_by(fn(c) { c == ' ' || c == '\t' }) {
    Some(i) => {
      let (head, rest) = text.split_at(i)
      (head.to_owned(), rest.trim())
    }
    None => (text, "")
  }
}

///|
fn unquote(s : StringView, line : Int32) -> String raise Invalid {
  let text = s.to_owned()
  let value = if text.has_prefix("\"") {
    guard text.length() >= 2 && text.has_suffix("\"") else {
      raise Input("CUE 第 \{line} 行引号未闭合")
    }
    text[1:text.length() - 1].trim().to_owned()
  } else {
    text
  }
  guard !value.is_empty() && !value.contains("\"") else {
    raise Input("CUE 第 \{line} 行字段为空或引号有误")
  }
  value
}

///|
fn cd_frames(s : StringView, line : Int32) -> BigInt raise Invalid {
  guard s.split(":").collect() is [mm, ss, ff] else {
    raise Input("CUE 第 \{line} 行需要 MM:SS:FF")
  }
  let secs = number(ss, line)
  let frames = number(ff, line)
  guard ss.length() == 2 && ff.length() == 2 && secs < 60N && frames < 75N else {
    raise Input("CUE 第 \{line} 行秒或帧越界")
  }
  (number(mm, line) * 60N + secs) * 75N + frames
}

///|
fn Pending::finish(
  self : Pending,
  file : String,
  id : Int32,
  out : Array[Track],
) -> Unit raise Invalid {
  guard (self.start, self.title) is (Some(index01), Some(title)) else {
    raise Input("CUE 第 \{self.line} 行曲目缺少 TITLE 或 INDEX 01")
  }
  if out.length() > 0 {
    let prev = out[out.length() - 1]
    if prev.file_index == id &&
      (index01 <= prev.index01 || self.gap.unwrap_or(index01) < prev.index01) {
      raise Input(
        "CUE 第 \{self.line} 行文件内时间倒序或起点重复",
      )
    }
  }
  out.push({
    file,
    file_index: id,
    line: self.line,
    track: self.track,
    title,
    index00: self.gap,
    index01,
  })
}

///|
/// Read audio-only sheets. FILE names are labels and are never opened.
pub fn parse_cue(text : String) -> Array[Track] raise Invalid {
  let out : Array[Track] = []
  let mut file = ""
  let mut id = -1
  let mut current : Pending? = None
  for idx, row in normalize(text).split("\n").collect() {
    let line = idx + 1
    let (key, value) = cue_field(row)
    if key == "FILE" || key == "TRACK" {
      if current is Some(track) {
        track.finish(file, id, out)
        current = None
      }
    }
    match key {
      ""
      | "REM"
      | "PERFORMER"
      | "SONGWRITER"
      | "FLAGS"
      | "ISRC"
      | "CATALOG"
      | "CDTEXTFILE" => ()
      "FILE" => {
        if id >= 0 && (out.is_empty() || out[out.length() - 1].file_index != id) {
          raise Input("CUE 第 \{line} 行之前有空 FILE")
        }
        let raw = value.to_owned()
        let pos = Int32::max(
          raw.rev_find(" ").unwrap_or(-1),
          raw.rev_find("\t").unwrap_or(-1),
        )
        guard pos > 0 else {
          raise Input("CUE 第 \{line} 行需要文件名和类型")
        }
        file = unquote(raw[:pos].trim(), line)
        id += 1
      }
      "TRACK" => {
        let (num, kind) = cue_field(value)
        let n = number(num[:], line)
        guard id >= 0 && kind == "AUDIO" && n > 0N && n <= 99N else {
          raise Input(
            "CUE 第 \{line} 行需要 FILE 下的 AUDIO 曲目 01 至 99",
          )
        }
        let track = n.to_int()
        if !out.is_empty() && out[out.length() - 1].track >= track {
          raise Input("CUE 第 \{line} 行曲号未递增")
        }
        current = Some({ line, track, title: None, start: None, gap: None, })
      }
      "TITLE" =>
        if current is Some(track) {
          guard track.title is None else {
            raise Input("CUE 第 \{line} 行重复 TITLE")
          }
          track.title = Some(unquote(value, line))
        }
      "INDEX" => {
        guard current is Some(track) else {
          raise Input("CUE 第 \{line} 行 INDEX 缺少 TRACK")
        }
        let (idx, time) = cue_field(value)
        let frames = cd_frames(time, line)
        if idx == "00" && track.gap is None && track.start is None {
          track.gap = Some(frames)
        } else if idx == "01" &&
          track.start is None &&
          track.gap.unwrap_or(0N) <= frames {
          track.start = Some(frames)
        } else {
          raise Input("CUE 第 \{line} 行索引重复、倒序或不支持")
        }
      }
      _ => raise Input("CUE 第 \{line} 行不支持 \{key}")
    }
  }
  guard current is Some(track) else { raise Input("CUE 末文件缺少曲目") }
  track.finish(file, id, out)
  out
}
