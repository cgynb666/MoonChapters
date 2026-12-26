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
