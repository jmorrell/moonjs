///|
/// `Math.sumPrecise`, `Math.f16round`, `Math.fround` and other small functions
/// of `Math`.
///
/// An exact sum of doubles: a fixed-point number wide enough for all of them,
/// in digits of 32 bits kept in 64-bit words so that carries can wait.
#derive(Eq, Debug)
pub struct ExactSum {
  /// Digit `i` stands for 2^(32 i - 1088).
  priv digits : FixedArray[Int64]
  /// Additions since the last carry.
  priv mut pending : UInt32
  /// Whether anything but -0 was added.
  priv mut any : Bool
  priv mut plus_inf : Bool
  priv mut minus_inf : Bool
  priv mut nan : Bool
}

///|
const SUM_DIGITS : Int32 = 70

///|
pub fn ExactSum::new() -> ExactSum {
  {
    digits: FixedArray::make(SUM_DIGITS, 0L),
    pending: 0U,
    any: false,
    plus_inf: false,
    minus_inf: false,
    nan: false,
  }
}

///|
pub fn ExactSum::add(self : ExactSum, x : Double) -> Unit {
  let bits = x.reinterpret_as_uint64()
  let be = (bits >> 52) & 0x7FFUL
  if be == 0x7FFUL {
    if x.is_nan() {
      self.nan = true
    } else if x > 0.0 {
      self.plus_inf = true
    } else {
      self.minus_inf = true
    }
    return
  }
  if bits != 0x8000_0000_0000_0000UL {
    self.any = true
  }
  let m = (bits & 0x000F_FFFF_FFFF_FFFFUL) |
    (if be == 0UL { 0UL } else { 0x0010_0000_0000_0000UL })
  // The lowest bit of `m` stands for 2^(be - 1075), and digit 0 starts at 2^-1088.
  let at = (if be == 0UL { 1UL } else { be }) + 13UL
  let i = (at >> 5).to_int()
  let sh = (at & 31UL).to_int()
  let lo = m << sh
  let d0 = (lo & 0xFFFF_FFFFUL).reinterpret_as_int64()
  let d1 = (lo >> 32).reinterpret_as_int64()
  let d2 = if sh == 0 { 0L } else { (m >> (64 - sh)).reinterpret_as_int64() }
  if bits >> 63 != 0UL {
    self.digits[i] -= d0
    self.digits[i + 1] -= d1
    self.digits[i + 2] -= d2
  } else {
    self.digits[i] += d0
    self.digits[i + 1] += d1
    self.digits[i + 2] += d2
  }
  self.pending += 1U
  if self.pending == 1_000_000_000U {
    self.carry()
  }
}

///|
/// Leaves every digit but the last in 0..2^32; the last keeps the sign.
fn ExactSum::carry(self : ExactSum) -> Unit {
  let mut c = 0L
  for i in 0..<(SUM_DIGITS - 1) {
    let v = self.digits[i] + c
    c = v >> 32
    self.digits[i] = v & 0xFFFF_FFFFL
  }
  self.digits[SUM_DIGITS - 1] += c
  self.pending = 0U
}

///|
pub fn ExactSum::value(self : ExactSum) -> Double {
  if self.nan || (self.plus_inf && self.minus_inf) {
    return nan
  }
  if self.plus_inf {
    return inf
  }
  if self.minus_inf {
    return neg_inf
  }
  if !self.any {
    return -0.0
  }
  self.carry()
  let neg = self.digits[SUM_DIGITS - 1] < 0L
  if neg {
    for i in 0..<SUM_DIGITS {
      self.digits[i] = 0L - self.digits[i]
    }
    self.carry()
  }
  let mut top = SUM_DIGITS
  while top > 0 && self.digits[top - 1] == 0L {
    top -= 1
  }
  if top == 0 {
    return 0.0
  }
  // The leading 64 bits, with a sticky bit for the rest.
  let hi = self.digits[top - 1].reinterpret_as_uint64()
  let d1 = if top > 1 {
    self.digits[top - 2].reinterpret_as_uint64()
  } else {
    0UL
  }
  let d2 = if top > 2 {
    self.digits[top - 3].reinterpret_as_uint64()
  } else {
    0UL
  }
  let z = hi.clz()
  // hi has at most 32 bits, so z is at least 32.
  let m = (hi << z) |
    (d1 << 32 >> (64 - z)) |
    (if z > 32 { d2 >> (64 - z) } else { 0UL })
  let lost = if z > 32 { (d2 << (z - 32)) & 0xFFFF_FFFFUL } else { d2 }
  let mut sticky = lost != 0UL
  let mut i = 0
  while !sticky && i + 3 < top {
    sticky = self.digits[i] != 0L
    i += 1
  }
  // m * 2^e
  let e = (top.to_int64() - 1L) * 32L - 1088L - z.to_int64()
  let r = round_scaled(m, e, sticky)
  // Reading the result must not turn a negative accumulator positive.
  if neg {
    for j in 0..<SUM_DIGITS {
      self.digits[j] = 0L - self.digits[j]
    }
    self.carry()
    return -r
  }
  r
}

///|
/// `m * 2^e` with the top bit of `m` set, rounded once to nearest even;
/// `sticky` says more follows below.
pub fn round_scaled(m : UInt64, e : Int64, sticky : Bool) -> Double {
  let be = e + 63L + 1023L
  if be >= 2047L {
    return inf
  }
  // Bits to drop: 11, or more for a subnormal result.
  let drop = if be > 0L { 11L } else { 12L - be }
  if drop > 64L {
    return 0.0
  }
  let d = drop.to_int()
  let mut q = if d == 64 { 0UL } else { m >> d }
  let half = 1UL << (d - 1)
  let rest = m & (half | (half - 1UL))
  let up = rest > half || (rest == half && (sticky || (q & 1UL) == 1UL))
  if up {
    q += 1UL
  }
  // For a normal number the hidden bit adds one to the exponent, and so does a carry.
  if be > 0L {
    (((be - 1L).reinterpret_as_uint64() << 52) + q).reinterpret_as_double()
  } else {
    q.reinterpret_as_double()
  }
}

///|
/// The bits of the nearest half-precision number, ties to even.
pub fn to_f16_bits(x : Double) -> UInt16 {
  let bits = x.reinterpret_as_uint64()
  let sign = ((bits >> 48) & 0x8000UL).to_uint16()
  let a = x.abs()
  if a.is_nan() {
    return 0x7E00U.to_uint16()
  }
  if a >= 65520.0 {
    return sign | 0x7C00U.to_uint16()
  }
  if a < 6.103515625e-05 {
    // Subnormal: units of 2^-24.
    let v = a * 16777216.0
    return sign | round_even(v).to_uint16()
  }
  let m = bits & 0x7FFF_FFFF_FFFF_FFFFUL
  let mut q = m >> 42
  let rest = m & 0x3FF_FFFF_FFFFUL
  if rest > 0x200_0000_0000UL || (rest == 0x200_0000_0000UL && (q & 1UL) == 1UL) {
    q += 1UL
  }
  sign | (q - (1008UL << 10)).to_uint16()
}

///|
fn round_even(v : Double) -> UInt32 {
  let f = v.floor()
  let i = f.to_uint()
  let d = v - f
  if d > 0.5 || (d == 0.5 && (i & 1U) == 1U) {
    i + 1U
  } else {
    i
  }
}

///|
pub fn from_f16_bits(h : UInt16) -> Double {
  let hu = h.to_uint()
  let e = (hu >> 10) & 31U
  let m = (hu & 1023U).to_uint64()
  let a = if e == 0U {
    m.to_double() * 5.9604644775390625e-08
  } else if e == 31U {
    if m != 0UL {
      return nan
    }
    inf
  } else {
    (((e.to_uint64() + 1008UL) << 52) | (m << 42)).reinterpret_as_double()
  }
  if (hu & 0x8000U) != 0U {
    -a
  } else {
    a
  }
}

///|
pub fn f16round(x : Double) -> Double {
  from_f16_bits(to_f16_bits(x))
}

///|
pub fn fround(x : Double) -> Double {
  let r = Float::from_double(x).to_double()
  if r.is_nan() {
    nan
  } else {
    r
  }
}

///|
/// `Math.round`: ties go up, and -0 stays.
pub fn round(x : Double) -> Double {
  let f = x.floor()
  let r = if x - f >= 0.5 { f + 1.0 } else { f }
  if r == 0.0 {
    copysign(0.0, x)
  } else {
    r
  }
}

///|
pub fn sign(x : Double) -> Double {
  if x > 0.0 {
    1.0
  } else if x < 0.0 {
    -1.0
  } else {
    x
  }
}

///|
/// `Math.hypot`, scaled by the largest and summed with compensation as V8 does.
pub fn hypot(xs : ArrayView[Double]) -> Double {
  let mut max = 0.0
  let mut has_nan = false
  for x in xs {
    let a = x.abs()
    if a == inf {
      return inf
    }
    if a.is_nan() {
      has_nan = true
    }
    if a > max {
      max = a
    }
  }
  if has_nan {
    return nan
  }
  if max == 0.0 {
    return 0.0
  }
  let mut sum = 0.0
  let mut comp = 0.0
  for x in xs {
    let n = x.abs() / max
    let summand = n * n - comp
    let prelim = sum + summand
    comp = prelim - sum - summand
    sum = prelim
  }
  sum.sqrt() * max
}
