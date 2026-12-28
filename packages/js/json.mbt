// Non-recursive JSON lexer, validator, string unquoter, and well-formed UTF-8 quoter.
// Positions are byte offsets in WTF-8, so source slices can be retained for revivers
// without copying.
// Ported from .upstream/blood-browser/pkg/engine/js/json.blood.

///|
#derive(Eq)
priv enum JsonKind {
  JNull
  JTrue
  JFalse
  JNumber
  JString
  JObject
  JArray
  JEndObject
  JEndArray
  JColon
  JComma
  JEof
}

///|
priv struct JsonToken {
  kind : JsonKind
  start : Int
  end : Int
  escaped : Bool
}

///|
priv suberror JsonBad {
  JsonBad(Int)
}

///|
fn json_is_digit(c : Byte) -> Bool {
  c >= b'0' && c <= b'9'
}

///|
fn json_scan_number(b : ArrayView[Byte], start : Int) -> Int raise JsonBad {
  let len = b.length()
  let mut i = start
  if b[i] == b'-' {
    i = i + 1
  }
  if i == len || !json_is_digit(b[i]) {
    raise JsonBad(i)
  }
  if b[i] == b'0' {
    i = i + 1
    if i < len && json_is_digit(b[i]) {
      raise JsonBad(i)
    }
  } else {
    while i < len && json_is_digit(b[i]) {
      i = i + 1
    }
  }
  if i < len && b[i] == b'.' {
    i = i + 1
    if i == len || !json_is_digit(b[i]) {
      raise JsonBad(i)
    }
    while i < len && json_is_digit(b[i]) {
      i = i + 1
    }
  }
  if i < len && (b[i].to_int() | 32) == 101 {
    i = i + 1
    if i < len && (b[i] == b'-' || b[i] == b'+') {
      i = i + 1
    }
    if i == len || !json_is_digit(b[i]) {
      raise JsonBad(i)
    }
    while i < len && json_is_digit(b[i]) {
      i = i + 1
    }
  }
  i
}

///|
fn json_decode_escape(
  b : ArrayView[Byte],
  start : Int,
) -> (UInt16, Int) raise JsonBad {
  let len = b.length()
  let mut at = start
  if at == len {
    raise JsonBad(at)
  }
  let c = b[at]
  at = at + 1
  match c {
    b'"' | b'\\' | b'/' => (c.to_uint16(), at)
    b'b' => ((8 : UInt16), at)
    b'f' => ((12 : UInt16), at)
    b'n' => ((10 : UInt16), at)
    b'r' => ((13 : UInt16), at)
    b't' => ((9 : UInt16), at)
    b'u' => {
      let mut v = 0U
      for _k = 0; _k < 4; _k = _k + 1 {
        if at == len {
          raise JsonBad(at)
        }
        let x = b[at]
        let lower = x.to_int() | 32
        let d = if json_is_digit(x) {
          (x.to_int() - 48).reinterpret_as_uint()
        } else if lower >= 97 && lower <= 102 {
          (lower - 97 + 10).reinterpret_as_uint()
        } else {
          raise JsonBad(at)
        }
        v = (v << 4) | d
        at = at + 1
      }
      (v.to_uint16(), at)
    }
    _ => raise JsonBad(at - 1)
  }
}

///|
/// A JavaScript string can contain isolated surrogate code units encoded in WTF-8.
fn json_raw_surrogate(b : ArrayView[Byte], i : Int) -> Bool {
  i + 2 < b.length() &&
  b[i] == b'\xED' &&
  (b[i + 1] & b'\xE0') == b'\xA0' &&
  (b[i + 2] & b'\xC0') == b'\x80'
}

///|
/// Strict RFC 3629 UTF-8 decoder for a single non-ASCII, non-surrogate sequence.
fn json_decode_utf8_at(
  b : ArrayView[Byte],
  i : Int,
) -> (UInt32, Int) raise JsonBad {
  let len = b.length()
  let a = b[i].to_uint()
  if a >= 0xC2U && a <= 0xDFU {
    if i + 1 >= len {
      raise JsonBad(i)
    }
    let b1 = b[i + 1].to_uint()
    if (b1 & 0xC0U) != 0x80U {
      raise JsonBad(i)
    }
    return (((a & 0x1FU) << 6) | (b1 & 0x3FU), 2)
  }
  if a == 0xE0U {
    if i + 2 >= len {
      raise JsonBad(i)
    }
    let b1 = b[i + 1].to_uint()
    let b2 = b[i + 2].to_uint()
    if b1 < 0xA0U || b1 > 0xBFU || (b2 & 0xC0U) != 0x80U {
      raise JsonBad(i)
    }
    return (((a & 0x0FU) << 12) | ((b1 & 0x3FU) << 6) | (b2 & 0x3FU), 3)
  }
  if (a >= 0xE1U && a <= 0xECU) || (a >= 0xEEU && a <= 0xEFU) {
    if i + 2 >= len {
      raise JsonBad(i)
    }
    let b1 = b[i + 1].to_uint()
    let b2 = b[i + 2].to_uint()
    if (b1 & 0xC0U) != 0x80U || (b2 & 0xC0U) != 0x80U {
      raise JsonBad(i)
    }
    return (((a & 0x0FU) << 12) | ((b1 & 0x3FU) << 6) | (b2 & 0x3FU), 3)
  }
  if a == 0xEDU {
    if i + 2 >= len {
      raise JsonBad(i)
    }
    let b1 = b[i + 1].to_uint()
    let b2 = b[i + 2].to_uint()
    if b1 < 0x80U || b1 > 0x9FU || (b2 & 0xC0U) != 0x80U {
      raise JsonBad(i)
    }
    return (((a & 0x0FU) << 12) | ((b1 & 0x3FU) << 6) | (b2 & 0x3FU), 3)
  }
  if a == 0xF0U {
    if i + 3 >= len {
      raise JsonBad(i)
    }
    let b1 = b[i + 1].to_uint()
    let b2 = b[i + 2].to_uint()
    let b3 = b[i + 3].to_uint()
    if b1 < 0x90U ||
      b1 > 0xBFU ||
      (b2 & 0xC0U) != 0x80U ||
      (b3 & 0xC0U) != 0x80U {
      raise JsonBad(i)
    }
    return (
      ((a & 0x07U) << 18) |
      ((b1 & 0x3FU) << 12) |
      ((b2 & 0x3FU) << 6) |
      (b3 & 0x3FU),
      4,
    )
  }
  if a >= 0xF1U && a <= 0xF3U {
    if i + 3 >= len {
      raise JsonBad(i)
    }
    let b1 = b[i + 1].to_uint()
    let b2 = b[i + 2].to_uint()
    let b3 = b[i + 3].to_uint()
    if (b1 & 0xC0U) != 0x80U ||
      (b2 & 0xC0U) != 0x80U ||
      (b3 & 0xC0U) != 0x80U {
      raise JsonBad(i)
    }
    return (
      ((a & 0x07U) << 18) |
      ((b1 & 0x3FU) << 12) |
      ((b2 & 0x3FU) << 6) |
      (b3 & 0x3FU),
      4,
    )
  }
  if a == 0xF4U {
    if i + 3 >= len {
      raise JsonBad(i)
    }
    let b1 = b[i + 1].to_uint()
    let b2 = b[i + 2].to_uint()
    let b3 = b[i + 3].to_uint()
    if b1 < 0x80U ||
      b1 > 0x8FU ||
      (b2 & 0xC0U) != 0x80U ||
      (b3 & 0xC0U) != 0x80U {
      raise JsonBad(i)
    }
    return (
      ((a & 0x07U) << 18) |
      ((b1 & 0x3FU) << 12) |
      ((b2 & 0x3FU) << 6) |
      (b3 & 0x3FU),
      4,
    )
  }
  raise JsonBad(i)
}

///|
fn json_string_span(b : ArrayView[Byte], start : Int) -> JsonToken raise JsonBad {
  let len = b.length()
  let mut i = start + 1
  let mut escaped = false
  while i < len {
    let c = b[i]
    if c == b'"' {
      return { kind: JString, start, end: i + 1, escaped }
    }
    if c < b'\x20' {
      raise JsonBad(i)
    }
    if c == b'\\' {
      escaped = true
      let (_, next) = json_decode_escape(b, i + 1)
      i = next
    } else if c < b'\x80' {
      i = i + 1
    } else if json_raw_surrogate(b, i) {
      i = i + 3
    } else {
      let (_, step) = json_decode_utf8_at(b, i)
      i = i + step
    }
  }
  raise JsonBad(i)
}

///|
/// Decode one quoted token, including its surrounding quotes. Appends to a
/// reusable UTF-16 scratch buffer so escape sequences need no temporary strings.
fn json_unquote(b : ArrayView[Byte], out : Array[UInt16]) -> Unit raise JsonBad {
  if b.length() < 2 || b[0] != b'"' || b[b.length() - 1] != b'"' {
    raise JsonBad(0)
  }
  let inner = b[0:b.length() - 1]
  let n = inner.length()
  let mut i = 1
  while i < n {
    let c = inner[i]
    if c < b'\x20' || c == b'"' {
      raise JsonBad(i)
    }
    if c == b'\\' {
      let (u, next) = json_decode_escape(inner, i + 1)
      out.push(u)
      i = next
    } else if c < b'\x80' {
      out.push(c.to_uint16())
      i = i + 1
    } else if json_raw_surrogate(inner, i) {
      let u = 0xD000U |
        ((inner[i + 1].to_uint() & 63U) << 6) |
        (inner[i + 2].to_uint() & 63U)
      out.push(u.to_uint16())
      i = i + 3
    } else {
      let (cp, step) = json_decode_utf8_at(inner, i)
      if cp <= 65535U {
        out.push(cp.to_uint16())
      } else {
        let v = cp - 65536U
        out.push((0xD800U | (v >> 10)).to_uint16())
        out.push((0xDC00U | (v & 1023U)).to_uint16())
      }
      i = i + step
    }
  }
}

///|
fn json_scan(b : ArrayView[Byte], at : Int) -> JsonToken raise JsonBad {
  let len = b.length()
  let mut i = at
  while i < len &&
        (b[i] == b' ' || b[i] == b'\n' || b[i] == b'\r' || b[i] == b'\t') {
    i = i + 1
  }
  if i >= len {
    return { kind: JEof, start: len, end: len, escaped: false }
  }
  let mut end = i + 1
  let c = b[i]
  let kind : JsonKind = if c == b'"' {
    return json_string_span(b, i)
  } else if c == b'{' {
    JObject
  } else if c == b'}' {
    JEndObject
  } else if c == b'[' {
    JArray
  } else if c == b']' {
    JEndArray
  } else if c == b':' {
    JColon
  } else if c == b',' {
    JComma
  } else if c == b't' &&
    i + 4 <= len &&
    b[i + 1] == b'r' &&
    b[i + 2] == b'u' &&
    b[i + 3] == b'e' {
    end = i + 4
    JTrue
  } else if c == b'n' &&
    i + 4 <= len &&
    b[i + 1] == b'u' &&
    b[i + 2] == b'l' &&
    b[i + 3] == b'l' {
    end = i + 4
    JNull
  } else if c == b'f' &&
    i + 5 <= len &&
    b[i + 1] == b'a' &&
    b[i + 2] == b'l' &&
    b[i + 3] == b's' &&
    b[i + 4] == b'e' {
    end = i + 5
    JFalse
  } else if c == b'-' || json_is_digit(c) {
    end = json_scan_number(b, i)
    JNumber
  } else {
    raise JsonBad(i)
  }
  { kind, start: i, end, escaped: false }
}

///|
#derive(Eq)
priv enum JsonState {
  JSValue
  JSKey
  JSFirstKey
  JSFirstItem
  JSColon
  JSAfter
  JSDone
}

///|
/// One stack entry per open object/array, not per property. Duplicate keys
/// and unpaired surrogates are valid for JSON.parse.
/// Returns `false` if nesting depth exceeds `max_depth`, `true` if valid.
fn json_validate_with_depth(
  b : ArrayView[Byte],
  max_depth : Int,
) -> Bool raise JsonBad {
  let stack : Array[JsonKind] = []
  let mut at = 0
  let mut state : JsonState = JSValue
  while true {
    let t = json_scan(b, at)
    at = t.end
    match state {
      JSDone => {
        if t.kind == JEof {
          return true
        }
        raise JsonBad(t.start)
      }
      JSAfter => {
        let top = stack[stack.length() - 1]
        if t.kind == JComma {
          state = if top == JEndObject { JSKey } else { JSValue }
          continue
        }
        if t.kind != top {
          raise JsonBad(t.start)
        }
        stack.truncate(stack.length() - 1)
      }
      JSColon => {
        if t.kind != JColon {
          raise JsonBad(t.start)
        }
        state = JSValue
        continue
      }
      JSKey | JSFirstKey => {
        if t.kind == JString {
          state = JSColon
          continue
        }
        if state != JSFirstKey || t.kind != JEndObject {
          raise JsonBad(t.start)
        }
        stack.truncate(stack.length() - 1)
      }
      JSValue | JSFirstItem =>
        match t.kind {
          JObject | JArray => {
            if stack.length() > max_depth {
              return false
            }
            if stack.length() >= 1048576 {
              raise JsonBad(t.start)
            }
            let obj = t.kind == JObject
            stack.push(if obj { JEndObject } else { JEndArray })
            state = if obj { JSFirstKey } else { JSFirstItem }
            continue
          }
          JEndArray => {
            if state != JSFirstItem {
              raise JsonBad(t.start)
            }
            stack.truncate(stack.length() - 1)
          }
          JNull | JTrue | JFalse | JNumber | JString =>
            if stack.length() > max_depth {
              return false
            }
          _ => raise JsonBad(t.start)
        }
    }
    state = if stack.is_empty() { JSDone } else { JSAfter }
  }
  true
}

///|
let json_hex : ReadOnlyArray[Byte] = [
  b'0', b'1', b'2', b'3', b'4', b'5', b'6', b'7', b'8', b'9', b'a', b'b', b'c',
  b'd', b'e', b'f',
]

///|
fn json_escaped_unit(out : Array[Byte], u : UInt16) -> Unit {
  out.push(b'\\')
  let v = u.to_int()
  match v {
    34 | 92 => out.push(u.to_byte())
    8 => out.push(b'b')
    9 => out.push(b't')
    10 => out.push(b'n')
    12 => out.push(b'f')
    13 => out.push(b'r')
    _ => {
      out.push(b'u')
      out.push(json_hex[(v >> 12) & 15])
      out.push(json_hex[(v >> 8) & 15])
      out.push(json_hex[(v >> 4) & 15])
      out.push(json_hex[v & 15])
    }
  }
}

///|
/// QuoteJSONString over Latin-1, copying plain ASCII spans directly.
fn json_quote_latin1(out : Array[Byte], s : ArrayView[Byte]) -> Unit {
  out.push(b'"')
  let len = s.length()
  let mut start = 0
  for i = 0; i < len; i = i + 1 {
    let c = s[i]
    if c >= b'\x20' && c < b'\x80' && c != b'"' && c != b'\\' {
      continue
    }
    for k = start; k < i; k = k + 1 {
      out.push(s[k])
    }
    if c < b'\x80' {
      json_escaped_unit(out, c.to_uint16())
    } else {
      let cu = c.to_uint()
      out.push((0xC0U | (cu >> 6)).to_byte())
      out.push((0x80U | (cu & 63U)).to_byte())
    }
    start = i + 1
  }
  for k = start; k < len; k = k + 1 {
    out.push(s[k])
  }
  out.push(b'"')
}

///|
/// Emit well-formed UTF-8. Only unpaired surrogates need a Unicode escape.
fn json_quote_utf16(out : Array[Byte], s : ArrayView[UInt16]) -> Unit {
  out.push(b'"')
  let len = s.length()
  let mut i = 0
  while i < len {
    let u = s[i]
    let uv = u.to_uint()
    i = i + 1
    if uv < 32U || uv == 34U || uv == 92U {
      json_escaped_unit(out, u)
    } else if uv < 128U {
      out.push(u.to_byte())
    } else if uv < 2048U {
      out.push((0xC0U | (uv >> 6)).to_byte())
      out.push((0x80U | (uv & 63U)).to_byte())
    } else if uv >= 0xD800U &&
      uv <= 0xDBFFU &&
      i < len &&
      s[i].to_uint() >= 0xDC00U &&
      s[i].to_uint() <= 0xDFFFU {
      let lo = s[i].to_uint()
      i = i + 1
      let cp = 0x10000U + ((uv - 0xD800U) << 10) + (lo - 0xDC00U)
      out.push((0xF0U | (cp >> 18)).to_byte())
      out.push((0x80U | ((cp >> 12) & 63U)).to_byte())
      out.push((0x80U | ((cp >> 6) & 63U)).to_byte())
      out.push((0x80U | (cp & 63U)).to_byte())
    } else if uv >= 0xD800U && uv <= 0xDFFFU {
      json_escaped_unit(out, u)
    } else {
      out.push((0xE0U | (uv >> 12)).to_byte())
      out.push((0x80U | ((uv >> 6) & 63U)).to_byte())
      out.push((0x80U | (uv & 63U)).to_byte())
    }
  }
  out.push(b'"')
}
