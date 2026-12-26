// Test-only builder for small box payloads; media data is never allocated.

///|
fn mp_join(parts : Array[Bytes]) -> Bytes {
  let out : Array[Byte] = []
  for part in parts {
    out.append(part.to_array())
  }
  Bytes::from_array(out)
}

///|
fn mp_be(n : Int32) -> Bytes {
  Bytes::makei(4, fn(i) { (n >> (8 * (3 - i))).to_byte() })
}

///|
fn mp_box(name : Bytes, parts : Array[Bytes]) -> Bytes {
  let value = mp_join(parts)
  mp_join([mp_be(8 + value.length()), name, value])
}

///|
fn mp_test_track(
  id : Int32,
  hz : Int32,
  raw : Int32,
  origin : Int32,
  detail : Bytes,
  av_info~ : Bytes = b"",
) -> Bytes {
  let z = mp_be(0)
  let one = mp_be(1)
  let enabled = if id == 1 { one } else { z }
  let kind = if id == 1 { b"vide" } else { b"text" }
  let tk = mp_box(b"tkhd", [enabled, z, z, mp_be(id), z, mp_be(3000)])
  let e = mp_box(b"elst", [z, one, mp_be(3000), mp_be(origin), mp_be(65536)])
  let time = mp_box(b"mdhd", [z, z, z, mp_be(hz), mp_be(raw)])
  let handler = mp_box(b"hdlr", [z, z, kind])
  let media = mp_box(b"mdia", [
    time,
    handler,
    if id == 1 {
      av_info
    } else {
      detail
    },
  ])
  let refs = if id == 1 { detail } else { b"" }
  mp_box(b"trak", [tk, mp_box(b"edts", [e]), media, refs])
}

///|
fn mp_test_moov(
  pos : Int64,
  origin : Int32,
  first~ : Int32 = 76,
  av_info~ : Bytes = b"",
) -> Bytes {
  let z = mp_be(0)
  let one = mp_be(1)
  let two = mp_be(2)
  let movie = mp_box(b"mvhd", [z, z, z, mp_be(1000), mp_be(3000)])
  let refs = mp_box(b"tref", [mp_box(b"chap", [two])])
  let video = mp_test_track(1, 1000, 9000, 6000, refs, av_info~)
  let dref = mp_box(b"dref", [z, one, mp_box(b"url ", [one])])
  let sample = mp_box(b"text", [z, one])
  let desc = mp_box(b"stsd", [z, one, sample])
  let times = mp_box(b"stts", [
    z,
    two,
    one,
    mp_be(first),
    one,
    mp_be(225 - first),
  ])
  let runs = mp_box(b"stsc", [z, two, one, one, one, two, one, one])
  let sizes = mp_box(b"stsz", [z, z, two, mp_be(3), mp_be(4)])
  let offsets = mp_box(b"co64", [
    z,
    two,
    pos.reinterpret_as_uint64().to_be_bytes(),
    (pos + 50L).reinterpret_as_uint64().to_be_bytes(),
  ])
  let table = mp_box(b"stbl", [desc, times, runs, sizes, offsets])
  let info = mp_box(b"minf", [mp_box(b"dinf", [dref]), table])
  let chapters = mp_test_track(2, 75, 225, origin, info)
  mp_join([movie, video, chapters])
}

///|
test "sparse 4 GiB+ mdat, two co64 chunks, exact times, and existing align API" {
  let pos = 4294967336L
  let moov = mp_test_moov(pos, 0)
  let header = pos + 128L
  let p = Mp4Probe::new(header + 8L + moov.length().to_int64())
  p.feed(0L, b"\x00\x00\x00\x10ftyp")
  p.feed(16L, b"\x00\x00\x00\x01mdat")
  p.feed(
    16L,
    mp_join([
      mp_be(1),
      b"mdat",
      (header - 16L).reinterpret_as_uint64().to_be_bytes(),
    ]),
  )
  guard p.request() is Some(r) && r.offset == header else {
    fail("did not skip mdat")
  }
  p.feed(header, mp_join([mp_be(moov.length() + 8), b"moov"]))
  p.feed(header + 8L, moov)
  p.feed(pos, b"\x00\x01A")
  p.feed(pos + 50L, b"\x00\x02BC")
  let info = p.finish()
  assert_true(p.request() is None && info.source is QuickTime)
  assert_true(info.chapters[1].start.delta(0N) == "76/75")
  assert_true(info.playback is Some(d) && d.n == 3N && d.d == 1N)
  assert_true(info.tail_delta is Some(t) && t.n == 0N)
  let report = align(parse_toc("00:00 A\n00:01 BC"), info.chapters, false)
  assert_true(report.groups[1].candidates[0].delta_s == "1/75")
}

///|
test "reject truncated, hostile and impossible ranges without a partial result" {
  for
    bytes in [
      b"\x00\x00\x00\x07free", b"\x00\x00\x00\x09free", b"\x00\x00\x00\x01mdat",
      b"\x00\x00\x00\x08moof", b"short",
    ] {
    let p = Mp4Probe::new(8L)
    let ok = try {
      p.feed(0L, bytes)
      true
    } catch {
      Input(_) => false
    }
    assert_true(!ok && p.request() is None)
    let done = try {
      ignore(p.finish())
      true
    } catch {
      Input(_) => false
    }
    assert_false(done)
  }
  let large = Mp4Probe::new(40000000L)
  let ok = try {
    large.feed(0L, b"\x02\x00\x00\x09moov")
    true
  } catch {
    Input(_) => false
  }
  assert_false(ok)
}

///|
test "unsupported chapter edits, invalid offsets and truncated nested boxes fail closed" {
  for b in [mp_test_moov(10L, 1), mp_test_moov(50L, 0), b"\x00\x00\x00\x10trak"] {
    let ok = try {
      ignore(mp_plan(b[:], [(10L, 100L)]))
      true
    } catch {
      Input(_) => false
    }
    assert_false(ok)
  }
}

///|
test "Nero and QuickTime disagreement cannot silently pick titles or times" {
  let start = ratio(76N, 75N)
  let x : Entry = {
    title: "B",
    line: 1,
    start,
    end: Some(ratio(2N, 1N)),
    scale: None,
  }
  let plan : MpPlan = {
    playback: None,
    track_times: [],
    nero: Some([(10133333N, "B")]),
    samples: [],
    unit: ratio(1N, 75N),
  }
  assert_true(plan.finish([x]).source is QuickTime)
  let milliseconds = { ..plan, unit: ratio(1N, 1000N), }
  let rounded = { ..x, start: ratio(1013N, 1000N), }
  assert_true(milliseconds.finish([rounded]).source is QuickTime)
  assert_true(
    milliseconds.finish([{ ..x, start: ratio(1014N, 1000N), }]).source
    is Conflicting,
  )
  let changed = { ..plan, nero: Some([(12345678N, "B")]), }
  let result = changed.finish([x])
  assert_true(
    result.source is Conflicting &&
    result.chapters.is_empty() &&
    result.tail_delta is None,
  )
}

///|
test "a chapter reference on an unsupported track never looks like an empty movie" {
  let zero = mp_be(0)
  let one = mp_be(1)
  let movie = mp_box(b"mvhd", [zero, zero, zero, mp_be(1000), mp_be(3000)])
  let active = mp_test_track(1, 1000, 3000, 0, b"")
  let referenced = mp_test_track(2, 1000, 3000, 0, b"")
  let refs = mp_box(b"tref", [mp_box(b"chap", [mp_be(2)])])
  let plain = mp_join([movie, active])
  let media = [(0L, 32L)]
  assert_true(mp_plan(plain[:], media).finish([]).source is NoChapters)
  for (flags, kind) in [(zero, b"vide"), (one, b"meta")] {
    let tk = mp_box(b"tkhd", [flags, zero, zero, mp_be(3), zero, mp_be(3000)])
    let time = mp_box(b"mdhd", [zero, zero, zero, mp_be(1000), mp_be(3000)])
    let handler = mp_box(b"hdlr", [zero, zero, kind])
    let other = mp_box(b"trak", [tk, refs, mp_box(b"mdia", [time, handler])])
    let data = mp_join([movie, other, active, referenced])
    let rejected = try {
      ignore(mp_plan(data[:], media))
      false
    } catch {
      Input(msg) => msg.contains("章节引用")
    }
    assert_true(rejected)
  }
}

///|
test "Nero v0 and v1 consume exactly the declared records" {
  let record = b"\x00\x00\x00\x00\x00\x00\x00\x00\x01A"
  let v0 = mp_be(0)
  let v1 = b"\x01\x00\x00\x00\x00\x00\x00\x00"
  for header in [v0, v1] {
    let empty = mp_join([header, b"\x00"])
    assert_true(mp_nero(empty[:]).is_empty())
    let valid = mp_join([header, b"\x01", record])
    assert_true(mp_nero(valid[:]) == [(0N, "A")])
  }
  for
    b in [
      mp_join([v1, b"\x00GARBAGE"]),
      mp_join([v0, mp_be(2), record, record]),
      mp_join([v0, b"\x01", record, b"\x00"]),
    ] {
    let rejected = try {
      ignore(mp_nero(b[:]))
      false
    } catch {
      Input(msg) => msg.contains("Nero")
    }
    assert_true(rejected)
  }
}

///|
test "only udta may end in a four-byte zero terminator at a box boundary" {
  let movie = mp_test_moov(10L, 0)
  let media = [(0L, 100L)]
  let meta = mp_box(b"meta", [mp_be(0)])
  for suffix in [b"", mp_be(0)] {
    let data = mp_join([movie, mp_box(b"udta", [meta, suffix])])
    assert_true(mp_plan(data[:], media).samples.length() == 2)
  }
  for
    suffix in [
      mp_be(0),
      mp_box(b"udta", [mp_be(1)]),
      mp_box(b"udta", [b"\x00\x00\x00"]),
    ] {
    let data = mp_join([movie, suffix])
    let ok = try {
      ignore(mp_plan(data[:], media))
      true
    } catch {
      Input(_) => false
    }
    assert_false(ok)
  }
}
