///|
fn draft_entry(n : BigInt, d : BigInt, title : String) -> Entry {
  { title, line: 1, start: ratio(n, d), end: None, scale: None, }
}

///|
test "draft clocks preserve whole seconds, Unicode and title punctuation" {
  let chapters = [
    draft_entry(0N, 1N, "Chapter 01"),
    draft_entry(119N, 2N, "例题#1=A;B 😀"),
    draft_entry(7199N, 2N, "<img src=x>"),
    draft_entry(360003N, 1N, "正文"),
  ]
  let rounded = render_toc(chapters, true)
  assert_eq(
    rounded, "00:00 Chapter 01\n01:00 例题#1=A;B 😀\n01:00:00 <img src=x>\n100:00:03 正文",
  )
  assert_eq(render_toc(parse_toc(rounded), false), rounded)
  assert_true(render_toc(chapters, false).contains("59:59 <img src=x>"))
}

///|
test "draft collisions depend on the selected rounding in both directions" {
  for nearest in [false, true] {
    let chapters = [
      draft_entry(0N, 1N, "Intro"),
      draft_entry(if nearest { 96N } else { 101N }, 10N, "A"),
      draft_entry(if nearest { 104N } else { 109N }, 10N, "B"),
    ]
    let result = render_toc(chapters, nearest) catch { Input(msg) => msg }
    assert_true(result.contains("第 2、3 章"))
    assert_eq(parse_toc(render_toc(chapters, !nearest)).length(), 3)
  }
}

///|
test "a broken title never leaves a partial draft" {
  for title in [" ", "A\nB", "A\rB", "A\u2028B", "A\u2029B"] {
    let entries = [draft_entry(0N, 1N, "Intro"), draft_entry(1N, 1N, title)]
    let message = render_toc(entries, false) catch { Input(msg) => msg }
    assert_true(message.has_prefix("第 2 章标题"))
  }
}
