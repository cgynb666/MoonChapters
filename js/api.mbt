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
