///|
/// Compare the integer inverse with enumeration, including rates where
/// nearest-tick bins are empty or contain more than one original tick.
test "Nero 100 ns inverse accepts only singleton preimages" {
  for
    hz in [
      1N, 75N, 44100N, 4410000N, 9999999N, 10000000N, 10000001N, 20000000N, 30000000N,
      50000000N, 100000000N,
    ] {
    for t in 0..<41 {
      let tick = BigInt::from_int(t)
      let candidates = []
      for i in 0..<410 {
        let x = BigInt::from_int(i)
        if (x * 20000000N + hz) / (2N * hz) == tick {
          candidates.push(x)
        }
      }
      let result = Some(nero_inverse(tick, hz)) catch { Input(_) => None }
      if candidates.length() == 1 {
        assert_true(result == Some(candidates[0]))
      } else {
        assert_true(result is None)
      }
    }
  }
}

///|
test "Nero inverse keeps exact long boundaries above the JS integer range" {
  let x = 9007199254740993N
  let t = (x * 20000000N + 4410000N) / 8820000N
  assert_true(nero_inverse(t, 4410000N) == x)
  assert_true(nero_inverse(19650192290N, 4410000N) == 8665734800N)
  for invalid in [-1N, 9223372036854775808N] {
    let rejected = try {
      ignore(nero_inverse(invalid, 4410000N))
      false
    } catch {
      Input(_) => true
    }
    assert_true(rejected)
  }
}

///|
fn nero_survivor(title : String, ticks : BigInt) -> Entry {
  {
    title,
    start: ratio(0N, 1N),
    end: Some(ratio(ticks, 4410000N)),
    scale: Some(ratio(1N, 4410000N)),
    line: 1,
  }
}

///|
test "leading and trailing long chapters can leave only the second sample" {
  let (chapters, rows) = nero_timeline(
    [(0N, "A"), (19650192290N, "B"), (22930109070N, "C")],
    [nero_survivor("B", 1446443301N)],
    4410000N,
    ratio(14880358400N, 4410000N),
    1446443300N,
  )
  assert_true(
    rows[0].retained_sample is None &&
    rows[1].retained_sample == Some(1) &&
    rows[2].retained_sample is None,
  )
  assert_true(rows[1].duration_ticks == 1446443300N)
  assert_true(rows[1].observed_ticks == Some(1446443301N))
  let t = chapters[2].start
  assert_true(t.n == 101121781N && t.d == 44100N)
}

///|
test "a larger table alone cannot justify replacement" {
  let original = [(0N, "A"), (10000000N, "B"), (6010000000N, "C")]
  let retained = nero_survivor("A", 4410000N)
  let end = ratio(1201N, 1N)
  fn rejects(
    table : Array[(BigInt, String)],
    data : Array[Entry],
    length : Time,
    shown : BigInt,
  ) -> Bool {
    try {
      ignore(nero_timeline(table, data, 4410000N, length, shown))
      false
    } catch {
      Input(_) => true
    }
  }
  assert_false(rejects(original, [retained], end, 4410000N))
  for
    bad in [
      [(0N, "A"), (10000000N, "B"), (6010000000N, "B")],
      [(0N, "A"), (10000000N, "B"), (10000000N, "C")],
      [(0N, "A"), (10000000N, "B"), (12010000000N, "C")],
      [(0N, "A"), (10000001N, "B"), (6010000000N, "C")],
      [(0N, "A"), (10000000N, "B"), (20000000N, "C")],
      [(1N, "A"), (10000000N, "B"), (6010000000N, "C")],
      [(0N, "A"), (10000000N, "B"), (12020000000N, "C")],
    ] {
    assert_true(rejects(bad, [retained], end, 4410000N))
  }
  assert_true(rejects(original, [nero_survivor("B", 4410000N)], end, 4410000N))
  assert_true(rejects(original, [nero_survivor("A", 4410001N)], end, 4410000N))
  assert_true(rejects(original, [retained], end, 4409999N))
  assert_true(rejects(original, [], end, 4410000N))
  assert_true(rejects(original, [retained], ratio(10000N, 13N), 4410000N))
}

///|
test "the signed boundary itself is not evidence of a lost sample" {
  let blocked = try {
    ignore(
      nero_timeline(
        [(0N, "A"), (2147483647N, "B")],
        [nero_survivor("B", 4410000N)],
        10000000N,
        ratio(2157483647N, 10000000N),
        10000000N,
      ),
    )
    false
  } catch {
    Input(_) => true
  }
  assert_true(blocked)
}

///|
test "a partial or failed file cannot become a recovery candidate" {
  let reader = ChapterRebuildReader::new(80L)
  for i in 0..<2 {
    if i == 1 {
      reader.feed(0L, b"short") catch {
        Input(_) => ()
      }
    }
    let blocked = try {
      ignore(reader.recover_nero())
      false
    } catch {
      Input(_) => true
    }
    assert_true(blocked)
  }
}
