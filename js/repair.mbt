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
  let reader = @moonchapters.Mp4RepairReader::new(size.to_int64()) catch {
    @moonchapters.Invalid::Input(msg) =>
      return fn(_, _) { Json::object({ "error": msg }).stringify() }
  }
  let mut initial = true
  fn(at, data) {
    try {
      if initial {
        initial = false
      } else {
        reader.feed(at.to_int64(), data)
      }
      if reader.request() is Some(r) {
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
