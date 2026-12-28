///|
/// Numbers without a JavaScript heap: Number::toString and its relatives,
/// StringToNumber, `parseInt`, `parseFloat`, and the integer conversions.
///
/// Text comes in as Latin-1 bytes (`BytesView`). A caller with UTF-16 trims it
/// first (`is_space`): every other character above 0xFF ends a number anyway.
pub let nan : Double = 0x7FF8_0000_0000_0000UL.reinterpret_as_double()

///|
pub let inf : Double = 0x7FF0_0000_0000_0000UL.reinterpret_as_double()

///|
pub let neg_inf : Double = 0xFFF0_0000_0000_0000UL.reinterpret_as_double()

///|
/// 2^53, the first integer whose successor has no double.
const TWO53 : Double = 9007199254740992.0

///|
fn copysign(mag : Double, sgn : Double) -> Double {
  ((mag.reinterpret_as_uint64() & 0x7FFF_FFFF_FFFF_FFFFUL) |
  (sgn.reinterpret_as_uint64() & 0x8000_0000_0000_0000UL)).reinterpret_as_double()
}

///|
fn umul128(a : UInt64, b : UInt64) -> (UInt64, UInt64) {
  let a_lo = a & 0xFFFF_FFFFUL
  let a_hi = a >> 32
  let b_lo = b & 0xFFFF_FFFFUL
  let b_hi = b >> 32
  let x = a_lo * b_lo
  let y = a_hi * b_lo + (x >> 32)
  let z = a_lo * b_hi + (y & 0xFFFF_FFFFUL)
  let hi = a_hi * b_hi + (y >> 32) + (z >> 32)
  (a * b, hi)
}

// ---------------------------------------------------------------- integer conversions

///|
/// ToInt32.
pub fn to_int32(x : Double) -> Int32 {
  let i = x.to_int()
  if i.to_double() == x {
    return i
  }
  to_uint32_slow(x).reinterpret_as_int()
}

///|
/// ToUint32.
pub fn to_uint32(x : Double) -> UInt32 {
  let i = x.to_int()
  if i.to_double() == x {
    return i.reinterpret_as_uint()
  }
  to_uint32_slow(x)
}

///|
/// The low 32 bits of the integer part, whatever the size.
fn to_uint32_slow(x : Double) -> UInt32 {
  to_int64_mod(x).to_uint()
}

///|
/// The integer part of `x` modulo 2^64, as two's complement. NaN and infinities give 0.
pub fn to_int64_mod(x : Double) -> UInt64 {
  let bits = x.reinterpret_as_uint64()
  let e = ((bits >> 52) & 0x7FFUL).reinterpret_as_int64() - 1075L
  if e <= -53L || e >= 64L {
    return 0UL
  }
  let m = (bits & 0x000F_FFFF_FFFF_FFFFUL) | 0x0010_0000_0000_0000UL
  let v = if e >= 0L { m << e.to_int() } else { m >> (0L - e).to_int() }
  if bits >> 63 != 0UL {
    0UL - v
  } else {
    v
  }
}

///|
pub fn to_uint8_clamp(x : Double) -> Byte {
  if !(x > 0.0) {
    return b'\x00'
  }
  if x >= 255.0 {
    return b'\xFF'
  }
  let f = x.floor()
  let d = x - f
  let i = f.to_int()
  if d < 0.5 {
    return i.to_byte()
  }
  if d > 0.5 {
    return (i + 1).to_byte()
  }
  if (i & 1) == 0 {
    i.to_byte()
  } else {
    (i + 1).to_byte()
  }
}

///|
/// ToIntegerOrInfinity: NaN gives 0, and never -0.
pub fn to_integer(x : Double) -> Double {
  if x.is_nan() {
    return 0.0
  }
  x.trunc() + 0.0
}

///|
/// ToLength.
pub fn to_length(x : Double) -> UInt64 {
  if !(x > 0.0) {
    return 0UL
  }
  if x >= 9007199254740991.0 {
    return 9007199254740991UL
  }
  x.to_uint64()
}

///|
/// Clamps a relative index the way `slice` does: negative counts from the end.
pub fn relative_index(rel : Double, len : UInt64) -> UInt64 {
  if rel < 0.0 {
    let k = rel + len.to_double()
    if k > 0.0 {
      k.to_uint64()
    } else {
      0UL
    }
  } else if rel >= len.to_double() {
    len
  } else {
    rel.to_uint64()
  }
}

// ---------------------------------------------------------------- Number::toString

///|
/// Number::toString in base 10.
pub fn to_text(x : Double) -> String {
  x.to_string()
}

///|
pub fn push_text(s : StringBuilder, x : Double) -> Unit {
  s.write_string(x.to_string())
}

///|
/// Decimal digits (ASCII, no leading or trailing zeros unless asked for) with
/// the value `0.digits * 10^point`.
#derive(Eq, Debug)
pub(all) struct Decimal {
  digits : String
  point : Int64
}

///|
/// The shortest digits that read back as `a`, which is finite and positive.
pub fn shortest(a : Double) -> Decimal {
  let t = a.to_string()
  let buf = FixedArray::make(24, b'\x00')
  let mut dlen = 0
  let mut point = 0L
  let mut exp = 0L
  let mut seen_dot = false
  let mut exp_neg = false
  let mut in_exp = false
  for i in 0..<t.length() {
    let c = t.code_unit_at(i).to_int()
    if in_exp {
      if c == 45 {
        // '-'
        exp_neg = true
      } else if c != 43 {
        // '+'
        exp = exp * 10L + (c - 48).to_int64()
      }
    } else if c == 46 {
      // '.'
      seen_dot = true
    } else if c == 101 {
      // 'e'
      in_exp = true
    } else if dlen == 0 && c == 48 {
      // '0'
      if seen_dot {
        point -= 1L
      }
    } else {
      buf[dlen] = c.to_byte()
      dlen += 1
      if !seen_dot {
        point += 1L
      }
    }
  }
  let mut n = dlen
  while n > 1 && buf[n - 1] == b'0' {
    n -= 1
  }
  let sb = StringBuilder(capacity=n)
  for i in 0..<n {
    sb.write_char(buf[i].to_int().unsafe_to_char())
  }
  {
    digits: sb.to_string(),
    point: point + (if exp_neg { 0L - exp } else { exp }),
  }
}

///|
fn push_exponent_form(
  s : StringBuilder,
  digits : StringView,
  e : Int64,
) -> Unit {
  s.write_view(digits[0:1])
  if digits.length() > 1 {
    s.write_char('.')
    s.write_view(digits[1:])
  }
  s.write_string(if e < 0L { "e-" } else { "e+" })
  s.write_string((if e < 0L { 0L - e } else { e }).to_string())
}

///|
fn push_zeros(s : StringBuilder, n : Int64) -> Unit {
  let mut left = n
  while left >= 16L {
    s.write_string("0000000000000000")
    left -= 16L
  }
  if left > 0L {
    s.write_view("0000000000000000"[0:left.to_int()])
  }
}

// ---------------------------------------------------------------- toFixed and friends

///|
/// How many digits `exact` has to give before it may stop.
priv enum Want {
  /// After the decimal point.
  Fraction(Int64)
  /// From the first digit that isn't zero.
  Significant(Int64)
}

///|
/// The exact digits of `a` (finite, positive), cut off once there are as many
/// as wanted and at least one more. No rounding: the digit after the cut
/// decides, since ties go up.
fn exact(a : Double, want : Want) -> Decimal {
  let bits = a.reinterpret_as_uint64()
  let be = (bits >> 52) & 0x7FFUL
  let m = (bits & 0x000F_FFFF_FFFF_FFFFUL) |
    (if be == 0UL { 0UL } else { 0x0010_0000_0000_0000UL })
  let e = (if be == 0UL { 1UL } else { be }).reinterpret_as_int64() - 1075L
  let t = StringBuilder()
  // Base 2^32, least significant first. 1077 fraction bits or 1024 integer bits at most.
  let w = FixedArray::make(36, 0U)
  let mut whole = 0UL
  if e >= 0L {
    // Integer: divide by 10^9 until nothing is left.
    let sh = e.to_int()
    let at = sh >> 5
    let r = sh & 31
    w[at] = (m << r).to_uint()
    w[at + 1] = (m >> 1 >> (31 - r)).to_uint()
    w[at + 2] = if r == 0 { 0U } else { (m >> 32 >> (32 - r)).to_uint() }
    let mut top = at + 3
    let parts = FixedArray::make(36, 0U)
    let mut np = 0
    while top > 0 {
      let mut rem = 0UL
      let mut i = top
      while i > 0 {
        i -= 1
        let cur = (rem << 32) | w[i].to_uint64()
        w[i] = (cur / 1000000000UL).to_uint()
        rem = cur % 1000000000UL
      }
      parts[np] = rem.to_uint()
      np += 1
      while top > 0 && w[top - 1] == 0U {
        top -= 1
      }
    }
    t.write_string(parts[np - 1].to_uint64().to_string())
    let mut i = np - 1
    while i > 0 {
      i -= 1
      push9(t, parts[i])
    }
    let digits_so_far = t.to_string()
    let point = digits_so_far.length().to_int64()
    // Everything after the point is zero.
    let need = match want {
      Fraction(f) => point + f + 1L
      Significant(p) => p + 1L
    }
    if need > point {
      let out = StringBuilder(capacity=need.to_int())
      out.write_string(digits_so_far)
      push_zeros(out, need - point)
      return { digits: out.to_string(), point, }
    }
    return { digits: digits_so_far, point, }
  }
  let sh = (0L - e).to_int()
  if sh < 53 {
    whole = m >> sh
  }
  let frac = if sh < 53 { m & ((1UL << sh) - 1UL) } else { m }
  let mut point = 0L
  let mut t_len = 0
  if whole != 0UL {
    let ws = whole.to_string()
    t.write_string(ws)
    t_len = ws.length()
    point = t_len.to_int64()
  }
  // The fraction as a fixed-point number of `n` words: frac * 2^(32n - sh).
  let n = (sh + 31) >> 5
  let up = n * 32 - sh
  w[0] = (frac << up).to_uint()
  if n > 1 {
    w[1] = (frac << up >> 32).to_uint()
  }
  if n > 2 && up != 0 {
    w[2] = (frac >> (64 - up)).to_uint()
  }
  let mut low = 0
  let mut places = 0L
  while true {
    let enough = match want {
      Fraction(f) => places > f
      Significant(p) => t_len.to_int64() > p
    }
    if enough {
      break
    }
    // Multiply by 10^9: the carry out of the top is the next nine digits.
    let mut carry = 0UL
    for i in low..<n {
      let cur = w[i].to_uint64() * 1000000000UL + carry
      w[i] = cur.to_uint()
      carry = cur >> 32
    }
    while low < n && w[low] == 0U {
      low += 1
    }
    places += 9L
    if t_len == 0 {
      if carry == 0UL {
        point -= 9L
        continue
      }
      let cs = carry.to_string()
      t.write_string(cs)
      t_len = cs.length()
      point -= 9L - t_len.to_int64()
    } else {
      push9(t, carry.to_uint())
      t_len += 9
    }
  }
  { digits: t.to_string(), point, }
}

///|
fn push9(s : StringBuilder, x : UInt32) -> Unit {
  let b = FixedArray::make(9, '0')
  let mut v = x
  let mut i = 9
  while v != 0U {
    i -= 1
    b[i] = (48 + (v % 10U).reinterpret_as_int()).unsafe_to_char()
    v = v / 10U
  }
  for k in 0..<9 {
    s.write_char(b[k])
  }
}

///|
/// Keeps `keep` digits (it may be 0 or less) and rounds on the next one, ties
/// away from zero. The result has exactly `keep` digits, or `keep + 1` when a
/// carry adds one in front.
fn round_to(d : Decimal, keep : Int64) -> Decimal {
  if keep < 0L {
    return { digits: "", point: d.point, }
  }
  let n = keep.to_int()
  let up = n < d.digits.length() && d.digits.code_unit_at(n) >= 53
  let b = StringBuilder(capacity=n + 1)
  if up {
    let mut i = n
    while i > 0 && d.digits.code_unit_at(i - 1) == 57 {
      i -= 1
    }
    if i == 0 {
      b.write_char('1')
      for _ in 0..<n {
        b.write_char('0')
      }
      return { digits: b.to_string(), point: d.point + 1L, }
    }
    b.write_view(d.digits[0:i - 1])
    b.write_char((d.digits.code_unit_at(i - 1).to_int() + 1).unsafe_to_char())
    for _ in i..<n {
      b.write_char('0')
    }
    return { digits: b.to_string(), point: d.point, }
  }
  b.write_view(d.digits[0:n])
  { digits: b.to_string(), point: d.point, }
}

///|
let pow10_int : ReadOnlyArray[UInt64] = [
  1UL, 10UL, 100UL, 1000UL, 10000UL, 100000UL, 1000000UL, 10000000UL, 100000000UL,
  1000000000UL,
]

///|
fn decimal_len(v : UInt64) -> UInt64 {
  let mut n = 1UL
  let mut x = v
  while x >= 10UL {
    x = x / 10UL
    n += 1UL
  }
  n
}

///|
fn add_carry(a : UInt64, b : UInt64) -> (UInt64, UInt64) {
  let s = a + b
  (s, if s < a { 1UL } else { 0UL })
}

///|
/// `Number.prototype.toFixed`; the caller has checked `0 <= f <= 100`.
pub fn to_fixed(x : Double, f : UInt64) -> String {
  if !x.is_finite() || x.abs() >= 1.0e21 {
    return to_text(x)
  }
  let s = StringBuilder()
  let a = x.abs()
  if f <= 9UL && a < 4194304.0 {
    // 22 integer bits and 30 for 10^9: split off the integer part, scale the fraction exactly.
    let mut whole = a.to_uint64()
    let bits = (a - whole.to_double()).reinterpret_as_uint64()
    let e = 1075UL - ((bits >> 52) & 0x7FFUL)
    let mut units = 0UL
    let fi = f.to_int()
    if bits != 0UL && e < 1075UL {
      let m = (bits & 0x000F_FFFF_FFFF_FFFFUL) | 0x0010_0000_0000_0000UL
      let (p_lo, p_hi) = umul128(m, pow10_int[fi])
      // (m * 10^f) / 2^e, rounded half up; e is at least 53, and the product has 83 bits.
      if e <= 64UL {
        let ei = e.to_int()
        let (lo, c) = add_carry(p_lo, 1UL << (ei - 1))
        let hi = p_hi + c
        units = if ei == 64 { hi } else { (hi << (64 - ei)) | (lo >> ei) }
      } else if e < 128UL {
        let ei = e.to_int()
        units = (p_hi + (1UL << (ei - 65))) >> (ei - 64)
      }
    }
    if units == pow10_int[fi] {
      units = 0UL
      whole += 1UL
    }
    if x < 0.0 {
      s.write_char('-')
    }
    s.write_string(whole.to_string())
    if f > 0UL {
      s.write_char('.')
      let z = f - decimal_len(units)
      push_zeros(s, z.reinterpret_as_int64())
      s.write_string(units.to_string())
    }
    return s.to_string()
  }
  if x < 0.0 {
    s.write_char('-')
  }
  if a == 0.0 {
    s.write_char('0')
    if f > 0UL {
      s.write_char('.')
      push_zeros(s, f.reinterpret_as_int64())
    }
    return s.to_string()
  }
  let fi = f.reinterpret_as_int64()
  let d0 = exact(a, Fraction(fi))
  let keep = d0.point + fi
  let d = round_to(d0, keep)
  let n = d.digits.length().to_int64()
  if d.point <= 0L {
    s.write_char('0')
    if f > 0UL {
      s.write_char('.')
      push_zeros(s, fi - n)
      s.write_string(d.digits)
    }
    return s.to_string()
  }
  let p = d.point.to_int()
  s.write_view(d.digits[0:p])
  if f > 0UL {
    s.write_char('.')
    s.write_view(d.digits[p:])
  }
  s.to_string()
}

///|
/// `Number.prototype.toExponential`; `None` asks for as many digits as needed.
pub fn to_exponential(x : Double, f : UInt64?) -> String {
  if !x.is_finite() {
    return to_text(x)
  }
  let s = StringBuilder()
  if x < 0.0 {
    s.write_char('-')
  }
  let a = x.abs()
  if a == 0.0 {
    s.write_char('0')
    let z = match f {
      Some(v) => v
      None => 0UL
    }
    if z > 0UL {
      s.write_char('.')
      push_zeros(s, z.reinterpret_as_int64())
    }
    s.write_string("e+0")
    return s.to_string()
  }
  let d = match f {
    Some(n) => {
      let ni = n.reinterpret_as_int64() + 1L
      round_to(exact(a, Significant(ni)), ni)
    }
    None => shortest(a)
  }
  let len = match f {
    Some(n) => n.to_int() + 1
    None => d.digits.length()
  }
  push_exponent_form(s, d.digits[0:len], d.point - 1L)
  s.to_string()
}

///|
/// `Number.prototype.toPrecision` with `1 <= p <= 100`.
pub fn to_precision(x : Double, p : UInt64) -> String {
  if !x.is_finite() {
    return to_text(x)
  }
  let s = StringBuilder()
  if x < 0.0 {
    s.write_char('-')
  }
  let a = x.abs()
  let pi = p.reinterpret_as_int64()
  if a == 0.0 {
    s.write_char('0')
    if p > 1UL {
      s.write_char('.')
      push_zeros(s, pi - 1L)
    }
    return s.to_string()
  }
  let d = round_to(exact(a, Significant(pi)), pi)
  let digits = d.digits[0:p.to_int()]
  let e = d.point - 1L
  if e < -6L || e >= pi {
    push_exponent_form(s, digits, e)
    return s.to_string()
  }
  if e == pi - 1L {
    s.write_view(digits)
  } else if e >= 0L {
    let split_at = (e + 1L).to_int()
    s.write_view(digits[0:split_at])
    s.write_char('.')
    s.write_view(digits[split_at:])
  } else {
    s.write_string("0.")
    push_zeros(s, 0L - (e + 1L))
    s.write_view(digits)
  }
  s.to_string()
}

// ---------------------------------------------------------------- other bases

///|
let radix_digits : Bytes = b"0123456789abcdefghijklmnopqrstuvwxyz"

///|
/// Number::toString in base 2 to 36, with the fraction digits V8 prints (the
/// standard leaves them open): as many as tell the number from its neighbours,
/// rounded to even.
pub fn to_radix(x : Double, radix : UInt32) -> String {
  if radix == 10U || !x.is_finite() {
    return to_text(x)
  }
  if x == 0.0 {
    return "0"
  }
  let r = radix.to_double()
  let ru = radix.to_uint64()
  let a = x.abs()
  let mut whole = a.floor()
  let mut frac = a - whole
  let out : Array[Byte] = Array(capacity=32)
  let a_bits = a.reinterpret_as_uint64()
  let next = (a_bits + 1UL).reinterpret_as_double()
  let mut delta = if next == inf {
    0.5 * (a - (a_bits - 1UL).reinterpret_as_double())
  } else {
    0.5 * (next - a)
  }
  let min_sub = 1UL.reinterpret_as_double()
  if delta < min_sub {
    delta = min_sub
  }
  let tail : Array[Byte] = []
  if frac >= delta {
    while true {
      frac *= r
      delta *= r
      let digit = frac.to_uint64()
      tail.push(digit.to_byte())
      frac -= digit.to_double()
      if (frac > 0.5 || (frac == 0.5 && (digit & 1UL) == 1UL)) &&
        frac + delta > 1.0 {
        // Round up, carrying through digits already written.
        while true {
          let n = tail.length()
          if n == 0 {
            whole += 1.0
            break
          }
          let d = tail[n - 1].to_uint64()
          ignore(tail.pop())
          if d + 1UL < ru {
            tail.push((d + 1UL).to_byte())
            break
          }
        }
        break
      }
      if frac < delta {
        break
      }
    }
  }
  // Integer digits, backwards. Those past the double's precision are zeros.
  while true {
    let less = whole / r
    if less < TWO53 {
      break
    }
    whole = less
    out.push(b'0')
  }
  if whole < TWO53 {
    let mut w = whole.to_uint64()
    let lead = whole - w.to_double()
    if lead == 0.0 {
      while true {
        out.push(radix_digits[(w % ru).to_int()])
        w = w / ru
        if w == 0UL {
          break
        }
      }
    } else {
      push_inexact(out, whole, r)
    }
  } else {
    push_inexact(out, whole, r)
  }
  let s = StringBuilder(capacity=out.length() + tail.length() + 2)
  if x < 0.0 {
    s.write_char('-')
  }
  let mut i = out.length()
  while i > 0 {
    i -= 1
    s.write_char(out[i].to_int().unsafe_to_char())
  }
  if tail.length() > 0 {
    s.write_char('.')
    for d in tail {
      s.write_char(radix_digits[d.to_int()].to_int().unsafe_to_char())
    }
  }
  s.to_string()
}

///|
/// V8's loop in doubles, for a value that dividing by the base left with a fraction.
fn push_inexact(out : Array[Byte], start : Double, r : Double) -> Unit {
  let mut whole = start
  while true {
    let rem = fmod(whole, r)
    out.push(radix_digits[(rem.to_uint64() % 36UL).to_int()])
    whole = (whole - rem) / r
    if !(whole > 0.0) {
      break
    }
  }
}

///|
/// The remainder of truncated division, exact: JavaScript's `%` on doubles.
pub fn fmod(x : Double, y : Double) -> Double {
  let ax = x.abs()
  let ay = y.abs()
  if x.is_nan() || y.is_nan() || ax == inf || ay == 0.0 {
    return nan
  }
  if ax < ay {
    return x
  }
  if ax < TWO53 && ay < TWO53 {
    let ix = ax.to_uint64()
    let iy = ay.to_uint64()
    if ix.to_double() == ax && iy.to_double() == ay {
      return copysign((ix % iy).to_double(), x)
    }
  }
  let (mx, ex) = split_double(ax)
  let (my, ey) = split_double(ay)
  // mx * 2^ex mod my * 2^ey with ex >= ey after normalizing: shift in steps the word can hold.
  let mut e = ex - ey
  let mut m = mx
  if e < 0L {
    // y has the bigger exponent but a smaller value than x: only with a subnormal y.
    return x
  }
  m = m % my
  while e > 0L && m != 0UL {
    let mut step = m.clz().to_int64()
    if step > e {
      step = e
    }
    m = (m << step.to_int()) % my
    e -= step
  }
  if m == 0UL {
    return copysign(0.0, x)
  }
  // m * 2^ey, exact because m < my.
  let z = m.clz().to_int64() - 11L
  let be = ey + 1075L - z
  let r = if z <= 0L {
    m.to_double() * exp2i(ey)
  } else if be > 0L {
    (((m << z.to_int()) & 0x000F_FFFF_FFFF_FFFFUL) |
    (be.reinterpret_as_uint64() << 52)).reinterpret_as_double()
  } else {
    (m << (ey + 1074L).to_int()).reinterpret_as_double()
  }
  copysign(r, x)
}

///|
/// `a = m * 2^e` with `m` below 2^53.
fn split_double(a : Double) -> (UInt64, Int64) {
  let bits = a.reinterpret_as_uint64()
  let be = bits >> 52
  let m = bits & 0x000F_FFFF_FFFF_FFFFUL
  if be == 0UL {
    (m, -1074L)
  } else {
    (m | 0x0010_0000_0000_0000UL, be.reinterpret_as_int64() - 1075L)
  }
}

///|
/// 2^e for any `e`: infinity or 0 out of range.
fn exp2i(e : Int64) -> Double {
  if e > 1023L {
    return inf
  }
  if e >= -1022L {
    return ((e + 1023L).reinterpret_as_uint64() << 52).reinterpret_as_double()
  }
  if e < -1074L {
    return 0.0
  }
  (1UL << (e + 1074L).to_int()).reinterpret_as_double()
}

// ---------------------------------------------------------------- text to number

///|
/// WhiteSpace and LineTerminator, for any code unit.
pub fn is_space(c : UInt32) -> Bool {
  if c < 128U {
    return c == 32U || (c >= 9U && c <= 13U)
  }
  c == 0xA0U ||
  c == 0xFEFFU ||
  c == 0x1680U ||
  (c >= 0x2000U && c <= 0x200AU) ||
  c == 0x2028U ||
  c == 0x2029U ||
  c == 0x202FU ||
  c == 0x205FU ||
  c == 0x3000U
}

///|
fn space_byte(c : Byte) -> Bool {
  c == b' ' || (c >= b'\x09' && c <= b'\x0D') || c == b'\xA0'
}

///|
fn digit_of(c : Byte) -> UInt32 {
  if c >= b'0' && c <= b'9' {
    return (c.to_int() - 48).reinterpret_as_uint()
  }
  let l = c.to_int() | 32
  if l >= 97 && l <= 122 {
    return (l - 97 + 10).reinterpret_as_uint()
  }
  99U
}

///|
fn parse_ascii_decimal(t : BytesView) -> Double {
  let sb = StringBuilder(capacity=t.length())
  for i in 0..<t.length() {
    sb.write_char(t[i].to_int().unsafe_to_char())
  }
  @string.parse_double(sb.to_string()) catch {
    Failure::Failure(msg) => if msg == "value out of range" { inf } else { nan }
    _ => nan
  }
}

///|
/// StringToNumber.
pub fn from_text(t : BytesView) -> Double {
  let mut a = 0
  let mut b = t.length()
  while a < b && space_byte(t[a]) {
    a += 1
  }
  while b > a && space_byte(t[b - 1]) {
    b -= 1
  }
  if a == b {
    return 0.0
  }
  let c0 = t[a]
  // Short integers.
  if b - a <= 9 {
    let mut v = 0U
    let mut i = a
    while i < b {
      let d = t[i].to_int() - 48
      if d < 0 || d > 9 {
        break
      }
      v = v * 10U + d.reinterpret_as_uint()
      i += 1
    }
    if i == b {
      return v.to_double()
    }
  }
  if c0 == b'0' && b - a > 2 {
    let k = t[a + 1].to_int() | 32
    let radix = if k == 120 {
      // 'x'
      16U
    } else if k == 111 {
      // 'o'
      8U
    } else if k == 98 {
      // 'b'
      2U
    } else {
      0U
    }
    if radix != 0U {
      for i in (a + 2)..<b {
        if digit_of(t[i]) >= radix {
          return nan
        }
      }
      return power_of_two_digits(t[a + 2:b], radix)
    }
  }
  let end = scan_decimal(t, a, b)
  if end != b {
    return nan
  }
  decimal_value(t, a, b)
}

///|
let infinity_word : Bytes = b"Infinity"

///|
/// The end of the longest StrDecimalLiteral at `a`, or `a` when there is none.
pub fn scan_decimal(t : BytesView, a : Int32, b : Int32) -> Int32 {
  let mut i = a
  if i < b && (t[i] == b'+' || t[i] == b'-') {
    i += 1
  }
  if i < b && t[i] == b'I' {
    if b - i < 8 {
      return a
    }
    for k in 0..<8 {
      if t[i + k] != infinity_word[k] {
        return a
      }
    }
    return i + 8
  }
  let mut digits = 0
  while i < b && t[i] >= b'0' && t[i] <= b'9' {
    i += 1
    digits += 1
  }
  if i < b && t[i] == b'.' {
    let mut j = i + 1
    while j < b && t[j] >= b'0' && t[j] <= b'9' {
      j += 1
      digits += 1
    }
    if digits == 0 {
      return a
    }
    i = j
  }
  if digits == 0 {
    return a
  }
  if i < b && (t[i].to_int() | 32) == 101 {
    // 'e' or 'E'
    let mut j = i + 1
    if j < b && (t[j] == b'+' || t[j] == b'-') {
      j += 1
    }
    if j < b && t[j] >= b'0' && t[j] <= b'9' {
      while j < b && t[j] >= b'0' && t[j] <= b'9' {
        j += 1
      }
      i = j
    }
  }
  i
}

///|
/// The value of text that `scan_decimal` accepted.
pub fn decimal_value(t : BytesView, a : Int32, b : Int32) -> Double {
  let neg = t[a] == b'-'
  let i = if neg || t[a] == b'+' { a + 1 } else { a }
  if t[i] == b'I' {
    return if neg { neg_inf } else { inf }
  }
  let v = parse_ascii_decimal(t[i:b])
  if neg {
    -v
  } else {
    v
  }
}

///|
/// Digits in a base that is a power of two, rounded to nearest, ties to even.
fn power_of_two_digits(t : BytesView, radix : UInt32) -> Double {
  let shift = radix.ctz()
  let mut i = 0
  let n = t.length()
  while i < n && t[i] == b'0' {
    i += 1
  }
  let mut m = 0UL
  while i < n && m >> 58 == 0UL {
    m = (m << shift) | digit_of(t[i]).to_uint64()
    i += 1
  }
  if i == n && m < 9007199254740992UL {
    return m.to_double()
  }
  let mut sticky = false
  let mut rest = 0L
  while i < n {
    if t[i] != b'0' {
      sticky = true
    }
    rest += shift.to_int64()
    i += 1
  }
  // The low bit stands for all the bits dropped: `m` has at least 58, so it's
  // below the rounding position.
  if sticky {
    m = m | 1UL
  }
  if rest > 1100L {
    return inf
  }
  // u64 to f64 rounds to nearest even, once.
  let v = m.to_double()
  if rest > 1000L {
    return v * exp2i(1000L) * exp2i(rest - 1000L)
  }
  v * exp2i(rest)
}

///|
/// `parseFloat`.
pub fn parse_float(t : BytesView) -> Double {
  let mut a = 0
  let n = t.length()
  while a < n && space_byte(t[a]) {
    a += 1
  }
  let end = scan_decimal(t, a, n)
  if end == a {
    return nan
  }
  decimal_value(t, a, end)
}

///|
/// `parseInt`; `radix_arg` is after ToInt32.
pub fn parse_int(t : BytesView, radix_arg : Int32) -> Double {
  let mut radix = 10U
  let mut i = 0
  let n = t.length()
  while i < n && space_byte(t[i]) {
    i += 1
  }
  let mut neg = false
  if i < n && (t[i] == b'-' || t[i] == b'+') {
    neg = t[i] == b'-'
    i += 1
  }
  let strip = radix_arg == 0 || radix_arg == 16
  if radix_arg != 0 {
    if radix_arg < 2 || radix_arg > 36 {
      return nan
    }
    radix = radix_arg.reinterpret_as_uint()
  }
  if strip && i + 1 < n && t[i] == b'0' && (t[i + 1].to_int() | 32) == 120 {
    // 'x' or 'X'
    i += 2
    radix = 16U
  }
  let mut end = i
  while end < n && digit_of(t[end]) < radix {
    end += 1
  }
  if end == i {
    return nan
  }
  let v = digits_value(t[i:end], radix)
  if neg {
    -v
  } else {
    v
  }
}

///|
/// The value of digits known to be valid. Bases that aren't 10 or a power of
/// two are added up in doubles, part by part, exactly as V8 does: the standard
/// allows the approximation.
fn digits_value(digits : BytesView, radix : UInt32) -> Double {
  let mut i = 0
  while i < digits.length() && digits[i] == b'0' {
    i += 1
  }
  let t = digits[i:]
  let n = t.length()
  if n <= 6 {
    let mut v = 0U
    for k in 0..<n {
      v = v * radix + digit_of(t[k])
    }
    return v.to_double()
  }
  if radix == 10U {
    return parse_ascii_decimal(t)
  }
  if (radix & (radix - 1U)) == 0U {
    return power_of_two_digits(t, radix)
  }
  let mut v = 0.0
  let mut j = 0
  while j < n {
    let mut part = 0U
    let mut mul = 1U
    while j < n {
      let m = mul * radix
      if m > 119304647U {
        break
      }
      part = part * radix + digit_of(t[j])
      mul = m
      j += 1
    }
    v = v * mul.to_double() + part.to_double()
  }
  v
}
