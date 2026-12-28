// Portable scalar loops over text, for Latin-1 (`Bytes`/`BytesView`/`ArrayView[Byte]`) and
// UTF-16 (`String`/`StringView`/`ArrayView[UInt16]`) code units. Works identically on both
// `wasm-gc` and `native`. Every bound is checked here once: `to` never exceeds the text.
// Ported from .upstream/blood-browser/pkg/engine/js/regexp_scan.blood.

///|
/// Input text accepted by `Regex::exec` and `search`.
/// Implemented for Latin-1 (`Bytes`, `BytesView`, `Array[Byte]`, `ArrayView[Byte]`) and
/// UTF-16 (`String`, `StringView`, `Array[UInt16]`, `ArrayView[UInt16]`).
pub trait TextInput {
  /// Number of code units.
  len(Self) -> Int
  /// The unit at `i`, which must be inside.
  at(Self, Int) -> UInt32
  /// Whether surrogates can occur.
  pairs(Self) -> Bool
  /// The end of the run of members of `class_id` that starts at `from`, at most `to`.
  run(Self, Regex, UInt32, Int, Int) -> Int
  /// The first `c` in `from..to`, or `to`.
  find(Self, Int, Int, UInt32) -> Int
  /// The first place in `from..to` where all of `want` stands (two units or more), or `to`.
  find_text(Self, Int, Int, ArrayView[UInt16]) -> Int
}

///|
/// Element-level helper so `Array[Byte]`, `ArrayView[Byte]`, `Array[UInt16]`, and
/// `ArrayView[UInt16]` all implement `Unit`.
pub trait CodeUnit {
  unit_at(ArrayView[Self], Int) -> UInt32
  unit_pairs(ArrayView[Self]) -> Bool
  unit_run(ArrayView[Self], Regex, UInt32, Int, Int) -> Int
  unit_find(ArrayView[Self], Int, Int, UInt32) -> Int
  unit_find_text(ArrayView[Self], Int, Int, ArrayView[UInt16]) -> Int
}

///|
fn in_bits(r : Regex, class_id : UInt32, c : UInt32) -> Bool {
  let ci = c.reinterpret_as_int()
  ((r.bits[class_id.reinterpret_as_int() * 4 + (ci >> 6)] >> (ci & 63)) & 1UL) !=
  0UL
}

///|
fn in_class(r : Regex, class_id : UInt32, c : UInt32) -> Bool {
  if c < 256U {
    in_bits(r, class_id, c)
  } else {
    in_wide(r, class_id, c)
  }
}

///|
fn in_wide(r : Regex, class_id : UInt32, c : UInt32) -> Bool {
  let w = r.wide[class_id.reinterpret_as_int()]
  if w.kind < b'\x02' {
    return w.kind == b'\x01'
  }
  let b = r.ranges
  let start = w.from.reinterpret_as_int()
  let mut lo = start
  let mut hi = w.to.reinterpret_as_int()
  if hi > b.length() {
    return false
  }
  while lo < hi {
    let mid = (lo + hi) >> 1
    if b[mid] <= c {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  ((lo - start) & 1) == 1
}

// -- Latin-1 (`BytesView` / `Bytes`) -----------------------------------------------------------

///|
pub impl TextInput for BytesView with len(self) {
  self.length()
}

///|
pub impl TextInput for BytesView with at(self, i) {
  self[i].to_uint()
}

///|
pub impl TextInput for BytesView with pairs(_self) {
  false
}

///|
pub impl TextInput for BytesView with run(self, r, class_id, from, to) {
  let slen = self.length()
  let end = if to < slen { to } else { slen }
  let bits = r.bits
  let row = class_id.reinterpret_as_int() * 4
  if row + 4 > bits.length() {
    return from
  }
  let mut i = from
  while i < end {
    let c = self[i].to_int()
    if ((bits[row + (c >> 6)] >> (c & 63)) & 1UL) == 0UL {
      return i
    }
    i += 1
  }
  i
}

///|
pub impl TextInput for BytesView with find(self, from, to, c) {
  if c > 255U {
    return to
  }
  let slen = self.length()
  let end = if to < slen { to } else { slen }
  let b = c.to_byte()
  let mut i = from
  while i < end {
    if self[i] == b {
      return i
    }
    i += 1
  }
  to
}

///|
pub impl TextInput for BytesView with find_text(self, from, to, want) {
  let slen = self.length()
  let end = if to < slen { to } else { slen }
  let n = want.length()
  if n < 2 {
    return from
  }
  for u in want {
    if u > 255 {
      return to
    }
  }
  let first = want[0].to_byte()
  let last = want[n - 1].to_byte()
  let mut i = from
  while i + n <= end {
    if self[i] == first && self[i + n - 1] == last {
      let mut ok = true
      for k in 1..<(n - 1) {
        if self[i + k].to_uint() != want[k].to_uint() {
          ok = false
          break
        }
      }
      if ok {
        return i
      }
    }
    i += 1
  }
  to
}

///|
pub impl TextInput for Bytes with len(self) {
  self.length()
}

///|
pub impl TextInput for Bytes with at(self, i) {
  self[i].to_uint()
}

///|
pub impl TextInput for Bytes with pairs(_self) {
  false
}

///|
pub impl TextInput for Bytes with run(self, r, class_id, from, to) {
  TextInput::run(self[:], r, class_id, from, to)
}

///|
pub impl TextInput for Bytes with find(self, from, to, c) {
  TextInput::find(self[:], from, to, c)
}

///|
pub impl TextInput for Bytes with find_text(self, from, to, want) {
  TextInput::find_text(self[:], from, to, want)
}

// -- UTF-16 (`StringView` / `String`) ----------------------------------------------------------

///|
pub impl TextInput for StringView with len(self) {
  self.length()
}

///|
pub impl TextInput for StringView with at(self, i) {
  self[i].to_uint()
}

///|
pub impl TextInput for StringView with pairs(_self) {
  true
}

///|
pub impl TextInput for StringView with run(self, r, class_id, from, to) {
  let slen = self.length()
  let end = if to < slen { to } else { slen }
  let bits = r.bits
  let row = class_id.reinterpret_as_int() * 4
  if row + 4 > bits.length() {
    return from
  }
  let mut i = from
  while i < end {
    let c = self[i].to_uint()
    if c < 256U {
      let ci = c.reinterpret_as_int()
      if ((bits[row + (ci >> 6)] >> (ci & 63)) & 1UL) == 0UL {
        return i
      }
    } else if !in_wide(r, class_id, c) {
      return i
    }
    i += 1
  }
  i
}

///|
pub impl TextInput for StringView with find(self, from, to, c) {
  if c > 0xFFFFU {
    return to
  }
  let slen = self.length()
  let end = if to < slen { to } else { slen }
  let b = c.to_uint16()
  let mut i = from
  while i < end {
    if self[i] == b {
      return i
    }
    i += 1
  }
  to
}

///|
pub impl TextInput for StringView with find_text(self, from, to, want) {
  let slen = self.length()
  let end = if to < slen { to } else { slen }
  let n = want.length()
  if n < 2 {
    return from
  }
  let first = want[0]
  let last = want[n - 1]
  let mut i = from
  while i + n <= end {
    if self[i] == first && self[i + n - 1] == last {
      let mut ok = true
      for k in 1..<(n - 1) {
        if self[i + k] != want[k] {
          ok = false
          break
        }
      }
      if ok {
        return i
      }
    }
    i += 1
  }
  to
}

///|
pub impl TextInput for String with len(self) {
  self.length()
}

///|
pub impl TextInput for String with at(self, i) {
  self[i].to_uint()
}

///|
pub impl TextInput for String with pairs(_self) {
  true
}

///|
pub impl TextInput for String with run(self, r, class_id, from, to) {
  TextInput::run(self[:], r, class_id, from, to)
}

///|
pub impl TextInput for String with find(self, from, to, c) {
  TextInput::find(self[:], from, to, c)
}

///|
pub impl TextInput for String with find_text(self, from, to, want) {
  TextInput::find_text(self[:], from, to, want)
}

// -- `ArrayView[Byte]`, `Array[Byte]`, `ArrayView[UInt16]`, `Array[UInt16]` --------------------

///|
pub impl CodeUnit for Byte with unit_at(xs, i) {
  xs[i].to_uint()
}

///|
pub impl CodeUnit for Byte with unit_pairs(_xs) {
  false
}

///|
pub impl CodeUnit for Byte with unit_run(xs, r, class_id, from, to) {
  let slen = xs.length()
  let end = if to < slen { to } else { slen }
  let bits = r.bits
  let row = class_id.reinterpret_as_int() * 4
  if row + 4 > bits.length() {
    return from
  }
  let mut i = from
  while i < end {
    let c = xs[i].to_int()
    if ((bits[row + (c >> 6)] >> (c & 63)) & 1UL) == 0UL {
      return i
    }
    i += 1
  }
  i
}

///|
pub impl CodeUnit for Byte with unit_find(xs, from, to, c) {
  if c > 255U {
    return to
  }
  let slen = xs.length()
  let end = if to < slen { to } else { slen }
  let b = c.to_byte()
  let mut i = from
  while i < end {
    if xs[i] == b {
      return i
    }
    i += 1
  }
  to
}

///|
pub impl CodeUnit for Byte with unit_find_text(xs, from, to, want) {
  let slen = xs.length()
  let end = if to < slen { to } else { slen }
  let n = want.length()
  if n < 2 {
    return from
  }
  for u in want {
    if u > 255 {
      return to
    }
  }
  let first = want[0].to_byte()
  let last = want[n - 1].to_byte()
  let mut i = from
  while i + n <= end {
    if xs[i] == first && xs[i + n - 1] == last {
      let mut ok = true
      for k in 1..<(n - 1) {
        if xs[i + k].to_uint() != want[k].to_uint() {
          ok = false
          break
        }
      }
      if ok {
        return i
      }
    }
    i += 1
  }
  to
}

///|
pub impl CodeUnit for UInt16 with unit_at(xs, i) {
  xs[i].to_uint()
}

///|
pub impl CodeUnit for UInt16 with unit_pairs(_xs) {
  true
}

///|
pub impl CodeUnit for UInt16 with unit_run(xs, r, class_id, from, to) {
  let slen = xs.length()
  let end = if to < slen { to } else { slen }
  let bits = r.bits
  let row = class_id.reinterpret_as_int() * 4
  if row + 4 > bits.length() {
    return from
  }
  let mut i = from
  while i < end {
    let c = xs[i].to_uint()
    if c < 256U {
      let ci = c.reinterpret_as_int()
      if ((bits[row + (ci >> 6)] >> (ci & 63)) & 1UL) == 0UL {
        return i
      }
    } else if !in_wide(r, class_id, c) {
      return i
    }
    i += 1
  }
  i
}

///|
pub impl CodeUnit for UInt16 with unit_find(xs, from, to, c) {
  if c > 0xFFFFU {
    return to
  }
  let slen = xs.length()
  let end = if to < slen { to } else { slen }
  let b = c.to_uint16()
  let mut i = from
  while i < end {
    if xs[i] == b {
      return i
    }
    i += 1
  }
  to
}

///|
pub impl CodeUnit for UInt16 with unit_find_text(xs, from, to, want) {
  let slen = xs.length()
  let end = if to < slen { to } else { slen }
  let n = want.length()
  if n < 2 {
    return from
  }
  let first = want[0]
  let last = want[n - 1]
  let mut i = from
  while i + n <= end {
    if xs[i] == first && xs[i + n - 1] == last {
      let mut ok = true
      for k in 1..<(n - 1) {
        if xs[i + k] != want[k] {
          ok = false
          break
        }
      }
      if ok {
        return i
      }
    }
    i += 1
  }
  to
}

///|
pub impl[T : CodeUnit] TextInput for ArrayView[T] with len(self) {
  self.length()
}

///|
pub impl[T : CodeUnit] TextInput for ArrayView[T] with at(self, i) {
  T::unit_at(self, i)
}

///|
pub impl[T : CodeUnit] TextInput for ArrayView[T] with pairs(self) {
  T::unit_pairs(self)
}

///|
pub impl[T : CodeUnit] TextInput for ArrayView[T] with run(
  self,
  r,
  class_id,
  from,
  to,
) {
  T::unit_run(self, r, class_id, from, to)
}

///|
pub impl[T : CodeUnit] TextInput for ArrayView[T] with find(self, from, to, c) {
  T::unit_find(self, from, to, c)
}

///|
pub impl[T : CodeUnit] TextInput for ArrayView[T] with find_text(
  self,
  from,
  to,
  want,
) {
  T::unit_find_text(self, from, to, want)
}

///|
pub impl[T : CodeUnit] TextInput for Array[T] with len(self) {
  self.length()
}

///|
pub impl[T : CodeUnit] TextInput for Array[T] with at(self, i) {
  T::unit_at(self[:], i)
}

///|
pub impl[T : CodeUnit] TextInput for Array[T] with pairs(self) {
  T::unit_pairs(self[:])
}

///|
pub impl[T : CodeUnit] TextInput for Array[T] with run(self, r, class_id, from, to) {
  T::unit_run(self[:], r, class_id, from, to)
}

///|
pub impl[T : CodeUnit] TextInput for Array[T] with find(self, from, to, c) {
  T::unit_find(self[:], from, to, c)
}

///|
pub impl[T : CodeUnit] TextInput for Array[T] with find_text(self, from, to, want) {
  T::unit_find_text(self[:], from, to, want)
}

// -- Code point helpers ------------------------------------------------------------------------

///|
fn[T : TextInput] same_text(xs : T, at : Int, want : ArrayView[UInt16]) -> Bool {
  let wlen = want.length()
  if at + wlen > xs.len() {
    return false
  }
  for i in 0..<wlen {
    if xs.at(at + i) != want[i].to_uint() {
      return false
    }
  }
  true
}

///|
/// The code point at `i`, which must be inside; half a pair is a character of its own.
fn[T : TextInput] point_at(xs : T, i : Int) -> UInt32 {
  let c = xs.at(i)
  if xs.pairs() && c >= 0xD800U && c < 0xDC00U && i + 1 < xs.len() {
    let d = xs.at(i + 1)
    if d >= 0xDC00U && d < 0xE000U {
      return 0x10000U + ((c - 0xD800U) << 10) + (d - 0xDC00U)
    }
  }
  c
}

///|
/// The code point that ends at `i`, which must not be 0.
fn[T : TextInput] point_before(xs : T, i : Int) -> UInt32 {
  let d = xs.at(i - 1)
  if xs.pairs() && d >= 0xDC00U && d < 0xE000U && i >= 2 {
    let c = xs.at(i - 2)
    if c >= 0xD800U && c < 0xDC00U {
      return 0x10000U + ((c - 0xD800U) << 10) + (d - 0xDC00U)
    }
  }
  d
}

///|
/// Whether `i` is between the halves of a surrogate pair.
fn[T : TextInput] splits_pair(xs : T, i : Int) -> Bool {
  if !xs.pairs() || i == 0 || i >= xs.len() {
    return false
  }
  let c = xs.at(i - 1)
  let d = xs.at(i)
  c >= 0xD800U && c < 0xDC00U && d >= 0xDC00U && d < 0xE000U
}

///|
priv struct Points {
  end : Int
  count : UInt32
  floor : Int
}

///|
/// A run of code points: its end, how many (`most` at most), and the place after `least` of them.
fn[T : TextInput] run_points(
  r : Regex,
  class_id : UInt32,
  xs : T,
  from : Int,
  least : UInt32,
  most : UInt32,
) -> Points {
  let mut i = from
  let mut n = 0U
  let mut floor = from
  let xlen = xs.len()
  while i < xlen && n < most {
    let c = point_at(xs, i)
    if !in_class(r, class_id, c) {
      break
    }
    i += width(c)
    n += 1U
    if n == least {
      floor = i
    }
  }
  { end: i, count: n, floor }
}
