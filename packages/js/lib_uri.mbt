// Global URI encoding and decoding functions (encodeURI, encodeURIComponent,
// decodeURI, decodeURIComponent) with SandboxLimits enforcement.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_uri.blood.

///|
fn Runtime::install_uri_functions(self : Runtime) -> Unit {
  let m = self.add_mod({ f: uri_dispatch })
  self.install(self.global(), m, [
    def_method("encodeURI", 0U, len=1U),
    def_method("encodeURIComponent", 1U, len=1U),
    def_method("decodeURI", 2U, len=1U),
    def_method("decodeURIComponent", 3U, len=1U),
  ])
}

///|
fn uri_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let v = rt.arg({ base, argc }, 0U)
  let result = try {
    rt.uri_transform(id, v)
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = result
  true
}

///|
fn Runtime::uri_invalid(self : Runtime) -> Throw {
  Throw(self.new_error(P_URI_ERROR, "URI malformed"))
}

///|
fn uri_reserved(c : UInt32) -> Bool {
  match c {
    59U | 47U | 63U | 58U | 64U | 38U | 61U | 43U | 36U | 44U | 35U => true
    _ => false
  }
}

///|
fn uri_unescaped(c : UInt32) -> Bool {
  if (c >= 48U && c <= 57U) ||
    (c >= 65U && c <= 90U) ||
    (c >= 97U && c <= 122U) {
    return true
  }
  match c {
    45U | 95U | 46U | 33U | 126U | 42U | 39U | 40U | 41U => true
    _ => false
  }
}

///|
fn uri_hex(n : UInt32) -> UInt32 {
  if n < 10U { 48U + n } else { 55U + n }
}

///|
fn escape_octet(buf : StrBuf, n : UInt32) -> Unit {
  buf.push_unit(37U)
  buf.push_unit(uri_hex((n >> 4) & 15U))
  buf.push_unit(uri_hex(n & 15U))
}

///|
fn escape_point(buf : StrBuf, cp : UInt32) -> Unit {
  if cp < 128U {
    escape_octet(buf, cp)
    return
  }
  if cp < 2048U {
    escape_octet(buf, 192U | (cp >> 6))
  } else {
    if cp < 65536U {
      escape_octet(buf, 224U | (cp >> 12))
    } else {
      escape_octet(buf, 240U | (cp >> 18))
      escape_octet(buf, 128U | ((cp >> 12) & 63U))
    }
    escape_octet(buf, 128U | ((cp >> 6) & 63U))
  }
  escape_octet(buf, 128U | (cp & 63U))
}

///|
fn uri_nibble(c : UInt32) -> UInt32 {
  if c >= 48U && c <= 57U {
    return c - 48U
  }
  let lower = c | 32U
  if lower >= 97U && lower <= 102U {
    return lower - 97U + 10U
  }
  16U
}

///|
fn Runtime::uri_octet(
  self : Runtime,
  s : Chars,
  i : UInt32,
) -> UInt32 raise Throw {
  if s.len - i < 3U || self.unit(s, i) != 37U {
    raise self.uri_invalid()
  }
  let hi = uri_nibble(self.unit(s, i + 1U))
  let lo = uri_nibble(self.unit(s, i + 2U))
  if hi >= 16U || lo >= 16U {
    raise self.uri_invalid()
  }
  (hi << 4) | lo
}

///|
/// Decode percent escapes only. Unescaped UTF-16 units (including lone
/// surrogates) must survive. Reserved escapes retain original hex case.
fn Runtime::uri_transform(
  self : Runtime,
  id : UInt32,
  v : Value,
) -> Value raise Throw {
  let text = self.to_string(v)
  let s = self.chars(text)
  let max_len = self.max_allowed_string_len()
  let half_heap = self.heap_limit / 2UL
  let limit = if max_len < half_heap { max_len } else { half_heap }
  let buf = StrBuf::new()
  let mut i = 0U
  let mut iters = 0U
  while i < s.len {
    iters = iters + 1U
    if (iters & 1023U) == 0U {
      self.poll_work(128UL)
    }
    let mut c = self.unit(s, i)
    if id < 2U {
      i = i + 1U
      if uri_unescaped(c) || (id == 0U && uri_reserved(c)) {
        if buf.len().to_uint64() + 1UL > limit {
          raise self.range_error("Invalid string length")
        }
        buf.push_unit(c)
      } else {
        if c >= 0xD800U && c <= 0xDFFFU {
          if c >= 0xDC00U || i == s.len {
            raise self.uri_invalid()
          }
          let low = self.unit(s, i)
          if low < 0xDC00U || low > 0xDFFFU {
            raise self.uri_invalid()
          }
          c = 65536U + ((c - 0xD800U) << 10) + (low - 0xDC00U)
          i = i + 1U
        }
        let add = if c < 128U {
          3UL
        } else if c < 2048U {
          6UL
        } else if c < 65536U {
          9UL
        } else {
          12UL
        }
        if buf.len().to_uint64() + add > limit {
          raise self.range_error("Invalid string length")
        }
        escape_point(buf, c)
      }
    } else if c != 37U {
      if buf.len().to_uint64() + 1UL > limit {
        raise self.range_error("Invalid string length")
      }
      buf.push_unit(c)
      i = i + 1U
    } else {
      let b = self.uri_octet(s, i)
      i = i + 3U
      if b < 128U {
        if id == 2U && uri_reserved(b) {
          if buf.len().to_uint64() + 3UL > limit {
            raise self.range_error("Invalid string length")
          }
          buf.push_chars(self, s, i - 3U, i)
        } else {
          if buf.len().to_uint64() + 1UL > limit {
            raise self.range_error("Invalid string length")
          }
          buf.push_unit(b)
        }
      } else {
        if b < 194U || b > 244U {
          raise self.uri_invalid()
        }
        let more = if b < 224U {
          1U
        } else if b < 240U {
          2U
        } else {
          3U
        }
        let mut cp = b & (63U >> u32i(more))
        for _k = 0U; _k < more; _k = _k + 1U {
          let octet = self.uri_octet(s, i)
          i = i + 3U
          if octet < 128U || octet > 191U {
            raise self.uri_invalid()
          }
          cp = (cp << 6) | (octet & 63U)
        }
        if (more == 2U && cp < 2048U) ||
          (more == 3U && cp < 65536U) ||
          (cp >= 0xD800U && cp <= 0xDFFFU) ||
          cp > 0x10FFFFU {
          raise self.uri_invalid()
        }
        let add = if cp >= 65536U { 2UL } else { 1UL }
        if buf.len().to_uint64() + add > limit {
          raise self.range_error("Invalid string length")
        }
        buf.push_code_point(cp)
      }
    }
  }
  self.check_string_len(buf.len().to_uint64(), buf.is_wide)
  self.build_str(buf)
}
