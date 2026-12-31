///|
#export_name("open_repair")
pub fn open_repair(
  size : Double,
  basis : String,
  reference : @moonchapters.Mp4Audit,
  ready : (
    (Int32, Bytes, (Bytes) -> Unit) -> String,
    (@moonchapters.Mp4Audit) -> String,
  ) -> Unit,
) -> (Double, Bytes) -> String {
  guard @probe_js.valid_position(size) else {
    return fn(_, _) {
      Json::object({ "error": "MP4 文件长度必须为安全整数" }).stringify()
    }
  }
  let reader = @moonchapters.Mp4RepairReader::new(size.to_int64()) catch {
    @moonchapters.Invalid::Input(msg) =>
      return fn(_, _) { Json::object({ "error": msg }).stringify() }
  }
  repair_stream(fn() { reader.request() }, (o, b) => reader.feed(o, b), () => {
    let plan = reader.plan(
      match basis {
        "original" => Original(reference)
        "quicktime" => UseQuickTime
        "nero" => UseNero
        _ => raise @moonchapters.Invalid::Input("请选择修复依据")
      },
    )
    let edits = plan.patches()
    let rows : Array[Json] = edits.map(fn(e) {
      {
        "chapter": e.chapter,
        "table": if e.table is TextTrack {
          "QuickTime"
        } else {
          "Nero"
        },
        "offset": e.offset.to_double(),
        "length": e.length(),
        "old": e.old_title,
        "title": e.new_title,
      }
    })
    ready(
      fn(i, old, send) {
        guard i >= 0 && i < edits.length() else {
          return "无效的修复序号"
        }
        try {
          send(edits[i].replacement(old))
          ""
        } catch {
          @moonchapters.Invalid::Input(msg) => msg
        }
      },
      fn(copy) {
        try {
          plan.verify(copy)
          ""
        } catch {
          @moonchapters.Invalid::Input(msg) => msg
        }
      },
    )
    Json::object({ "edits": rows, "requires_aac": plan.requires_aac() }).stringify()
  })
}

///|
fn repair_stream(
  request : () -> @moonchapters.Mp4Range?,
  feed : (Int64, Bytes) -> Unit raise @moonchapters.Invalid,
  finish : () -> String raise @moonchapters.Invalid,
) -> (Double, Bytes) -> String {
  let mut started = false
  let mut closed = false
  fn(at, data) {
    // Start exactly once. Reopen only when another range is requested.
    guard !closed else {
      return Json::object({ "error": "修复读取已结束或已失败" }).stringify()
    }
    closed = true
    try {
      if !started {
        guard at == -1.0 && data.length() == 0 else {
          raise @moonchapters.Invalid::Input(
            "首次修复读取需要 -1 和空缓冲区",
          )
        }
        started = true
      } else {
        guard @probe_js.valid_position(at) else {
          raise @moonchapters.Invalid::Input(
            "修复读取偏移必须为非负安全整数",
          )
        }
        guard request() is Some(range) &&
          range.length == data.length() &&
          range.offset == at.to_int64() else {
          raise @moonchapters.Invalid::Input(
            "未按请求提供完整修复范围",
          )
        }
        // A JavaScript caller may reuse a single typed array after feed.
        // In particular the movie index must survive subsequent title reads.
        let owned : FixedArray[Byte] = FixedArray::make(data.length(), 0)
        owned.blit_from_bytes(0, data, 0, data.length())
        feed(range.offset, Bytes::from_array(owned[:]))
      }
      if request() is Some(r) {
        closed = false
        return Json::object({
          "offset": r.offset.to_double(),
          "length": r.length,
        }).stringify()
      }
      finish()
    } catch {
      @moonchapters.Invalid::Input(msg) =>
        Json::object({ "error": msg }).stringify()
    }
  }
}

///|
#export_name("open_rebuild")
pub fn open_rebuild(
  size : Double,
  original : @moonchapters.Mp4Audit,
  part : (Double, Double, Bytes) -> Unit,
  ready : ((@moonchapters.Mp4Audit) -> String) -> Unit,
) -> (Double, Bytes) -> String {
  plan_stream(size, Some(original), "", part, ready)
}

///|
#export_name("open_toc")
pub fn open_toc(
  size : Double,
  text : String,
  part : (Double, Double, Bytes) -> Unit,
  ready : ((@moonchapters.Mp4Audit) -> String) -> Unit,
) -> (Double, Bytes) -> String {
  plan_stream(size, None, text, part, ready)
}

///|
fn plan_stream(
  size : Double,
  original : @moonchapters.Mp4Audit?,
  text : String,
  part : (Double, Double, Bytes) -> Unit,
  ready : ((@moonchapters.Mp4Audit) -> String) -> Unit,
) -> (Double, Bytes) -> String {
  guard @probe_js.valid_position(size) else {
    return fn(_, _) {
      Json::object({ "error": "MP4 文件长度必须为安全整数" }).stringify()
    }
  }
  let reader = try {
    if original is None {
      @moonchapters.ChapterRebuildReader::for_toc(size.to_int64())
    } else {
      @moonchapters.ChapterRebuildReader::new(size.to_int64())
    }
  } catch {
    @moonchapters.Invalid::Input(msg) =>
      return fn(_, _) { Json::object({ "error": msg }).stringify() }
  }
  repair_stream(fn() { reader.request() }, (o, b) => reader.feed(o, b), () => {
    let plan = match original {
      Some(a) => reader.plan(a)
      None => reader.plan_toc(text)
    }
    for e in plan.edits() {
      part(e.offset.to_double(), e.remove_bytes.to_double(), e.replacement)
    }
    ready(fn(a) {
      try {
        plan.verify(a)
        ""
      } catch {
        @moonchapters.Invalid::Input(msg) => msg
      }
    })
    plan.preview_json().stringify()
  })
}

///|
/// The host passes the packet count only after a fresh, positive AAC comparison.
#export_name("open_nero_recovery")
pub fn open_nero_recovery(
  size : Double,
  part : (Double, Double, Bytes) -> Unit,
  ready : ((@moonchapters.Mp4Audit, Double) -> String) -> Unit,
) -> (Double, Bytes) -> String {
  guard @probe_js.valid_position(size) else {
    return fn(_, _) {
      Json::object({ "error": "文件大小无效" }).stringify()
    }
  }
  let reader = @moonchapters.ChapterRebuildReader::new(size.to_int64()) catch {
    @moonchapters.Invalid::Input(msg) =>
      return fn(_, _) { Json::object({ "error": msg }).stringify() }
  }
  repair_stream(fn() { reader.request() }, (o, b) => reader.feed(o, b), () => {
    let recovery = reader.recover_nero()
    for e in recovery.rebuild().edits() {
      part(e.offset.to_double(), e.remove_bytes.to_double(), e.replacement)
    }
    ready(fn(a, count) {
      guard @probe_js.valid_position(count) &&
        count > 0.0 &&
        count <= 10000000.0 else {
        return "缺少副本音频核验结果"
      }
      try {
        recovery.verify(a, Equal(count.to_int()))
        ""
      } catch {
        @moonchapters.Invalid::Input(msg) => msg
      }
    })
    recovery.preview_json().stringify()
  })
}
