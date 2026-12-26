///|
/// No truncation. A failed or interrupted write is never reported as verified.
fn rebuild(original : String, target : String, output : String?) -> Json raise {
  let a = read(original)
  let src = @fs.open(target, mode=ReadOnly)
  defer src.close()
  let stamp = src.mtime()
  let reader = @mc.ChapterRebuildReader::new(src.size())
  while reader.request() is Some(r) {
    reader.feed(r.offset, read_range(src, r.offset, r.length))
  }
  let plan = reader.plan(a)
  guard output is Some(path) else {
    // Use the same input order as batch comparison. Only planned describes the copy.
    let preview = @mc.compare_media(a, audit_file(src)).to_json()
    return {
      "preview": preview,
      "output_size": plan.output_size.to_double(),
      "planned": plan.preview_json(),
    }
  }
  let dest = @fs.open(path, mode=ReadWrite, create_mode=CreateNew)
  defer dest.close()
  for check in [false, true] {
    let mut pos = 0L
    let mut written = 0L
    fn emit(bytes : Bytes) -> Unit raise {
      if check {
        guard read_range(dest, written, bytes.length()) == bytes else {
          raise @mc.Invalid::Input("副本字节校验失败，请勿使用")
        }
      } else {
        dest.write_at(bytes[:], position=written)
      }
      written += bytes.length().to_int64()
    }
    fn gap(end : Int64) -> Unit raise {
      while pos < end {
        let n = if end - pos > 4194304L {
          4194304
        } else {
          (end - pos).to_int()
        }
        emit(read_range(src, pos, n))
        pos += n.to_int64()
      }
    }
    for e in plan.edits() {
      gap(e.offset)
      emit(e.replacement)
      pos += e.remove_bytes
    }
    gap(plan.size)
    if !check {
      dest.sync()
    }
    let now = src.mtime()
    guard src.size() == plan.size &&
      now.sec() == stamp.sec() &&
      now.nsec() == stamp.nsec() &&
      written == plan.output_size &&
      dest.size() == written else {
      raise @mc.Invalid::Input(
        "源文件已变化或副本大小异常，请勿使用",
      )
    }
  }
  plan.verify(audit_file(dest))
  {
    "verified": true,
    "chapters": plan.chapters().length(),
    "output_size": plan.output_size.to_double(),
  }
}
