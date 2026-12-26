///|
fn sample_media(
  rows : Array[(String, Int32)],
  hz~ : Int32 = 1000,
  nero~ : Bool = true,
) -> Mp4Audit {
  let scale = mp_time(1L, hz.to_int64())
  let duration = hz * 40
  let a : Array[Entry] = []
  let b = []
  for i, (title, start) in rows {
    let end = if i + 1 < rows.length() { rows[i + 1].1 } else { duration }
    a.push({
      title,
      line: i + 1,
      start: mp_time(start.to_int64(), hz.to_int64()),
      end: Some(mp_time(end.to_int64(), hz.to_int64())),
      scale: Some(scale),
    })
    b.push((BigInt::from_int(start) * 10000000N / BigInt::from_int(hz), title))
  }
  let plan : MpPlan = {
    unit: scale,
    nero: if nero {
      Some(b)
    } else {
      None
    },
    playback: Some(ratio(40N, 1N)),
    track_times: [],
    samples: [],
  }
  plan.audit(a)
}

///|
test "two internally consistent sources can both propagate a wrong title" {
  let a = sample_media([("开场", 0), ("例题", 8000)])
  let b = sample_media([("开场", 0), ("习题", 8000)])
  let r = compare_media(a, b)
  assert_true(r.changed && !r.needs_review && r.tables.length() == 2)
  for t in r.tables {
    assert_true(t.pairs[1].title_differs && t.pairs[1].timing is Exact)
  }
  let conflict = { ..a, nero: b.nero, source: Conflicting, }
  let mixed = compare_media(a, conflict)
  assert_true(mixed.needs_review && mixed.changed)
  assert_false(mixed.tables[0].pairs[1].title_differs)
  assert_true(mixed.tables[1].pairs[1].title_differs)
}

///|
test "subsecond movement is signed, and changed boundaries include the previous end" {
  let a = sample_media([("A", 0), ("B", 1101)])
  let b = sample_media([("A", 0), ("B", 1102)])
  let f = compare_media(a, b)
  let r = compare_media(b, a)
  assert_true(f.changed && r.changed)
  for t in f.tables {
    assert_true(
      t.pairs[1].delta.n == 1N &&
      t.pairs[1].delta.d == 1000N &&
      t.pairs[1].timing is Shifted,
    )
  }
  assert_true(r.tables[0].pairs[1].delta.n == -1N)
  assert_true(r.tables[0].pairs[0].end_timing is Some(Shifted))
  assert_true(r.tables[1].pairs[0].end_timing is None)
}

///|
test "different clocks keep signed rounding evidence without whole-second conversion" {
  let a = sample_media([("A", 0), ("B", 76)], hz=75, nero=false)
  let b = sample_media([("A", 0), ("B", 1013)], nero=false)
  for r in [compare_media(a, b), compare_media(b, a)] {
    let p = r.tables[0].pairs[1]
    assert_true(!r.changed && p.delta.d == 3000N && p.timing is WithinPrecision)
  }
}

///|
test "recovery after omission, ambiguity and missing evidence do not become approval" {
  let a = sample_media([("A", 0), ("B", 1000), ("C", 3000)])
  let b = sample_media([("A", 0), ("C", 3000)])
  let t = compare_media(a, b).tables[0]
  assert_true(
    t.unmatched_before == [2] && t.pairs[1].before == 3 && t.pairs[1].after == 2,
  )
  let dup = sample_media([("A", 0), ("C", 1000), ("C", 3000)])
  let r = compare_media(dup, b)
  assert_true(
    r.needs_review &&
    r.tables[0].pairs[1].group == Some(2) &&
    r.tables[0].pairs[2].group == Some(2),
  )
  assert_true(r.to_json().stringify().contains("\"group\":2"))
  let empty = sample_media([], nero=false)
  assert_true(
    compare_media(empty, empty).needs_review &&
    compare_media(empty, b).sources_changed,
  )
  let unknown = { ..a, playback: None, }
  assert_true(
    compare_media(a, unknown).needs_review &&
    compare_media(a, unknown).playback_delta is None,
  )
  let cross = compare_media({ ..a, nero: None, }, {
    ..b,
    quicktime: [],
    source: NeroOnly,
  })
  assert_true(
    cross.sources_changed && cross.needs_review && cross.tables.length() == 1,
  )
  assert_true(
    cross.tables[0].after is ChapterList && cross.tables[0].before is TextTrack,
  )
}

///|
test "report evidence limits even when both files have identical Nero starts" {
  let a = sample_media([("A", 0)])
  let n = { ..a, quicktime: [], source: NeroOnly, }
  let r = compare_media(n, n)
  assert_true(!r.changed && r.needs_review && r.tables.length() == 1)
  assert_true(r.tables[0].pairs[0].end_delta is None)
  let empty = { ..a, nero: Some([]), source: Conflicting, }
  let absent = { ..a, nero: None, }
  assert_true(compare_media(absent, empty).sources_changed)
}

///|
/// Synthetic analogue of ReadMeABook #511. Same chapter count and duration.
test "zero first chapter, 002 lost, 028 duplicated, subsequent chapters still matched" {
  let rows = Array::makei(28, fn(i) {
    let s = (i + 1).to_string()
    (if i < 9 { "00" + s } else { "0" + s }, i * 1000)
  })
  let a = sample_media(rows)
  rows[1] = ("028", 0)
  let r = compare_media(a, sample_media(rows))
  assert_true(r.changed && r.needs_review && r.processed.zero_qt == [1])
  for t in r.tables {
    assert_true(t.unmatched_before == [2] && t.unmatched_after == [2])
    assert_true(
      t.pairs.length() == 27 &&
      t.pairs[1].before == 3 &&
      t.pairs[26].after == 28,
    )
  }
}

///|
test "a candidate limit cannot hide a known chapter count change" {
  let a = sample_media(Array::makei(150, fn(i) { ("A", i * 100) }), nero=false)
  let b = sample_media(Array::makei(300, fn(i) { ("A", i * 100) }), nero=false)
  for r in [compare_media(a, b), compare_media(b, a)] {
    let t = r.tables[0]
    assert_true(t.pairing_error is Some(_) && r.needs_review)
    assert_true(
      t.pairs.is_empty() &&
      t.unmatched_before.is_empty() &&
      t.unmatched_after.is_empty(),
    )
    assert_true(r.changed)
  }
}

///|
test "an over-budget comparison still distinguishes equal counts with different titles" {
  let rows = Array::makei(1001, fn(i) { ("A", i * 30) })
  let a = sample_media(rows, nero=false)
  rows[500] = ("B", 15000)
  let b = sample_media(rows, nero=false)
  let same = compare_media(a, a)
  assert_true(
    !same.changed && !same.needs_review && same.tables[0].pairs.length() == 1001,
  )
  let changed = compare_media(a, b)
  assert_true(
    changed.needs_review && changed.tables[0].pairing_error is Some(_),
  )
  assert_true(changed.changed)
}
