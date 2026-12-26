///|
/// Relationship between two recorded start times, independent of TOC rounding.
pub(all) enum Mp4Timing {
  Exact
  WithinPrecision
  Shifted
}

///|
/// One-based source indices. delta is Nero minus QuickTime, in seconds.
/// A non-empty group identifies alternatives at one rank, not confirmed pairs.
pub struct Mp4Pair {
  quicktime : Int32
  nero : Int32
  delta : Time
  timing : Mp4Timing
  title_differs : Bool
  group : Int32?
}

///|
/// Observations only. Never use this as a replacement for strict finish().
/// source describes disagreement independently of structural diagnostics.
/// None means no chpl box, Some([]) means an explicitly empty one.
pub struct Mp4Audit {
  source : Mp4Source
  quicktime : Array[Entry]
  nero : Array[Entry]?
  pairs : Array[Mp4Pair]
  unpaired_qt : Array[Int32]
  unpaired_nero : Array[Int32]
  zero_qt : Array[Int32]
  nonincreasing_nero : Array[Int32]
  pairing_error : String?
  track_times : Array[Mp4TrackTime]
  playback : Time?
}

///|
fn mp_zero(x : Entry) -> Bool {
  x.end is Some(t) && !x.start.before(t)
}

///|
/// One tick of chpl or half a QuickTime tick, whichever is larger.
/// Keep this predicate identical for strict import and audit.
fn mp_close(a : Time, ticks : BigInt, unit : Time) -> Bool {
  let diff = (a.n * 10000000N - ticks * a.d).abs()
  diff <= a.d || diff * 2N * unit.d <= 10000000N * a.d
}

///|
fn mp_pair(a : Entry, b : Entry, unit : Time, group : Int32?) -> Mp4Pair {
  let x = a.start
  let y = b.start
  let delta = ratio(y.n * x.d - x.n * y.d, x.d * y.d)
  let timing = if delta.n == 0N {
    Exact
  } else if mp_close(x, y.n * 10000000N / y.d, unit) {
    WithinPrecision
  } else {
    Shifted
  }
  {
    quicktime: a.line,
    nero: b.line,
    delta,
    timing,
    title_differs: a.title != b.title,
    group,
  }
}

///|
/// Align exact titles first. Within gaps bounded by unique anchors, compare
/// unmatched titles only at corresponding starts. Never zip across a deletion.
fn mp_pairs(
  a : Array[Entry],
  b : Array[Entry],
  unit : Time,
  ordered : Bool,
) -> Array[Mp4Pair] raise Invalid {
  paired_indices(a, b, ordered, fn(x, y) { mp_pair(x, y, unit, None).timing }).map(fn(
      row,
    ) {
      let (i, j, group) = row
      mp_pair(a[i], b[j], unit, group)
    },
  )
}

///|
/// Return zero-based indices. Group IDs label mutually exclusive choices.
fn paired_indices(
  a : Array[Entry],
  b : Array[Entry],
  ordered : Bool,
  timing : (Entry, Entry) -> Mp4Timing,
) -> Array[(Int32, Int32, Int32?)] raise Invalid {
  let ranks = alternatives(a, b)
  let pairs = []
  for k = 0; k <= ranks.length(); k = k + 1 {
    if ordered &&
      (k == 0 || ranks[k - 1].length() == 1) &&
      (k == ranks.length() || ranks[k].length() == 1) {
      let (p, q) = if k == 0 { (-1, -1) } else { ranks[k - 1][0] }
      let (end_a, end_b) = if k == ranks.length() {
        (a.length(), b.length())
      } else {
        ranks[k][0]
      }
      let mut i = p + 1
      let mut j = q + 1
      while i < end_a && j < end_b {
        let x = a[i].start
        let y = b[j].start
        let kind = timing(a[i], b[j])
        // Do not infer a rename from imprecise time alone when several
        // unmatched starts share the same precision window.
        if kind is Exact ||
          (kind is WithinPrecision && end_a == p + 2 && end_b == q + 2) {
          pairs.push((i, j, None))
          i += 1
          j += 1
        } else if x.before(y) {
          i += 1
        } else {
          j += 1
        }
      }
    }
    if k < ranks.length() {
      let rank = ranks[k]
      let group = if rank.length() > 1 { Some(k + 1) } else { None }
      rank.rev_in_place()
      for (i, j) in rank {
        pairs.push((i, j, group))
      }
    }
  }
  pairs
}

///|
fn MpPlan::audit(self : MpPlan, a : Array[Entry]) -> Mp4Audit {
  let source = self.source(a)
  let zero_qt = []
  for x in a {
    if mp_zero(x) {
      zero_qt.push(x.line)
    }
  }
  let b : Array[Entry] = []
  let nonincreasing_nero = []
  let mut pairing_error = None
  let mut pairs = []
  let unpaired_qt = []
  let unpaired_nero = []
  if self.nero is Some(rows) {
    let scale = ratio(1N, 10000000N)
    for j, (tick, title) in rows {
      if j > 0 && tick <= rows[j - 1].0 {
        nonincreasing_nero.push(j + 1)
      }
      b.push({
        line: j + 1,
        title,
        start: ratio(tick, 10000000N),
        scale: Some(scale),
        end: None,
      })
    }
    if !a.is_empty() {
      if source is QuickTime {
        for i, x in a {
          pairs.push(mp_pair(x, b[i], self.unit, None))
        }
      } else {
        pairs = mp_pairs(
          a,
          b,
          self.unit,
          zero_qt.is_empty() && nonincreasing_nero.is_empty(),
        ) catch {
          Input(msg) => {
            pairing_error = Some(msg)
            []
          }
        }
      }
      if pairing_error is None {
        let seen_a = Array::make(a.length(), false)
        let seen_b = Array::make(b.length(), false)
        for p in pairs {
          seen_a[p.quicktime - 1] = true
          seen_b[p.nero - 1] = true
        }
        for i, seen in seen_a {
          if !seen {
            unpaired_qt.push(i + 1)
          }
        }
        for j, seen in seen_b {
          if !seen {
            unpaired_nero.push(j + 1)
          }
        }
      }
    }
  }
  {
    source,
    quicktime: a.copy(),
    nero: if self.nero is Some(_) {
      Some(b)
    } else {
      None
    },
    pairs,
    unpaired_qt,
    unpaired_nero,
    zero_qt,
    nonincreasing_nero,
    pairing_error,
    track_times: self.track_times.copy(),
    playback: self.playback,
  }
}

///|
/// Inspect both local chapter sources after the last requested read.
/// A broken box, unsafe offset or incomplete feed never produces a report.
pub fn Mp4Probe::audit(self : Mp4Probe) -> Mp4Audit raise Invalid {
  guard self.phase is Complete(plan, entries) else {
    raise Input("MP4 读取尚未完成或已失败")
  }
  plan.audit(entries)
}
