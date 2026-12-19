///|
test "public API retains chapter precision and the original tick unit" {
  let chapters = @moonchapters.parse_ffmeta(
    ";FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/75\nSTART=76\nEND=150\ntitle=B",
  )
  guard chapters[0].end is Some(stop) && chapters[0].scale is Some(unit) else {
    fail("missing boundaries")
  }
  assert_true(stop.n == 2N && stop.d == 1N && unit.d == 75N)
  let r = @moonchapters.align(
    @moonchapters.parse_toc("00:01 B"),
    chapters,
    false,
  )
  assert_true(
    r.groups[0].kind == "OK" && r.groups[0].candidates[0].delta_s == "1/75",
  )
}

///|
test "plain text discloses both signed candidates" {
  let report = @moonchapters.align(
    @moonchapters.parse_toc("01:00 A\n03:00 A"),
    @moonchapters.parse_toc("02:00 A"),
    false,
  )
  let text = @moonchapters.render_report(report)
  assert_true(
    text.contains("相差 +60 秒") &&
    text.contains("相差 -60 秒") &&
    !text.contains("缺章"),
  )
}
