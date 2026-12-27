///|
/// Standalone consumer. No shelling out and no output media files.
fn verify_audio(left : String, right : String) -> @mc.AacVerdict raise {
  let a = @fs.open(left, mode=ReadOnly)
  defer a.close()
  let b = @fs.open(right, mode=ReadOnly)
  defer b.close()
  verify_open_audio(a, b)
}

///|
fn verify_open_audio(a : @fs.File, b : @fs.File) -> @mc.AacVerdict raise {
  let am = a.mtime()
  let bm = b.mtime()
  let an = a.size()
  let bn = b.size()
  let verifier = @mc.AacVerifier::new(an, bn)
  while verifier.request() is Some(r) {
    let file = if r.side is Reference { a } else { b }
    verifier.feed(r.side, r.offset, read_range(file, r.offset, r.length))
  }
  let after_a = a.mtime()
  let after_b = b.mtime()
  guard a.size() == an &&
    b.size() == bn &&
    am.sec() == after_a.sec() &&
    am.nsec() == after_a.nsec() &&
    bm.sec() == after_b.sec() &&
    bm.nsec() == after_b.nsec() else {
    return Unverifiable(
      "核验期间音频文件发生变化，请重新选择稳定副本",
    )
  }
  verifier.finish()
}
