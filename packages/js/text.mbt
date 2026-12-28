// Strings, ropes, interned atoms, and StrBuf with SandboxLimits.max_string_len enforcement.
// Ported from .upstream/blood-browser/pkg/engine/js/text.blood.

///|
const MAX_STRING : UInt32 = 0x1FFF_FFE8U

///|
const DEAD_ATOM : UInt32 = 1U

///|
let empty_string : Value = { bits: 0xFFFC_0000_0000_0002UL }

///|
const CHAR_CELLS : UInt32 = 4U

///|
priv struct Chars {
  off : UInt32
  len : UInt32
  wide : Bool
}

///|
fn Runtime::max_allowed_string_len(self : Runtime) -> UInt64 {
  let lim = if self.limits.max_string_len <= 0 {
    0UL
  } else {
    self.limits.max_string_len.to_uint64()
  }
  let max_s = MAX_STRING.to_uint64()
  if lim < max_s { lim } else { max_s }
}

///|
fn Runtime::check_string_len(
  self : Runtime,
  len : UInt64,
  wide : Bool,
) -> Unit raise Throw {
  if len > self.max_allowed_string_len() {
    raise self.range_error("Invalid string length")
  }
  let bytes = if wide { len * 2UL } else { len }
  if bytes > self.heap_limit {
    self.terminated = true
    self.termination_reason = "JavaScript heap limit exceeded"
    raise self.range_error("JavaScript heap limit exceeded")
  }
}

///|
fn Runtime::unit(self : Runtime, c : Chars, i : UInt32) -> UInt32 {
  if c.wide {
    self.wide[u32i(c.off + i)].to_uint()
  } else {
    self.latin[u32i(c.off + i)].to_uint()
  }
}

///|
fn Runtime::str_len(self : Runtime, v : Value) -> UInt32 {
  self.heap[u32i(v.ix())].to_uint()
}

///|
fn Runtime::chars(self : Runtime, v : Value) -> Chars {
  let idx = u32i(v.ix())
  let h = self.heap[idx]
  if (h & HF_ROPE) != 0UL {
    self.flatten(v.ix())
  }
  {
    off: self.heap[idx + 1].to_uint(),
    len: h.to_uint(),
    wide: (h & HF_WIDE) != 0UL,
  }
}

///|
fn Runtime::string_cell(
  self : Runtime,
  off : UInt32,
  len : UInt32,
  wide : Bool,
) -> Value {
  let at = self.alloc(2U)
  let flag = if wide { HF_WIDE } else { 0UL }
  self.heap[u32i(at)] = head(KIND_STRING, len, 2U) | flag
  self.heap[u32i(at + 1U)] = off.to_uint64()
  Value::string(at)
}

///|
fn Runtime::str_unit(self : Runtime, u : UInt32) -> Value {
  if u < 256U {
    return Value::string(CHAR_CELLS + u * 2U)
  }
  let off = i2u32(self.wide.length())
  self.wide.push(u.to_uint16())
  self.charge(2UL)
  self.string_cell(off, 1U, true)
}

///|
fn Runtime::str_latin1(self : Runtime, bytes : ArrayView[Byte]) -> Value {
  let len = bytes.length()
  if len == 0 {
    return empty_string
  }
  if len == 1 {
    return self.str_unit(bytes[0].to_uint())
  }
  let off = i2u32(self.latin.length())
  self.charge(len.to_uint64())
  for i = 0; i < len; i = i + 1 {
    self.latin.push(bytes[i])
  }
  self.string_cell(off, i2u32(len), false)
}

///|
fn Runtime::str_utf16(self : Runtime, units : ArrayView[UInt16]) -> Value {
  let len = units.length()
  if len == 0 {
    return empty_string
  }
  if len == 1 {
    return self.str_unit(units[0].to_uint())
  }
  let mut all : UInt16 = 0
  for i = 0; i < len; i = i + 1 {
    all = all | units[i]
  }
  if all < 256 {
    let off = i2u32(self.latin.length())
    self.charge(len.to_uint64())
    for i = 0; i < len; i = i + 1 {
      self.latin.push(units[i].to_byte())
    }
    return self.string_cell(off, i2u32(len), false)
  }
  let off = i2u32(self.wide.length())
  self.charge(len.to_uint64() * 2UL)
  for i = 0; i < len; i = i + 1 {
    self.wide.push(units[i])
  }
  self.string_cell(off, i2u32(len), true)
}

///|
/// Convert a MoonBit UTF-16 `String` directly into a JS string value.
pub fn Runtime::str(self : Runtime, text : String) -> Value {
  let len = text.length()
  if len == 0 {
    return empty_string
  }
  if len == 1 {
    return self.str_unit(text.code_unit_at(0).to_uint())
  }
  let mut all : UInt16 = 0
  for i = 0; i < len; i = i + 1 {
    all = all | text.code_unit_at(i)
  }
  if all < 256 {
    let off = i2u32(self.latin.length())
    self.charge(len.to_uint64())
    for i = 0; i < len; i = i + 1 {
      self.latin.push(text.code_unit_at(i).to_byte())
    }
    return self.string_cell(off, i2u32(len), false)
  }
  let off = i2u32(self.wide.length())
  self.charge(len.to_uint64() * 2UL)
  for i = 0; i < len; i = i + 1 {
    self.wide.push(text.code_unit_at(i))
  }
  self.string_cell(off, i2u32(len), true)
}

///|
fn is_ascii_bytes(b : ArrayView[Byte]) -> Bool {
  let mut all : Byte = b'\x00'
  for i = 0; i < b.length(); i = i + 1 {
    all = all | b[i]
  }
  all < b'\x80'
}

///|
fn cont_byte(b : ArrayView[Byte], i : Int) -> Bool {
  i < b.length() && (b[i] & b'\xC0') == b'\x80'
}

///|
fn tail_byte(b : ArrayView[Byte], i : Int) -> UInt32 {
  (b[i] & b'\x3F').to_uint()
}

///|
/// Build a JS string from WTF-8 bytes (preserving lone surrogates).
fn Runtime::str_wtf8(self : Runtime, b : ArrayView[Byte]) -> Value {
  if is_ascii_bytes(b) {
    return self.str_latin1(b)
  }
  let units : Array[UInt16] = Array(capacity=b.length())
  let mut i = 0
  let n = b.length()
  while i < n {
    let c = b[i].to_uint()
    if c < 0x80U {
      units.push(c.to_uint16())
      i = i + 1
    } else if c >= 0xC2U && c < 0xE0U && cont_byte(b, i + 1) {
      units.push((((c & 0x1FU) << 6) | tail_byte(b, i + 1)).to_uint16())
      i = i + 2
    } else if c >= 0xE0U &&
      c < 0xF0U &&
      cont_byte(b, i + 1) &&
      cont_byte(b, i + 2) {
      units.push(
        (((c & 0x0FU) << 12) | (tail_byte(b, i + 1) << 6) | tail_byte(b, i + 2)).to_uint16(),
      )
      i = i + 3
    } else if c >= 0xF0U &&
      c < 0xF5U &&
      cont_byte(b, i + 1) &&
      cont_byte(b, i + 2) &&
      cont_byte(b, i + 3) {
      let cp = ((c & 7U) << 18) |
        (tail_byte(b, i + 1) << 12) |
        (tail_byte(b, i + 2) << 6) |
        tail_byte(b, i + 3)
      if cp >= 0x10000U && cp < 0x110000U {
        units.push((0xD800U + ((cp - 0x10000U) >> 10)).to_uint16())
        units.push((0xDC00U + ((cp - 0x10000U) & 0x3FFU)).to_uint16())
      } else {
        units.push((0xFFFDU).to_uint16())
      }
      i = i + 4
    } else {
      units.push((0xFFFDU).to_uint16())
      i = i + 1
    }
  }
  self.str_utf16(units)
}

///|
/// Convert a JS string value to a MoonBit UTF-16 `String`.
/// Note: replaces lone surrogates with U+FFFD if `replace_lone` is true;
/// otherwise preserves exact UTF-16 code units via UTF-16LE bytes.
pub fn Runtime::to_mbt_string(
  self : Runtime,
  v : Value,
  replace_lone? : Bool = false,
) -> String {
  let c = self.chars(v)
  let len = u32i(c.len)
  if len == 0 {
    return ""
  }
  if len >= 64 {
    self.debit_work(len.to_uint64() / 16UL)
  }
  if !c.wide {
    let sb = StringBuilder(capacity=len)
    let off = u32i(c.off)
    for i = 0; i < len; i = i + 1 {
      sb.write_char(self.latin[off + i].to_int().unsafe_to_char())
    }
    return sb.to_string()
  }
  let off = u32i(c.off)
  if !replace_lone {
    let raw = FixedArray::make(len * 2, b'\x00')
    for i = 0; i < len; i = i + 1 {
      let u = self.wide[off + i].to_int()
      raw[i * 2] = (u & 0xFF).to_byte()
      raw[i * 2 + 1] = ((u >> 8) & 0xFF).to_byte()
    }
    return Bytes::from_array(raw).to_unchecked_string()
  }
  let sb = StringBuilder(capacity=len)
  let mut i = 0
  while i < len {
    let x = self.wide[off + i].to_uint()
    i = i + 1
    if x >= 0xD800U && x < 0xDC00U && i < len {
      let y = self.wide[off + i].to_uint()
      if y >= 0xDC00U && y < 0xE000U {
        i = i + 1
        let cp = 0x10000U + ((x - 0xD800U) << 10) + (y - 0xDC00U)
        sb.write_char(cp.reinterpret_as_int().unsafe_to_char())
        continue
      }
    }
    let ch = if x >= 0xD800U && x < 0xE000U { 0xFFFDU } else { x }
    sb.write_char(ch.reinterpret_as_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
/// Convert a JS string to WTF-8 bytes (lone surrogates encoded as 3-byte sequences).
fn Runtime::to_wtf8(self : Runtime, v : Value) -> Array[Byte] {
  let out : Array[Byte] = []
  let c = self.chars(v)
  self.push_utf8(c, out, true)
  out
}

///|
/// Convert a JS string to UTF-8 bytes (lone surrogates become U+FFFD).
fn Runtime::to_utf8_bytes(self : Runtime, v : Value) -> Array[Byte] {
  let out : Array[Byte] = []
  let c = self.chars(v)
  self.push_utf8(c, out, false)
  out
}

///|
fn Runtime::push_utf8(
  self : Runtime,
  c : Chars,
  out : Array[Byte],
  lone : Bool,
) -> Unit {
  let off = u32i(c.off)
  let len = u32i(c.len)
  if !c.wide {
    for i = 0; i < len; i = i + 1 {
      let x = self.latin[off + i].to_uint()
      if x < 0x80U {
        out.push(x.to_byte())
      } else {
        out.push((0xC0U | (x >> 6)).to_byte())
        out.push((0x80U | (x & 0x3FU)).to_byte())
      }
    }
    return
  }
  let mut i = 0
  while i < len {
    let x = self.wide[off + i].to_uint()
    i = i + 1
    if x < 0x80U {
      out.push(x.to_byte())
    } else if x < 0x800U {
      out.push((0xC0U | (x >> 6)).to_byte())
      out.push((0x80U | (x & 0x3FU)).to_byte())
    } else if x >= 0xD800U && x < 0xDC00U && i < len {
      let y = self.wide[off + i].to_uint()
      if y >= 0xDC00U && y < 0xE000U {
        i = i + 1
        let cp = 0x10000U + ((x - 0xD800U) << 10) + (y - 0xDC00U)
        out.push((0xF0U | (cp >> 18)).to_byte())
        out.push((0x80U | ((cp >> 12) & 0x3FU)).to_byte())
        out.push((0x80U | ((cp >> 6) & 0x3FU)).to_byte())
        out.push((0x80U | (cp & 0x3FU)).to_byte())
        continue
      }
      let z = if lone { x } else { 0xFFFDU }
      out.push((0xE0U | (z >> 12)).to_byte())
      out.push((0x80U | ((z >> 6) & 0x3FU)).to_byte())
      out.push((0x80U | (z & 0x3FU)).to_byte())
    } else {
      let z = if x >= 0xD800U && x < 0xE000U && !lone { 0xFFFDU } else { x }
      out.push((0xE0U | (z >> 12)).to_byte())
      out.push((0x80U | ((z >> 6) & 0x3FU)).to_byte())
      out.push((0x80U | (z & 0x3FU)).to_byte())
    }
  }
}

///|
/// Convert a MoonBit UTF-16 `String` to WTF-8 `Bytes`.
fn string_to_wtf8_bytes(s : String) -> Array[Byte] {
  let len = s.length()
  let out : Array[Byte] = Array(capacity=len)
  let mut i = 0
  while i < len {
    let x = s.code_unit_at(i).to_uint()
    i = i + 1
    if x < 0x80U {
      out.push(x.to_byte())
    } else if x < 0x800U {
      out.push((0xC0U | (x >> 6)).to_byte())
      out.push((0x80U | (x & 0x3FU)).to_byte())
    } else if x >= 0xD800U && x < 0xDC00U && i < len {
      let y = s.code_unit_at(i).to_uint()
      if y >= 0xDC00U && y < 0xE000U {
        i = i + 1
        let cp = 0x10000U + ((x - 0xD800U) << 10) + (y - 0xDC00U)
        out.push((0xF0U | (cp >> 18)).to_byte())
        out.push((0x80U | ((cp >> 12) & 0x3FU)).to_byte())
        out.push((0x80U | ((cp >> 6) & 0x3FU)).to_byte())
        out.push((0x80U | (cp & 0x3FU)).to_byte())
        continue
      }
      out.push((0xE0U | (x >> 12)).to_byte())
      out.push((0x80U | ((x >> 6) & 0x3FU)).to_byte())
      out.push((0x80U | (x & 0x3FU)).to_byte())
    } else {
      out.push((0xE0U | (x >> 12)).to_byte())
      out.push((0x80U | ((x >> 6) & 0x3FU)).to_byte())
      out.push((0x80U | (x & 0x3FU)).to_byte())
    }
  }
  out
}

///|
fn Runtime::append_latin(self : Runtime, off : UInt32, len : UInt32) -> Unit {
  self.charge(len.to_uint64())
  let o = u32i(off)
  let n = u32i(len)
  for i = 0; i < n; i = i + 1 {
    self.latin.push(self.latin[o + i])
  }
}

///|
fn Runtime::append_wide(self : Runtime, off : UInt32, len : UInt32) -> Unit {
  self.charge(len.to_uint64() * 2UL)
  let o = u32i(off)
  let n = u32i(len)
  for i = 0; i < n; i = i + 1 {
    self.wide.push(self.wide[o + i])
  }
}

///|
fn Runtime::append_as_wide(self : Runtime, cell : UInt32) -> Unit {
  let idx = u32i(cell)
  let h = self.heap[idx]
  let off = self.heap[idx + 1].to_uint()
  let len = h.to_uint()
  if (h & HF_WIDE) != 0UL {
    self.append_wide(off, len)
  } else {
    self.charge(len.to_uint64() * 2UL)
    let o = u32i(off)
    let n = u32i(len)
    for i = 0; i < n; i = i + 1 {
      self.wide.push(self.latin[o + i].to_uint16())
    }
  }
}

///|
fn Runtime::concat(self : Runtime, a : Value, b : Value) -> Value raise Throw {
  let ha = self.heap[u32i(a.ix())]
  let hb = self.heap[u32i(b.ix())]
  let la = ha.to_uint()
  let lb = hb.to_uint()
  if la == 0U {
    return b
  }
  if lb == 0U {
    return a
  }
  let total = la.to_uint64() + lb.to_uint64()
  let is_wide = ((ha | hb) & HF_WIDE) != 0UL
  self.check_string_len(total, is_wide)
  if ((ha | hb) & (HF_WIDE | HF_ROPE)) == 0UL {
    let oa = self.heap[u32i(a.ix() + 1U)].to_uint()
    let end = i2u32(self.latin.length())
    if oa + la == end {
      self.append_latin(self.heap[u32i(b.ix() + 1U)].to_uint(), lb)
      return self.string_cell(oa, la + lb, false)
    }
    if la + lb <= 256U {
      self.append_latin(oa, la)
      self.append_latin(self.heap[u32i(b.ix() + 1U)].to_uint(), lb)
      return self.string_cell(end, la + lb, false)
    }
  }
  if ((ha | hb) & HF_ROPE) == 0UL && is_wide {
    let oa = self.heap[u32i(a.ix() + 1U)].to_uint()
    if (ha & HF_WIDE) != 0UL &&
      oa.to_uint64() + la.to_uint64() == self.wide.length().to_uint64() {
      self.append_as_wide(b.ix())
      return self.string_cell(oa, total.to_uint(), true)
    }
    if total <= 128UL {
      let off = i2u32(self.wide.length())
      self.append_as_wide(a.ix())
      self.append_as_wide(b.ix())
      return self.string_cell(off, total.to_uint(), true)
    }
  }
  let at = self.alloc(2U)
  self.heap[u32i(at)] = head(KIND_STRING, total.to_uint(), 2U) |
    HF_ROPE |
    ((ha | hb) & HF_WIDE)
  self.heap[u32i(at + 1U)] = a.ix().to_uint64() | (b.ix().to_uint64() << 32)
  Value::string(at)
}

///|
fn Runtime::flatten(self : Runtime, cell : UInt32) -> Unit {
  let idx = u32i(cell)
  let h = self.heap[idx]
  let wide = (h & HF_WIDE) != 0UL
  let off = if wide {
    self.wide.length().to_uint64()
  } else {
    self.latin.length().to_uint64()
  }
  let todo : Array[UInt32] = []
  todo.push(cell)
  while todo.length() > 0 {
    let n = todo.length() - 1
    let c = todo[n]
    todo.truncate(n)
    let hc = self.heap[u32i(c)]
    if (hc & HF_ROPE) != 0UL {
      let w = self.heap[u32i(c + 1U)]
      todo.push((w >> 32).to_uint())
      todo.push(w.to_uint())
    } else if wide {
      self.append_as_wide(c)
    } else {
      self.append_latin(self.heap[u32i(c + 1U)].to_uint(), hc.to_uint())
    }
  }
  self.heap[idx] = h & HF_ROPE.lnot()
  self.heap[idx + 1] = off
  let len = h.to_uint().to_uint64()
  if len >= 64UL {
    self.debit_work(len / 16UL)
  }
}

///|
fn Runtime::substring(
  self : Runtime,
  v : Value,
  from : UInt32,
  to : UInt32,
) -> Value {
  if to <= from {
    return empty_string
  }
  let c = self.chars(v)
  if from == 0U && to == c.len {
    return v
  }
  if to - from == 1U {
    return self.str_unit(self.unit(c, from))
  }
  self.string_cell(c.off + from, to - from, c.wide)
}

///|
fn Runtime::str_eq(self : Runtime, a : Value, b : Value) -> Bool {
  if a.bits == b.bits {
    return true
  }
  let ha = self.heap[u32i(a.ix())]
  let hb = self.heap[u32i(b.ix())]
  if ha.to_uint() != hb.to_uint() || (ha & hb & HF_ATOM) != 0UL {
    return false
  }
  let x = self.chars(a)
  let y = self.chars(b)
  let n = u32i(x.len)
  if !x.wide && !y.wide {
    let ox = u32i(x.off)
    let oy = u32i(y.off)
    for i = 0; i < n; i = i + 1 {
      if self.latin[ox + i] != self.latin[oy + i] {
        if i >= 64 {
          self.debit_work(i.to_uint64() / 16UL)
        }
        return false
      }
    }
    if n >= 64 {
      self.debit_work(n.to_uint64() / 16UL)
    }
    return true
  }
  for i = 0U; i < x.len; i = i + 1U {
    if self.unit(x, i) != self.unit(y, i) {
      if i >= 64U {
        self.debit_work(i.to_uint64() / 16UL)
      }
      return false
    }
  }
  if n >= 64 {
    self.debit_work(n.to_uint64() / 16UL)
  }
  true
}

///|
/// Order strings by UTF-16 code units: <0, 0, >0.
fn Runtime::str_cmp(self : Runtime, a : Value, b : Value) -> Int {
  if a.bits == b.bits {
    return 0
  }
  let x = self.chars(a)
  let y = self.chars(b)
  let n = if x.len < y.len { x.len } else { y.len }
  for i = 0U; i < n; i = i + 1U {
    let p = self.unit(x, i)
    let q = self.unit(y, i)
    if p != q {
      if i >= 64U {
        self.debit_work(i.to_uint64() / 16UL)
      }
      return if p < q { -1 } else { 1 }
    }
  }
  if n >= 64U {
    self.debit_work(n.to_uint64() / 16UL)
  }
  if x.len < y.len {
    -1
  } else if x.len > y.len {
    1
  } else {
    0
  }
}

///|
fn hash_latin(b : ArrayView[Byte]) -> UInt32 {
  let mut h : UInt32 = 0x811C_9DC5U
  for i = 0; i < b.length(); i = i + 1 {
    h = (h ^ b[i].to_uint()) * 0x0100_0193U
  }
  h
}

///|
fn Runtime::str_hash(self : Runtime, v : Value) -> UInt32 {
  let c = self.chars(v)
  let idx = u32i(v.ix())
  let known = (self.heap[idx + 1] >> 32).to_uint()
  if known != 0U {
    return known
  }
  let mut h : UInt32 = 0x811C_9DC5U
  let off = u32i(c.off)
  let len = u32i(c.len)
  if c.wide {
    for i = 0; i < len; i = i + 1 {
      h = (h ^ self.wide[off + i].to_uint()) * 0x0100_0193U
    }
  } else {
    for i = 0; i < len; i = i + 1 {
      h = (h ^ self.latin[off + i].to_uint()) * 0x0100_0193U
    }
  }
  if len >= 64 {
    self.debit_work(len.to_uint64() / 16UL)
  }
  h = h ^ (h >> 15)
  if h == 0U {
    h = 1U
  }
  self.heap[idx + 1] = c.off.to_uint64() | (h.to_uint64() << 32)
  h
}

///|
fn Runtime::index_of_chars(self : Runtime, c : Chars) -> UInt32 {
  if c.len == 0U || c.len > 10U {
    return NIL
  }
  let d = self.unit(c, 0U)
  if d < 48U || d > 57U || (d == 48U && c.len > 1U) {
    return NIL
  }
  let mut n = 0UL
  for i = 0U; i < c.len; i = i + 1U {
    let u = self.unit(c, i)
    if u < 48U || u > 57U {
      return NIL
    }
    n = n * 10UL + (u - 48U).to_uint64()
  }
  if n < 0xFFFF_FFFFUL {
    n.to_uint()
  } else {
    NIL
  }
}

///|
fn Runtime::key_of(self : Runtime, v : Value) -> Key {
  if (self.heap[u32i(v.ix())] & HF_ATOM) != 0UL {
    return { bits: v.bits }
  }
  let c = self.chars(v)
  let idx = self.index_of_chars(c)
  if idx != NIL {
    return Key::index(idx)
  }
  { bits: Value::string(self.intern(v.ix())).bits }
}

///|
pub fn Runtime::key(self : Runtime, name : String) -> Key {
  let len = name.length()
  let mut ascii = true
  for i = 0; i < len; i = i + 1 {
    if name.code_unit_at(i) >= 128 {
      ascii = false
      break
    }
  }
  if ascii {
    let bytes : Array[Byte] = Array(capacity=len)
    for i = 0; i < len; i = i + 1 {
      bytes.push(name.code_unit_at(i).to_byte())
    }
    match self.find_key(bytes) {
      Some(k) => return k
      None => ()
    }
  }
  let v = self.str(name)
  self.key_of(v)
}

///|
fn Runtime::find_key(self : Runtime, b : ArrayView[Byte]) -> Key? {
  let mut h = hash_latin(b)
  h = h ^ (h >> 15)
  if h == 0U {
    h = 1U
  }
  let mask = self.atoms.length() - 1
  let mut i = u32i(h) & mask
  let blen = b.length()
  while self.atoms[i] != 0U {
    let c = self.atoms[i]
    if c != DEAD_ATOM {
      let ci = u32i(c)
      let hc = self.heap[ci]
      if (self.heap[ci + 1] >> 32).to_uint() == h &&
        u32i(hc.to_uint()) == blen &&
        (hc & HF_WIDE) == 0UL {
        let off = u32i(self.heap[ci + 1].to_uint())
        let mut eq = true
        for k = 0; k < blen; k = k + 1 {
          if self.latin[off + k] != b[k] {
            eq = false
            break
          }
        }
        if eq {
          return Some({ bits: Value::string(c).bits })
        }
      }
    }
    i = (i + 1) & mask
  }
  None
}

///|
fn Runtime::intern(self : Runtime, s : UInt32) -> UInt32 {
  let v = Value::string(s)
  let h = self.str_hash(v)
  if (self.atom_count + 1UL) * 2UL > self.atoms.length().to_uint64() {
    self.grow_atoms()
  }
  let mask = self.atoms.length() - 1
  let mut i = u32i(h) & mask
  let mut hole = -1
  while self.atoms[i] != 0U {
    let c = self.atoms[i]
    if c == DEAD_ATOM {
      if hole == -1 {
        hole = i
      }
    } else if (self.heap[u32i(c + 1U)] >> 32).to_uint() == h &&
      self.str_eq(Value::string(c), v) {
      return c
    }
    i = (i + 1) & mask
  }
  if hole == -1 {
    hole = i
    self.atom_count = self.atom_count + 1UL
  }
  self.atoms[hole] = s
  self.heap[u32i(s)] = self.heap[u32i(s)] | HF_ATOM
  s
}

///|
fn Runtime::grow_atoms(self : Runtime) -> Unit {
  let mut live = 0UL
  for i = 0; i < self.atoms.length(); i = i + 1 {
    if self.atoms[i] > DEAD_ATOM {
      live = live + 1UL
    }
  }
  let mut size = self.atoms.length()
  while live * 3UL > size.to_uint64() {
    size = size * 2
  }
  let old = self.atoms
  let old_len = old.length()
  self.atoms = Array::make(size, 0U)
  let mask = size - 1
  for i = 0; i < old_len; i = i + 1 {
    let c = old[i]
    if c <= DEAD_ATOM {
      continue
    }
    let mut j = (self.heap[u32i(c + 1U)] >> 32).to_int() & mask
    while self.atoms[j] != 0U {
      j = (j + 1) & mask
    }
    self.atoms[j] = c
  }
  if size > old_len {
    self.charge_metadata((size - old_len).to_uint64() * 4UL)
  }
  if old_len >= 256 {
    self.debit_work(old_len.to_uint64() / 16UL)
  }
  self.atom_count = live
}

///|
fn Runtime::key_value(self : Runtime, k : Key) -> Value {
  if k.is_index() {
    self.str_uint(k.ix().to_uint64())
  } else {
    { bits: k.bits }
  }
}

///|
fn Runtime::str_uint(self : Runtime, n : UInt64) -> Value {
  if n < 10UL {
    return Value::string(CHAR_CELLS + (48U + n.to_uint()) * 2U)
  }
  let buf : Array[Byte] = Array::make(20, b'\x00')
  let mut i = 20
  let mut x = n
  while x > 0UL {
    i = i - 1
    buf[i] = (48UL + x % 10UL).to_byte()
    x = x / 10UL
  }
  self.str_latin1(buf[i:20])
}

///|
priv struct StrBuf {
  latin : Array[Byte]
  wide : Array[UInt16]
  mut is_wide : Bool
}

///|
fn StrBuf::new() -> StrBuf {
  { latin: [], wide: [], is_wide: false }
}

///|
fn StrBuf::len(self : StrBuf) -> Int {
  if self.is_wide {
    self.wide.length()
  } else {
    self.latin.length()
  }
}

///|
fn StrBuf::widen(self : StrBuf) -> Unit {
  if self.is_wide {
    return
  }
  self.is_wide = true
  for i = 0; i < self.latin.length(); i = i + 1 {
    self.wide.push(self.latin[i].to_uint16())
  }
}

///|
fn StrBuf::push_unit(self : StrBuf, u : UInt32) -> Unit {
  if u >= 256U {
    self.widen()
  }
  if self.is_wide {
    self.wide.push(u.to_uint16())
  } else {
    self.latin.push(u.to_byte())
  }
}

///|
fn StrBuf::push_code_point(self : StrBuf, cp : UInt32) -> Unit {
  if cp >= 0x10000U {
    self.push_unit(0xD800U + ((cp - 0x10000U) >> 10))
    self.push_unit(0xDC00U + ((cp - 0x10000U) & 0x3FFU))
  } else {
    self.push_unit(cp)
  }
}

///|
fn StrBuf::push_ascii(self : StrBuf, s : String) -> Unit {
  let n = s.length()
  if self.is_wide {
    for i = 0; i < n; i = i + 1 {
      self.wide.push(s.code_unit_at(i))
    }
  } else {
    for i = 0; i < n; i = i + 1 {
      self.latin.push(s.code_unit_at(i).to_byte())
    }
  }
}

///|
fn StrBuf::push_chars(
  self : StrBuf,
  rt : Runtime,
  c : Chars,
  from : UInt32,
  to : UInt32,
) -> Unit {
  if to <= from {
    return
  }
  let cnt = (to - from).to_uint64()
  if cnt >= 64UL {
    rt.debit_work(cnt / 16UL)
  }
  let start = u32i(c.off + from)
  let end = u32i(c.off + to)
  if c.wide {
    self.widen()
    for i = start; i < end; i = i + 1 {
      self.wide.push(rt.wide[i])
    }
  } else if self.is_wide {
    for i = start; i < end; i = i + 1 {
      self.wide.push(rt.latin[i].to_uint16())
    }
  } else {
    for i = start; i < end; i = i + 1 {
      self.latin.push(rt.latin[i])
    }
  }
}

///|
fn StrBuf::push_value(self : StrBuf, rt : Runtime, v : Value) -> Unit {
  let c = rt.chars(v)
  self.push_chars(rt, c, 0U, c.len)
}

///|
fn Runtime::build_str(self : Runtime, b : StrBuf) -> Value {
  if b.is_wide {
    self.str_utf16(b.wide)
  } else {
    self.str_latin1(b.latin)
  }
}
