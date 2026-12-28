// Annex B global escape and unescape operate on individual UTF-16 code
// units, not URI scalars. Malformed escapes remain literal.
// Ported from .upstream/blood-browser/pkg/engine/js/string_escape.blood.

///|
fn Runtime::install_escape(self : Runtime) -> Unit {
  let m = self.add_mod({ f: escape_dispatch })
  self.install(self.global(), m, [
    def_method("escape", 0U, len=1U),
    def_method("unescape", 1U, len=1U),
  ])
}

///|
fn escape_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let x = rt.arg({ base, argc }, 0U)
  let v = try {
    rt.legacy_escape(x, id == 0U)
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
fn Runtime::legacy_digits(
  self : Runtime,
  c : Chars,
  at : UInt32,
  n : UInt32,
) -> UInt32? {
  if at.to_uint64() + n.to_uint64() > c.len.to_uint64() {
    return None
  }
  let mut v = 0U
  for i = at; i < at + n; i = i + 1U {
    let d = uri_nibble(self.unit(c, i))
    if d > 15U {
      return None
    }
    v = (v << 4) | d
  }
  Some(v)
}

///|
fn legacy_safe(u : UInt32) -> Bool {
  (u >= 48U && u <= 57U) ||
  (u >= 65U && u <= 90U) ||
  (u >= 97U && u <= 122U) ||
  u == 64U ||
  u == 42U ||
  u == 95U ||
  u == 43U ||
  u == 45U ||
  u == 46U ||
  u == 47U
}

///|
fn Runtime::legacy_escape(
  self : Runtime,
  x : Value,
  encode : Bool,
) -> Value raise Throw {
  let s = self.to_string(x)
  let c = self.chars(s)
  let max_len = self.max_allowed_string_len()
  let b = StrBuf::new()
  let mut i = 0U
  let mut start = 0U
  while i < c.len {
    if (i & 1023U) == 0U {
      self.poll()
    }
    let u = self.unit(c, i)
    if encode {
      if legacy_safe(u) {
        i = i + 1U
        continue
      }
      let add = if u < 256U { 3UL } else { 6UL }
      let projected = b.len().to_uint64() +
        (i - start).to_uint64() +
        add +
        (c.len - i - 1U).to_uint64()
      if projected > max_len {
        raise self.range_error("Invalid string length")
      }
      b.push_chars(self, c, start, i)
      if u < 256U {
        escape_octet(b, u)
      } else {
        b.push_ascii("%u")
        b.push_unit(uri_hex((u >> 12) & 15U))
        b.push_unit(uri_hex((u >> 8) & 15U))
        b.push_unit(uri_hex((u >> 4) & 15U))
        b.push_unit(uri_hex(u & 15U))
      }
      i = i + 1U
    } else {
      if u != 37U {
        i = i + 1U
        continue
      }
      let wide = i + 1U < c.len && self.unit(c, i + 1U) == 117U
      match
        self.legacy_digits(
          c,
          i + (if wide { 2U } else { 1U }),
          if wide { 4U } else { 2U },
        ) {
        None => {
          i = i + 1U
          continue
        }
        Some(v) => {
          let projected = b.len().to_uint64() + (i - start).to_uint64() + 1UL
          if projected > max_len {
            raise self.range_error("Invalid string length")
          }
          b.push_chars(self, c, start, i)
          b.push_unit(v)
          i = i + (if wide { 6U } else { 3U })
        }
      }
    }
    start = i
  }
  if start == 0U {
    return s
  }
  let final_len = b.len().to_uint64() + (c.len - start).to_uint64()
  self.check_string_len(final_len, b.is_wide || c.wide)
  b.push_chars(self, c, start, c.len)
  self.build_str(b)
}
