///|
/// A pair can occur in a longest alignment exactly when the best prefix,
/// that pair and the best suffix together reach the optimum. The prefix
/// length fixes its rank in every optimum containing it.
fn alternatives(
  a : Array[Entry],
  b : Array[Entry],
) -> Array[Array[(Int32, Int32)]] raise Invalid {
  let n = a.length()
  let m = b.length()
  guard n <= 2000 && m <= 2000 && n * m <= 1000000 else {
    raise Input(
      "核对规模过大，每份上限 2000 章，两边章数乘积上限 100 万",
    )
  }
  let f = Array::makei(n + 1, fn(_) { Array::make(m + 1, 0) })
  for i = 0; i < n; i = i + 1 {
    for j = 0; j < m; j = j + 1 {
      f[i + 1][j + 1] = if a[i].title == b[j].title {
        f[i][j] + 1
      } else {
        Int32::max(f[i][j + 1], f[i + 1][j])
      }
    }
  }
  let size = f[n][m]
  let ranks : Array[Array[(Int32, Int32)]] = Array::makei(size, fn(_) { [] })
  let mut next = Array::make(m + 1, 0)
  let mut count = 0
  for i = n - 1; i >= 0; i = i - 1 {
    let row = Array::make(m + 1, 0)
    for j = m - 1; j >= 0; j = j - 1 {
      if a[i].title == b[j].title {
        row[j] = 1 + next[j + 1]
        if f[i][j] + row[j] == size {
          count += 1
          guard count <= 20000 else {
            raise Input("候选超过 20000 对，请拆分后核对")
          }
          ranks[f[i][j]].push((i, j))
        }
      } else {
        row[j] = Int32::max(row[j + 1], next[j])
      }
    }
    next = row
  }
  ranks
}

///|
#derive(ToJson)
pub struct Candidate {
  title : String
  toc_line : Int32
  ff_line : Int32
  delta_s : String
}

///|
#derive(ToJson)
pub struct Group {
  kind : String
  candidates : Array[Candidate]
}

///|
#derive(ToJson)
pub struct Item {
  line : Int32
  title : String
}

///|
#derive(ToJson)
pub struct Conflict {
  toc : Item
  ff : Item
}

///|
fn Entry::item(self : Entry) -> Item {
  { line: self.line, title: self.title, }
}

///|
/// Consecutive, unambiguous matches with the same exact offset in seconds.
#derive(ToJson)
pub struct ShiftRun {
  first_line : Int32
  last_line : Int32
  count : Int32
  delta_s : String
}

///|
#derive(ToJson)
pub struct Report {
  groups : Array[Group]
  shift_runs : Array[ShiftRun]
  missing : Array[Item]
  extra : Array[Item]
  title_conflicts : Array[Conflict]
  unmatched_toc : Int32
  unmatched_ff : Int32
}

///|
/// Match whole-second TOC entries against a precise chapter timeline.
pub fn align(
  a : Array[Entry],
  b : Array[Entry],
  nearest : Bool,
) -> Report raise Invalid {
  for x in a {
    guard x.start.d == 1N else { raise Input("目录起点需要整秒") }
  }
  let ranks = alternatives(a, b)
  let seen_a = Array::make(a.length(), false)
  let seen_b = Array::make(b.length(), false)
  let groups = []
  let title_conflicts = []
  for pairs in ranks {
    pairs.rev_in_place()
    let candidates = []
    for pair in pairs {
      let (i, j) = pair
      seen_a[i] = true
      seen_b[j] = true
      candidates.push({
        title: a[i].title,
        toc_line: a[i].line,
        ff_line: b[j].line,
        delta_s: b[j].start.delta(a[i].start.n),
      })
    }
    let (i, j) = pairs[0]
    let kind = if pairs.length() > 1 {
      "AMBIGUOUS"
    } else if a[i].start.n == b[j].start.display(nearest) {
      "OK"
    } else {
      "SHIFT"
    }
    groups.push({ kind, candidates, })
  }
  // Treat each end of the input as a fixed boundary. Never infer a
  // rename across an ambiguous match or a gap wider than one on either side.
  let size = ranks.length()
  for gap = 0; gap <= size; gap = gap + 1 {
    if (gap > 0 && ranks[gap - 1].length() != 1) ||
      (gap < size && ranks[gap].length() != 1) {
      continue
    }
    let (p, q) = if gap == 0 { (-1, -1) } else { ranks[gap - 1][0] }
    let (i, j) = if gap == size {
      (a.length(), b.length())
    } else {
      ranks[gap][0]
    }
    if i == p + 2 &&
      j == q + 2 &&
      a[i - 1].start.n == b[j - 1].start.display(nearest) {
      seen_a[i - 1] = true
      seen_b[j - 1] = true
      title_conflicts.push({ toc: a[i - 1].item(), ff: b[j - 1].item(), })
    }
  }
  // Require adjacency on both timelines, even across skipped blank lines.
  let shift_runs : Array[ShiftRun] = []
  let mut pos = 0
  while pos < size {
    if groups[pos].kind != "SHIFT" {
      pos += 1
      continue
    }
    let (i, j) = ranks[pos][0]
    let first = groups[pos].candidates[0]
    let mut stop = pos + 1
    while stop < size &&
          groups[stop].kind == "SHIFT" &&
          ranks[stop][0] == (i + stop - pos, j + stop - pos) &&
          groups[stop].candidates[0].delta_s == first.delta_s {
      stop += 1
    }
    if stop - pos >= 2 {
      shift_runs.push({
        first_line: first.toc_line,
        last_line: groups[stop - 1].candidates[0].toc_line,
        count: stop - pos,
        delta_s: first.delta_s,
      })
    }
    pos = stop
  }
  let missing = []
  let extra = []
  for i, x in a {
    if !seen_a[i] {
      missing.push(x.item())
    }
  }
  for j, y in b {
    if !seen_b[j] {
      extra.push(y.item())
    }
  }
  {
    groups,
    shift_runs,
    missing,
    extra,
    title_conflicts,
    unmatched_toc: a.length() - ranks.length(),
    unmatched_ff: b.length() - ranks.length(),
  }
}

///|
pub fn check_json(toc : String, ff : String, nearest : Bool) -> String {
  try {
    let a = parse_toc(toc)
    let b = parse_ffmeta(ff)
    @json.ToJson::to_json(align(a, b, nearest)).stringify()
  } catch {
    Input(msg) => {
      let failure : Json = { "error": @json.ToJson::to_json(msg) }
      failure.stringify()
    }
  }
}
