// V8-compatible JSON syntax error messages for invalid JSON input.
// Only runs on parse/validation failures.
// Ported from .upstream/blood-browser/pkg/engine/js/json_errors.blood.

///|
const JW_VALUE : Byte = b'\x00'

///|
/// A value or the end of the array.
const JW_ITEM : Byte = b'\x01'

///|
const JW_KEY : Byte = b'\x02'

///|
const JW_NEXT_KEY : Byte = b'\x03'

///|
const JW_COLON : Byte = b'\x04'

///|
const JW_MORE : Byte = b'\x05'

///|
const JW_END : Byte = b'\x06'

///|
priv enum JsonPiece {
  JsonPieceEnd(Int)
  JsonPieceBad(Int, String)
}

///|
/// The message for a text that `json_validate` refused.
fn json_message(b : ArrayView[Byte]) -> String {
  let len = b.length()
  let mut i = 0
  // What each open bracket is, innermost last.
  let opens : Array[Byte] = []
  let mut want = JW_VALUE
  let mut steps = 0
  while steps <= len {
    steps = steps + 1
    while i < len &&
          (b[i] == b' ' || b[i] == b'\n' || b[i] == b'\r' || b[i] == b'\t') {
      i = i + 1
    }
    let c = if i < len { b[i] } else { b'\x00' }
    let after = if opens.is_empty() { JW_END } else { JW_MORE }
    if want == JW_VALUE || want == JW_ITEM {
      if want == JW_ITEM && c == b']' {
        let _ = opens.pop()
        i = i + 1
        want = if opens.is_empty() { JW_END } else { JW_MORE }
        continue
      }
      if c == b'{' || c == b'[' {
        opens.push(c)
        want = if c == b'{' { JW_KEY } else { JW_ITEM }
        i = i + 1
        continue
      }
      if c == b'"' {
        match json_string_end(b, i) {
          JsonPieceBad(at, why) => return json_place(b, at, why)
          JsonPieceEnd(at) => i = at
        }
        want = after
        continue
      }
      if c == b'-' || (c >= b'0' && c <= b'9') {
        match json_number_end(b, i) {
          JsonPieceBad(at, why) => return json_place(b, at, why)
          JsonPieceEnd(at) => i = at
        }
        want = after
        continue
      }
      let word = if c == b't' {
        "true"
      } else if c == b'f' {
        "false"
      } else if c == b'n' {
        "null"
      } else {
        ""
      }
      if word.length() == 0 {
        return json_token_message(b, i)
      }
      let mut at = 0
      while at < word.length() &&
            i < len &&
            b[i] == word.code_unit_at(at).to_byte() {
        i = i + 1
        at = at + 1
      }
      if at < word.length() {
        return json_token_message(b, i)
      }
      want = after
      continue
    }
    if want == JW_KEY || want == JW_NEXT_KEY {
      if want == JW_KEY && c == b'}' {
        let _ = opens.pop()
        i = i + 1
        want = if opens.is_empty() { JW_END } else { JW_MORE }
        continue
      }
      if c != b'"' {
        return json_place(
          b,
          i,
          if want == JW_KEY {
            "Expected property name or '}' in"
          } else {
            "Expected double-quoted property name in"
          },
        )
      }
      match json_string_end(b, i) {
        JsonPieceBad(at, why) => return json_place(b, at, why)
        JsonPieceEnd(at) => i = at
      }
      want = JW_COLON
      continue
    }
    if want == JW_COLON {
      if c != b':' {
        return json_place(b, i, "Expected ':' after property name in")
      }
      i = i + 1
      want = JW_VALUE
      continue
    }
    if want == JW_END {
      return json_place(b, i, "Unexpected non-whitespace character after")
    }
    let inner = if opens.is_empty() { b'{' } else { opens[opens.length() - 1] }
    if c == b',' {
      i = i + 1
      want = if inner == b'{' { JW_NEXT_KEY } else { JW_VALUE }
      continue
    }
    if c == (if inner == b'{' { b'}' } else { b']' }) && i < len {
      let _ = opens.pop()
      i = i + 1
      want = if opens.is_empty() { JW_END } else { JW_MORE }
      continue
    }
    return json_place(
      b,
      i,
      if inner == b'{' {
        "Expected ',' or '}' after property value in"
      } else {
        "Expected ',' or ']' after array element in"
      },
    )
  }
  json_token_message(b, len)
}

///|
fn json_string_end(b : ArrayView[Byte], from : Int) -> JsonPiece {
  let len = b.length()
  let mut i = from + 1
  while i < len {
    let c = b[i]
    if c == b'"' {
      return JsonPieceEnd(i + 1)
    }
    if c < b'\x20' {
      return JsonPieceBad(i, "Bad control character in string literal in")
    }
    i = i + 1
    if c != b'\\' {
      continue
    }
    if i >= len {
      break
    }
    let esc = b[i]
    if esc == b'u' {
      for k = 1; k < 5; k = k + 1 {
        if i + k >= len {
          return JsonPieceBad(len, "Bad Unicode escape in")
        }
        let h = b[i + k]
        if !(
          (h >= b'0' && h <= b'9') ||
          (h >= b'a' && h <= b'f') ||
          (h >= b'A' && h <= b'F')
        ) {
          return JsonPieceBad(i + k, "Bad Unicode escape in")
        }
      }
      i = i + 5
    } else if esc == b'"' ||
      esc == b'\\' ||
      esc == b'/' ||
      esc == b'b' ||
      esc == b'f' ||
      esc == b'n' ||
      esc == b'r' ||
      esc == b't' {
      i = i + 1
    } else {
      return JsonPieceBad(i, "Bad escaped character in")
    }
  }
  JsonPieceBad(len, "Unterminated string in")
}

///|
fn json_digit(b : ArrayView[Byte], i : Int) -> Bool {
  i < b.length() && b[i] >= b'0' && b[i] <= b'9'
}

///|
fn json_number_end(b : ArrayView[Byte], from : Int) -> JsonPiece {
  let len = b.length()
  let mut i = from
  if b[i] == b'-' {
    i = i + 1
    if !json_digit(b, i) {
      return JsonPieceBad(i, "No number after minus sign in")
    }
  }
  if b[i] == b'0' {
    i = i + 1
    if json_digit(b, i) {
      return JsonPieceBad(i, "Unexpected number in")
    }
  }
  while json_digit(b, i) {
    i = i + 1
  }
  if i < len && b[i] == b'.' {
    i = i + 1
    if !json_digit(b, i) {
      return JsonPieceBad(i, "Unterminated fractional number in")
    }
    while json_digit(b, i) {
      i = i + 1
    }
  }
  if i < len && (b[i] == b'e' || b[i] == b'E') {
    i = i + 1
    if i < len && (b[i] == b'+' || b[i] == b'-') {
      i = i + 1
    }
    if !json_digit(b, i) {
      return JsonPieceBad(i, "Exponent part is missing a number in")
    }
    while json_digit(b, i) {
      i = i + 1
    }
  }
  JsonPieceEnd(i)
}

///|
/// "... JSON at position 7 (line 1 column 8)", counted as UTF-16 code units.
fn json_place(b : ArrayView[Byte], at : Int, why : String) -> String {
  let limit = if at < b.length() { at } else { b.length() }
  let mut pos = 0
  let mut line = 1
  let mut start = 0
  for i = 0; i < limit; i = i + 1 {
    if (b[i] & b'\xC0') != b'\x80' {
      pos = pos + (if b[i] >= b'\xF0' { 2 } else { 1 })
    }
    if b[i] == b'\n' {
      line = line + 1
      start = pos
    }
  }
  "\{why} JSON at position \{pos} (line \{line} column \{pos - start + 1})"
}

///|
/// Decode UTF-8 bytes lossily into a MoonBit String (invalid bytes / surrogates -> U+FFFD).
fn json_utf8_lossy(s : ArrayView[Byte]) -> String {
  let len = s.length()
  let sb = StringBuilder(capacity=len)
  let mut i = 0
  while i < len {
    let a = s[i].to_int()
    if a < 0x80 {
      sb.write_char(a.unsafe_to_char())
      i = i + 1
    } else if a >= 0xC2 && a <= 0xDF && i + 1 < len {
      let b1 = s[i + 1].to_int()
      if (b1 & 0xC0) == 0x80 {
        let cp = ((a & 0x1F) << 6) | (b1 & 0x3F)
        sb.write_char(cp.unsafe_to_char())
        i = i + 2
      } else {
        sb.write_char('\u{FFFD}')
        i = i + 1
      }
    } else if a >= 0xE0 && a <= 0xEF && i + 2 < len {
      let b1 = s[i + 1].to_int()
      let b2 = s[i + 2].to_int()
      let ok = if a == 0xE0 {
        b1 >= 0xA0 && b1 <= 0xBF && (b2 & 0xC0) == 0x80
      } else if a == 0xED {
        b1 >= 0x80 && b1 <= 0x9F && (b2 & 0xC0) == 0x80
      } else {
        (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80
      }
      if ok {
        let cp = ((a & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F)
        sb.write_char(cp.unsafe_to_char())
        i = i + 3
      } else {
        sb.write_char('\u{FFFD}')
        i = i + 1
      }
    } else if a >= 0xF0 && a <= 0xF4 && i + 3 < len {
      let b1 = s[i + 1].to_int()
      let b2 = s[i + 2].to_int()
      let b3 = s[i + 3].to_int()
      let ok = if a == 0xF0 {
        b1 >= 0x90 && b1 <= 0xBF && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80
      } else if a == 0xF4 {
        b1 >= 0x80 && b1 <= 0x8F && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80
      } else {
        (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80
      }
      if ok {
        let cp = ((a & 0x07) << 18) |
          ((b1 & 0x3F) << 12) |
          ((b2 & 0x3F) << 6) |
          (b3 & 0x3F)
        sb.write_char(cp.unsafe_to_char())
        i = i + 4
      } else {
        sb.write_char('\u{FFFD}')
        i = i + 1
      }
    } else {
      sb.write_char('\u{FFFD}')
      i = i + 1
    }
  }
  sb.to_string()
}

///|
/// A token that can't start a value, with what is around it.
fn json_token_message(b : ArrayView[Byte], at : Int) -> String {
  let len = b.length()
  if at >= len {
    return "Unexpected end of JSON input"
  }
  if len <= 20 {
    let all = json_utf8_lossy(b)
    if all == "undefined" ||
      all == "NaN" ||
      all == "Infinity" ||
      all == "[object Object]" {
      return "\"\{all}\" is not valid JSON"
    }
  }
  let mut stop = at + 1
  while stop < len && (b[stop] & b'\xC0') == b'\x80' {
    stop = stop + 1
  }
  let token = json_utf8_lossy(b[at:stop])
  if token == "\"" {
    return json_place(b, at, "Unexpected string in")
  }
  let mut from = at
  let mut to = at
  // Ten characters either way, if there is more text than that.
  let long = len > 20
  let mut n = 0
  while from > 0 && (n < 10 || !long) {
    from = from - 1
    if (b[from] & b'\xC0') != b'\x80' {
      n = n + 1
    }
  }
  n = 0
  while to < len && (n < 10 || !long) {
    to = to + 1
    while to < len && (b[to] & b'\xC0') == b'\x80' {
      to = to + 1
    }
    n = n + 1
  }
  let around = json_utf8_lossy(b[from:to])
  let pre = if from > 0 { "..." } else { "" }
  let post = if to < len { "..." } else { "" }
  "Unexpected token '\{token}', \{pre}\"\{around}\"\{post} is not valid JSON"
}
