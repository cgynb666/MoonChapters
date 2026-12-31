///|
fn read(path : String) -> @mc.Mp4Audit raise {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  audit_file(file)
}

///|
fn read_range(file : @fs.File, offset : Int64, length : Int32) -> Bytes raise {
  let bytes : FixedArray[Byte] = FixedArray::make(length, 0)
  let mut n = 0
  while n < length {
    let count = file.read_into_at(
      bytes.mut_view(start=n),
      position=offset + n.to_int64(),
    )
    guard count > 0 else { raise @mc.Invalid::Input("文件读取不完整") }
    n += count
  }
  Bytes::from_array(bytes[:])
}

///|
fn audit_file(file : @fs.File) -> @mc.Mp4Audit raise {
  let probe = @mc.Mp4Probe::new_audit(file.size())
  while probe.request() is Some(r) {
    probe.feed(r.offset, read_range(file, r.offset, r.length))
  }
  probe.audit()
}

///|
fn main {
  let args = @env.args()
  if args.length() > 1 && args[1] == "--verify-aac" {
    let result : @mc.AacVerdict = if args.length() == 4 {
      verify_audio(args[2], args[3]) catch {
        @mc.Invalid::Input(msg) => Unverifiable(msg)
        _ => Unverifiable("无法读取音频文件")
      }
    } else {
      Unverifiable("请提供原件与成片路径")
    }
    println(result.to_json().stringify())
    match result {
      Equal(_) => return
      Different(_, _, _) => @env.exit(1)
      Unverifiable(_) => @env.exit(2)
    }
  }
  if args.length() > 1 &&
    (
      args[1] == "--preview-nero" ||
      args[1] == "--recover-nero" ||
      args[1] == "--preview-rebuild" ||
      args[1] == "--rebuild" ||
      args[1] == "--preview-toc" ||
      args[1] == "--write-toc"
    ) {
    let internal = args[1] == "--preview-nero" || args[1] == "--recover-nero"
    let preview = args[1] == "--preview-nero" ||
      args[1] == "--preview-rebuild" ||
      args[1] == "--preview-toc"
    let toc = args[1] == "--write-toc" || args[1] == "--preview-toc"
    let mut failed = false
    let result : Json = try {
      let at = if internal { 2 } else { 3 }
      guard args.length() == at + (if preview { 1 } else { 2 }) else {
        if internal {
          raise @mc.Invalid::Input(
            "找回章节只需一份待修文件，写入时还需新副本路径",
          )
        }
        raise @mc.Invalid::Input(
          "请提供原件或目录、成片，写入时还需新副本路径",
        )
      }
      let source : RebuildSource = if internal {
        InternalNero
      } else if toc {
        Outline(args[2])
      } else {
        Reference(args[2])
      }
      rebuild(source, args[at], if preview { None } else { Some(args[at + 1]) })
    } catch {
      @mc.Invalid::Input(msg) => {
        failed = true
        { "error": msg }
      }
      _ => {
        failed = true
        {
          "error": "重建未完成，请检查输入和新文件路径。若有未校验副本请勿使用。",
        }
      }
    }
    println(result.stringify())
    if failed {
      @env.exit(2)
    }
    return
  }
  guard args.length() >= 3 && args.length() % 2 == 1 else {
    println(
      "Usage: media_batch original.mp4 processed.mp4 [before.m4b after.m4b ...]",
    )
    @env.exit(2)
  }
  let mut status = 0
  for i = 1; i < args.length(); i = i + 2 {
    let number = (i + 1) / 2
    let mut side = "original"
    let result : Json = try {
      let a = read(args[i])
      side = "processed"
      let b = read(args[i + 1])
      let report = @mc.compare_media(a, b)
      if status == 0 && (report.changed || report.needs_review) {
        status = 1
      }
      { "pair": number, "report": report.to_json() }
    } catch {
      @mc.Invalid::Input(msg) => {
        status = 2
        { "pair": number, "side": side, "error": msg }
      }
      _ => {
        status = 2
        { "pair": number, "side": side, "error": "无法读取文件" }
      }
    }
    println(result.stringify())
  }
  if status != 0 {
    @env.exit(status)
  }
}
