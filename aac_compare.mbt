///|
pub(all) enum AacSide {
  Reference
  Target
}

///|
pub struct AacRequest {
  side : AacSide
  offset : Int64
  length : Int32
}

///|
pub(all) enum AacDiffKind {
  Configuration
  Presentation
  Volume
  Count
  Duration
  Size
  Payload
}

///|
pub fn AacDiffKind::code(self : AacDiffKind) -> String {
  match self {
    Configuration => "configuration"
    Presentation => "presentation"
    Volume => "volume"
    Count => "count"
    Duration => "duration"
    Size => "size"
    Payload => "payload"
  }
}

///|
/// One-based packet and exact reference presentation time, when available.
/// Different encoded bytes do not imply different works or damaged content.
pub(all) enum AacVerdict {
  Equal(Int32)
  Different(AacDiffKind, Int32?, Time?)
  Unverifiable(String)
}

///|
pub fn AacVerdict::to_json(self : AacVerdict) -> Json {
  match self {
    Equal(n) => { "status": "equal", "packets": n }
    Different(reason, packet, time) =>
      {
        "status": "different",
        "reason": reason.code(),
        "packet": match packet {
          Some(n) => @json.ToJson::to_json(n)
          None => Json::null()
        },
        "time_s": media_stamp(time),
      }
    Unverifiable(reason) => { "status": "unverifiable", "reason": reason }
  }
}

///|
/// Two independent cursors: physical chunk boundaries need not correspond.
priv struct AacCursor {
  index : AacIndex
  mut packet : Int32
  mut chunk : Int32
  mut map_at : Int32
  mut chunk_left : Int32
  mut offset : Int64
  mut time_at : Int32
  mut time_left : Int32
  mut tick : Int64
  mut step : Int64
}

///|
fn AacCursor::new(index : AacIndex) -> AacCursor {
  {
    index,
    packet: 0,
    chunk: 0,
    map_at: 8,
    chunk_left: 0,
    offset: 0L,
    time_at: 8,
    time_left: 0,
    tick: 0L,
    step: 0L,
  }
}

///|
/// All row counts, offsets and table lengths have already been checked.
fn AacCursor::prepare(self : AacCursor) -> Int32 raise Invalid {
  let idx = self.index
  if self.chunk_left == 0 {
    self.chunk += 1
    if self.map_at + 12 < idx.chunks.length() &&
      mp_num(idx.chunks, self.map_at + 12, 4) == self.chunk.to_int64() {
      self.map_at += 12
    }
    self.chunk_left = mp_num(idx.chunks, self.map_at + 4, 4).to_int()
    let offset = mp_num(
      idx.offsets,
      8 + (self.chunk - 1) * idx.width,
      idx.width,
    )
    guard offset >= self.offset else {
      raise Input("音频数据块逆序或重叠")
    }
    self.offset = offset
  }
  if self.time_left == 0 {
    self.time_left = mp_num(idx.times, self.time_at, 4).to_int()
    self.step = mp_num(idx.times, self.time_at + 4, 4)
    self.time_at += 8
  }
  if idx.fixed > 0 {
    return idx.fixed
  }
  let len = mp_num(idx.sizes, 12 + 4 * self.packet, 4)
  guard len > 0L && len <= 262144L else {
    raise Input("AAC 样本为空或超过 256 KiB")
  }
  len.to_int()
}

///|
fn AacCursor::advance(self : AacCursor, n : Int32) -> Unit {
  self.tick += self.step
  self.time_left -= 1
  self.offset += n.to_int64()
  self.chunk_left -= 1
  self.packet += 1
}

///|
fn AacCursor::difference(self : AacCursor, reason : AacDiffKind) -> AacVerdict {
  Different(
    reason,
    Some(self.packet + 1),
    Some(mp_time(self.tick - self.index.origin, self.index.hz)),
  )
}

///|
priv struct AacBlock {
  before : AacCursor
  left : Int64
  right : Int64
  length : Int32
}

///|
priv enum AacPhase {
  Scan(Mp4Probe, AacIndex?)
  Block(AacBlock, Bytes?)
  Done(AacVerdict)
}

///|
/// A read-only comparison. Inputs must be stable snapshots throughout the scan.
pub struct AacVerifier {
  priv mut phase : AacPhase
  priv target_size : Int64
  priv mut cursors : (AacCursor, AacCursor)?
}

///|
pub fn AacVerifier::new(
  reference_size : Int64,
  target_size : Int64,
) -> AacVerifier raise Invalid {
  let first = Mp4Probe::new(reference_size)
  guard target_size >= 8L && target_size <= 9007199254740991L else {
    raise Input("成片文件长度无效")
  }
  { phase: Scan(first, None), target_size, cursors: None, }
}

///|
pub fn AacVerifier::request(self : AacVerifier) -> AacRequest? {
  match self.phase {
    Done(_) => None
    Scan(p, prev) =>
      p
      .request()
      .map(fn(r) {
        {
          side: if prev is None {
            Reference
          } else {
            Target
          },
          offset: r.offset,
          length: r.length,
        }
      })
    Block(b, None) =>
      Some({ side: Reference, offset: b.left, length: b.length, })
    Block(b, Some(_)) =>
      Some({ side: Target, offset: b.right, length: b.length, })
  }
}

///|
/// No buffering of packet lists. One snapshot per contiguous read permits
/// localizing a differing byte without retaining per-sample positions.
fn aac_next(a : AacCursor, b : AacCursor) -> AacPhase raise Invalid {
  let x = a.index
  let y = b.index
  if a.packet == x.count {
    return Done(Equal(x.count))
  }
  let before = { ..a, packet: a.packet, }
  let mut size = 0
  let mut left = 0L
  let mut right = 0L
  while a.packet < x.count {
    let la = a.prepare()
    let lb = b.prepare()
    let different_step = a.step.reinterpret_as_uint64() *
      y.hz.reinterpret_as_uint64() !=
      b.step.reinterpret_as_uint64() * x.hz.reinterpret_as_uint64()
    if size == 0 {
      if different_step {
        return Done(a.difference(Duration))
      }
      if la != lb {
        return Done(a.difference(Size))
      }
      left = a.offset
      right = b.offset
    } else if different_step ||
      la != lb ||
      size + la > 262144 ||
      a.offset != left + size.to_int64() ||
      b.offset != right + size.to_int64() {
      break
    }
    size += la
    a.advance(la)
    b.advance(lb)
  }
  Block({ before, left, right, length: size, }, None)
}

///|
fn AacVerifier::start(
  self : AacVerifier,
  a : AacIndex,
  b : AacIndex,
) -> AacPhase raise Invalid {
  if !a.config.equal(b.config) || !a.layout.equal(b.layout) {
    return Done(Different(Configuration, None, None))
  }
  if a.volume != b.volume {
    return Done(Different(Volume, None, None))
  }
  if a.roll != b.roll {
    return Done(Unverifiable("两侧音频预卷分组不同"))
  }
  if BigInt::from_int64(a.origin) * BigInt::from_int64(b.hz) !=
    BigInt::from_int64(b.origin) * BigInt::from_int64(a.hz) ||
    a.duration.n * b.duration.d != b.duration.n * a.duration.d {
    return Done(Different(Presentation, None, None))
  }
  if a.count != b.count {
    return Done(Different(Count, None, None))
  }
  let x = AacCursor::new(a)
  let y = AacCursor::new(b)
  self.cursors = Some((x, y))
  aac_next(x, y)
}

///|
fn AacVerifier::accept(
  self : AacVerifier,
  side : AacSide,
  offset : Int64,
  data : Bytes,
) -> AacPhase raise Invalid {
  guard self.request() is Some(r) &&
    r.offset == offset &&
    r.length == data.length() &&
    (side is Reference) == (r.side is Reference) else {
    raise Input("音频核验读取侧、位置或长度不符")
  }
  match self.phase {
    Scan(p, prev) =>
      if p.phase is Movie(_) {
        let index = aac_index(data, p.media)
        match prev {
          None => Scan(Mp4Probe::new(self.target_size), Some(index))
          Some(a) => self.start(a, index)
        }
      } else {
        p.feed(offset, data)
        self.phase
      }
    Block(block, None) => Block(block, Some(data))
    Block(block, Some(left)) => {
      if left != data {
        let cursor = block.before
        let mut at = 0
        while at < block.length {
          let n = cursor.prepare()
          if !left[at:at + n].equal(data[at:at + n]) {
            return Done(cursor.difference(Payload))
          }
          cursor.advance(n)
          at += n
        }
        raise Input("音频分块比较失败")
      }
      guard self.cursors is Some((a, b)) else {
        raise Input("音频核验状态无效")
      }
      aac_next(a, b)
    }
    Done(_) => raise Input("音频核验已结束")
  }
}

///|
/// Invalid reads and unsupported structures terminate without a positive result.
pub fn AacVerifier::feed(
  self : AacVerifier,
  side : AacSide,
  offset : Int64,
  data : Bytes,
) -> Unit {
  self.phase = self.accept(side, offset, data) catch {
    Input(msg) => Done(Unverifiable(msg))
  }
  if self.phase is Done(_) {
    self.cursors = None
  }
}

///|
pub fn AacVerifier::cancel(self : AacVerifier) -> Unit {
  self.cursors = None
  self.phase = Done(Unverifiable("已取消音频核验"))
}

///|
pub fn AacVerifier::finish(self : AacVerifier) -> AacVerdict {
  match self.phase {
    Done(result) => result
    _ => Unverifiable("音频核验尚未完成")
  }
}
