///|
fn media_stamp(t : Time?) -> Json {
  match t {
    Some(v) => "\{v.n}/\{v.d}"
    None => Json::null()
  }
}

///|
fn audit_entries(entries : Array[Entry]) -> Array[Json] {
  entries.map(fn(e) {
    {
      "chapter": e.line,
      "title": e.title,
      "start": media_stamp(Some(e.start)),
      "end": media_stamp(e.end),
      "scale": media_stamp(e.scale),
    }
  })
}

///|
pub fn Mp4Audit::to_json(a : Mp4Audit) -> Json {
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
      "delta_s": media_stamp(Some(p.delta)),
      "timing": timing,
      "title_differs": p.title_differs,
      "group": @json.ToJson::to_json(p.group),
    }
  })
  let tracks : Array[Json] = a.track_times.map(fn(t) {
    {
      "id": t.id.to_double(),
      "kind": t.kind,
      "duration": media_stamp(t.duration),
    }
  })
  {
    "track_times": tracks,
    "source": source,
    "playback": media_stamp(a.playback),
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

///|
fn table_key(source : ChapterTable) -> String {
  match source {
    TextTrack => "quicktime"
    ChapterList => "nero"
  }
}

///|
fn timing_json(t : Mp4Timing?) -> Json {
  match t {
    Some(Exact) => "exact"
    Some(Shifted) => "shifted"
    Some(WithinPrecision) => "within-precision"
    None => Json::null()
  }
}

///|
/// Self-contained evidence. No file path or host name is recorded.
pub fn MediaDiff::to_json(self : MediaDiff) -> Json {
  let tables : Array[Json] = self.tables.map(fn(t) {
    let pairs : Array[Json] = t.pairs.map(fn(p) {
      let group : Json = match p.group {
        Some(id) => @json.ToJson::to_json(id)
        None => Json::null()
      }
      {
        "before": p.before,
        "after": p.after,
        "group": group,
        "title_differs": p.title_differs,
        "delta_s": media_stamp(Some(p.delta)),
        "timing": timing_json(Some(p.timing)),
        "end_delta_s": media_stamp(p.end_delta),
        "end_timing": timing_json(p.end_timing),
      }
    })
    let error : Json = match t.pairing_error {
      Some(message) => @json.ToJson::to_json(message)
      None => Json::null()
    }
    {
      "before": table_key(t.before),
      "after": table_key(t.after),
      "pairs": pairs,
      "unmatched_before": t.unmatched_before,
      "unmatched_after": t.unmatched_after,
      "pairing_error": error,
    }
  })
  {
    "original": self.original.to_json(),
    "processed": self.processed.to_json(),
    "tables": tables,
    "playback_delta_s": media_stamp(self.playback_delta),
    "sources_changed": self.sources_changed,
    "changed": self.changed,
    "needs_review": self.needs_review,
  }
}
