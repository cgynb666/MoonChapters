///|
/// Call once with (-1, -1, empty), then supply exactly the requested side and
/// range. Copy JS typed arrays because a caller can recycle them between reads.
#export_name("open_aac")
pub fn open_aac(
  reference : Double,
  target : Double,
) -> (Double, Double, Bytes) -> String {
  fn reject() {
    @mc.AacVerdict::Unverifiable("无效的音频核验请求")
    .to_json()
    .stringify()
  }
  guard valid_position(reference) && valid_position(target) else {
    return fn(_, _, _) { reject() }
  }
  let v = @mc.AacVerifier::new(reference.to_int64(), target.to_int64()) catch {
    @mc.Invalid::Input(msg) =>
      return fn(_, _, _) {
        @mc.AacVerdict::Unverifiable(msg).to_json().stringify()
      }
  }
  let mut started = false
  fn(side, offset, data) {
    if !started && side == -1.0 && offset == -1.0 && data.length() == 0 {
      started = true
    } else if started && (side == 0.0 || side == 1.0) && valid_position(offset) {
      guard v.request() is Some(r) && r.length == data.length() else {
        v.cancel()
        return reject()
      }
      let owned : FixedArray[Byte] = FixedArray::make(data.length(), 0)
      owned.blit_from_bytes(0, data, 0, data.length())
      v.feed(
        if side == 0.0 {
          Reference
        } else {
          Target
        },
        offset.to_int64(),
        Bytes::from_array(owned[:]),
      )
    } else {
      v.cancel()
      return reject()
    }
    if v.request() is Some(r) {
      let request : Json = {
        "side": if r.side is Reference {
          0
        } else {
          1
        },
        "offset": r.offset.to_double(),
        "length": r.length,
      }
      request.stringify()
    } else {
      v.finish().to_json().stringify()
    }
  }
}
