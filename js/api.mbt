///|
#export_name("open_media")
pub fn open_media(
  size : Double,
  ready : ((String, Bool) -> String) -> Unit,
) -> (Double, Bytes) -> String {
  @probe_js.open_media(size, ready)
}

///|
#export_name("open_media_with_draft")
pub fn open_media_with_draft(
  size : Double,
  ready : ((String, Bool) -> String) -> Unit,
  draft : ((Bool) -> String) -> Unit,
) -> (Double, Bytes) -> String {
  @probe_js.open_media_with_draft(size, ready, draft)
}

///|
#export_name("open_audit_media")
pub fn open_audit_media(
  size : Double,
  ready : ((String, Bool) -> String) -> Unit,
  draft : ((Bool) -> String) -> Unit,
) -> (Double, Bytes) -> String {
  @probe_js.open_audit_media(size, ready, draft)
}

///|
#export_name("check_json")
pub fn check_json(toc : String, ff : String, nearest : Bool) -> String {
  @moonchapters.check_json(toc, ff, nearest)
}

///|
#export_name("check_text")
pub fn check_text(toc : String, ff : String, nearest : Bool) -> String {
  @moonchapters.check_text(toc, ff, nearest)
}

///|
#export_name("export_json")
pub fn export_json(source : String, text : String, duration : String) -> String {
  @moonchapters.export_json(source, text, duration)
}

///|
#export_name("inspect_file")
pub fn inspect_file(
  size : Double,
  capture : (@moonchapters.Mp4Audit) -> Unit,
) -> (Double, Bytes) -> String {
  @probe_js.inspect_file(size, capture)
}

///|
#export_name("compare_files")
pub fn compare_files(
  a : @moonchapters.Mp4Audit,
  b : @moonchapters.Mp4Audit,
) -> String {
  @moonchapters.compare_media(a, b).to_json().stringify()
}

///|
#export_name("open_aac")
pub fn open_aac(
  reference : Double,
  target : Double,
) -> (Double, Double, Bytes) -> String {
  @probe_js.open_aac(reference, target)
}
