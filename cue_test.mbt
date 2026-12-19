///|
test "CUE associates INDEX 00 with its track without moving INDEX 01" {
  let rows = @moonchapters.parse_cue(
    "\uFEFFTITLE \"课程\"\r\nFILE \"音频 A.wav\" WAVE\r\n  TRACK 01 AUDIO\r\n    TITLE 开场\r\n    INDEX 00 00:00:00\r\n    INDEX 01 01:59:74\nFILE B.wav WAVE\nTRACK 02 AUDIO\nTITLE \"章节 2\"\nINDEX 01 00:00:00",
  )
  assert_true(
    rows.length() == 2 && rows[0].file == "音频 A.wav" && rows[0].line == 3,
  )
  assert_true(rows[0].index00 == Some(0N) && rows[0].index01 == 8999N)
  assert_true(
    rows[1].index00 is None && rows[1].index01 == 0N && rows[1].file_index == 1,
  )
}

///|
test "CUE fails closed on ambiguous timing, invalid frames and data tracks" {
  let file = "FILE A.wav WAVE\n"
  let track = "TRACK 01 AUDIO\nTITLE Intro\n"
  let valid = file + track + "INDEX 01 00:00:00\n"
  for
    bad in [
      "",
      track,
      file,
      file + file + track + "INDEX 01 00:00:00",
      valid + file,
      "FILE \"A.wav WAVE\n" + track + "INDEX 01 00:00:00",
      file + "TRACK 01 MODE1/2352\nTITLE data\nINDEX 01 00:00:00",
      file + track + "INDEX 00 00:00:00",
      file + track + "INDEX 01 00:00:75",
      file + track + "INDEX 01 00:60:00",
      file + track + "INDEX 00 00:00:02\nINDEX 01 00:00:01",
      valid + "INDEX 00 00:00:02",
      valid + "INDEX 01 00:00:02",
      valid + "PREGAP 00:01:00",
      valid + "TRACK 02 AUDIO\nTITLE B\nINDEX 01 00:00:00",
      valid + valid,
    ] {
    let rejected = try {
      ignore(@moonchapters.parse_cue(bad))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}
