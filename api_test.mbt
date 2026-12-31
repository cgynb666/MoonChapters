///|
test "public API retains chapter precision and the original tick unit" {
  let chapters = @moonchapters.parse_ffmeta(
    ";FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/75\nSTART=76\nEND=150\ntitle=B",
  )
  guard chapters[0].end is Some(stop) && chapters[0].scale is Some(unit) else {
    fail("missing boundaries")
  }
  assert_true(stop.n == 2N && stop.d == 1N && unit.d == 75N)
  let r = @moonchapters.align(
    @moonchapters.parse_toc("00:01 B"),
    chapters,
    false,
  )
  assert_true(
    r.groups[0].kind == "OK" && r.groups[0].candidates[0].delta_s == "1/75",
  )
}

///|
test "plain text discloses both signed candidates" {
  let report = @moonchapters.align(
    @moonchapters.parse_toc("01:00 A\n03:00 A"),
    @moonchapters.parse_toc("02:00 A"),
    false,
  )
  let text = @moonchapters.render_report(report)
  assert_true(
    text.contains("相差 +60 秒") &&
    text.contains("相差 -60 秒") &&
    !text.contains("缺章"),
  )
}

///|
/// Use the exported names and methods only. A host can retain these handles
/// across reads, but a bad range must invalidate every reader independently.
test "external callers can drive all four opaque readers" {
  let probe : @moonchapters.Mp4Probe = @moonchapters.Mp4Probe::new_audit(64L)
  let edit : @moonchapters.Mp4RepairReader = @moonchapters.Mp4RepairReader::new(
    64L,
  )
  let rebuild : @moonchapters.ChapterRebuildReader = @moonchapters.ChapterRebuildReader::for_toc(
    64L,
  )
  let audio : @moonchapters.AacVerifier = @moonchapters.AacVerifier::new(
    64L, 64L,
  )
  let header = b"\x00\x00\x00\x10ftyp"
  probe.feed(0L, header)
  edit.feed(0L, header)
  rebuild.feed(0L, header)
  audio.feed(Reference, 0L, header)
  for request in [probe.request(), edit.request(), rebuild.request()] {
    guard request is Some({ offset: 16L, length: 8, }) else {
      fail("expected second header")
    }
  }
  guard audio.request() is Some({ side: Reference, offset: 16L, length: 8, }) else {
    fail("unexpected audio read")
  }
  audio.feed(Target, 16L, header)
  guard audio.finish() is Unverifiable(_) && audio.request() is None else {
    fail("accepted a read from the wrong file")
  }
  let readers : Array[(Int64, Bytes) -> Unit raise @moonchapters.Invalid] = [
    (at, data) => probe.feed(at, data),
    (at, data) => edit.feed(at, data),
    (at, data) => rebuild.feed(at, data),
  ]
  for feed in readers {
    let refused = try {
      feed(16L, b"short")
      false
    } catch {
      Input(_) => true
    }
    assert_true(refused)
  }
  assert_true(
    probe.request() is None &&
    edit.request() is None &&
    rebuild.request() is None,
  )
}
