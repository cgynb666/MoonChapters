///|
test "outline preserves fractional end, equal titles and original line numbers" {
  let rows = toc_for_duration(
    "\uFEFF00:00 练习\r\n\r\n00:02 练习",
    ratio(5N, 2N),
  )
  assert_true(rows.length() == 2 && rows[1].line == 3)
  assert_true(rows[0].title == rows[1].title)
  assert_true(rows[0].end is Some(t) && t.n == 2N)
  assert_true(rows[1].end is Some(t) && t.n == 5N && t.d == 2N)
}

///|
test "empty, duplicate, truncated, late and unsafe outlines cannot be written" {
  for
    input in [
      "", "00:01 A", "00:00 A\n00:00 B", "00:00 A\n00:02 B", "00:00 A\n00:09 B",
      "00:00 A\u0000B", "00:00 ", "00:00 A\n00:01",
    ] {
    let blocked = try {
      ignore(toc_for_duration(input, ratio(2N, 1N)))
      false
    } catch {
      Input(_) => true
    }
    assert_true(blocked)
  }
}

///|
test "a fresh track has one local chunk, no edits and a 64-bit media position" {
  let entries = toc_for_duration("00:00 开场\n00:01 演示", ratio(3N, 2N))
  let data = build_chapter_tables(
    entries,
    ratio(3N, 2N),
    mp_time(1L, 1000L),
    false,
  )
  let extra : NewTextTrack = { id: 9L, scale: 1000L, ticks: 1500L, }
  let raw = extra.encode(data, 4294967301L)
  let t = mp_track(mp_boxes(raw[:]).need("trak"))
  assert_true(!t.enabled && t.id == 9L && t.edits is None && t.kind == "text")
  let samples = mp_samples(t, [(4294967301L, 4294967401L)], audit=false)
  assert_true(samples.length() == 2 && samples[0].span.offset == 4294967301L)
  assert_true(samples[1].end.n == 3N && samples[1].end.d == 2N)
}

///|
test "a zero-width insertion moves even the first audio chunk" {
  let shift : Relocation = { first: 64L, end: 64L, delta: 57L, shift: 4L, }
  assert_true(shift.media(64L) == 125L && shift.media(129L) == 190L)
}
