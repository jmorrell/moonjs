// The lexer. Driven by the parser one token at a time, because `/` and `}` mean different
// things in different places.
// Ported from .upstream/blood-browser/pkg/engine/js/lexer.blood.
//
// The source has `PADDING` zero bytes after its end, so reads ahead inside it need no special end.

///|
/// A parse that has gone wrong. What and where is in `Parser.err_msg` and `Parser.err_pos`.
priv suberror Bad {
  Bad
}

///|
/// The lexer's position and current token. Copy it with `Token::copy` to look ahead.
priv struct Token {
  mut kind : Int
  /// A line end came before it.
  mut nl : Bool
  /// Written with an escape.
  mut esc : Bool
  mut from : UInt32
  mut to : UInt32
  /// S of a name, string, BigInt or private name.
  mut val : UInt32
  /// End of the token before.
  mut prev_to : UInt32
  mut num : Double
}

///|
fn Token::copy(self : Token) -> Token {
  {
    kind: self.kind,
    nl: self.nl,
    esc: self.esc,
    from: self.from,
    to: self.to,
    val: self.val,
    prev_to: self.prev_to,
    num: self.num,
  }
}

///|
fn fault(p : Parser, pos : UInt32, msg : String) -> Bad {
  p.err_msg = msg
  p.err_pos = pos
  Bad
}

///|
fn unexpected(p : Parser) -> Bad {
  let t = p.tok
  let at = t.from.reinterpret_as_int()
  let to = t.to.reinterpret_as_int()
  if t.kind == T_EOF {
    return fault(p, t.from, "Unexpected end of input")
  }
  if t.kind == T_NUM || t.kind == T_BIGINT {
    return fault(p, t.from, "Unexpected number")
  }
  if t.kind == T_STR {
    return fault(p, t.from, "Unexpected string")
  }
  if t.kind == T_BACKTICK {
    return fault(p, t.from, "Unexpected template string")
  }
  let text = utf8_lossy_to_string(p.src[at:to])
  if t.kind == T_NAME {
    return fault(p, t.from, "Unexpected identifier '\{text}'")
  }
  if t.kind == T_ESCKW {
    return fault(p, t.from, "Keyword must not contain escaped characters")
  }
  fault(p, t.from, "Unexpected token '\{text}'")
}

///|
fn starts_ident(c : UInt32) -> Bool {
  if c < 128U {
    return class_table[c.reinterpret_as_int()] == 1
  }
  @unorm.id_start(c)
}

///|
fn continues_ident(c : UInt32) -> Bool {
  if c < 128U {
    let k = class_table[c.reinterpret_as_int()]
    return k == 1 || k == 2
  }
  c == 0x200CU || c == 0x200DU || @unorm.id_continue(c)
}

///|
/// White space beyond ASCII, without the line ends.
fn is_wide_space(c : UInt32) -> Bool {
  c == 0xA0U ||
  c == 0xFEFFU ||
  c == 0x1680U ||
  (c >= 0x2000U && c <= 0x200AU) ||
  c == 0x202FU ||
  c == 0x205FU ||
  c == 0x3000U
}

///|
priv struct Decoded {
  ch : UInt32
  len : Int
}

///|
/// The character at `at`. Broken UTF-8 gives U+FFFD, one byte at a time; a surrogate in three
/// bytes is let through.
fn decode(s : Array[Byte], at : Int) -> Decoded {
  let a = s[at].to_uint()
  if a < 0x80U {
    return { ch: a, len: 1 }
  }
  if at + 4 > s.length() {
    return { ch: 0xFFFDU, len: 1 }
  }
  let b = s[at + 1].to_uint() ^ 0x80U
  if a < 0xC2U || b >= 64U {
    return { ch: 0xFFFDU, len: 1 }
  }
  if a < 0xE0U {
    return { ch: ((a & 31U) << 6) | b, len: 2 }
  }
  let c = s[at + 2].to_uint() ^ 0x80U
  if c >= 64U {
    return { ch: 0xFFFDU, len: 1 }
  }
  if a < 0xF0U {
    return { ch: ((a & 15U) << 12) | (b << 6) | c, len: 3 }
  }
  let d = s[at + 3].to_uint() ^ 0x80U
  let ch = ((a & 7U) << 18) | (b << 12) | (c << 6) | d
  if d >= 64U || a > 0xF4U || ch < 0x1_0000U || ch > 0x10_FFFFU {
    return { ch: 0xFFFDU, len: 1 }
  }
  { ch, len: 4 }
}

///|
/// Strict RFC 3629 UTF-8 validity check (rejects unpaired surrogates and overlongs).
fn is_valid_utf8(s : ArrayView[Byte]) -> Bool {
  let len = s.length()
  let mut i = 0
  while i < len {
    let a = s[i].to_int()
    if a < 0x80 {
      i += 1
    } else if a >= 0xC2 && a <= 0xDF {
      if i + 1 >= len || (s[i + 1].to_int() & 0xC0) != 0x80 {
        return false
      }
      i += 2
    } else if a == 0xE0 {
      if i + 2 >= len {
        return false
      }
      let b = s[i + 1].to_int()
      let c = s[i + 2].to_int()
      if b < 0xA0 || b > 0xBF || (c & 0xC0) != 0x80 {
        return false
      }
      i += 3
    } else if (a >= 0xE1 && a <= 0xEC) || (a >= 0xEE && a <= 0xEF) {
      if i + 2 >= len {
        return false
      }
      let b = s[i + 1].to_int()
      let c = s[i + 2].to_int()
      if (b & 0xC0) != 0x80 || (c & 0xC0) != 0x80 {
        return false
      }
      i += 3
    } else if a == 0xED {
      if i + 2 >= len {
        return false
      }
      let b = s[i + 1].to_int()
      let c = s[i + 2].to_int()
      if b < 0x80 || b > 0x9F || (c & 0xC0) != 0x80 {
        return false
      }
      i += 3
    } else if a == 0xF0 {
      if i + 3 >= len {
        return false
      }
      let b = s[i + 1].to_int()
      let c = s[i + 2].to_int()
      let d = s[i + 3].to_int()
      if b < 0x90 || b > 0xBF || (c & 0xC0) != 0x80 || (d & 0xC0) != 0x80 {
        return false
      }
      i += 4
    } else if a >= 0xF1 && a <= 0xF3 {
      if i + 3 >= len {
        return false
      }
      let b = s[i + 1].to_int()
      let c = s[i + 2].to_int()
      let d = s[i + 3].to_int()
      if (b & 0xC0) != 0x80 || (c & 0xC0) != 0x80 || (d & 0xC0) != 0x80 {
        return false
      }
      i += 4
    } else if a == 0xF4 {
      if i + 3 >= len {
        return false
      }
      let b = s[i + 1].to_int()
      let c = s[i + 2].to_int()
      let d = s[i + 3].to_int()
      if b < 0x80 || b > 0x8F || (c & 0xC0) != 0x80 || (d & 0xC0) != 0x80 {
        return false
      }
      i += 4
    } else {
      return false
    }
  }
  true
}

///|
/// Decodes UTF-8 bytes to a MoonBit String, replacing invalid bytes and surrogates with U+FFFD.
fn utf8_lossy_to_string(s : ArrayView[Byte]) -> String {
  let len = s.length()
  let sb = StringBuilder(capacity=len)
  let mut i = 0
  while i < len {
    let a = s[i].to_int()
    if a < 0x80 {
      sb.write_char(a.unsafe_to_char())
      i += 1
    } else if a >= 0xC2 && a <= 0xDF && i + 1 < len {
      let b = s[i + 1].to_int()
      if (b & 0xC0) == 0x80 {
        let cp = ((a & 0x1F) << 6) | (b & 0x3F)
        sb.write_char(cp.unsafe_to_char())
        i += 2
      } else {
        sb.write_char('\u{FFFD}')
        i += 1
      }
    } else if a >= 0xE0 && a <= 0xEF && i + 2 < len {
      let b = s[i + 1].to_int()
      let c = s[i + 2].to_int()
      let ok = if a == 0xE0 {
        b >= 0xA0 && b <= 0xBF && (c & 0xC0) == 0x80
      } else if a == 0xED {
        b >= 0x80 && b <= 0x9F && (c & 0xC0) == 0x80
      } else {
        (b & 0xC0) == 0x80 && (c & 0xC0) == 0x80
      }
      if ok {
        let cp = ((a & 0x0F) << 12) | ((b & 0x3F) << 6) | (c & 0x3F)
        sb.write_char(cp.unsafe_to_char())
        i += 3
      } else {
        sb.write_char('\u{FFFD}')
        i += 1
      }
    } else if a >= 0xF0 && a <= 0xF4 && i + 3 < len {
      let b = s[i + 1].to_int()
      let c = s[i + 2].to_int()
      let d = s[i + 3].to_int()
      let ok = if a == 0xF0 {
        b >= 0x90 && b <= 0xBF && (c & 0xC0) == 0x80 && (d & 0xC0) == 0x80
      } else if a == 0xF4 {
        b >= 0x80 && b <= 0x8F && (c & 0xC0) == 0x80 && (d & 0xC0) == 0x80
      } else {
        (b & 0xC0) == 0x80 && (c & 0xC0) == 0x80 && (d & 0xC0) == 0x80
      }
      if ok {
        let cp = ((a & 0x07) << 18) |
          ((b & 0x3F) << 12) |
          ((c & 0x3F) << 6) |
          (d & 0x3F)
        sb.write_char(cp.unsafe_to_char())
        i += 4
      } else {
        sb.write_char('\u{FFFD}')
        i += 1
      }
    } else {
      sb.write_char('\u{FFFD}')
      i += 1
    }
  }
  sb.to_string()
}

///|
/// Encodes a UTF-16 MoonBit `String` into WTF-8 bytes (preserving lone surrogates as 3-byte
/// sequences, and joining valid surrogate pairs into 4-byte UTF-8 sequences).
pub fn str_to_wtf8(source : String) -> Array[Byte] {
  str_to_wtf8_with_slack(source, 0)
}

///|
fn str_to_wtf8_with_slack(source : String, slack : Int) -> Array[Byte] {
  let len = source.length()
  let out : Array[Byte] = Array(capacity=len + slack)
  let mut i = 0
  while i < len {
    let u = source[i].to_uint()
    if u < 0x80U {
      out.push(u.to_byte())
      i += 1
    } else if u < 0x800U {
      out.push((0xC0U | (u >> 6)).to_byte())
      out.push((0x80U | (u & 0x3FU)).to_byte())
      i += 1
    } else if u >= 0xD800U && u <= 0xDBFFU && i + 1 < len {
      let lo = source[i + 1].to_uint()
      if lo >= 0xDC00U && lo <= 0xDFFFU {
        let cp = 0x10000U + ((u - 0xD800U) << 10) + (lo - 0xDC00U)
        out.push((0xF0U | (cp >> 18)).to_byte())
        out.push((0x80U | ((cp >> 12) & 0x3FU)).to_byte())
        out.push((0x80U | ((cp >> 6) & 0x3FU)).to_byte())
        out.push((0x80U | (cp & 0x3FU)).to_byte())
        i += 2
      } else {
        out.push((0xE0U | (u >> 12)).to_byte())
        out.push((0x80U | ((u >> 6) & 0x3FU)).to_byte())
        out.push((0x80U | (u & 0x3FU)).to_byte())
        i += 1
      }
    } else {
      out.push((0xE0U | (u >> 12)).to_byte())
      out.push((0x80U | ((u >> 6) & 0x3FU)).to_byte())
      out.push((0x80U | (u & 0x3FU)).to_byte())
      i += 1
    }
  }
  out
}

///|
/// Decodes WTF-8 bytes (possibly containing 3-byte lone surrogates) into a UTF-16 MoonBit `String`.
pub fn wtf8_to_string(s : ArrayView[Byte]) -> String {
  let len = s.length()
  let buf : Array[Byte] = Array(capacity=len * 2)
  let mut i = 0
  while i < len {
    let a = s[i].to_uint()
    let mut cp : UInt32 = 0xFFFDU
    let mut step = 1
    if a < 0x80U {
      cp = a
    } else if a >= 0xC2U && a < 0xE0U && i + 1 < len {
      let b = s[i + 1].to_uint() ^ 0x80U
      if b < 64U {
        cp = ((a & 31U) << 6) | b
        step = 2
      }
    } else if a >= 0xE0U && a < 0xF0U && i + 2 < len {
      let b = s[i + 1].to_uint() ^ 0x80U
      let c = s[i + 2].to_uint() ^ 0x80U
      if b < 64U && c < 64U {
        cp = ((a & 15U) << 12) | (b << 6) | c
        step = 3
      }
    } else if a >= 0xF0U && a <= 0xF4U && i + 3 < len {
      let b = s[i + 1].to_uint() ^ 0x80U
      let c = s[i + 2].to_uint() ^ 0x80U
      let d = s[i + 3].to_uint() ^ 0x80U
      let v = ((a & 7U) << 18) | (b << 12) | (c << 6) | d
      if b < 64U && c < 64U && d < 64U && v >= 0x1_0000U && v <= 0x10_FFFFU {
        cp = v
        step = 4
      }
    }
    if cp < 0x1_0000U {
      buf.push((cp & 0xFFU).to_byte())
      buf.push(((cp >> 8) & 0xFFU).to_byte())
    } else {
      let hi = 0xD800U + ((cp - 0x1_0000U) >> 10)
      let lo = 0xDC00U + ((cp - 0x1_0000U) & 0x3FFU)
      buf.push((hi & 0xFFU).to_byte())
      buf.push(((hi >> 8) & 0xFFU).to_byte())
      buf.push((lo & 0xFFU).to_byte())
      buf.push(((lo >> 8) & 0xFFU).to_byte())
    }
    i += step
  }
  Bytes::from_array(buf[:]).to_unchecked_string()
}

///|
/// Convenience: decodes an interned WTF-8 string `x` to a MoonBit UTF-16 `String`.
pub fn Program::str_to_string(self : Program, x : UInt32) -> String {
  wtf8_to_string(self.str(x))
}

///|
/// Appends `c` in WTF-8. A trail surrogate after a lead one joins it, as in UTF-16.
fn push_char(out : Array[Byte], c : UInt32) -> Unit {
  if c < 0x80U {
    out.push(c.to_byte())
    return
  }
  if c < 0x800U {
    out.push((0xC0U | (c >> 6)).to_byte())
    out.push((0x80U | (c & 63U)).to_byte())
    return
  }
  if c >= 0xDC00U && c <= 0xDFFFU {
    let n = out.length()
    if n >= 3 &&
      out[n - 3] == b'\xED' &&
      out[n - 2] >= b'\xA0' &&
      out[n - 2] < b'\xB0' {
      let lead = ((out[n - 2].to_uint() & 15U) << 6) |
        (out[n - 1].to_uint() & 63U)
      out.truncate(n - 3)
      push_char(out, 0x1_0000U + (lead << 10) + (c - 0xDC00U))
      return
    }
  }
  if c < 0x1_0000U {
    out.push((0xE0U | (c >> 12)).to_byte())
  } else {
    out.push((0xF0U | (c >> 18)).to_byte())
    out.push((0x80U | ((c >> 12) & 63U)).to_byte())
  }
  out.push((0x80U | ((c >> 6) & 63U)).to_byte())
  out.push((0x80U | (c & 63U)).to_byte())
}

///|
/// Interns text that isn't in the source as it is.
fn intern_text(p : Parser, text : ArrayView[Byte]) -> UInt32 {
  let at = p.extra.length()
  let len = text.length()
  for i in 0..<len {
    p.extra.push(text[i])
  }
  for _ in 0..<8 {
    p.extra.push(b'\x00')
  }
  let before = p.names.strs.length()
  let id = names_put(p.names, p.src, p.extra, IN_EXTRA, at, len)
  p.extra.truncate(if id.reinterpret_as_int() == before { at + len } else { at })
  id
}

///|
/// Interns `p.buf` and empties it.
fn intern_buf(p : Parser) -> UInt32 {
  let id = intern_text(p, p.buf[:])
  p.buf.clear()
  id
}

///|
fn intern_source(p : Parser, at : Int, len : Int) -> UInt32 {
  names_put(p.names, p.src, p.extra, 0U, at, len)
}

///|
/// Where the run of ASCII identifier characters from `at` ends.
fn ident_end(s : Array[Byte], at : Int) -> Int {
  let mut i = at
  while true {
    let k = class_table[s[i].to_int()]
    if k != 1 && k != 2 {
      return i
    }
    i += 1
  }
  i
}

///|
/// Short, unescaped names normally hit on the first probe.
fn ascii_name(p : Parser, at : Int, len : Int) -> UInt32 {
  if len <= 8 {
    let w = load_u64_le(p.src, at) & low_bytes[len]
    let h = mix(len.to_uint64(), w)
    let slot = p.names.slots[(h & p.names.mask).to_int()]
    if slot != 0UL && (slot >> 32) == (h >> 32) {
      let id = ((slot & 0xFFFF_FFFFUL) - 1UL).to_int()
      if p.names.info[id].word == w &&
        p.names.strs[id].len.reinterpret_as_int() == len {
        return id.reinterpret_as_uint()
      }
    }
  }
  intern_source(p, at, len)
}

///|
/// Reads the token after the current one into `p.tok`.
fn next_token(p : Parser) -> Unit raise Bad {
  let max_nodes = p.options.max_nodes
  if max_nodes > 0 &&
    p.nodes.length() + p.lists.length() / 4 + p.nums.length() + p.extra.length() / 32 >
    max_nodes {
    raise fault(p, p.tok.from, "Script exceeds memory limit")
  }
  p.tok.prev_to = p.tok.to
  p.tok.nl = false
  p.tok.esc = false
  scan(p)
}

///|
fn scan(p : Parser) -> Unit raise Bad {
  let mut at = p.at
  while true {
    let c = p.src[at]
    let ci = c.to_int()
    let cls = class_table[ci]
    if cls >= 16 {
      p.tok.from = at.reinterpret_as_uint()
      p.tok.to = (at + 1).reinterpret_as_uint()
      p.tok.kind = cls - 16
      p.at = at + 1
      return
    }
    if cls == 1 {
      p.tok.from = at.reinterpret_as_uint()
      let mut to = at + 1
      let mut after = p.src[to]
      let k = class_table[after.to_int()]
      if k == 1 || k == 2 {
        to = ident_end(p.src, to)
        after = p.src[to]
      }
      if after >= b'\x80' || after == b'\\' {
        wide_ident(p, at)
        return
      }
      let id = if to - at == 1 {
        let cached = p.one[ci]
        if cached == 0U {
          let fresh = intern_source(p, at, 1)
          p.one[ci] = fresh
          fresh
        } else {
          cached
        }
      } else {
        ascii_name(p, at, to - at)
      }
      p.tok.to = to.reinterpret_as_uint()
      p.tok.val = id
      p.tok.kind = if id < N_RESERVED {
        T_KEYWORD + id.reinterpret_as_int()
      } else {
        T_NAME
      }
      p.at = to
      return
    }
    if cls == 3 {
      at += 1
      continue
    }
    if cls == 4 {
      p.tok.nl = true
      at += 1
      while p.src[at] == b' ' {
        at += 1
      }
      continue
    }
    if cls == 2 {
      number(p, at)
      return
    }
    if cls == 5 {
      string_literal(p, at)
      return
    }
    if cls == 6 {
      let d = decode(p.src, at)
      if d.ch == 0x2028U || d.ch == 0x2029U {
        p.tok.nl = true
        at += 3
        continue
      }
      if is_wide_space(d.ch) {
        at += d.len
        continue
      }
      wide_ident(p, at)
      return
    }
    if c == b'/' {
      let d = p.src[at + 1]
      if d == b'/' {
        at = line_end(p.src, at + 2, p.end)
        continue
      }
      if d == b'*' {
        at = skip_block_comment(p, at)
        continue
      }
    } else if c == b'<' {
      if !p.is_module &&
        p.src[at + 1] == b'!' &&
        p.src[at + 2] == b'-' &&
        p.src[at + 3] == b'-' {
        at = line_end(p.src, at + 4, p.end)
        continue
      }
    } else if c == b'-' {
      if !p.is_module &&
        p.src[at + 1] == b'-' &&
        p.src[at + 2] == b'>' &&
        p.tok.nl {
        at = line_end(p.src, at + 3, p.end)
        continue
      }
    }
    punctuator(p, at, c)
    return
  }
}

///|
/// The first line end at or after `at`, or `end`.
fn line_end(s : Array[Byte], at : Int, end : Int) -> Int {
  let mut i = at
  while i < end {
    let c = s[i]
    if c == b'\n' || c == b'\r' {
      return i
    }
    if c == b'\xE2' &&
      s[i + 1] == b'\x80' &&
      (s[i + 2] == b'\xA8' || s[i + 2] == b'\xA9') {
      return i
    }
    i += 1
  }
  end
}

///|
fn skip_block_comment(p : Parser, at : Int) -> Int raise Bad {
  let mut i = at + 2
  while i < p.end {
    let c = p.src[i]
    if c == b'*' {
      if p.src[i + 1] == b'/' {
        return i + 2
      }
    } else if c == b'\n' || c == b'\r' {
      p.tok.nl = true
    } else if c == b'\xE2' &&
      p.src[i + 1] == b'\x80' &&
      (p.src[i + 2] == b'\xA8' || p.src[i + 2] == b'\xA9') {
      p.tok.nl = true
    }
    i += 1
  }
  raise fault(p, at.reinterpret_as_uint(), "Unterminated comment")
}

///|
fn done(p : Parser, at : Int, len : Int, kind : Int) -> Unit {
  p.tok.from = at.reinterpret_as_uint()
  p.tok.to = (at + len).reinterpret_as_uint()
  p.tok.kind = kind
  p.at = at + len
}

///|
fn punctuator(p : Parser, at : Int, c : Byte) -> Unit raise Bad {
  let d = p.src[at + 1]
  let e = p.src[at + 2]
  match c {
    b'.' => {
      if d >= b'0' && d <= b'9' {
        number(p, at)
        return
      }
      if d == b'.' && e == b'.' {
        done(p, at, 3, T_ELLIPSIS)
        return
      }
      done(p, at, 1, T_DOT)
    }
    b'=' => {
      if d == b'=' {
        if e == b'=' {
          done(p, at, 3, T_SEQ)
          return
        }
        done(p, at, 2, T_EQ)
        return
      }
      if d == b'>' {
        done(p, at, 2, T_ARROW)
        return
      }
      done(p, at, 1, T_ASSIGN)
    }
    b'!' => {
      if d == b'=' {
        if e == b'=' {
          done(p, at, 3, T_SNE)
          return
        }
        done(p, at, 2, T_NE)
        return
      }
      done(p, at, 1, T_NOT)
    }
    b'&' => {
      if d == b'&' {
        if e == b'=' {
          done(p, at, 3, T_LAND_A)
          return
        }
        done(p, at, 2, T_LAND)
        return
      }
      if d == b'=' {
        done(p, at, 2, T_AND_A)
        return
      }
      done(p, at, 1, T_BAND)
    }
    b'|' => {
      if d == b'|' {
        if e == b'=' {
          done(p, at, 3, T_LOR_A)
          return
        }
        done(p, at, 2, T_LOR)
        return
      }
      if d == b'=' {
        done(p, at, 2, T_OR_A)
        return
      }
      done(p, at, 1, T_BOR)
    }
    b'?' => {
      if d == b'?' {
        if e == b'=' {
          done(p, at, 3, T_NULLISH_A)
          return
        }
        done(p, at, 2, T_NULLISH)
        return
      }
      if d == b'.' && !(e >= b'0' && e <= b'9') {
        done(p, at, 2, T_OPTDOT)
        return
      }
      done(p, at, 1, T_QUESTION)
    }
    b'+' => {
      if d == b'+' {
        done(p, at, 2, T_INC)
        return
      }
      if d == b'=' {
        done(p, at, 2, T_ADD_A)
        return
      }
      done(p, at, 1, T_ADD)
    }
    b'-' => {
      if d == b'-' {
        done(p, at, 2, T_DEC)
        return
      }
      if d == b'=' {
        done(p, at, 2, T_SUB_A)
        return
      }
      done(p, at, 1, T_SUB)
    }
    b'*' => {
      if d == b'*' {
        if e == b'=' {
          done(p, at, 3, T_EXP_A)
          return
        }
        done(p, at, 2, T_EXP)
        return
      }
      if d == b'=' {
        done(p, at, 2, T_MUL_A)
        return
      }
      done(p, at, 1, T_MUL)
    }
    b'/' => {
      if d == b'=' {
        done(p, at, 2, T_DIV_A)
        return
      }
      done(p, at, 1, T_DIV)
    }
    b'%' => {
      if d == b'=' {
        done(p, at, 2, T_MOD_A)
        return
      }
      done(p, at, 1, T_MOD)
    }
    b'^' => {
      if d == b'=' {
        done(p, at, 2, T_XOR_A)
        return
      }
      done(p, at, 1, T_BXOR)
    }
    b'<' => {
      if d == b'<' {
        if e == b'=' {
          done(p, at, 3, T_SHL_A)
          return
        }
        done(p, at, 2, T_SHL)
        return
      }
      if d == b'=' {
        done(p, at, 2, T_LE)
        return
      }
      done(p, at, 1, T_LT)
    }
    b'>' => {
      if d == b'>' {
        if e == b'>' {
          if p.src[at + 3] == b'=' {
            done(p, at, 4, T_USHR_A)
            return
          }
          done(p, at, 3, T_USHR)
          return
        }
        if e == b'=' {
          done(p, at, 3, T_SHR_A)
          return
        }
        done(p, at, 2, T_SHR)
        return
      }
      if d == b'=' {
        done(p, at, 2, T_GE)
        return
      }
      done(p, at, 1, T_GT)
    }
    b'#' => private_name(p, at)
    b'\\' => wide_ident(p, at)
    _ => {
      if at >= p.end {
        p.tok.from = p.end.reinterpret_as_uint()
        p.tok.to = p.end.reinterpret_as_uint()
        p.tok.kind = T_EOF
        p.at = p.end
        return
      }
      raise fault(p, at.reinterpret_as_uint(), "Invalid or unexpected token")
    }
  }
}

///|
/// An identifier with an escape or a character beyond ASCII.
fn wide_ident(p : Parser, at : Int) -> Unit raise Bad {
  p.buf.clear()
  let to = ident_text(p, at)
  let id = intern_buf(p)
  p.tok.from = at.reinterpret_as_uint()
  p.tok.to = to.reinterpret_as_uint()
  p.tok.val = id
  p.tok.kind = if id < N_RESERVED {
    if p.tok.esc {
      T_ESCKW
    } else {
      T_KEYWORD + id.reinterpret_as_int()
    }
  } else {
    T_NAME
  }
  p.at = to
}

///|
/// Appends the identifier at `at` to `p.buf`, sets `p.tok.esc`, and answers where it ends.
fn ident_text(p : Parser, at : Int) -> Int raise Bad {
  let mut i = at
  while true {
    let c = p.src[i]
    let mut ch = c.to_uint()
    let mut len = 1
    if c == b'\\' {
      if p.src[i + 1] != b'u' {
        raise fault(
          p,
          i.reinterpret_as_uint(),
          "Invalid Unicode escape sequence",
        )
      }
      let e = unicode_escape(p.src, i + 2)
      if e.len == 0 {
        raise fault(
          p,
          i.reinterpret_as_uint(),
          "Invalid Unicode escape sequence",
        )
      }
      p.tok.esc = true
      ch = e.ch
      len = e.len + 2
      if !(if i == at { starts_ident(ch) } else { continues_ident(ch) }) {
        raise fault(
          p,
          i.reinterpret_as_uint(),
          "Invalid Unicode escape sequence",
        )
      }
    } else {
      if c >= b'\x80' {
        let d = decode(p.src, i)
        ch = d.ch
        len = d.len
      }
      if !(if i == at { starts_ident(ch) } else { continues_ident(ch) }) {
        if i == at {
          raise fault(p, i.reinterpret_as_uint(), "Invalid or unexpected token")
        }
        return i
      }
    }
    push_char(p.buf, ch)
    i += len
  }
  i
}

///|
fn private_name(p : Parser, at : Int) -> Unit raise Bad {
  let mut to = ident_end(p.src, at + 1)
  let c = p.src[at + 1]
  let simple = to > at + 1 &&
    !(c >= b'0' && c <= b'9') &&
    p.src[to] < b'\x80' &&
    p.src[to] != b'\\'
  let id = if simple {
    intern_source(p, at, to - at)
  } else {
    p.buf.clear()
    p.buf.push(b'#')
    to = ident_text(p, at + 1)
    intern_buf(p)
  }
  p.tok.val = id
  done(p, at, to - at, T_PRIVATE)
}

///|
fn hex_value(c : Byte) -> UInt32 {
  if c >= b'0' && c <= b'9' {
    return (c.to_int() - 48).reinterpret_as_uint()
  }
  let l = c.to_int() | 32
  if l >= 97 && l <= 102 {
    return (l - 97 + 10).reinterpret_as_uint()
  }
  16U
}

///|
/// The rest of `\u` from `at`: `XXXX` or `{X...}`. `len` 0 says it's malformed.
fn unicode_escape(s : Array[Byte], at : Int) -> Decoded {
  let mut ch = 0U
  if s[at] == b'{' {
    let mut i = at + 1
    while true {
      let h = hex_value(s[i])
      if h == 16U {
        break
      }
      ch = ch * 16U + h
      if ch > 0x10_FFFFU {
        return { ch: 0U, len: 0 }
      }
      i += 1
    }
    if i == at + 1 || s[i] != b'}' {
      return { ch: 0U, len: 0 }
    }
    return { ch, len: i + 1 - at }
  }
  for i in 0..<4 {
    let h = hex_value(s[at + i])
    if h == 16U {
      return { ch: 0U, len: 0 }
    }
    ch = ch * 16U + h
  }
  { ch, len: 4 }
}

///|
const NOTHING : UInt32 = 0xFFFF_FFFFU

///|
/// What a backslash in a string or template stands for. `len` counts from the backslash and is 0
/// for a bad escape. `ch` is NOTHING for a line continuation.
fn escape(s : Array[Byte], at : Int) -> Decoded {
  let c = s[at + 1]
  match c {
    b'n' => { ch: 10U, len: 2 }
    b't' => { ch: 9U, len: 2 }
    b'r' => { ch: 13U, len: 2 }
    b'b' => { ch: 8U, len: 2 }
    b'f' => { ch: 12U, len: 2 }
    b'v' => { ch: 11U, len: 2 }
    b'\r' => { ch: NOTHING, len: if s[at + 2] == b'\n' { 3 } else { 2 } }
    b'\n' => { ch: NOTHING, len: 2 }
    b'x' => {
      let a = hex_value(s[at + 2])
      let b = hex_value(s[at + 3])
      if a == 16U || b == 16U {
        return { ch: 0U, len: 0 }
      }
      { ch: a * 16U + b, len: 4 }
    }
    b'u' => {
      let e = unicode_escape(s, at + 2)
      if e.len == 0 {
        return e
      }
      { ch: e.ch, len: e.len + 2 }
    }
    _ => {
      if c < b'\x80' {
        return { ch: c.to_uint(), len: 2 }
      }
      let d = decode(s, at + 1)
      if d.ch == 0x2028U || d.ch == 0x2029U {
        return { ch: NOTHING, len: 4 }
      }
      if d.ch == 0xFFFDU && d.len == 1 {
        return { ch: 0xFFFDU, len: 2 }
      }
      { ch: d.ch, len: d.len + 1 }
    }
  }
}

///|
fn string_literal(p : Parser, at : Int) -> Unit raise Bad {
  let quote = p.src[at]
  let mut i = at + 1
  let mut plain = true
  let mut from = i
  while true {
    if i >= p.end {
      raise fault(p, at.reinterpret_as_uint(), "Unterminated string literal")
    }
    let c = p.src[i]
    if c == quote {
      break
    }
    if c == b'\n' || c == b'\r' {
      raise fault(p, at.reinterpret_as_uint(), "Unterminated string literal")
    }
    if c != b'\\' {
      i += 1
      continue
    }
    if plain {
      plain = false
      p.buf.clear()
    }
    p.buf.append(p.src[from:i])
    i = string_escape(p, i)
    from = i
  }
  let id = if plain {
    intern_source(p, at + 1, i - at - 1)
  } else {
    p.buf.append(p.src[from:i])
    let r = intern_buf(p)
    p.tok.esc = true
    r
  }
  p.tok.val = id
  done(p, at, i + 1 - at, T_STR)
}

///|
const OCTAL_ESCAPE : String = "Octal escape sequences are not allowed in strict mode"

///|
const OCTAL_NUMBER : String = "Octal literals are not allowed in strict mode"

///|
/// Appends what the escape at `at` stands for to `p.buf` and answers where it ends.
fn string_escape(p : Parser, at : Int) -> Int raise Bad {
  let c = p.src[at + 1]
  if c >= b'0' && c <= b'9' {
    let d = p.src[at + 2]
    if c == b'0' && !(d >= b'0' && d <= b'9') {
      p.buf.push(b'\x00')
      return at + 2
    }
    // Octal, or `\8` and `\9`: only in sloppy code.
    if p.octal_at == NIL {
      p.octal_at = at.reinterpret_as_uint()
    }
    if p.cx.strict {
      raise fault(p, at.reinterpret_as_uint(), OCTAL_ESCAPE)
    }
    if c >= b'8' {
      p.buf.push(c)
      return at + 2
    }
    let mut n = (c.to_int() - 48).reinterpret_as_uint()
    let mut i = at + 2
    let most = if c <= b'3' { at + 4 } else { at + 3 }
    while i < most && p.src[i] >= b'0' && p.src[i] <= b'7' {
      n = n * 8U + (p.src[i].to_int() - 48).reinterpret_as_uint()
      i += 1
    }
    push_char(p.buf, n)
    return i
  }
  let e = escape(p.src, at)
  if e.len == 0 {
    if c == b'x' {
      raise fault(
        p,
        at.reinterpret_as_uint(),
        "Invalid hexadecimal escape sequence",
      )
    }
    raise fault(p, at.reinterpret_as_uint(), "Invalid Unicode escape sequence")
  }
  if at + e.len > p.end {
    raise fault(p, at.reinterpret_as_uint(), "Unterminated string literal")
  }
  if e.ch != NOTHING {
    push_char(p.buf, e.ch)
  }
  at + e.len
}

///|
priv struct TemplatePart {
  /// S, or NIL when an escape in it is invalid.
  cooked : UInt32
  raw : UInt32
  /// It ended with a backtick, not with `${`.
  last : Bool
  bad_at : UInt32
}

///|
/// Reads literal text of a template from `at`, just after the backtick or `}`. Leaves the lexer
/// after the closing backtick or `${`.
fn template_part(p : Parser, at : Int) -> TemplatePart raise Bad {
  let mut i = at
  let mut bad_at = NIL
  let mut plain = true
  let mut from = i
  p.buf.clear()
  p.raw.clear()
  while true {
    if i >= p.end {
      raise fault(p, at.reinterpret_as_uint(), "Unterminated template literal")
    }
    let c = p.src[i]
    if c == b'`' {
      break
    }
    if c == b'$' {
      if p.src[i + 1] == b'{' {
        break
      }
      i += 1
      continue
    }
    if c != b'\\' && c != b'\r' {
      i += 1
      continue
    }
    plain = false
    p.buf.append(p.src[from:i])
    p.raw.append(p.src[from:i])
    if c == b'\r' {
      p.buf.push(b'\n')
      p.raw.push(b'\n')
      i += if p.src[i + 1] == b'\n' { 2 } else { 1 }
      from = i
      continue
    }
    let d = p.src[i + 1]
    let mut e = escape(p.src, i)
    if d >= b'0' && d <= b'9' {
      let f = p.src[i + 2]
      e = if d == b'0' && !(f >= b'0' && f <= b'9') {
        { ch: 0U, len: 2 }
      } else {
        { ch: 0U, len: 0 }
      }
    }
    if e.len == 0 {
      if bad_at == NIL {
        bad_at = i.reinterpret_as_uint()
      }
      e = { ch: NOTHING, len: 2 }
    }
    if i + e.len > p.end {
      raise fault(p, at.reinterpret_as_uint(), "Unterminated template literal")
    }
    if e.ch != NOTHING {
      push_char(p.buf, e.ch)
    }
    if d == b'\r' {
      p.raw.push(b'\\')
      p.raw.push(b'\n')
    } else {
      p.raw.append(p.src[i:i + e.len])
    }
    i += e.len
    from = i
  }
  let last = p.src[i] == b'`'
  let mut raw = 0U
  let mut cooked = 0U
  if plain {
    raw = intern_source(p, at, i - at)
    cooked = raw
  } else {
    p.buf.append(p.src[from:i])
    p.raw.append(p.src[from:i])
    cooked = intern_buf(p)
    raw = intern_text(p, p.raw[:])
    p.raw.clear()
  }
  p.at = i + (if last { 1 } else { 2 })
  p.tok.to = p.at.reinterpret_as_uint()
  { cooked: if bad_at == NIL { cooked } else { NIL }, raw, last, bad_at }
}

///|
priv struct RegexToken {
  pattern : UInt32
  flags : UInt32
  from : UInt32
}

///|
/// Reads the regular expression whose `/` is the current token, and moves past it.
fn regex_token(p : Parser) -> RegexToken raise Bad {
  let start = p.tok.from.reinterpret_as_int()
  let mut i = start + 1
  let mut in_class = false
  while true {
    if i >= p.end {
      raise fault(
        p,
        start.reinterpret_as_uint(),
        "Invalid regular expression: missing /",
      )
    }
    let mut c = p.src[i]
    if c == b'\\' {
      i += 1
      c = p.src[i]
    } else if c == b'[' {
      in_class = true
    } else if c == b']' {
      in_class = false
    } else if c == b'/' && !in_class {
      break
    }
    if c == b'\n' ||
      c == b'\r' ||
      (
        c == b'\xE2' &&
        p.src[i + 1] == b'\x80' &&
        (p.src[i + 2].to_int() | 1) == 0xA9
      ) {
      raise fault(
        p,
        start.reinterpret_as_uint(),
        "Invalid regular expression: missing /",
      )
    }
    i += 1
  }
  let pattern = intern_source(p, start + 1, i - start - 1)
  let to = ident_end(p.src, i + 1)
  let after = p.src[to]
  if after == b'\\' ||
    (after >= b'\x80' && continues_ident(decode(p.src, to).ch)) {
    raise fault(
      p,
      to.reinterpret_as_uint(),
      "Invalid regular expression flags",
    )
  }
  let flags = intern_source(p, i + 1, to - i - 1)
  p.at = to
  p.tok.to = to.reinterpret_as_uint()
  { pattern, flags, from: start.reinterpret_as_uint() }
}

///|
let powers10 : ReadOnlyArray[Double] = [
  1.0, 1.0e1, 1.0e2, 1.0e3, 1.0e4, 1.0e5, 1.0e6, 1.0e7, 1.0e8, 1.0e9, 1.0e10, 1.0e11,
  1.0e12, 1.0e13, 1.0e14, 1.0e15, 1.0e16, 1.0e17, 1.0e18, 1.0e19, 1.0e20, 1.0e21,
  1.0e22,
]

///|
fn number(p : Parser, at : Int) -> Unit raise Bad {
  let mut i = at
  let mut n = 0UL
  let mut c = p.src[i]
  // Up to 15 digits and a short fraction are exact as an integer over a power of ten.
  while c >= b'0' && c <= b'9' && i < at + 16 {
    n = n * 10UL + (c.to_int() - 48).to_uint64()
    i += 1
    c = p.src[i]
  }
  let dcount = i - at
  if dcount <= 15 && (p.src[at] != b'0' || dcount == 1) {
    if c == b'.' {
      let dot = i
      i += 1
      c = p.src[i]
      while c >= b'0' && c <= b'9' && i < at + 17 {
        n = n * 10UL + (c.to_int() - 48).to_uint64()
        i += 1
        c = p.src[i]
      }
      if i - at <= 16 &&
        i - at > 1 &&
        class_table[c.to_int()] != 1 &&
        c < b'\x80' &&
        c != b'\\' &&
        !(c >= b'0' && c <= b'9') {
        p.tok.num = n.to_double() / powers10[i - dot - 1]
        done(p, at, i - at, T_NUM)
        return
      }
    } else if class_table[c.to_int()] != 1 && c < b'\x80' && c != b'\\' {
      p.tok.num = n.to_double()
      done(p, at, i - at, T_NUM)
      return
    }
  }
  slow_number(p, at)
}

///|
/// Digits of `base` with separators from `at`, appended to `p.buf`.
fn digits(p : Parser, at : Int, base : UInt32) -> Int raise Bad {
  let mut i = at
  let mut last_sep = true
  while true {
    let c = p.src[i]
    if c == b'_' {
      if last_sep {
        raise fault(
          p,
          i.reinterpret_as_uint(),
          "Numeric separators are not allowed here",
        )
      }
      last_sep = true
      i += 1
      continue
    }
    if hex_value(c) >= base {
      break
    }
    p.buf.push(c)
    last_sep = false
    i += 1
  }
  if last_sep && i > at {
    raise fault(
      p,
      (i - 1).reinterpret_as_uint(),
      "Numeric separators are not allowed at the end of numeric literals",
    )
  }
  i
}

///|
fn slow_number(p : Parser, at : Int) -> Unit raise Bad {
  p.buf.clear()
  let a = p.src[at]
  let b = (p.src[at + 1].to_int() | 32).to_byte()
  let base : UInt32 = if a != b'0' {
    10U
  } else if b == b'x' {
    16U
  } else if b == b'o' {
    8U
  } else if b == b'b' {
    2U
  } else {
    10U
  }
  let mut i = at
  let mut big = false
  let mut value = 0.0
  if base != 10U {
    p.buf.push(b'0')
    p.buf.push(b)
    i = digits(p, at + 2, base)
    if i == at + 2 {
      raise fault(p, at.reinterpret_as_uint(), "Invalid or unexpected token")
    }
    big = p.src[i] == b'n'
    if !big {
      value = binary_value(p.buf[2:], base)
    }
  } else if a == b'0' &&
    ((p.src[at + 1] >= b'0' && p.src[at + 1] <= b'9') || p.src[at + 1] == b'_') {
    // `017` is octal and `089` decimal, only in sloppy code and without separators.
    if p.octal_at == NIL {
      p.octal_at = at.reinterpret_as_uint()
    }
    if p.src[at + 1] == b'_' {
      raise fault(
        p,
        (at + 1).reinterpret_as_uint(),
        "Numeric separator can not be used after leading 0",
      )
    }
    if p.cx.strict {
      raise fault(p, at.reinterpret_as_uint(), OCTAL_NUMBER)
    }
    let mut octal = true
    while p.src[i] >= b'0' && p.src[i] <= b'9' {
      if p.src[i] >= b'8' {
        octal = false
      }
      p.buf.push(p.src[i])
      i += 1
    }
    if octal {
      value = binary_value(p.buf[:], 8U)
    } else {
      i = fraction(p, i)
      value = decimal_value(p.buf)
    }
  } else {
    if a != b'.' {
      i = digits(p, at, 10U)
    }
    if p.src[i] == b'n' && a != b'.' {
      big = true
    } else {
      i = fraction(p, i)
      value = decimal_value(p.buf)
    }
  }
  if big {
    i += 1
  }
  let c = p.src[i]
  if c == b'\\' || continues_ident(decode(p.src, i).ch) {
    raise fault(
      p,
      i.reinterpret_as_uint(),
      "Identifier starts immediately after numeric literal",
    )
  }
  if big {
    p.tok.val = intern_buf(p)
  }
  p.tok.num = value
  done(p, at, i - at, if big { T_BIGINT } else { T_NUM })
}

///|
/// `.digits` and `e+digits` from `at`, appended to `p.buf`.
fn fraction(p : Parser, at : Int) -> Int raise Bad {
  let mut i = at
  if p.src[i] == b'.' {
    if p.src[i + 1] == b'_' {
      raise fault(
        p,
        (i + 1).reinterpret_as_uint(),
        "Numeric separators are not allowed here",
      )
    }
    p.buf.push(b'.')
    i = digits(p, i + 1, 10U)
    // The standard's grammar allows `1.` but the converter wants a digit.
    p.buf.push(b'0')
  }
  if (p.src[i].to_int() | 32) == 101 {
    p.buf.push(b'e')
    i += 1
    if p.src[i] == b'+' || p.src[i] == b'-' {
      p.buf.push(p.src[i])
      i += 1
    }
    let from = i
    i = digits(p, i, 10U)
    if i == from {
      raise fault(p, at.reinterpret_as_uint(), "Invalid or unexpected token")
    }
  }
  i
}

///|
fn decimal_value(text : Array[Byte]) -> Double {
  let sb = StringBuilder(capacity=text.length() + 1)
  if text.length() > 0 && text[0] == b'.' {
    sb.write_char('0')
  }
  for i in 0..<text.length() {
    sb.write_char(text[i].to_int().unsafe_to_char())
  }
  let s = sb.to_string()
  @string.parse_double(s) catch {
    _ => {
      // Overflow on a valid non-negative decimal literal yields +Infinity,
      // unless all mantissa digits are zero (e.g. 0e999999999).
      for i in 0..<text.length() {
        let c = text[i]
        if c == b'e' || c == b'E' {
          break
        }
        if c >= b'1' && c <= b'9' {
          return 1.0 / 0.0
        }
      }
      0.0
    }
  }
}

///|
/// Digits in a base that is a power of two, rounded to nearest even as the standard asks.
fn binary_value(text : ArrayView[Byte], base : UInt32) -> Double {
  let bits = if base == 16U { 4 } else if base == 8U { 3 } else { 1 }
  let mut n = 0UL
  let mut exp = 0
  let mut sticky = false
  for j in 0..<text.length() {
    let d = hex_value(text[j])
    for k in 0..<bits {
      let bit = (d >> (bits - 1 - k)) & 1U
      if (n >> 62) == 0UL {
        n = n * 2UL + bit.to_uint64()
      } else {
        // 63 bits are more than a double holds; what follows only decides ties.
        exp += 1
        if bit == 1U {
          sticky = true
        }
      }
    }
  }
  if sticky {
    n = n | 1UL
  }
  if exp > 1100 {
    return 1.0 / 0.0
  }
  let mut v = n.to_double()
  while exp > 0 {
    v = v * 2.0
    exp -= 1
  }
  v
}
