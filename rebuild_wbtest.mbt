///|
test "4 GiB transitions widen both box and chunk fields without allocating the payload" {
  let small = rebuild_header("mdat", 4294967287L)
  let large = rebuild_header("mdat", 4294967288L)
  assert_true(small.length() == 8 && mp_num(small[:], 0, 4) == 4294967295L)
  assert_true(large.length() == 16 && mp_num(large[:], 8, 8) == 4294967304L)
  let map : Relocation = { first: 100L, end: 200L, shift: 32L, delta: 200L, }
  let src = mp_join([mp_be(0), mp_be(2), mp_be(99), mp_be(-1)])
  let table = relocated_offsets(src[:], 4, false, map)
  assert_true(
    mp_num(table[:], 8, 8) == 131L && mp_num(table[:], 16, 8) == 4294967527L,
  )
  let smaller : Relocation = { ..map, shift: -8L, delta: -50L, }
  let again = relocated_offsets(table[:], 8, false, { ..smaller, first: 150L, })
  assert_true(
    mp_num(again[:], 8, 8) == 123L && mp_num(again[:], 16, 8) == 4294967469L,
  )
  assert_true(smaller.media(200L) == 142L)
  let blocked = try {
    ignore(map.media(199L))
    false
  } catch {
    Input(_) => true
  }
  assert_true(blocked)
}

///|
test "extended mdat header is registered only once, multiple media regions fail" {
  let reader = ChapterRebuildReader::new(100L)
  reader.feed(0L, b"\x00\x00\x00\x01mdat")
  reader.feed(0L, mp_join([mp_be(1), b"mdat", mp_be(0), mp_be(30)]))
  guard reader.request() is Some(r) else { fail("missing request") }
  assert_true(r.offset == 30L)
  let blocked = try {
    reader.feed(30L, mp_join([mp_be(20), b"mdat"]))
    false
  } catch {
    Input(_) => true
  }
  assert_true(blocked && reader.request() is None)
}

///|
test "rebuild rejects incompatible clocks, uncertain duration and unknown offset structures" {
  let a = sample_media([("A", 0), ("B", 1000)])
  let b = sample_media([("A", 0), ("C", 1001)], nero=false)
  let blocked = try {
    ignore(rebuild_data(a, b, ratio(1N, 75N)))
    false
  } catch {
    Input(_) => true
  }
  assert_true(blocked)
  for
    r in [
      { ..b, playback: None, },
      { ..b, source: Conflicting, },
      { ..b, playback: Some(ratio(39999N, 1000N)), },
    ] {
    let bad = try {
      ignore(rebuild_data(a, r, ratio(1N, 1000N)))
      false
    } catch {
      Input(_) => true
    }
    assert_true(bad)
  }
  let data = rebuild_data(a, b, ratio(1N, 1000N))
  let map : Relocation = { first: 40L, end: 80L, shift: 0L, delta: 0L, }
  let raw = mp_box(b"saio", [mp_be(0)])
  let bad = try {
    ignore(rebuild_children("stbl", raw[:], false, data, map))
    false
  } catch {
    Input(_) => true
  }
  assert_true(bad)
}

///|
test "Nero title byte and count limits are enforced without truncation" {
  let a = sample_media([("A", 0)])
  let b = sample_media(Array::makei(256, fn(i) { ("A", i * 100) }), nero=false)
  let t = Array::make(86, "章").join("")
  let c = sample_media([(t, 0)], nero=false)
  for r in [b, c] {
    let bad = try {
      ignore(rebuild_data(a, r, ratio(1N, 1000N)))
      false
    } catch {
      Input(_) => true
    }
    assert_true(bad)
    let qt = rebuild_data({ ..a, nero: None, }, r, ratio(1N, 1000N))
    assert_true(qt.nero is None && qt.expected.length() == r.quicktime.length())
  }
}

///|
test "chapter runs use physical order and never merge across AV bytes" {
  let z = mp_time(0L, 1L)
  fn sample(at : Int64) -> MpSample {
    { span: { offset: at, length: 8, }, start: z, end: z, }
  }
  let runs = chapter_regions([sample(40L), sample(8L), sample(0L), sample(96L)])
  assert_true(
    runs.length() == 3 && runs[0].length == 16 && runs[2].offset == 96L,
  )
  let bad = try {
    ignore(chapter_regions([sample(39L), sample(32L)]))
    false
  } catch {
    Input(_) => true
  }
  assert_true(bad)
}

///|
test "chapter end fields keep their own clocks, widths and suffixes" {
  let c : ChapterClock = { movie_ticks: 3000L, track_ticks: 144000L, }
  let wide = mp_join([
    mp_be(16777216),
    Bytes::make(24, 0),
    mp_be(0),
    mp_be(1),
    b"tail",
  ])
  let out = retime_chapter("tkhd", wide[:], c)
  assert_true(
    mp_num(out[:], 28, 8) == 3000L && out[36:].equal_to_bytes(b"tail"),
  )
  let short = Bytes::make(20, 0)
  let m = retime_chapter("mdhd", short[:], c)
  assert_true(mp_num(m[:], 16, 4) == 144000L)
  let edit = mp_join([mp_be(0), mp_be(1), mp_be(2), mp_be(0), mp_be(65536)])
  let e = retime_chapter("elst", edit[:], c)
  assert_true(mp_num(e[:], 8, 4) == 3000L && mp_num(e[:], 16, 4) == 65536L)
  let overflow = try {
    ignore(retime_chapter("mdhd", short[:], { ..c, track_ticks: 4294967295L, }))
    false
  } catch {
    Input(_) => true
  }
  assert_true(overflow)
}

///|
test "accept only known local media headers and simple movie tags" {
  let a = sample_media([("A", 0)])
  let data = rebuild_data(a, a, ratio(1N, 1000N))
  let map : Relocation = { first: 40L, end: 80L, shift: 0L, delta: 0L, }
  let header = mp_box(b"hdlr", [mp_be(0), b"dhlr", b"url ", Bytes::make(12, 0)])
  let headers = mp_join([header, mp_box(b"nmhd", [mp_be(0)])])
  assert_true(rebuild_children("minf", headers[:], true, data, map) == headers)
  for
    part in [
      mp_box(b"nmhd", [mp_be(1)]),
      mp_box(b"hdlr", [mp_be(0)]),
      mp_box(b"saio", [mp_be(0)]),
    ] {
    let bad = try {
      ignore(rebuild_children("minf", part[:], true, data, map))
      false
    } catch {
      Input(_) => true
    }
    assert_true(bad)
  }
}
