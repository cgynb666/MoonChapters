// Small structural fixtures. The three mock packets are not decodable audio.
// See verify_aac.py for the independent FFmpeg-generated media checks.

///|
fn aac_fixture(
  payload~ : Bytes = b"AABBCC",
  hz~ : Int32 = 1000,
  split~ : Int32 = 0,
  config~ : Bytes = b"\x12\x08",
  shift~ : Int32 = 0,
  resize~ : Bool = false,
  origin~ : Int32 = 0,
  extra~ : Bytes = b"",
  duplicate~ : Bool = false,
) -> Bytes {
  let z = mp_be(0)
  let one = mp_be(1)
  let two = mp_be(2)
  let three = mp_be(3)
  let choices = if split == 0 {
    [
      mp_box(b"stco", [z, one, mp_be(24)]),
      mp_box(b"stsc", [z, one, one, three, one]),
    ]
  } else {
    [
      mp_box(b"co64", [z, two, z, mp_be(24), z, mp_be(split)]),
      mp_box(b"stsc", [z, two, one, one, one, two, two, one]),
    ]
  }
  let sizes = if resize {
    mp_box(b"stsz", [z, z, three, one, three, two])
  } else {
    mp_box(b"stsz", [z, two, three])
  }
  let times = mp_box(b"stts", [
    z,
    three,
    one,
    mp_be(hz),
    one,
    mp_be(hz + shift),
    one,
    mp_be(hz - shift),
  ])
  let esds = mp_box(b"esds", [
    z, b"\x03\x16\x00\x01\x00\x04\x11\x40\x15", z, z, b"\x00\x00\x00", b"\x05\x02",
    config,
  ])
  let entry = mp_box(b"mp4a", [
    z, one, z, z, b"\x00\x02\x00\x10", z, b"\xac\x44\x00\x00", esds,
  ])
  let st = mp_box(b"stbl", [
    mp_box(b"stsd", [z, one, entry]),
    times,
    sizes,
    choices[0],
    choices[1],
    extra,
  ])
  let dref = mp_box(b"dref", [z, one, mp_box(b"url ", [one])])
  let mdia = mp_box(b"mdia", [
    mp_box(b"mdhd", [z, z, z, mp_be(hz), mp_be(3 * hz)]),
    mp_box(b"hdlr", [z, z, b"soun"]),
    mp_box(b"minf", [mp_box(b"dinf", [dref]), st]),
  ])
  let duration = mp_be(if origin == 0 { 3000 } else { 2000 })
  let edit = mp_box(b"elst", [z, one, duration, mp_be(origin), mp_be(65536)])
  let track = mp_box(b"trak", [
    mp_box(b"tkhd", [one, z, z, one, z, duration]),
    mp_box(b"edts", [edit]),
    mdia,
  ])
  let moov = mp_box(b"moov", [
    mp_box(b"mvhd", [z, z, z, mp_be(1000), duration]),
    track,
    if duplicate {
      track
    } else {
      b""
    },
  ])
  mp_join([mp_box(b"ftyp", [b"M4A ", z]), mp_box(b"mdat", [payload]), moov])
}

///|
fn aac_test_pair(a : Bytes, b : Bytes) -> AacVerdict raise Invalid {
  let v = AacVerifier::new(a.length().to_int64(), b.length().to_int64())
  while v.request() is Some(r) {
    let file = if r.side is Reference { a } else { b }
    let at = r.offset.to_int()
    guard at >= 0 && r.length > 0 && at + r.length <= file.length() else {
      raise Input("read beyond file")
    }
    v.feed(r.side, r.offset, file[at:at + r.length].to_owned())
  }
  v.finish()
}

///|
test "AAC: co64, regrouped chunks, gap bytes and equivalent clocks" {
  let a = aac_fixture()
  let b = aac_fixture(hz=2000, split=28, payload=b"AA--BBCC")
  assert_true(aac_test_pair(a, b) is Equal(3))
  assert_true(aac_test_pair(b, a) is Equal(3))
  assert_true(
    aac_test_pair(aac_fixture(origin=1000), aac_fixture(hz=2000, origin=2000))
    is Equal(3),
  )
}

///|
test "AAC: a single byte in a later packet, reorder, size or timing only" {
  let a = aac_fixture()
  assert_true(
    aac_test_pair(a, aac_fixture(payload=b"AABBCX"))
    is Different("payload", Some(3), Some({ n: 2N, d: 1N, })),
  )
  assert_true(
    aac_test_pair(a, aac_fixture(payload=b"AACCBB"))
    is Different("payload", Some(2), _),
  )
  assert_true(
    aac_test_pair(a, aac_fixture(split=27, payload=b"AA-BXCC"))
    is Different("payload", Some(2), _),
  )
  assert_true(
    aac_test_pair(a, aac_fixture(shift=1)) is Different("duration", Some(2), _),
  )
  assert_true(
    aac_test_pair(a, aac_fixture(resize=true)) is Different("size", Some(1), _),
  )
  assert_true(
    aac_test_pair(a, aac_fixture(config=b"\x12\x10"))
    is Different("configuration", _, _),
  )
  assert_true(
    aac_test_pair(aac_fixture(origin=1), aac_fixture(origin=2))
    is Different("presentation", _, _),
  )
}

///|
test "AAC: reject overlap, truncation, encryption, duplicate tracks and malformed timing" {
  let a = aac_fixture()
  for
    bad in [
      aac_fixture(split=25),
      aac_fixture(split=27),
      aac_fixture(payload=b"XX"),
      aac_fixture(shift=1000),
      aac_fixture(duplicate=true),
      aac_fixture(config=b"\x12"),
      aac_fixture(config=b"\x12\x00"),
      aac_fixture(config=b"\x17\x88"),
      aac_fixture(extra=mp_box(b"senc", [])),
      aac_fixture(extra=mp_box(b"ctts", [])),
    ] {
    assert_true(aac_test_pair(bad, bad) is Unverifiable(_))
    assert_true(aac_test_pair(a, bad) is Unverifiable(_))
  }
}

///|
test "AAC: invalid reads and cancellation never authorize a match" {
  for i in 0..<4 {
    let v = AacVerifier::new(24L, 24L)
    assert_true(v.finish() is Unverifiable(_))
    match i {
      0 => v.feed(Target, 0L, b"\x00\x00\x00\x10ftyp")
      1 => v.feed(Reference, 0L, b"")
      2 => v.feed(Reference, 1L, b"\x00\x00\x00\x10ftyp")
      _ => v.cancel()
    }
    assert_true(v.request() is None)
    v.feed(Reference, 0L, b"\x00\x00\x00\x10ftyp")
    assert_true(v.finish() is Unverifiable(_))
  }
}
