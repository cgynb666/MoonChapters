// Separate test bridge so the existing one-file web build is unchanged.

///|
fn stamp(t : @mc.Time?) -> Json {
  match t {
    Some(v) => "\{v.n}/\{v.d}"
    None => Json::null()
  }
}

///|
fn valid_position(n : Double) -> Bool {
  n >= 0.0 && n <= 9007199254740991.0 && n.trunc() == n
}

///|
#export_name("probe")
pub fn probe(size : Double) -> (Double, Bytes) -> String {
  guard valid_position(size) else {
    return fn(_, _) {
      Json::object({ "error": "MP4 文件长度必须为安全整数" }).stringify()
    }
  }
  let state = @mc.Mp4Probe::new(size.to_int64()) catch {
    @mc.Invalid::Input(message) =>
      return fn(_, _) { Json::object({ "error": message }).stringify() }
  }
  let mut started = false
  let mut failed = false
  fn(offset, data) {
    // -1 with an empty buffer is the initial request, never a data offset.
    let initial = !started && offset == -1.0 && data.length() == 0
    guard !failed && (initial || valid_position(offset)) else {
      failed = true
      return Json::object({
        "error": "MP4 读取偏移无效或读取已失败",
      }).stringify()
    }
    started = true
    try {
      if !initial {
        state.feed(offset.to_int64(), data)
      }
      if state.request() is Some(r) {
        let request : Json = {
          "offset": r.offset.to_double(),
          "length": r.length,
        }
        return request.stringify()
      }
      let info = state.finish()
      let source = match info.source {
        NoChapters => "none"
        NeroOnly => "nero-only"
        QuickTime => "quicktime"
        Conflicting => "conflict"
      }
      let chapters : Array[Json] = info.chapters.map(fn(x) {
        { "title": x.title, "start": stamp(Some(x.start)), "end": stamp(x.end) }
      })
      let result : Json = {
        "source": source,
        "chapters": chapters,
        "playback": stamp(info.playback),
        "tail_delta": stamp(info.tail_delta),
      }
      result.stringify()
    } catch {
      @mc.Invalid::Input(message) => {
        failed = true
        let err : Json = { "error": message }
        err.stringify()
      }
    }
  }
}
