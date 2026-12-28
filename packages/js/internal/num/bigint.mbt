///|
/// BigInt arithmetic without a JavaScript heap, over `moonbitlang/core/bigint`.
/// Everything here is a value in, a value out; the bindings turn `None` into
/// the RangeError or TypeError the standard asks for.
///
/// The largest magnitude in bits. V8 allows 2^30; one multiplication of that
/// size would hold the thread for minutes with no chance to check a deadline,
/// so pages get 2^24.
pub let big_max_bits : UInt64 = 16_777_216UL

///|
/// Magnitude bit length (number of bits of `|x|`, 0 for zero).
/// Unlike `@bigint.BigInt::bit_length` (two's-complement width, where
/// `(-2N).bit_length() == 1`), this matches Blood's `BigInt.bit_len()`.
fn mag_bit_len(x : @bigint.BigInt) -> UInt64 {
  x.abs().bit_length().to_uint64()
}

///|
pub fn big_from_i64(x : Int64) -> @bigint.BigInt {
  @bigint.BigInt::from_int64(x)
}

///|
pub fn big_from_u64(x : UInt64) -> @bigint.BigInt {
  @bigint.BigInt::from_uint64(x)
}

///|
/// NumberToBigInt: `None` when `x` isn't an integer.
pub fn big_from_f64(x : Double) -> @bigint.BigInt? {
  let i = x.to_int64()
  if i.to_double() == x && i != 9223372036854775807L {
    return Some(big_from_i64(i))
  }
  if !x.is_finite() || x.trunc() != x {
    return None
  }
  let bits = x.reinterpret_as_uint64()
  let m = (bits & 0x000F_FFFF_FFFF_FFFFUL) | 0x0010_0000_0000_0000UL
  // Beyond 2^63, so the exponent is positive.
  let e = (((bits >> 52) & 0x7FFUL) - 1075UL).to_int()
  let r = big_from_u64(m) << e
  Some(if bits >> 63 != 0UL { -r } else { r })
}

///|
/// StringToBigInt over Latin-1 bytes: `None` is a SyntaxError in `BigInt(text)`.
pub fn big_from_text(t : BytesView) -> @bigint.BigInt? {
  let mut a = 0
  let mut b = t.length()
  while a < b && is_space(t[a].to_uint()) {
    a += 1
  }
  while b > a && is_space(t[b - 1].to_uint()) {
    b -= 1
  }
  if a == b {
    return Some(0N)
  }
  let mut radix = 10U
  let mut neg = false
  if b - a > 2 && t[a] == b'0' {
    let k = t[a + 1].to_int() | 32
    radix = if k == 120 {
      // 'x'
      16U
    } else if k == 111 {
      // 'o'
      8U
    } else if k == 98 {
      // 'b'
      2U
    } else {
      10U
    }
    if radix != 10U {
      a += 2
    }
  }
  if radix == 10U && (t[a] == b'-' || t[a] == b'+') {
    neg = t[a] == b'-'
    a += 1
  }
  if a == b {
    return None
  }
  big_digits(t[a:b], radix, neg)
}

///|
/// The value of a literal's digits, which may hold `_` and a prefix and optional
/// `n`. `None` also when it's too large.
pub fn big_from_literal(t : BytesView) -> @bigint.BigInt? {
  let clean : Array[Byte] = Array(capacity=t.length())
  for i in 0..<t.length() {
    let c = t[i]
    if c != b'_' && c != b'n' {
      clean.push(c)
    }
  }
  big_from_text(Bytes::from_array(clean))
}

///|
fn big_digits(t : BytesView, radix : UInt32, neg : Bool) -> @bigint.BigInt? {
  // At least log2(radix) bits a digit; 3 is under log2(10).
  let per = if radix == 10U { 3UL } else { radix.ctz().to_uint64() }
  if t.length().to_uint64() > big_max_bits / per {
    return None
  }
  let sb = StringBuilder(capacity=t.length())
  for i in 0..<t.length() {
    let c = t[i]
    let d = if c >= b'0' && c <= b'9' {
      (c.to_int() - 48).reinterpret_as_uint()
    } else {
      let l = c.to_int() | 32
      if l >= 97 && l <= 102 {
        (l - 97 + 10).reinterpret_as_uint()
      } else {
        99U
      }
    }
    if d >= radix {
      return None
    }
    sb.write_char(c.to_int().unsafe_to_char())
  }
  let r = @string.parse_bigint(sb.to_string(), radix=radix.reinterpret_as_int()) catch {
    _ => return None
  }
  if mag_bit_len(r) > big_max_bits {
    return None
  }
  Some(if neg { -r } else { r })
}

///|
pub fn big_to_text(x : @bigint.BigInt, radix : UInt32) -> String {
  if radix == 10U {
    return x.to_string()
  }
  x.to_string(radix=radix.reinterpret_as_int())
}

///|
fn big_sized(x : @bigint.BigInt) -> @bigint.BigInt? {
  if mag_bit_len(x) > big_max_bits {
    None
  } else {
    Some(x)
  }
}

///|
/// `None` from here on: the result is too large, or the divisor is zero.
pub fn big_add(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt? {
  big_sized(a + b)
}

///|
pub fn big_sub(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt? {
  big_sized(a - b)
}

///|
pub fn big_mul(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt? {
  if mag_bit_len(a) + mag_bit_len(b) > big_max_bits + 1UL {
    return None
  }
  big_sized(a * b)
}

///|
pub fn big_div(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt? {
  if b.is_zero() {
    None
  } else {
    Some(a / b)
  }
}

///|
pub fn big_rem(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt? {
  if b.is_zero() {
    None
  } else {
    Some(a % b)
  }
}

///|
/// `b` is not negative (that is a RangeError of its own).
pub fn big_pow(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt? {
  if b < 0N {
    return None
  }
  let one = 1N
  if b.is_zero() {
    return Some(one)
  }
  let bits = mag_bit_len(a)
  if bits <= 1UL {
    // 0, 1 or -1.
    if a < 0N && (b.to_uint64() & 1UL) == 0UL {
      return Some(one)
    }
    return Some(a)
  }
  if mag_bit_len(b) > 32UL {
    return None
  }
  let e = b.to_uint64()
  if (bits - 1UL) * e > big_max_bits {
    return None
  }
  if a == 2N {
    return big_sized(one << e.to_int())
  }
  if a == -2N {
    let p = one << e.to_int()
    return big_sized(if (e & 1UL) == 1UL { -p } else { p })
  }
  big_sized(a.pow(b))
}

///|
pub fn big_shl(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt? {
  if b < 0N {
    return Some(big_shift_right(a, -b))
  }
  if a.is_zero() || b.is_zero() {
    return Some(a)
  }
  if mag_bit_len(b) > 32UL {
    return None
  }
  let n = b.to_uint64()
  if mag_bit_len(a) + n > big_max_bits {
    return None
  }
  Some(a << n.to_int())
}

///|
pub fn big_shr(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt? {
  if b < 0N {
    return big_shl(a, -b)
  }
  Some(big_shift_right(a, b))
}

///|
fn big_shift_right(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt {
  if mag_bit_len(b) > 32UL || b.to_uint64() > big_max_bits {
    return if a < 0N { -1N } else { 0N }
  }
  a >> b.to_uint64().to_int()
}

///|
/// `BigInt.asUintN`.
pub fn big_as_uint_n(n : UInt64, x : @bigint.BigInt) -> @bigint.BigInt? {
  if n == 0UL {
    return Some(0N)
  }
  if x >= 0N && mag_bit_len(x) <= n {
    return Some(x)
  }
  if n <= 64UL {
    let v = x.to_uint64()
    return Some(
      big_from_u64(if n == 64UL { v } else { v & ((1UL << n.to_int()) - 1UL) }),
    )
  }
  if n > big_max_bits {
    return None
  }
  Some(x & ((1N << n.to_int()) - 1N))
}

///|
/// `BigInt.asIntN`.
pub fn big_as_int_n(n : UInt64, x : @bigint.BigInt) -> @bigint.BigInt? {
  if n == 0UL {
    return Some(0N)
  }
  if mag_bit_len(x) < n {
    return Some(x)
  }
  if n <= 64UL {
    let up = (64UL - n).to_int()
    return Some(
      big_from_i64((x.to_uint64() << up).reinterpret_as_int64() >> up),
    )
  }
  // Here n <= bit_len, which is bounded.
  match big_as_uint_n(n, x) {
    None => None
    Some(r) =>
      if mag_bit_len(r) < n {
        Some(r)
      } else {
        Some(r - (1N << n.to_int()))
      }
  }
}

///|
/// The order of a BigInt and a Number: `-1` (Less), `0` (Equal), `1` (Greater),
/// or `None` with NaN.
pub fn big_cmp_f64(a : @bigint.BigInt, x : Double) -> Int32? {
  if x.is_nan() {
    return None
  }
  if x == inf {
    return Some(-1)
  }
  if x == neg_inf {
    return Some(1)
  }
  if mag_bit_len(a) <= 53UL {
    let v = a.to_double()
    return Some(if v < x { -1 } else if v > x { 1 } else { 0 })
  }
  let whole = x.trunc()
  match big_from_f64(whole) {
    None => None
    // Above 2^53 a double has no fraction, and below it the magnitudes differ already.
    Some(b) => Some(a.compare(b))
  }
}

///|
pub fn big_eq_f64(a : @bigint.BigInt, x : Double) -> Bool {
  big_cmp_f64(a, x) == Some(0)
}

///|
/// ToNumber's rounding: nearest, ties to even, infinity when too large.
pub fn big_to_f64(a : @bigint.BigInt) -> Double {
  a.to_double()
}

///|
/// Decompose a BigInt into `(negative, little_endian_u64_limbs)` for storage in
/// a JS heap `KIND_BIGINT` cell. Zero returns `(false, [])`; non-zero values
/// have no trailing zero limbs.
pub fn big_to_limbs(x : @bigint.BigInt) -> (Bool, Array[UInt64]) {
  if x.is_zero() {
    return (false, [])
  }
  let neg = x < 0N
  let mag = if neg { -x } else { x }
  if mag.bit_length() <= 64 {
    return (neg, [mag.to_uint64()])
  }
  let octets = mag.to_octets()
  let len = octets.length()
  let num_limbs = (len + 7) / 8
  let limbs : Array[UInt64] = Array(capacity=num_limbs)
  for k in 0..<num_limbs {
    let end = len - k * 8
    let start = if end > 8 { end - 8 } else { 0 }
    let mut word = 0UL
    for i in start..<end {
      word = (word << 8) | octets[i].to_uint64()
    }
    limbs.push(word)
  }
  (neg, limbs)
}

///|
/// Reconstruct a BigInt from `(negative, little_endian_u64_limbs)` stored in a
/// JS heap `KIND_BIGINT` cell.
pub fn big_from_limbs(neg : Bool, limbs : ArrayView[UInt64]) -> @bigint.BigInt {
  let mut n = limbs.length()
  while n > 0 && limbs[n - 1] == 0UL {
    n -= 1
  }
  if n == 0 {
    return 0N
  }
  if n == 1 {
    let mag = big_from_u64(limbs[0])
    return if neg { -mag } else { mag }
  }
  let octets = Bytes::makei(n * 8, fn(idx) {
    let limb_idx = n - 1 - idx / 8
    let shift = (7 - idx % 8) * 8
    ((limbs[limb_idx] >> shift) & 0xFFUL).to_byte()
  })
  @bigint.BigInt::from_octets(octets, signum=if neg { -1 } else { 1 })
}
