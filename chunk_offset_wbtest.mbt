///|
test "one text chunk uses every unsigned stco offset and rejects invalid positions" {
  for at in [0L, 2147483648L, 4294967295L, 4294967296L, 9007199254740991L] {
    let (kind, bytes) = chapter_offsets(at)
    let narrow = at <= 4294967295L
    assert_eq(kind, if narrow { "stco" } else { "co64" })
    assert_eq(mp_num(bytes[:], 0, 4), 0L)
    assert_eq(mp_num(bytes[:], 4, 4), 1L)
    let width = if narrow { 4 } else { 8 }
    assert_eq(bytes.length(), 8 + width)
    assert_eq(mp_num(bytes[:], 8, width), at)
  }
  for invalid in [-1L, 9007199254740992L] {
    let blocked = try {
      ignore(chapter_offsets(invalid))
      false
    } catch {
      Input(_) => true
    }
    assert_true(blocked)
  }
}

///|
test "front movie width agrees with exhaustive choice of the smallest fitting layout" {
  for i in 0..<65 {
    let original = 4294967295L + i.to_int64() - 32L
    for j in 0..<65 {
      let measured = j.to_int64() - 32L
      let delta = front_movie_delta(original, measured)
      let (_, draft) = chapter_offsets(original)
      let valid = []
      for k in -4..<5 {
        let trial = measured + k.to_int64()
        let (_, encoded) = chapter_offsets(original + trial)
        if encoded.length() - draft.length() == k {
          valid.push(trial)
        }
      }
      assert_true(valid.length() > 0 && valid[0] == delta)
    }
  }
}

///|
/// Feed only the headers, moov and two text samples. There is no allocation
/// for the logical multi-GiB mdat. The video chunk follows the old text.
fn sparse_front_rebuild(
  last : Int64,
  many : Bool,
) -> ChapterRebuild raise Invalid {
  let z = mp_be(0)
  let o = mp_be(1)
  let info = mp_box(b"minf", [
    mp_box(b"dinf", [mp_box(b"dref", [z, o, mp_box(b"url ", [o])])]),
    mp_box(b"stbl", [
      mp_box(b"stsd", [z, o, mp_box(b"avc1", [z, o])]),
      mp_box(b"stsc", [z, o, o, o, o]),
      mp_box(b"stsz", [z, mp_be(8), o]),
      mp_box(b"co64", [
        z,
        o,
        (last + 100L).reinterpret_as_uint64().to_be_bytes(),
      ]),
    ]),
  ])
  let movie = mp_test_moov(last - 50L, 0, av_info=info)
  let mdat = 24L + movie.length().to_int64()
  let size = last + 8192L
  let reader = ChapterRebuildReader::for_toc(size)
  reader.feed(0L, b"\x00\x00\x00\x10ftyp")
  reader.feed(16L, mp_join([mp_be(movie.length() + 8), b"moov"]))
  reader.feed(mdat, b"\x00\x00\x00\x01mdat")
  reader.feed(
    mdat,
    mp_join([o, b"mdat", (size - mdat).reinterpret_as_uint64().to_be_bytes()]),
  )
  reader.feed(24L, movie)
  reader.feed(last - 50L, b"\x00\x01A")
  reader.feed(last, b"\x00\x02BC")
  if !many {
    return reader.plan_toc("00:00 A")
  }
  let entries : Array[Entry] = Array::makei(9, i => {
    line: i + 1,
    title: "A",
    scale: None,
    start: mp_time(i.to_int64(), 3L),
    end: Some(mp_time(i.to_int64() + 1L, 3L)),
  })
  reader.assemble(
    build_chapter_tables(entries, mp_time(3L, 1L), mp_time(1L, 75L), false),
  )
}

///|
test "front moov growth and shrinkage relocate text and video at 4 GiB" {
  for many in [false, true] {
    let trial = sparse_front_rebuild(4294966000L, many).edits()[0]
    let narrow_delta = trial.replacement.length().to_int64() -
      trial.remove_bytes
    assert_true(if !many { narrow_delta < 0L } else { narrow_delta > 0L })
    for
      goal in [4294967291L, 4294967294L, 4294967295L, 4294967296L, 4294967299L] {
      let old = goal - narrow_delta
      let plan = sparse_front_rebuild(old, many)
      let changes = plan.edits()
      let diff = changes[0].replacement.length().to_int64() -
        changes[0].remove_bytes
      let extra = if goal > 4294967295L { 4L } else { 0L }
      assert_eq(diff, narrow_delta + extra)
      assert_eq(changes.length(), 4)
      assert_eq(changes[1].remove_bytes, 16L)
      assert_eq(changes[1].replacement.length(), 16)
      assert_eq(changes[2].replacement, Bytes::make(3, 0))
      let payload = changes[3].replacement.length().to_int64() -
        changes[3].remove_bytes
      assert_eq(plan.output_size, plan.size + diff + payload)
      let tracks = mp_boxes(mp_boxes(changes[0].replacement[:]).need("moov"))
      let mut count = 0
      for item in tracks.items {
        if item.0 != "trak" {
          continue
        }
        count += 1
        let md = mp_boxes(mp_boxes(item.1).need("mdia"))
        let st = mp_boxes(mp_boxes(md.need("minf")).need("stbl"))
        if mp_tag(md.need("hdlr"), 8) == "text" {
          let offset = if extra == 0L {
            assert_true(st.optional("co64") is None)
            mp_num(st.need("stco"), 8, 4)
          } else {
            assert_true(st.optional("stco") is None)
            mp_num(st.need("co64"), 8, 8)
          }
          assert_eq(offset, goal + extra)
          assert_eq(offset, old + diff)
        } else {
          assert_true(st.optional("stco") is None)
          assert_eq(mp_num(st.need("co64"), 8, 8), old + 100L + diff + payload)
        }
      }
      assert_eq(count, 2)
    }
  }
}
