///|
priv enum RebuildSource {
  Reference(String)
  Outline(String)
  InternalNero
}

///|
/// No truncation. A failed or interrupted write is never reported as verified.
fn rebuild(
  source : RebuildSource,
  target : String,
  output : String?,
) -> Json raise {
  let ref_file = match source {
    Reference(path) => Some(@fs.open(path, mode=ReadOnly))
    _ => None
  }
  defer (fn() { if ref_file is Some(f) { f.close() } })()
  let ref_state = match ref_file {
    None => None
    Some(f) => Some((f.size(), f.mtime()))
  }
  let a = match ref_file {
    None => None
    Some(f) => Some(audit_file(f))
  }
  let text = if source is Outline(original) {
    let file = @fs.open(original, mode=ReadOnly)
    defer file.close()
    let size = file.size()
    guard size > 0L && size <= 2097152L else {
      raise @mc.Invalid::Input("请提供非空的 UTF-8 目录，最大 2 MiB")
    }
    let bytes = read_range(file, 0L, size.to_int())
    @utf8.decode(bytes[:]) catch {
      _ => raise @mc.Invalid::Input("目录需要 UTF-8 编码")
    }
  } else {
    ""
  }
  let src = @fs.open(target, mode=ReadOnly)
  defer src.close()
  let stamp = src.mtime()
  let size = src.size()
  let reader = if source is Outline(_) {
    @mc.ChapterRebuildReader::for_toc(src.size())
  } else {
    @mc.ChapterRebuildReader::new(src.size())
  }
  while reader.request() is Some(r) {
    reader.feed(r.offset, read_range(src, r.offset, r.length))
  }
  let recovery = if source is InternalNero {
    Some(reader.recover_nero())
  } else {
    None
  }
  let plan = match (a, recovery) {
    (Some(reference), _) => reader.plan(reference)
    (_, Some(r)) => r.rebuild()
    _ => reader.plan_toc(text)
  }
  fn unchanged() -> Bool raise {
    let now = src.mtime()
    src.size() == size && now.sec() == stamp.sec() && now.nsec() == stamp.nsec()
  }
  guard unchanged() else {
    raise @mc.Invalid::Input("预览时文件发生变化")
  }
  let evidence : Json = if plan.requires_aac() {
    guard ref_file is Some(f) && ref_state is Some((n, before)) else {
      raise @mc.Invalid::Input("缺少重建参考文件")
    }
    let result = verify_open_audio(f, src)
    match result {
      Equal(_) => ()
      Different(kind, _, _) =>
        raise @mc.Invalid::Input(
          "两份 AAC 不一致，已停止重建：" + kind.code(),
        )
      Unverifiable(msg) =>
        raise @mc.Invalid::Input("无法核验参考音频：" + msg)
    }
    let now = f.mtime()
    let target_now = src.mtime()
    guard n == f.size() &&
      before.sec() == now.sec() &&
      before.nsec() == now.nsec() &&
      size == src.size() &&
      target_now.sec() == stamp.sec() &&
      target_now.nsec() == stamp.nsec() else {
      raise @mc.Invalid::Input("读取期间文件已变化，停止重建")
    }
    result.to_json()
  } else if source is Outline(_) || source is InternalNero {
    Json::null()
  } else {
    {
      "status": "not_checked",
      "reason": "含视频或多轨，未核验音画，请人工确认剪辑版本",
    }
  }
  guard output is Some(path) else {
    if recovery is Some(r) {
      return r.preview_json()
    }
    // Use the same input order as batch comparison. Only planned describes the copy.
    let target_audit = audit_file(src)
    guard a is Some(reference) else {
      return {
        "before": target_audit.to_json(),
        "planned": plan.preview_json(),
      }
    }
    let preview = @mc.compare_media(reference, target_audit).to_json()
    return {
      "reference_audio": evidence,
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
  let actual = audit_file(dest)
  if recovery is Some(r) {
    let verdict = verify_open_audio(src, dest)
    r.verify(actual, verdict)
    guard unchanged() else {
      raise @mc.Invalid::Input("副本复核时源文件发生变化")
    }
    return {
      "verified": true,
      "copy_audio": verdict.to_json(),
      "recovery": r.preview_json(),
    }
  }
  plan.verify(actual)
  {
    "reference_audio": evidence,
    "verified": true,
    "chapters": plan.chapters().length(),
    "output_size": plan.output_size.to_double(),
  }
}
