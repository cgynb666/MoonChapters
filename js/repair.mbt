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
        reader.feed(at.to_int64(), data)
      }
      if reader.request() is Some(r) {
        closed = false
        return Json::object({
          "offset": r.offset.to_double(),
          "length": r.length,
        }).stringify()
      }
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
      Json::object({ "edits": rows }).stringify()
    } catch {
      @moonchapters.Invalid::Input(msg) =>
        Json::object({ "error": msg }).stringify()
    }
  }
}
