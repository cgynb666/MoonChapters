// Separate test bridge so the existing one-file web build is unchanged.

///|
fn stamp(t : @mc.Time?) -> Json {
  match t {
    Some(v) => "\{v.n}/\{v.d}"
    None => Json::null()
  }
}

///|
#export_name("probe")
pub fn probe(size : Double) -> (Double, Bytes) -> String {
  let state = @mc.Mp4Probe::new(size.to_int64()) catch {
    @mc.Invalid::Input(message) =>
      return fn(_, _) { Json::object({ "error": message }).stringify() }
  }
  fn(offset, data) {
    try {
      if offset >= 0.0 {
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
        let err : Json = { "error": message }
        err.stringify()
      }
    }
  }
}
