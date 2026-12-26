///|
fn stamp(t : @mc.Time?) -> Json {
  match t {
    Some(v) => "\{v.n}/\{v.d}"
    None => Json::null()
  }
}

///|
pub fn valid_position(n : Double) -> Bool {
  n >= 0.0 && n <= 9007199254740991.0 && n.trunc() == n
}

///|
#export_name("probe")
pub fn probe(size : Double) -> (Double, Bytes) -> String {
  open_media(size, fn(_) { () })
}

///|
/// Give the host a reusable matcher only after a complete, unambiguous read.
/// It captures just the chapter entries, independent of the input file.
pub fn open_media(
  size : Double,
  ready : ((String, Bool) -> String) -> Unit,
) -> (Double, Bytes) -> String {
  open_media_with_draft(size, ready, fn(_) { () })
}

///|
/// Both callbacks capture the same entries, never the file or its reader.
pub fn open_media_with_draft(
  size : Double,
  ready : ((String, Bool) -> String) -> Unit,
  draft : ((Bool) -> String) -> Unit,
) -> (Double, Bytes) -> String {
  open_stream(size, ready, draft, false, None)
}

///|
#export_name("open_audit_media")
pub fn open_audit_media(
  size : Double,
  ready : ((String, Bool) -> String) -> Unit,
  draft : ((Bool) -> String) -> Unit,
) -> (Double, Bytes) -> String {
  open_stream(size, ready, draft, true, None)
}

///|
pub fn inspect_file(
  size : Double,
  capture : (@mc.Mp4Audit) -> Unit,
) -> (Double, Bytes) -> String {
  open_stream(size, fn(_) { () }, fn(_) { () }, true, Some(capture))
}

///|
fn open_stream(
  size : Double,
  ready : ((String, Bool) -> String) -> Unit,
  draft : ((Bool) -> String) -> Unit,
  audit : Bool,
  capture : ((@mc.Mp4Audit) -> Unit)?,
) -> (Double, Bytes) -> String {
  guard valid_position(size) else {
    return fn(_, _) {
      Json::object({ "error": "MP4 文件长度必须为安全整数" }).stringify()
    }
  }
  let state = try {
    if audit {
      @mc.Mp4Probe::new_audit(size.to_int64())
    } else {
      @mc.Mp4Probe::new(size.to_int64())
    }
  } catch {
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
      let evidence = if audit {
        let a = state.audit()
        let data = a.to_json()
        if capture is Some(save) {
          save(a)
          return Json::object({ "audit": data }).stringify()
        }
        if !(a.source is QuickTime) ||
          !a.zero_qt.is_empty() ||
          !a.nonincreasing_nero.is_empty() {
          return Json::object({ "audit": data, "info": Json::null() }).stringify()
        }
        data
      } else {
        Json::null()
      }
      let info = state.finish()
      if info.source is QuickTime {
        let entries = info.chapters
        draft(fn(nearest) {
          try {
            let text = @mc.render_toc(entries, nearest)
            Json::object({ "text": text }).stringify()
          } catch {
            @mc.Invalid::Input(message) =>
              Json::object({ "error": message }).stringify()
          }
        })
        ready(fn(toc, nearest) {
          try {
            let report = @mc.align(@mc.parse_toc(toc), entries, nearest)
            @json.ToJson::to_json(report).stringify()
          } catch {
            @mc.Invalid::Input(message) =>
              Json::object({ "error": message }).stringify()
          }
        })
      }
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
      if audit {
        Json::object({ "audit": evidence, "info": result }).stringify()
      } else {
        result.stringify()
      }
    } catch {
      @mc.Invalid::Input(message) => {
        failed = true
        let err : Json = { "error": message }
        err.stringify()
      }
    }
  }
}
