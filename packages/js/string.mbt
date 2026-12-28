// Non-RegExp String methods. All indices and lengths are UTF-16 code units.
// Enforces SandboxLimits before allocating strings.
// Ported from .upstream/blood-browser/pkg/engine/js/string.blood.

///|
let html_tags : ReadOnlyArray[String] = [
  "a", "big", "blink", "b", "tt", "font", "font", "i", "a", "small", "strike",
  "sub", "sup",
]

///|
fn Runtime::install_strings(self : Runtime) -> Unit {
  let m = self.add_mod({ f: string_dispatch })
  let p = self.new_object_with(self.proto(P_OBJECT), CLASS_STRING, 1U)
  self.set_hidden(p, 0U, empty_string)
  self.set_intrinsic(P_STRING, p)
  let ctor = self.new_ctor(m, 0U, "String", 1U, p)
  self.define_global("String", ctor)
  self.install(ctor, m, [
    def_method("fromCharCode", 1U, len=1U),
    def_method("fromCodePoint", 2U, len=1U),
    def_method("raw", 3U, len=1U),
  ])
  self.install(p, m, [
    def_method("toString", 5U),
    def_method("valueOf", 6U),
    def_method("at", 7U, len=1U),
    def_method("charAt", 8U, len=1U),
    def_method("charCodeAt", 9U, len=1U),
    def_method("codePointAt", 10U, len=1U),
    def_method("concat", 11U, len=1U),
    def_method("endsWith", 12U, len=1U),
    def_method("includes", 13U, len=1U),
    def_method("indexOf", 14U, len=1U),
    def_method("lastIndexOf", 15U, len=1U),
    def_method("startsWith", 16U, len=1U),
    def_method("localeCompare", 17U, len=1U),
    def_method("normalize", 18U),
    def_method("padEnd", 19U, len=1U),
    def_method("padStart", 20U, len=1U),
    def_method("repeat", 21U, len=1U),
    def_method("slice", 22U, len=2U),
    def_method("substr", 23U, len=2U),
    def_method("substring", 24U, len=2U),
    def_method("toLocaleLowerCase", 25U),
    def_method("toLocaleUpperCase", 26U),
    def_method("toLowerCase", 27U),
    def_method("toUpperCase", 28U),
    def_method("trim", 29U),
    def_method("trimEnd", 30U),
    def_method("trimStart", 31U),
    def_method("isWellFormed", 32U),
    def_method("toWellFormed", 33U),
    def_method("anchor", 35U, len=1U),
    def_method("big", 36U),
    def_method("blink", 37U),
    def_method("bold", 38U),
    def_method("fixed", 39U),
    def_method("fontcolor", 40U, len=1U),
    def_method("fontsize", 41U, len=1U),
    def_method("italics", 42U),
    def_method("link", 43U, len=1U),
    def_method("small", 44U),
    def_method("strike", 45U),
    def_method("sub", 46U),
    def_method("sup", 47U),
  ])
  let trim_start = try {
    self.get_str(p, "trimStart")
  } catch {
    _ => val_undefined
  }
  self.define_flags(p, self.key("trimLeft"), trim_start, HIDDEN)
  let trim_end = try {
    self.get_str(p, "trimEnd")
  } catch {
    _ => val_undefined
  }
  self.define_flags(p, self.key("trimRight"), trim_end, HIDDEN)
}

///|
fn string_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let v = try {
    rt.string_call(id, { base, argc })
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
fn clamp_u32(v : Double, hi : UInt32) -> UInt32 {
  if !(v > 0.0) {
    0U
  } else if v >= hi.to_double() {
    hi
  } else {
    v.to_uint()
  }
}

///|
fn Runtime::string_static(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let first = self.arg(a, 0U)
  if id == 0U {
    if first.is_symbol() && self.new_target.is_undefined() {
      return self.describe_symbol(first)
    }
    let s = if a.argc == 0U { empty_string } else { self.to_string(first) }
    if self.new_target.is_undefined() {
      return s
    }
    let p = self.proto_from_new_target(P_STRING)
    let obj = self.new_object_with(p, CLASS_STRING, 1U)
    self.set_hidden(obj, 0U, s)
    return obj
  }
  let b = StrBuf::new()
  if id == 3U {
    let template = self.to_object(first)
    let raw = self.get_str(template, "raw")
    let o = self.to_object(raw)
    let len = self.length_of(o)
    let argc_u64 = a.argc.to_uint64()
    for i = 0UL; i < len; i = i + 1UL {
      if i % 1024UL == 0UL {
        self.poll()
      }
      if i != 0UL && i < argc_u64 {
        let sub = self.to_string(self.arg(a, i.to_uint()))
        self.append_string(b, sub)
      }
      let k = self.key_at(i)
      let elem = self.get(o, k)
      let s = self.to_string(elem)
      self.append_string(b, s)
    }
  } else {
    let max_len = self.max_allowed_string_len()
    self.check_string_len(a.argc.to_uint64(), false)
    for i = 0U; i < a.argc; i = i + 1U {
      if (i & 1023U) == 0U {
        self.poll()
      }
      let v = self.arg(a, i)
      if id == 1U {
        if b.len().to_uint64() + 1UL > max_len {
          raise self.range_error("Invalid string length")
        }
        b.push_unit(self.to_uint32(v) & 65535U)
      } else {
        let x = self.to_number(v)
        if !(x >= 0.0 && x <= 1114111.0) || x.trunc() != x {
          raise self.range_error("Invalid code point")
        }
        let cp = x.to_uint()
        let add = if cp >= 65536U { 2UL } else { 1UL }
        if b.len().to_uint64() + add > max_len {
          raise self.range_error("Invalid string length")
        }
        b.push_code_point(cp)
      }
    }
  }
  self.check_string_len(b.len().to_uint64(), b.is_wide)
  self.build_str(b)
}

///|
fn Runtime::append_string(
  self : Runtime,
  b : StrBuf,
  s : Value,
) -> Unit raise Throw {
  let sl = self.str_len(s).to_uint64()
  let new_len = b.len().to_uint64() + sl
  let will_be_wide = b.is_wide || (self.heap[u32i(s.ix())] & HF_WIDE) != 0UL
  self.check_string_len(new_len, will_be_wide)
  b.push_value(self, s)
}

///|
fn Runtime::string_point(self : Runtime, c : Chars, i : UInt32) -> UInt32 {
  let u = self.unit(c, i)
  if u >= 0xD800U && u <= 0xDBFFU && i + 1U < c.len {
    let v = self.unit(c, i + 1U)
    if v >= 0xDC00U && v <= 0xDFFFU {
      return 65536U + ((u - 0xD800U) << 10) + v - 0xDC00U
    }
  }
  u
}

///|
fn Runtime::string_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  if id <= 3U {
    return self.string_static(id, a)
  }
  let receiver = self.this_val(a)
  if id <= 6U {
    if receiver.is_string() {
      return receiver
    }
    if self.class_of(receiver) == CLASS_STRING {
      return self.hidden(receiver, 0U)
    }
    raise self.type_error("String method requires a string")
  }
  if receiver.is_nullish() {
    raise self.type_error("Cannot convert null or undefined")
  }
  let s = self.to_string(receiver)
  let arg = self.arg(a, 0U)
  let arg2 = self.arg(a, 1U)
  let len = self.str_len(s)
  if id <= 10U {
    let mut n = self.to_integer(arg)
    if id == 7U && n < 0.0 {
      n = n + len.to_double()
    }
    if n < 0.0 || n >= len.to_double() {
      return if id == 8U {
        empty_string
      } else if id == 9U {
        val_nan
      } else {
        val_undefined
      }
    }
    let c = self.chars(s)
    let i = n.to_uint()
    if id == 10U {
      return Value::int(self.string_point(c, i).reinterpret_as_int())
    }
    let u = self.unit(c, i)
    return if id == 9U {
      Value::int(u.reinterpret_as_int())
    } else {
      self.str_unit(u)
    }
  }
  if id == 11U {
    let mut result = s
    for i = 0U; i < a.argc; i = i + 1U {
      if (i & 255U) == 0U {
        self.poll()
      }
      let t = self.to_string(self.arg(a, i))
      result = self.concat(result, t)
    }
    return result
  }
  if id <= 17U {
    return self.string_search(id, s, arg, arg2)
  }
  if id == 18U || (id >= 25U && id <= 28U) {
    return self.unicode_map(id, s, arg)
  }
  if id <= 21U {
    return self.string_pad(id, s, arg, arg2)
  }
  if id <= 24U {
    let start = self.to_integer(arg)
    let end = if arg2.is_undefined() {
      len.to_double()
    } else {
      self.to_integer(arg2)
    }
    if id == 24U {
      let x = clamp_u32(start, len)
      let y = clamp_u32(end, len)
      let lo = if x < y { x } else { y }
      let hi = if x > y { x } else { y }
      return self.substring(s, lo, hi)
    }
    let x = @num.relative_index(start, len.to_uint64()).to_uint()
    let y = if id == 22U {
      @num.relative_index(end, len.to_uint64()).to_uint()
    } else {
      x + clamp_u32(end, len - x)
    }
    return self.substring(s, x, y)
  }
  let c = self.chars(s)
  if id <= 31U {
    let mut x = 0U
    let mut y = len
    if id != 30U {
      while x < y && @num.is_space(self.unit(c, x)) {
        if (x & 4095U) == 0U {
          self.poll()
        }
        x = x + 1U
      }
    }
    if id != 31U {
      while y > x && @num.is_space(self.unit(c, y - 1U)) {
        if (y & 4095U) == 0U {
          self.poll()
        }
        y = y - 1U
      }
    }
    return self.substring(s, x, y)
  }
  if id <= 33U {
    let mut i = 0U
    let b = StrBuf::new()
    let mut begin = 0U
    while i < len {
      if (i & 1023U) == 0U {
        self.poll()
      }
      let cp = self.string_point(c, i)
      if cp >= 0xD800U && cp <= 0xDFFFU {
        if id == 32U {
          return val_false
        }
        b.push_chars(self, c, begin, i)
        b.push_unit(0xFFFDU)
        begin = i + 1U
      }
      i = i + (if cp >= 65536U { 2U } else { 1U })
    }
    if id == 32U {
      return val_true
    }
    if begin == 0U {
      return s
    }
    b.push_chars(self, c, begin, len)
    self.check_string_len(b.len().to_uint64(), b.is_wide)
    return self.build_str(b)
  }
  self.string_html(id - 35U, s, arg)
}

///|
fn Runtime::string_pad(
  self : Runtime,
  id : UInt32,
  s : Value,
  count : Value,
  pad : Value,
) -> Value raise Throw {
  let len = self.str_len(s).to_uint64()
  let mut n = 0UL
  let mut fill = s
  let max_len = self.max_allowed_string_len()
  if id == 21U {
    let times = self.to_integer(count)
    if times < 0.0 || times == @num.inf {
      raise self.range_error("Invalid repeat count")
    }
    if times == 0.0 || len == 0UL {
      return empty_string
    }
    if times > max_len.to_double() {
      raise self.range_error("Invalid string length")
    }
    let times_u = times.to_uint64()
    if times_u > max_len / len {
      raise self.range_error("Invalid string length")
    }
    n = len * times_u
  } else {
    let target = self.to_length(count)
    if target <= len {
      return s
    }
    fill = if pad.is_undefined() {
      self.str_unit(32U)
    } else {
      self.to_string(pad)
    }
    if self.str_len(fill) == 0U {
      return s
    }
    n = target - len
  }
  let total = n + (if id == 21U { 0UL } else { len })
  let is_wide = (
      (self.heap[u32i(s.ix())] | self.heap[u32i(fill.ix())]) & HF_WIDE
    ) !=
    0UL
  self.check_string_len(total, is_wide)
  let fill_len = self.str_len(fill).to_uint64()
  let mut result = empty_string
  let tail = self.substring(fill, 0U, (n % fill_len).to_uint())
  let mut copies = n / fill_len
  while copies > 0UL {
    self.poll()
    if (copies & 1UL) != 0UL {
      result = self.concat(result, fill)
    }
    copies = copies >> 1
    if copies > 0UL {
      fill = self.concat(fill, fill)
    }
  }
  result = self.concat(result, tail)
  if id == 21U {
    return result
  }
  if id == 19U {
    self.concat(s, result)
  } else {
    self.concat(result, s)
  }
}

///|
fn Runtime::match_units(
  self : Runtime,
  c : Chars,
  pattern : Chars,
  at : UInt32,
) -> Bool {
  if pattern.len > c.len - at {
    return false
  }
  if !c.wide && !pattern.wide {
    let ox = u32i(c.off + at)
    let oy = u32i(pattern.off)
    let n = u32i(pattern.len)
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
  for i = 0U; i < pattern.len; i = i + 1U {
    if self.unit(c, at + i) != self.unit(pattern, i) {
      if i >= 64U {
        self.debit_work(i.to_uint64() / 16UL)
      }
      return false
    }
  }
  if pattern.len >= 64U {
    self.debit_work(pattern.len.to_uint64() / 16UL)
  }
  true
}

///|
fn Runtime::string_search(
  self : Runtime,
  id : UInt32,
  s : Value,
  arg : Value,
  pos : Value,
) -> Value raise Throw {
  if (id == 12U || id == 13U || id == 16U) && arg.is_object() {
    let marker = self.get(arg, sym_at_match)
    let is_rx = if marker.is_undefined() {
      self.class_of(arg) == CLASS_REGEXP
    } else {
      self.truthy(marker)
    }
    if is_rx {
      raise self.type_error("Expected a non-RegExp argument")
    }
  }
  let needle = self.to_string(arg)
  if id == 17U {
    return Value::int(self.str_cmp(s, needle))
  }
  let len = self.str_len(s)
  let n = self.to_number(pos)
  let start = if (id == 12U && pos.is_undefined()) ||
    (id == 15U && n.is_nan()) {
    len
  } else {
    clamp_u32(n, len)
  }
  let c = self.chars(s)
  let pat = self.chars(needle)
  if id == 12U {
    return Value::bool(
      start >= pat.len && self.match_units(c, pat, start - pat.len),
    )
  }
  if id == 16U {
    return Value::bool(self.match_units(c, pat, start))
  }
  let absent = if id == 13U { val_false } else { Value::int(-1) }
  if pat.len > len {
    return absent
  }
  let last = len - pat.len
  if id != 15U {
    if start > last {
      return absent
    }
    let found = match self.find_text(c, pat, start) {
      At(i) => i.reinterpret_as_int()
      Nowhere => -1
      Slow(from) => self.search_linear(c, pat, from, false)
    }
    return if id == 13U { Value::bool(found >= 0) } else { Value::int(found) }
  }
  // Long, repetitive needles otherwise take quadratic time.
  if pat.len >= 32U && last >= 64U {
    return Value::int(self.search_linear(c, pat, start, true))
  }
  let mut i = if start < last { start } else { last }
  let mut steps = 0UL
  while true {
    if self.match_units(c, pat, i) {
      let rem = steps & 1023UL
      if rem >= 64UL {
        self.poll_work(rem / 8UL)
      }
      return Value::int(i.reinterpret_as_int())
    }
    steps = steps + 1UL
    if (steps & 1023UL) == 0UL {
      self.poll_work(128UL)
    }
    if i == 0U {
      let rem = steps & 1023UL
      if rem >= 64UL {
        self.poll_work(rem / 8UL)
      }
      return absent
    }
    i = i - 1U
  }
  absent
}

///|
/// Safe chunk split boundary for Unicode normalization / case mapping so large
/// inputs (e.g. `"\uFDFA".repeat(16e6).normalize("NFKD")`) fail `max_string_len`
/// after at most one bounded chunk (~150 KiB) without altering normalization or
/// context-sensitive casing semantics (Greek final sigma, Lithuanian/Turkish,
/// or compatibility marks like halfwidth Katakana dakuten U+FF9E/U+FF9F).
fn is_safe_unicode_chunk_boundary(
  id : UInt32,
  opt : String,
  prev_cp : UInt32,
  cp : UInt32,
) -> Bool {
  if @unorm.combining_class(cp) != b'\x00' {
    return false
  }
  if id == 18U {
    if opt == "NFD" {
      // Canonical decomposition + ordering never crosses any ccc == 0 starter.
      return true
    }
    if opt == "NFKD" {
      // Avoid compatibility characters whose NFKD starts with a combining mark
      // (e.g. U+FF9E/U+FF9F halfwidth kana marks, spacing accents, Arabic forms).
      return cp < 0x0300U ||
        (cp >= 0x4E00U && cp <= 0x9FFFU) ||
        (cp >= 0xFB50U && cp <= 0xFDFFU)
    }
    // For NFC/NFKC: ASCII (<0x80), CJK Unified Ideographs, and Arabic
    // Presentation Forms-A (0xFB50..0xFDFF) never compose onto a preceding
    // starter and never decompose to a leading combining mark.
    return cp < 0x80U ||
      (cp >= 0x4E00U && cp <= 0x9FFFU) ||
      (cp >= 0xFB50U && cp <= 0xFDFFU)
  }
  // For case mapping: never break before or right after Greek Sigma (final sigma
  // depends on both preceding and following cased characters) or Turkish/Lithuanian
  // context-sensitive I/J characters, and never before combining/case-ignorable marks.
  let prev_sensitive = prev_cp == 0x03A3U ||
    prev_cp == 0x03C3U ||
    prev_cp == 0x03C2U ||
    prev_cp == 0x0049U ||
    prev_cp == 0x004AU ||
    prev_cp == 0x0069U ||
    prev_cp == 0x006AU ||
    prev_cp == 0x012EU ||
    prev_cp == 0x012FU ||
    prev_cp == 0x0130U ||
    prev_cp == 0x00CCU ||
    prev_cp == 0x00CDU ||
    prev_cp == 0x0128U
  let cur_sensitive = cp == 0x03A3U ||
    cp == 0x03C3U ||
    cp == 0x03C2U ||
    (cp >= 0x0300U && cp <= 0x036FU)
  !prev_sensitive && !cur_sensitive && (!@unorm.is_cased(prev_cp) || cp < 0x80U)
}

///|
fn Runtime::unicode_map_segment(
  self : Runtime,
  id : UInt32,
  opt : String,
  s : Value,
  start : UInt32,
  end : UInt32,
  b : StrBuf,
  max_len : UInt64,
) -> Unit raise Throw {
  if end <= start {
    return
  }
  let seg_len = (end - start).to_uint64()
  // Cap any unsplit non-starter run before passing it to `@unorm` so a string
  // of millions of combining marks cannot bypass `heap_limit` in native memory.
  let max_chunk = if self.heap_limit / 32UL < max_len {
    let h = self.heap_limit / 32UL
    if h < 1024UL { 1024UL } else { h }
  } else {
    max_len
  }
  if seg_len > max_chunk {
    raise self.range_error("Invalid string length")
  }
  self.poll_work(1UL + seg_len / 4UL)
  let sub = self.substring(s, start, end)
  let text = self.to_mbt_string(sub)
  let mapped = match id {
    25U | 27U => @unorm.lower_locale(text, opt)
    26U | 28U => @unorm.upper_locale(text, opt)
    _ =>
      match opt {
        "NFD" => @unorm.nfd(text)
        "NFKC" => @unorm.nfkc(text)
        "NFKD" => @unorm.nfkd(text)
        _ => @unorm.nfc(text)
      }
  }
  let mlen = mapped.length()
  if b.len().to_uint64() + mlen.to_uint64() > max_len {
    raise self.range_error("Invalid string length")
  }
  for k = 0; k < mlen; k = k + 1 {
    b.push_unit(mapped.code_unit_at(k).to_uint())
  }
}

///|
/// @unorm takes Unicode scalar strings. Split at lone surrogates and at safe
/// starter boundaries every ~4,096 code units so high-expansion forms like NFKD
/// check `max_string_len` incrementally without materializing huge temporary buffers.
fn Runtime::unicode_map(
  self : Runtime,
  id : UInt32,
  s : Value,
  arg : Value,
) -> Value raise Throw {
  let opt = if id == 18U {
    if arg.is_undefined() { "NFC" } else { self.to_text(arg) }
  } else if (id == 25U || id == 26U) && arg.is_string() {
    self.to_mbt_string(arg, replace_lone=true)
  } else {
    ""
  }
  if id == 18U &&
    opt != "NFC" &&
    opt != "NFD" &&
    opt != "NFKC" &&
    opt != "NFKD" {
    raise self.range_error("Invalid normalization form")
  }
  let c = self.chars(s)
  let max_len = self.max_allowed_string_len()
  if id == 18U && (opt == "NFD" || opt == "NFKD") && c.len.to_uint64() > max_len {
    raise self.range_error("Invalid string length")
  }
  let b = StrBuf::new()
  let mut i = 0U
  let mut start = 0U
  let mut prev_cp = 0U
  let mut scanned = 0UL
  while i <= c.len {
    scanned = scanned + 1UL
    if (scanned & 1023UL) == 0UL {
      self.poll_work(64UL)
    }
    let cp = if i < c.len { self.string_point(c, i) } else { 0U }
    if i == c.len || (cp >= 0xD800U && cp <= 0xDFFFU) {
      self.unicode_map_segment(id, opt, s, start, i, b, max_len)
      if i < c.len {
        if b.len().to_uint64() + 1UL > max_len {
          raise self.range_error("Invalid string length")
        }
        b.push_unit(cp)
      }
      start = i + 1U
    } else if i > start &&
      i - start >= 4096U &&
      is_safe_unicode_chunk_boundary(id, opt, prev_cp, cp) {
      self.unicode_map_segment(id, opt, s, start, i, b, max_len)
      start = i
    }
    prev_cp = cp
    i = i + (if cp >= 65536U { 2U } else { 1U })
  }
  self.check_string_len(b.len().to_uint64(), b.is_wide)
  self.build_str(b)
}

///|
fn Runtime::string_html(
  self : Runtime,
  index : UInt32,
  s : Value,
  arg : Value,
) -> Value raise Throw {
  let tag = html_tags[u32i(index)]
  let attr = match index {
    0U => "name"
    5U => "color"
    6U => "size"
    8U => "href"
    _ => ""
  }
  let max_len = self.max_allowed_string_len()
  let b = StrBuf::new()
  b.push_ascii("<")
  b.push_ascii(tag)
  if attr != "" {
    b.push_ascii(" ")
    b.push_ascii(attr)
    b.push_ascii("=\"")
    let x = self.to_string(arg)
    let c = self.chars(x)
    for i = 0U; i < c.len; i = i + 1U {
      if (i & 1023U) == 0U {
        self.poll()
      }
      let ch = self.unit(c, i)
      let add = if ch == 34U { 6UL } else { 1UL }
      if b.len().to_uint64() + add > max_len {
        raise self.range_error("Invalid string length")
      }
      if ch == 34U {
        b.push_ascii("&quot;")
      } else {
        b.push_unit(ch)
      }
    }
    b.push_unit(34U)
  }
  b.push_unit(62U)
  self.append_string(b, s)
  let tail_len = 3UL + tag.length().to_uint64()
  if b.len().to_uint64() + tail_len > max_len {
    raise self.range_error("Invalid string length")
  }
  b.push_ascii("</")
  b.push_ascii(tag)
  b.push_unit(62U)
  self.check_string_len(b.len().to_uint64(), b.is_wide)
  self.build_str(b)
}

///|
/// Prefix function for UTF-16 units (KMP). For lastIndexOf scan forward up
/// through the last possible matching end and retain overlapping hits.
fn Runtime::search_linear(
  self : Runtime,
  text : Chars,
  pat : Chars,
  start : UInt32,
  reverse : Bool,
) -> Int raise Throw {
  let first = if reverse { 0U } else { start }
  let end = if reverse {
    let s = start.to_uint64() + pat.len.to_uint64()
    if s < text.len.to_uint64() { s.to_uint() } else { text.len }
  } else {
    text.len
  }
  if end < first || end - first < pat.len {
    return -1
  }
  if pat.len.to_uint64() * 4UL > self.heap_limit {
    raise self.range_error("Search pattern too long")
  }
  let prefix : Array[UInt32] = Array::make(u32i(pat.len), 0U)
  let mut k = 0U
  for i = 1U; i < pat.len; i = i + 1U {
    let c = self.unit(pat, i)
    while k != 0U && c != self.unit(pat, k) {
      k = prefix[u32i(k - 1U)]
    }
    if c == self.unit(pat, k) {
      k = k + 1U
    }
    prefix[u32i(i)] = k
    if (i & 1023U) == 0U {
      self.poll_work(128UL)
    }
  }
  let rem_p = pat.len.to_uint64() & 1023UL
  if rem_p >= 64UL {
    self.poll_work(rem_p / 8UL)
  }
  k = 0U
  let mut found = -1
  let mut scanned = 0UL
  for i = first; i < end; i = i + 1U {
    scanned = scanned + 1UL
    if (scanned & 1023UL) == 0UL {
      self.poll_work(128UL)
    }
    let c = self.unit(text, i)
    while k != 0U && c != self.unit(pat, k) {
      k = prefix[u32i(k - 1U)]
    }
    if c == self.unit(pat, k) {
      k = k + 1U
    }
    if k == pat.len {
      found = (i + 1U - k).reinterpret_as_int()
      if !reverse {
        let rem_s = scanned & 1023UL
        if rem_s >= 64UL {
          self.poll_work(rem_s / 8UL)
        }
        return found
      }
      k = prefix[u32i(k - 1U)]
    }
  }
  let rem_s = scanned & 1023UL
  if rem_s >= 64UL {
    self.poll_work(rem_s / 8UL)
  }
  found
}
