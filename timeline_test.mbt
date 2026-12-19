///|
fn two_files() -> Array[@moonchapters.Track] raise @moonchapters.Invalid {
  @moonchapters.parse_cue(
    "FILE A.wav WAVE\nTRACK 01 AUDIO\nTITLE A\nINDEX 01 00:00:00\nFILE B.wav WAVE\nTRACK 02 AUDIO\nTITLE B\nINDEX 01 00:00:00",
  )
}

///|
test "unknown prefix and unknown final duration stay distinct" {
  let tracks = two_files()
  let prefix = @moonchapters.cue_timeline(tracks, [None, Some(149N)])
  assert_true(prefix[0].start_frame == Some(0N) && prefix[0].end_frame is None)
  assert_true(prefix[1].start_frame is None && prefix[1].end_frame is None)
  let tail = @moonchapters.cue_timeline(tracks, [Some(76N)])
  assert_true(
    tail[0].end_frame == Some(76N) &&
    tail[1].start_frame == Some(76N) &&
    tail[1].end_frame is None,
  )
  for
    lengths in [
      [],
      [Some(76N)],
      [None, Some(149N)],
      [Some(0N), Some(5N)],
      [Some(1N), Some(2N), Some(3N)],
    ] {
    let rejected = try {
      ignore(@moonchapters.cue_chapters(tracks, lengths))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
test "preserve CD ticks even on whole-second endpoints" {
  let rows = @moonchapters.cue_chapters(two_files(), [Some(76N), Some(149N)])
  let ff = @moonchapters.render_ffmeta(rows)
  assert_true(ff.contains("TIMEBASE=1/75\nSTART=76\nEND=225"))
}

///|
test "pre-gap stays in preceding chapter, including at FILE boundaries" {
  let tracks = @moonchapters.parse_cue(
    "FILE A.wav WAVE\nTRACK 01 AUDIO\nTITLE A\nINDEX 01 00:00:00\nTRACK 02 AUDIO\nTITLE B\nINDEX 00 00:00:04\nINDEX 01 00:00:06\nFILE B.wav WAVE\nTRACK 03 AUDIO\nTITLE C\nINDEX 00 00:00:00\nINDEX 01 00:00:03",
  )
  let times = @moonchapters.cue_timeline(tracks, [Some(10N), Some(15N)])
  assert_true(
    times[0].end_frame == Some(6N) &&
    times[1].end_frame == Some(13N) &&
    times[2].end_frame == Some(25N),
  )
}
