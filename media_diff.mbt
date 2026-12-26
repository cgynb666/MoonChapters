///|
/// The sign of every delta is processed minus original, in exact seconds.
pub struct MediaPair {
  before : Int32
  after : Int32
  group : Int32?
  title_differs : Bool
  delta : Time
  timing : Mp4Timing
  end_delta : Time?
  end_timing : Mp4Timing?
}

///|
pub(all) enum ChapterTable {
  TextTrack
  ChapterList
}

///|
/// Indices are one-based within the named table. Candidates are not verdicts.
pub struct TableDiff {
  before : ChapterTable
  after : ChapterTable
  pairs : Array[MediaPair]
  unmatched_before : Array[Int32]
  unmatched_after : Array[Int32]
  pairing_error : String?
}

///|
/// Keep each file's evidence alongside the comparisons. There is no preferred
/// source when embedded records disagree.
pub struct MediaDiff {
  original : Mp4Audit
  processed : Mp4Audit
  tables : Array[TableDiff]
  playback_delta : Time?
  sources_changed : Bool
  changed : Bool
  needs_review : Bool
}

///|
fn media_delta(x : Time, y : Time) -> Time {
  ratio(y.n * x.d - x.n * y.d, x.d * y.d)
}

///|
/// Equal clocks have no cross-clock rounding allowance. Otherwise show
/// differences up to half the coarser tick separately, never discard them.
fn media_timing(d : Time, x : Entry, y : Entry) -> Mp4Timing {
  if d.n == 0N {
    return Exact
  }
  guard x.scale is Some(u) && y.scale is Some(v) else { return Shifted }
  if u.n * v.d == v.n * u.d {
    return Shifted
  }
  let tick = if u.before(v) { v } else { u }
  if d.n.abs() * 2N * tick.d <= tick.n * d.d {
    WithinPrecision
  } else {
    Shifted
  }
}

///|
fn media_ordered(entries : Array[Entry]) -> Bool {
  for i, e in entries {
    if mp_zero(e) || (i > 0 && !entries[i - 1].start.before(e.start)) {
      return false
    }
  }
  true
}

///|
fn compare_table(
  before : ChapterTable,
  after : ChapterTable,
  a : Array[Entry],
  b : Array[Entry],
) -> TableDiff {
  let pairs = []
  let left = []
  let right = []
  let seen_a = Array::make(a.length(), false)
  let seen_b = Array::make(b.length(), false)
  let indices : Array[(Int32, Int32, Int32?)] = if a.length() == b.length() &&
    a.iter().zip(b.iter()).all(fn(row) { row.0.title == row.1.title }) {
    // A full-length monotone pairing is unique, even with repeated titles.
    Array::makei(a.length(), fn(i) { (i, i, None) })
  } else {
    paired_indices(a, b, media_ordered(a) && media_ordered(b), fn(x, y) {
      media_timing(media_delta(x.start, y.start), x, y)
    }) catch {
      Input(msg) =>
        return {
          before,
          after,
          pairs: [],
          unmatched_before: [],
          unmatched_after: [],
          pairing_error: Some(msg),
        }
    }
  }
  for (i, j, group) in indices {
    let x = a[i]
    let y = b[j]
    let delta = media_delta(x.start, y.start)
    let end_delta = match (x.end, y.end) {
      (Some(s), Some(t)) => Some(media_delta(s, t))
      _ => None
    }
    seen_a[i] = true
    seen_b[j] = true
    pairs.push({
      before: i + 1,
      after: j + 1,
      group,
      title_differs: x.title != y.title,
      delta,
      timing: media_timing(delta, x, y),
      end_delta,
      end_timing: end_delta.map(fn(d) { media_timing(d, x, y) }),
    })
  }
  for i, v in seen_a {
    if !v {
      left.push(i + 1)
    }
  }
  for j, v in seen_b {
    if !v {
      right.push(j + 1)
    }
  }
  {
    before,
    after,
    pairs,
    unmatched_before: left,
    unmatched_after: right,
    pairing_error: None,
  }
}

///|
fn Mp4Audit::uncertain(self : Mp4Audit) -> Bool {
  self.source is Conflicting ||
  self.source is NoChapters ||
  self.source is NeroOnly ||
  self.playback is None ||
  !self.zero_qt.is_empty() ||
  !self.nonincreasing_nero.is_empty() ||
  self.pairing_error is Some(_)
}

///|
/// Compare like sources independently. Cross formats only if no common
/// table exists. Never convert through a whole-second table of contents.
pub fn compare_media(original : Mp4Audit, processed : Mp4Audit) -> MediaDiff {
  let a = original.quicktime
  let b = processed.quicktime
  let c = original.nero.unwrap_or([])
  let d = processed.nero.unwrap_or([])
  let tables = []
  if !a.is_empty() && !b.is_empty() {
    tables.push(compare_table(TextTrack, TextTrack, a, b))
  }
  if !c.is_empty() && !d.is_empty() {
    tables.push(compare_table(ChapterList, ChapterList, c, d))
  }
  if tables.is_empty() {
    if !a.is_empty() && !d.is_empty() {
      tables.push(compare_table(TextTrack, ChapterList, a, d))
    }
    if !c.is_empty() && !b.is_empty() {
      tables.push(compare_table(ChapterList, TextTrack, c, b))
    }
  }
  let playback_delta = match (original.playback, processed.playback) {
    (Some(x), Some(y)) => Some(media_delta(x, y))
    _ => None
  }
  let sources_changed = a.is_empty() != b.is_empty() ||
    (original.nero is None) != (processed.nero is None) ||
    c.is_empty() != d.is_empty()
  let mut changed = sources_changed || (playback_delta is Some(t) && t.n != 0N)
  let mut needs_review = original.uncertain() ||
    processed.uncertain() ||
    tables.is_empty() ||
    sources_changed
  for t in tables {
    if t.pairing_error is Some(_) {
      // compare_table pairs identical title sequences directly. Reaching
      // the alignment limit means the count or ordered titles differ,
      // even though we cannot identify individual edits.
      changed = true
      needs_review = true
    }
    if !t.unmatched_before.is_empty() || !t.unmatched_after.is_empty() {
      changed = true
    }
    for p in t.pairs {
      if p.group is Some(_) {
        needs_review = true
        changed = true
      } else if p.title_differs ||
        p.timing is Shifted ||
        p.end_timing is Some(Shifted) {
        changed = true
      }
    }
  }
  {
    original,
    processed,
    tables,
    playback_delta,
    sources_changed,
    changed,
    needs_review,
  }
}
