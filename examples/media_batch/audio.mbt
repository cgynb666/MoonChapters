///|
/// Standalone consumer. No shelling out and no output media files.
fn verify_audio(left : String, right : String) -> @mc.AacVerdict raise {
  let a = @fs.open(left, mode=ReadOnly)
  defer a.close()
  let b = @fs.open(right, mode=ReadOnly)
  defer b.close()
  let verifier = @mc.AacVerifier::new(a.size(), b.size())
  while verifier.request() is Some(r) {
    let file = if r.side is Reference { a } else { b }
    verifier.feed(r.side, r.offset, read_range(file, r.offset, r.length))
  }
  verifier.finish()
}
