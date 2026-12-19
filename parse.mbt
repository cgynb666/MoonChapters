///|
pub struct Entry {
  title : String
  line : Int32
  start : Time
  end : Time?
  scale : Time?
}

///|
fn normalize(text : String) -> String {
  let plain = match text.strip_prefix("\uFEFF") {
    Some(s) => s.to_owned()
    None => text
  }
  plain.replace_all(old="\r\n", new="\n").replace_all(old="\r", new="\n")
}

///|
pub fn parse_toc(text : String) -> Array[Entry] raise Invalid {
  let result : Array[Entry] = []
  for idx, row in normalize(text).split("\n").collect() {
    let s = row.trim().to_owned()
    if s.is_empty() {
      continue
    }
    let line = idx + 1
    guard s.find_by(fn(c) { c == ' ' || c == '\t' }) is Some(k) else {
      raise Input("目录第 \{line} 行缺少时间或标题")
    }
    let (stamp, name) = s.split_at(k)
    let title = name.trim().to_owned()
    let start = ratio(clock(stamp, line), 1N)
    if result.length() > 0 && !result[result.length() - 1].start.before(start) {
      raise Input("目录第 \{line} 行起点未递增")
    }
    result.push({ title, line, start, end: None, scale: None, })
  }
  guard !result.is_empty() else { raise Input("目录为空") }
  result
}

///|
priv struct Block {
  line : Int32
  mut scale : Time
  mut has_scale : Bool
  mut start : BigInt?
  mut end : BigInt?
  mut title : String?
}

///|
fn Block::read(
  self : Block,
  key : StringView,
  value : String,
  line : Int32,
) -> Unit raise Invalid {
  let v = value.trim()
  match key.to_owned() {
    "TIMEBASE" => {
      guard !self.has_scale && self.start is None && self.end is None else {
        raise Input("第 \{line} 行重复或错位的 TIMEBASE")
      }
      guard v.split_once("/") is Some((num, den)) else {
        raise Input("第 \{line} 行时间基格式错误")
      }
      let n = number(num, line)
      let d = number(den, line)
      guard n > 0N && d > 0N else {
        raise Input("第 \{line} 行时间基必须为正数")
      }
      self.scale = ratio(n, d)
      self.has_scale = true
    }
    "START" => {
      guard self.start is None else {
        raise Input("第 \{line} 行 START 重复")
      }
      self.start = Some(number(v, line))
    }
    "END" => {
      guard self.end is None else { raise Input("第 \{line} 行 END 重复") }
      self.end = Some(number(v, line))
    }
    "title" => {
      guard self.title is None && !v.is_empty() else {
        raise Input("第 \{line} 行标题重复或为空")
      }
      self.title = Some(v.to_owned())
    }
    _ => ()
  }
}

///|
pub fn parse_ffmeta(text : String) -> Array[Entry] raise Invalid {
  let rows = normalize(text).split("\n").collect()
  guard rows[0] == ";FFMETADATA1" else {
    raise Input("章节表缺少 ;FFMETADATA1 文件头")
  }
  let blocks : Array[Block] = []
  let mut active = false
  let mut i = 1
  while i < rows.length() {
    let row = rows[i].to_owned()
    i += 1
    let line = i
    if row.is_empty() || row.has_prefix(";") || row.has_prefix("#") {
      continue
    }
    if row == "[CHAPTER]" {
      active = true
      blocks.push({
        line,
        scale: ratio(1N, 1000000000N),
        has_scale: false,
        start: None,
        end: None,
        title: None,
      })
      continue
    }
    if row == "[STREAM]" {
      active = false
      continue
    }
    guard row.split_once("=") is Some((key, first)) else {
      raise Input("章节表第 \{line} 行需要键值对")
    }
    let buf = StringBuilder()
    let mut part = first
    while true {
      let mut escape = false
      for c in part {
        if escape {
          buf.write_char(c)
          escape = false
        } else if c == '\\' {
          escape = true
        } else {
          buf.write_char(c)
        }
      }
      if !escape {
        break
      }
      guard i < rows.length() else {
        raise Input("第 \{line} 行续行不完整")
      }
      buf.write_char('\n')
      part = rows[i]
      i += 1
    }
    if active {
      blocks[blocks.length() - 1].read(key, buf.to_string(), line)
    }
  }
  guard !blocks.is_empty() else { raise Input("章节表没有章节") }
  let result : Array[Entry] = []
  let mut last = ratio(0N, 1N)
  for b in blocks {
    let line = b.line
    guard (b.start, b.end, b.title) is (Some(a), Some(z), Some(title)) else {
      raise Input("章节表第 \{line} 行缺少 START、END 或 title")
    }
    guard a < z else {
      raise Input("章节表第 \{line} 行结束时间须晚于起点")
    }
    let start = ratio(a * b.scale.n, b.scale.d)
    guard !start.before(last) else {
      raise Input("章节表第 \{line} 行重叠或倒序")
    }
    last = ratio(z * b.scale.n, b.scale.d)
    result.push({ title, line, start, end: Some(last), scale: Some(b.scale), })
  }
  result
}
