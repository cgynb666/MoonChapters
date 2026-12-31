///|
/// One row of the proposed timeline. Original ticks and 100 ns units are
/// integers, not wall-clock strings. retained_sample is a one-based QT index.
pub struct NeroBoundary {
  nero_tick : BigInt
  chapter_tick : BigInt
  duration_ticks : BigInt
  retained_sample : Int32?
  observed_ticks : BigInt?
}

///|
/// A conditional reconstruction, not a statement about the meaning of titles.
struct NeroRecovery {
  plan : ChapterRebuild
  rows : Array[NeroBoundary]
  packets : Int32
}

///|
/// For a nonnegative QT tick x and a round-half-up Nero tick t,
/// (2t - 1) * Hz <= 2x * 10^7 < (2t + 1) * Hz.
/// The upper edge is open. Accept exactly one nonnegative integer solution.
fn nero_inverse(t : BigInt, hz : BigInt) -> BigInt raise Invalid {
  guard hz > 0N && hz <= 4294967295N && t >= 0N && t <= 9223372036854775807N else {
    raise Input("Nero 刻度或章节时钟无效")
  }
  let first = if t == 0N {
    0N
  } else {
    ((2N * t - 1N) * hz + 19999999N) / 20000000N
  }
  let last = ((2N * t + 1N) * hz - 1N) / 20000000N
  guard first <= last else {
    raise Input("Nero 起点不能还原到原章节时钟")
  }
  guard first == last else {
    raise Input("Nero 起点对应多个原始刻度，无法唯一还原")
  }
  first
}

///|
/// Model only the observed overlong-sample loss. Preserve survivor order;
/// never promote an arbitrary longer table. A gap can collapse to one tick
/// when the next DTS no longer fits. A lone shifted sample can have one
/// extra tick in mdhd/stts, checked against its displayed duration below.
fn nero_timeline(
  nero : Array[(BigInt, String)],
  qt : Array[Entry],
  hz : BigInt,
  playback : Time,
  shown : BigInt,
) -> (Array[Entry], Array[NeroBoundary]) raise Invalid {
  guard !qt.is_empty() &&
    nero.length() > qt.length() &&
    nero.length() < 255 &&
    nero[0].0 == 0N else {
    raise Input(
      "需要从零开始、比现存 QuickTime 轨更完整且未达到 255 章上限的 Nero 表",
    )
  }
  let ticks = []
  let names : Map[String, Bool] = Map([])
  for (tick, title) in nero {
    // Some muxers cut a 255-byte title to the preceding UTF-8 boundary.
    guard @utf8.encode(title).length() < 252 && !names.contains(title) else {
      raise Input(
        "章节标题重复或接近截断上限，不能安全推断",
      )
    }
    names[title] = true
    ticks.push(nero_inverse(tick, hz))
  }
  ticks.push(rebuild_ticks(playback, hz))
  let entries : Array[Entry] = []
  let rows : Array[NeroBoundary] = []
  let kept : Array[Int32] = []
  let unit = ratio(1N, hz)
  for i, (nero_tick, title) in nero {
    let start = ticks[i]
    let stop = ticks[i + 1]
    let step = stop - start
    guard step > 0N && step != 2147483647N else {
      raise Input(
        "Nero 起点未递增、越过片尾或恰在不确定的时长边界",
      )
    }
    let retained_sample = if step < 2147483647N {
      kept.push(i)
      Some(kept.length())
    } else {
      None
    }
    entries.push({
      title,
      line: i + 1,
      start: ratio(start, hz),
      end: Some(ratio(stop, hz)),
      scale: Some(unit),
    })
    rows.push({
      nero_tick,
      chapter_tick: start,
      duration_ticks: step,
      retained_sample,
      observed_ticks: None,
    })
  }
  guard kept.length() == qt.length() else {
    raise Input("现存 QuickTime 章数与预期的长章缺失模式不符")
  }
  let mut cursor = 0N
  for j, i in kept {
    let q = qt[j]
    guard q.title == entries[i].title &&
      q.end is Some(end) &&
      rebuild_ticks(q.start, hz) == cursor else {
      raise Input(
        "现存 QuickTime 第 \{j+1} 章与 Nero 标题或顺序不符",
      )
    }
    let next = rebuild_ticks(end, hz)
    let step = next - cursor
    let expected = rows[i].duration_ticks
    let gap = j + 1 < kept.length() && kept[j + 1] != j + 1
    let normal = if gap { 1N } else { expected }
    let shifted = i > 0 &&
      kept.length() == 1 &&
      step == expected + 1N &&
      shown == expected
    guard step == normal || shifted else {
      raise Input(
        "现存 QuickTime 第 \{j+1} 章时长不符合长章缺失模式",
      )
    }
    rows[i] = { ..rows[i], observed_ticks: Some(step), }
    cursor = next
  }
  guard cursor < ticks[nero.length()] &&
    (
      cursor == shown ||
      (
        kept.length() == 1 &&
        kept[0] > 0 &&
        cursor == shown + 1N &&
        shown == rows[kept[0]].duration_ticks
      )
    ) else {
    raise Input("章节轨的显示时长与损坏模式不符")
  }
  (entries, rows)
}

///|
/// Use only the current file. The movie and old QT chapter clocks must agree.
/// The edited duration of the AAC track supplies the otherwise missing end.
/// No fallback to this path if an external reference fails validation.
pub fn ChapterRebuildReader::recover_nero(
  self : ChapterRebuildReader,
) -> NeroRecovery raise Invalid {
  let p = self.probe
  guard p.phase is Complete(mp, qt) && self.raw is Some(raw) else {
    raise Input("文件读取未完成，不能找回章节")
  }
  guard mp.nero is Some(nero) && !qt.is_empty() && nero.length() > qt.length() else {
    raise Input(
      "文件中没有比 QuickTime 轨更完整的 Nero 表，请使用可信原件或文字目录",
    )
  }
  guard self.canonical_titles && mp.playback is Some(duration) else {
    raise Input("标题含首尾空白或播放末尾无法确认")
  }
  let movie = mp_boxes(raw[:])
  let (scale, total) = mp_clock(movie.need("mvhd"))
  let hz = BigInt::from_int64(scale)
  guard mp.unit.d == hz &&
    rebuild_ticks(duration, hz) == BigInt::from_int64(total) else {
    raise Input("影片时钟、章节时钟或播放时长不一致")
  }
  let audio = aac_index(raw, p.media)
  let mut shown = 0N
  for item in movie.items {
    if item.0 == "trak" {
      let t = mp_track(item.1)
      if t.kind == "text" {
        shown = BigInt::from_int64(t.shown)
      }
    }
  }
  let (entries, rows) = nero_timeline(nero, qt, hz, duration, shown)
  let data = build_chapter_tables(entries, duration, mp.unit, true)
  let chpl = mp_boxes(movie.need("udta"), udta=true).need("chpl")
  let box_at = chpl.start_offset() - raw[:].start_offset() - 8
  guard data.nero is Some(encoded) &&
    chpl.equal_to_bytes(encoded) &&
    box_at >= 0 &&
    mp_num(raw[:], box_at, 4) == chpl.length().to_int64() + 8L &&
    mp_tag(raw[:], box_at + 4) == "chpl" else {
    raise Input("重建无法逐字节保留原始 Nero 盒，已停止")
  }
  { plan: self.assemble(data), rows, packets: audio.count, }
}

///|
/// Apply these edits only after confirmation. Check untouched byte ranges,
/// then call verify() with a fresh audit and an AAC verdict on input vs copy.
pub fn NeroRecovery::rebuild(self : NeroRecovery) -> ChapterRebuild {
  self.plan
}

///|
pub fn NeroRecovery::boundaries(self : NeroRecovery) -> Array[NeroBoundary] {
  self.rows.copy()
}

///|
pub fn NeroRecovery::preview_json(self : NeroRecovery) -> Json {
  let evidence : Array[Json] = self.rows.map(fn(row) {
    {
      "nero_100ns": row.nero_tick.to_string(),
      "chapter_tick": row.chapter_tick.to_string(),
      "duration_ticks": row.duration_ticks.to_string(),
      "retained_sample": match row.retained_sample {
        Some(n) => @json.ToJson::to_json(n)
        None => Json::null()
      },
      "observed_ticks": match row.observed_ticks {
        Some(n) => Json::string(n.to_string())
        None => Json::null()
      },
    }
  })
  {
    "model": "nero-long-chapter-v1",
    "planned": self.plan.preview_json(),
    "boundaries": evidence,
    "expected_packets": self.packets,
  }
}

///|
pub fn NeroRecovery::verify(
  self : NeroRecovery,
  actual : Mp4Audit,
  verdict : AacVerdict,
) -> Unit raise Invalid {
  guard verdict is Equal(n) && n == self.packets else {
    raise Input("副本 AAC 逐包校验未通过")
  }
  self.plan.verify(actual)
}
