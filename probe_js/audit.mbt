///|
fn audit_entries(entries : Array[@mc.Entry]) -> Array[Json] {
  entries.map(fn(e) {
    {
      "chapter": e.line,
      "title": e.title,
      "start": stamp(Some(e.start)),
      "end": stamp(e.end),
      "scale": stamp(e.scale),
    }
  })
}

///|
fn audit_json(a : @mc.Mp4Audit) -> Json {
  let source = match a.source {
    QuickTime => if a.nero is None { "qt-only" } else { "both" }
    Conflicting => "conflict"
    NeroOnly => "nero-only"
    NoChapters => "none"
  }
  let nero = match a.nero {
    Some(rows) => Json::array(audit_entries(rows))
    None => Json::null()
  }
  let pairs : Array[Json] = a.pairs.map(fn(p) {
    let timing = match p.timing {
      Exact => "exact"
      WithinPrecision => "within-precision"
      Shifted => "shifted"
    }
    {
      "quicktime": p.quicktime,
      "nero": p.nero,
      "delta_s": stamp(Some(p.delta)),
      "timing": timing,
      "title_differs": p.title_differs,
      "group": @json.ToJson::to_json(p.group),
    }
  })
  let tracks : Array[Json] = a.track_times.map(fn(t) {
    { "id": t.id.to_double(), "kind": t.kind, "duration": stamp(t.duration) }
  })
  {
    "track_times": tracks,
    "source": source,
    "playback": stamp(a.playback),
    "quicktime": audit_entries(a.quicktime),
    "nero": nero,
    "pairs": pairs,
    "unpaired_qt": a.unpaired_qt,
    "unpaired_nero": a.unpaired_nero,
    "zero_qt": a.zero_qt,
    "nonincreasing_nero": a.nonincreasing_nero,
    "pairing_error": @json.ToJson::to_json(a.pairing_error),
  }
}
