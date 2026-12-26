///|
fn repair_fixture(at : Int64, second : Bytes) -> Mp4RepairReader raise Invalid {
  let z = mp_be(0)
  let o = mp_be(1)
  let dref = mp_box(b"dref", [z, o, mp_box(b"url ", [o])])
  let info = mp_box(b"minf", [
    mp_box(b"dinf", [dref]),
    mp_box(b"stbl", [
      mp_box(b"stsd", [z, o, mp_box(b"avc1", [z, o])]),
      mp_box(b"stsc", [z, o, o, o, o]),
      mp_box(b"stsz", [z, mp_be(8), o]),
      mp_box(b"co64", [z, o, at.reinterpret_as_uint64().to_be_bytes()]),
    ]),
  ])
  let movie = mp_test_moov(24L, 0, av_info=info)
  let r = Mp4RepairReader::new(88L + movie.length().to_int64())
  r.feed(0L, b"\x00\x00\x00\x10ftyp")
  r.feed(16L, b"\x00\x00\x00\x40mdat")
  r.feed(80L, mp_join([mp_be(movie.length() + 8), b"moov"]))
  r.feed(88L, movie)
  r.feed(24L, b"\x00\x01A")
  r.feed(74L, second)
  r
}

///|
test "plan retains old bytes and exact offsets, verifies the new timeline independently" {
  let r = repair_fixture(27L, b"\x00\x02BC")
  let correct = repair_fixture(27L, b"\x00\x02DE").probe.audit()
  let plan = r.plan(Original(correct))
  let view = plan.patches()
  let edit = view[0]
  view.clear()
  assert_true(
    plan.patches().length() == 1 && edit.chapter == 2 && edit.offset == 76L,
  )
  assert_true(edit.length() == 2 && edit.replacement(b"BC") == b"DE")
  let stale = try {
    ignore(edit.replacement(b"AA"))
    true
  } catch {
    Input(_) => false
  }
  assert_false(stale)
  plan.verify(correct)
  let wrong = try {
    plan.verify(r.probe.audit())
    true
  } catch {
    Input(_) => false
  }
  assert_false(wrong)
}

///|
test "reject audio/video aliasing, outside extents, padding and variable lengths" {
  for offset in [23L, 24L, 26L, 67L, 74L, 9223372036854775807L] {
    let ok = try {
      ignore(repair_fixture(offset, b"\x00\x02BC"))
      true
    } catch {
      Input(_) => false
    }
    assert_false(ok)
  }
  let padded = try {
    ignore(repair_fixture(27L, b"\x00\x02B "))
    true
  } catch {
    Input(_) => false
  }
  assert_false(padded)
  let r = repair_fixture(66L, b"\x00\x02BC")
  let longer = r.probe.audit()
  longer.quicktime[1] = { ..longer.quicktime[1], title: "ABC", }
  for source in [UseQuickTime, UseNero, Original(longer)] {
    let ok = try {
      ignore(r.plan(source))
      true
    } catch {
      Input(_) => false
    }
    assert_false(ok)
  }
}

///|
test "internal title conflicts require a compatible time map" {
  let a = sample_media([("A", 0), ("B", 1000)])
  let b = sample_media([("A", 0), ("C", 1000)])
  let c = sample_media([("A", 0), ("C", 1001)])
  let clash = { ..a, source: Conflicting, nero: b.nero, }
  assert_true(repair_source(clash, UseNero)[1].title == "C")
  assert_true(repair_source(clash, UseQuickTime)[1].title == "B")
  for source in [UseQuickTime, UseNero, Original(a)] {
    let ok = try {
      ignore(repair_source({ ..clash, nero: c.nero, }, source))
      true
    } catch {
      Input(_) => false
    }
    assert_false(ok)
  }
}

///|
test "matching chapter times do not override unequal known playback durations" {
  let a = sample_media([("A", 0), ("B", 1000)])
  let b = sample_media([("A", 0), ("C", 1000)])
  let longer = { ..b, playback: Some(ratio(40001N, 1000N)), }
  for pair in [(a, longer), (longer, a)] {
    let accepted = try {
      ignore(repair_source(pair.0, Original(pair.1)))
      true
    } catch {
      Input(_) => false
    }
    assert_false(accepted)
  }
  let unknown = { ..b, playback: None, }
  assert_true(repair_source(a, Original(unknown))[1].title == "C")
  assert_true(repair_source(unknown, Original(a))[1].title == "B")
  assert_true(repair_source(a, Original(b))[1].title == "C")
  assert_true(repair_source(longer, UseQuickTime)[1].title == "C")
}
