///|
test "preserve holes, escaped characters, non-unit numerators, and default nanoseconds" {
  let text = ";FFMETADATA1\n[CHAPTER]\nTIMEBASE=2/75\nSTART=1\nEND=2\ntitle=A\\=B\\#\\;\\\\C\\\n下一行\n[CHAPTER]\nTIMEBASE=1/1000000000\nSTART=100000001\nEND=100000002\ntitle=结束\n"
  let rows = @moonchapters.parse_ffmeta(text)
  assert_true(@moonchapters.render_ffmeta(rows) == text)
}

///|
test "export TOC with explicit final duration" {
  let rows = @moonchapters.parse_toc("00:00 A#1=B;C\\D\n01:02 结束")
  let text = @moonchapters.render_ffmeta(rows, total_seconds=70N)
  assert_true(text.contains("END=62\ntitle=A\\#1\\=B\\;C\\\\D\n"))
  assert_true(text.contains("START=62\nEND=70\n"))
  assert_true(@moonchapters.parse_ffmeta(text)[0].title == rows[0].title)
}

///|
test "reject unknown or impossible boundaries" {
  let rows = @moonchapters.parse_toc("00:00 A\n00:10 B")
  let absent = try {
    ignore(@moonchapters.render_ffmeta(rows))
    false
  } catch {
    _ => true
  }
  assert_true(absent)
  for n in [0N, 9N, 10N, 9223372036854775808N] {
    let bad = try {
      ignore(@moonchapters.render_ffmeta(rows, total_seconds=n))
      false
    } catch {
      _ => true
    }
    assert_true(bad)
  }
}
