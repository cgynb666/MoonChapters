///|
test "integer display and signed differences" {
  assert_true(ratio(60400N, 1000N).display(false) == 60N)
  assert_true(ratio(121N, 2N).display(true) == 61N)
  assert_true(ratio(181N, 3N).display(true) == 60N)
  assert_true(ratio(60400N, 1000N).delta(61N) == "-3/5")
  assert_true(
    ratio(9223372036854775807N * 1000N, 1000N).delta(9223372036854775806N) ==
    "1",
  )
}

///|
test "directory keeps physical lines" {
  let d = parse_toc("\uFEFF\r\n00:00:01\t 汉字 😀 \r\n\r\n61:02 练习")
  assert_true(d[0].line == 2 && d[0].title == "汉字 😀")
  assert_true(d[1].line == 4 && d[1].start.n == 3662N)
}

///|
test "ffmetadata default nanoseconds, escapes, continued lines" {
  let rows = parse_ffmeta(
    ";FFMETADATA1\n[CHAPTER]\nSTART=1500000000\nEND=2000000000\ntitle=A\\=B\\#\\;\\\\C\\\n下一行",
  )
  assert_true(rows[0].title == "A=B#;\\C\n下一行")
  assert_true(rows[0].start.delta(0N) == "3/2")
}

///|
test "reject invalid metadata and times without a partial success" {
  for
    block in [
      "TIMEBASE=1/0\nSTART=0\nEND=1", "START=-1\nEND=1", "START=1", "START=2\nEND=2",
      "START=0\nEND=9223372036854775808", "START=1\nEND=5\ntitle=B\n[CHAPTER]\nSTART=3\nEND=6",
    ] {
    assert_true(
      check_json("00:00 A", ";FFMETADATA1\n[CHAPTER]\n\{block}\ntitle=A", false).contains(
        "\"error\"",
      ),
    )
  }
  for
    text in [
      "00:60 A", "01:60:05 A", "01:00 A\n00:59 B", "00:00", "", "01:01.2 B",
    ] {
    assert_true(
      check_json(
        text, ";FFMETADATA1\n[CHAPTER]\nSTART=0\nEND=1\ntitle=A", false,
      ).contains("\"error\""),
    )
  }
}

///|
test "unique anchors can isolate a possible rename" {
  let a = parse_toc("00:00 A\n00:01 B\n00:02 C")
  let b = parse_toc("00:00 A\n00:01 D\n00:02 C")
  let report = align(a, b, false)
  assert_true(
    report.title_conflicts.length() == 1 &&
    report.missing.is_empty() &&
    report.extra.is_empty(),
  )
  assert_true(report.title_conflicts[0].ff.title == "D")
}

///|
test "crossed titles never become arbitrary matches" {
  let r = align(
    parse_toc("00:00 A\n00:01 B"),
    parse_toc("00:00 B\n00:01 A"),
    false,
  )
  assert_true(r.groups.length() == 1 && r.groups[0].candidates.length() == 2)
  assert_true(r.groups[0].kind == "AMBIGUOUS")
}

///|
test "a single unmatched title at either edge is a possible rename" {
  let r = align(
    parse_toc("00:00 A\n00:01 B\n00:02 C"),
    parse_toc("00:00 D\n00:01 B\n00:02 E"),
    false,
  )
  assert_true(
    r.title_conflicts.length() == 2 &&
    r.missing.is_empty() &&
    r.extra.is_empty(),
  )
  assert_true(
    r.title_conflicts[0].toc.title == "A" &&
    r.title_conflicts[1].ff.title == "E",
  )
  assert_true(r.unmatched_toc == 2 && r.unmatched_ff == 2)
  let a = parse_toc("00:01 A")
  let b = parse_ffmeta(
    ";FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/2\nSTART=3\nEND=5\ntitle=X",
  )
  assert_true(align(a, b, false).title_conflicts.length() == 1)
  assert_true(align(a, b, true).title_conflicts.is_empty())
}

///|
test "avoid claiming a rename beside an ambiguous anchor or a wider gap" {
  let a = parse_toc("00:00 A\n00:01 B\n00:02 B")
  for other in ["00:00 X\n00:01 B", "00:00 X\n00:01 Y\n00:02 Z"] {
    assert_true(align(a, parse_toc(other), false).title_conflicts.is_empty())
  }
}

///|
test "only adjacent unique matches with identical offsets form a run" {
  let a = parse_toc("01:00 A\n\n02:00 B\n03:00 C\n04:00 D")
  let b = parse_toc("00:10 A\n01:10 B\n03:01 C\n04:01 D")
  let r = align(a, b, false)
  assert_true(r.shift_runs.length() == 2)
  let span = r.shift_runs[0]
  assert_true(span.first_line == 1 && span.last_line == 3 && span.count == 2)
  assert_true(span.delta_s == "-50" && r.shift_runs[1].delta_s == "1")
  assert_true(render_report(r).contains("连续 2 章均早 50 秒"))
  let x = parse_toc("00:10 A\n02:10 C")
  assert_true(align(a, x, false).shift_runs.is_empty())
  assert_true(align(x, a, false).shift_runs.is_empty())
  let y = parse_toc("01:00 A\n02:00 A\n03:00 C")
  assert_true(align(y, x, false).shift_runs.is_empty())
  assert_true(align(a, a, false).shift_runs.is_empty())
}
