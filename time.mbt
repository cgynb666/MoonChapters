///|
pub struct Time {
  n : BigInt
  d : BigInt
}

///|
fn ratio(n : BigInt, d : BigInt) -> Time {
  let mut a = n.abs()
  let mut b = d
  while b != 0N {
    let r = a % b
    a = b
    b = r
  }
  { n: n / a, d: d / a, }
}

///|
fn Time::display(self : Time, nearest : Bool) -> BigInt {
  (self.n + (if nearest { self.d / 2N } else { 0N })) / self.d
}

///|
fn Time::delta(self : Time, seconds : BigInt) -> String {
  let diff = self.n - self.d * seconds
  if self.d == 1N {
    diff.to_string()
  } else {
    "\{diff}/\{self.d}"
  }
}

///|
fn Time::before(self : Time, other : Time) -> Bool {
  self.n * other.d < self.d * other.n
}

///|
pub(all) suberror Invalid {
  Input(String)
}

///|
fn number(text : StringView, line : Int32) -> BigInt raise Invalid {
  unsigned_value(text, "第 \{line} 行")
}

///|
fn unsigned_value(text : StringView, context : String) -> BigInt raise Invalid {
  let value = text.to_owned()
  guard !value.is_empty() &&
    value.length() <= 19 &&
    value.all(fn(c) { c >= '0' && c <= '9' }) else {
    raise Input("\{context}需要非负十进制整数")
  }
  let num = @string.parse_bigint(text, radix=10) catch {
    _ => raise Input("\{context}整数格式错误")
  }
  guard num <= 9223372036854775807N else {
    raise Input("\{context}超出 64 位整数范围")
  }
  num
}

///|
fn clock(stamp : StringView, line : Int32) -> BigInt raise Invalid {
  clock_value(stamp, "目录第 \{line} 行")
}

///|
fn clock_value(stamp : StringView, context : String) -> BigInt raise Invalid {
  let parts = stamp.split(":").collect()
  let (hours, mins, secs) = match parts {
    [mm, ss] => (0N, mm, ss)
    [hh, mm, ss] => (unsigned_value(hh, context), mm, ss)
    _ => raise Input("\{context}时间格式错误")
  }
  let m = unsigned_value(mins, context)
  let s = unsigned_value(secs, context)
  guard secs.length() == 2 &&
    s < 60N &&
    (parts.length() == 2 || (mins.length() == 2 && m < 60N)) else {
    raise Input("\{context}分秒越界或位数错误")
  }
  hours * 3600N + m * 60N + s
}
