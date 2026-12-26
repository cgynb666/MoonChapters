///|
fn read(path : String) -> @mc.Mp4Audit raise {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let probe = @mc.Mp4Probe::new_audit(file.size())
  while probe.request() is Some(r) {
    let bytes : FixedArray[Byte] = FixedArray::make(r.length, 0)
    let mut n = 0
    while n < r.length {
      let count = file.read_into_at(
        bytes.mut_view(start=n),
        position=r.offset + n.to_int64(),
      )
      guard count > 0 else { raise @mc.Invalid::Input("文件读取不完整") }
      n += count
    }
    probe.feed(r.offset, Bytes::from_array(bytes[:]))
  }
  probe.audit()
}

///|
fn main {
  let args = @env.args()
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
