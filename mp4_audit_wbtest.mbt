///|
fn test_audit(
  toc : String,
  rows : Array[(BigInt, String)]?,
) -> Mp4Audit raise Invalid {
  let plan : MpPlan = {
    playback: None,
    track_times: [],
    nero: rows,
    unit: ratio(1N, 1000N),
    samples: [],
  }
  plan.audit(parse_toc(toc))
}

///|
test "a deletion does not shift the remaining anchors, and multiple differences survive" {
  let report = test_audit(
    "00:00 A\n00:08 B\n00:16 C\n00:24 D\n00:32 E",
    Some([
      (0N, "Intro"),
      (80000000N, "B"),
      (270000000N, "D"),
      (320000000N, "End"),
    ]),
  )
  assert_true(report.source is Conflicting)
  assert_true(report.unpaired_qt == [3] && report.unpaired_nero.is_empty())
  assert_true(report.pairs.length() == 4)
  let p = report.pairs[2]
  assert_true(
    p.quicktime == 4 && p.nero == 3 && p.delta.n == 3N && p.delta.d == 1N,
  )
  assert_true(p.timing is Shifted && p.group is None)
  assert_true(report.pairs[0].title_differs && report.pairs[3].title_differs)
}

///|
test "Nero minus QuickTime retains the exact signed residual and source scales" {
  let plan : MpPlan = {
    playback: None,
    track_times: [],
    nero: Some([(10133333N, "A")]),
    unit: ratio(1N, 75N),
    samples: [],
  }
  let a : Entry = {
    line: 1,
    title: "A",
    start: ratio(76N, 75N),
    end: Some(ratio(2N, 1N)),
    scale: Some(plan.unit),
  }
  let report = plan.audit([a])
  guard report.nero is Some(rows) else { fail("missing chpl") }
  assert_true(
    rows[0].end is None && rows[0].scale is Some(t) && t.d == 10000000N,
  )
  let p = report.pairs[0]
  assert_true(
    p.timing is WithinPrecision && p.delta.n == -1N && p.delta.d == 30000000N,
  )
  assert_true(report.source is QuickTime)
  for ticks in [9995000N, 10005000N, 10005001N] {
    let result = test_audit("00:01 A", Some([(ticks, "A")]))
    if ticks == 10005001N {
      assert_true(
        result.source is Conflicting && result.pairs[0].timing is Shifted,
      )
    } else {
      assert_true(
        result.source is QuickTime && result.pairs[0].timing is WithinPrecision,
      )
    }
  }
}

///|
test "half-tick tolerance cannot make repeated Nero starts safe for strict import" {
  let unit = ratio(1N, 1000N)
  let a : Entry = {
    title: "A",
    line: 1,
    scale: Some(unit),
    start: ratio(0N, 1N),
    end: Some(unit),
  }
  let entries = [
    a,
    { ..a, title: "B", line: 2, start: unit, end: Some(ratio(1N, 1N)), },
  ]
  for second in [5000N, 5001N] {
    let plan : MpPlan = {
      playback: None,
      track_times: [],
      nero: Some([(5000N, "A"), (second, "B")]),
      unit,
      samples: [],
    }
    let report = plan.audit(entries)
    assert_true(report.pairs.length() == 2)
    for p in report.pairs {
      assert_true(p.timing is WithinPrecision)
    }
    let info = plan.finish(entries)
    if second == 5000N {
      assert_true(report.nonincreasing_nero == [2])
      assert_true(
        info.source is Conflicting &&
        info.chapters.is_empty() &&
        info.tail_delta is None,
      )
    } else {
      assert_true(report.nonincreasing_nero.is_empty())
      assert_true(info.source is QuickTime && info.chapters.length() == 2)
    }
  }
}

///|
test "a Nero title cut inside a UTF-8 character is never guessed" {
  // One ASCII byte and 85 three-byte characters need 256 bytes.
  let title = @utf8.encode("A" + "课".repeat(85))
  let data = mp_join([
    mp_be(0),
    b"\x01",
    mp_be(0),
    mp_be(0),
    b"\xff",
    title[:255].to_owned(),
  ])
  let rejected = try {
    ignore(mp_nero(data[:]))
    false
  } catch {
    Input(msg) => msg.contains("UTF-8")
  }
  assert_true(rejected)
}

///|
test "absence, an empty box and a broken sequence are distinct" {
  let absent = test_audit("00:00 A", None)
  let empty = test_audit("00:00 A", Some([]))
  assert_true(
    absent.nero is None &&
    absent.pairs.is_empty() &&
    absent.unpaired_qt.is_empty(),
  )
  assert_true(empty.source is Conflicting && empty.unpaired_qt == [1])
  let bad = test_audit(
    "00:00 A\n00:01 B\n00:02 C",
    Some([(0N, "A"), (0N, "B"), (10000000N, "C")]),
  )
  assert_true(bad.source is Conflicting && bad.nonincreasing_nero == [2])
  assert_true(bad.pairs[2].delta.n == -1N)
}

///|
test "repeated titles keep all alternatives and excessive ambiguity stays unpaired" {
  let r = test_audit("00:01 A\n00:03 A", Some([(20000000N, "A")]))
  assert_true(r.pairs.length() == 2 && r.unpaired_qt.is_empty())
  for p in r.pairs {
    assert_true(p.group == Some(1))
  }
  let plan : MpPlan = {
    playback: None,
    track_times: [],
    nero: Some(Array::make(200, (0N, "A"))),
    unit: ratio(1N, 75N),
    samples: [],
  }
  let a = parse_toc("00:00 A")[0]
  let many = plan.audit(Array::make(400, a))
  assert_true(many.pairing_error is Some(_) && many.pairs.is_empty())
  assert_true(many.quicktime.length() == 400 && many.unpaired_qt.is_empty())
}

///|
test "zero-duration observations cannot bypass strict import, and bad offsets stay fatal" {
  for pos in [24L, 0L] {
    let movie = mp_test_moov(pos, 0, first=0)
    let size = 88L + movie.length().to_int64()
    for p in [Mp4Probe::new(size), Mp4Probe::new_audit(size)] {
      p.feed(0L, b"\x00\x00\x00\x10ftyp")
      p.feed(16L, b"\x00\x00\x00\x40mdat")
      p.feed(80L, mp_join([mp_be(movie.length() + 8), b"moov"]))
      let read = try {
        p.feed(88L, movie)
        true
      } catch {
        Input(_) => false
      }
      if pos == 24L && p.auditing {
        assert_true(read)
        p.feed(pos, b"\x00\x01A")
        p.feed(pos + 50L, b"\x00\x02BC")
        let audit = p.audit()
        assert_true(audit.zero_qt == [1] && audit.quicktime[1].title == "BC")
        audit.quicktime.clear()
        assert_true(p.audit().quicktime.length() == 2)
      } else {
        assert_false(read)
        assert_true(p.request() is None)
        let leaked = try {
          ignore(p.audit())
          true
        } catch {
          Input(_) => false
        }
        assert_false(leaked)
      }
      let trusted = try {
        ignore(p.finish())
        true
      } catch {
        Input(_) => false
      }
      assert_false(trusted)
    }
  }
}
