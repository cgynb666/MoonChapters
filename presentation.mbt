///|
/// Proof for constant-rate, untrimmed video with a single rate-one edit.
/// Composition offsets must give a permutation of all presentation slots.
/// Do not infer duration from the largest PTS alone (gaps or duplicates).
fn MpTrack::presentation_grid(
  self : MpTrack,
  scale : Int64,
  origin : Int64,
  st : MpBoxes,
  ct : BytesView,
) -> Bool raise Invalid {
  let ts = st.need("stts")
  let sz = st.need("stsz")
  guard ts.length() == 16 &&
    mp_num(ts, 0, 8) == 1L &&
    mp_num(ct, 0, 4) == 0L &&
    mp_num(sz, 0, 4) == 0L else {
    return false
  }
  let count = mp_num(ts, 8, 4)
  let step = mp_num(ts, 12, 4)
  let runs = mp_num(ct, 4, 4)
  guard count > 0L &&
    count <= 2000000L &&
    step > 0L &&
    count * step == self.raw &&
    mp_num(sz, 8, 4) == count &&
    sz.length() ==
    (if mp_num(sz, 4, 4) == 0L { 12 + 4 * count.to_int() } else { 12 }) &&
    runs > 0L &&
    runs <= count &&
    ct.length() == 8 + runs.to_int() * 8 &&
    BigInt::from_int64(self.shown) * BigInt::from_int64(self.hz) ==
    BigInt::from_int64(self.raw) * BigInt::from_int64(scale) else {
    return false
  }
  let seen = Array::make(count.to_int(), false)
  let mut decoded = 0L
  for i in 0..<runs.to_int() {
    let n = mp_num(ct, 8 + 8 * i, 4)
    let delta = mp_num(ct, 12 + 8 * i, 4) - origin
    guard n > 0L && decoded + n <= count && delta % step == 0L else {
      return false
    }
    let first = decoded + delta / step
    guard first >= 0L && first + n <= count else { return false }
    for j in first.to_int()..<(first + n).to_int() {
      guard !seen[j] else { return false }
      seen[j] = true
    }
    decoded += n
  }
  decoded == count
}

///|
fn MpTrack::video_grid(
  self : MpTrack,
  scale : Int64,
  origin : Int64,
) -> Bool? raise Invalid {
  guard self.media.optional("minf") is Some(info) else { return None }
  let st = mp_boxes(mp_boxes(info).need("stbl"))
  guard st.optional("ctts") is Some(ct) else { return None }
  Some(self.presentation_grid(scale, origin, st, ct))
}
