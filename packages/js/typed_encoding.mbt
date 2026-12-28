// ES2025 Uint8Array Base64 and Hex encoding/decoding methods:
// Uint8Array.fromHex, fromBase64, and prototype setFromHex, setFromBase64, toHex, toBase64.
// Ported from .upstream/blood-browser/pkg/engine/js/typed_encoding.blood.

///|
let hex_digits : ReadOnlyArray[Byte] = [
  b'0', b'1', b'2', b'3', b'4', b'5', b'6', b'7', b'8', b'9', b'a', b'b', b'c',
  b'd', b'e', b'f',
]

///|
let b64_std_chars : ReadOnlyArray[Byte] = [
  b'A', b'B', b'C', b'D', b'E', b'F', b'G', b'H', b'I', b'J', b'K', b'L', b'M',
  b'N', b'O', b'P', b'Q', b'R', b'S', b'T', b'U', b'V', b'W', b'X', b'Y', b'Z',
  b'a', b'b', b'c', b'd', b'e', b'f', b'g', b'h', b'i', b'j', b'k', b'l', b'm',
  b'n', b'o', b'p', b'q', b'r', b's', b't', b'u', b'v', b'w', b'x', b'y', b'z',
  b'0', b'1', b'2', b'3', b'4', b'5', b'6', b'7', b'8', b'9', b'+', b'/',
]

///|
let b64_url_chars : ReadOnlyArray[Byte] = [
  b'A', b'B', b'C', b'D', b'E', b'F', b'G', b'H', b'I', b'J', b'K', b'L', b'M',
  b'N', b'O', b'P', b'Q', b'R', b'S', b'T', b'U', b'V', b'W', b'X', b'Y', b'Z',
  b'a', b'b', b'c', b'd', b'e', b'f', b'g', b'h', b'i', b'j', b'k', b'l', b'm',
  b'n', b'o', b'p', b'q', b'r', b's', b't', b'u', b'v', b'w', b'x', b'y', b'z',
  b'0', b'1', b'2', b'3', b'4', b'5', b'6', b'7', b'8', b'9', b'-', b'_',
]

///|
fn Runtime::install_byte_encoding(
  self : Runtime,
  ctor : Value,
  proto : Value,
  m : UInt32,
) -> Unit {
  self.install(ctor, m, [
    def_method("fromHex", 120U, len=1U),
    def_method("fromBase64", 121U, len=1U),
  ])
  self.install(proto, m, [
    def_method("setFromHex", 122U, len=1U),
    def_method("setFromBase64", 123U, len=1U),
    def_method("toHex", 124U),
    def_method("toBase64", 125U),
  ])
}

///|
fn Runtime::encode_hex_str(
  self : Runtime,
  buf : Array[Byte],
  off : Int,
  len : Int,
) -> Value raise Throw {
  self.check_string_len(len.to_uint64() * 2UL, false)
  let out : Array[Byte] = Array(capacity=len * 2)
  for i = 0; i < len; i = i + 1 {
    let b = buf[off + i].to_int()
    out.push(hex_digits[b >> 4])
    out.push(hex_digits[b & 15])
    if (i & 1023) == 1023 {
      self.poll_work(128UL)
    }
  }
  let rem = len & 1023
  if rem >= 16 {
    self.poll_work(((rem + 7) / 8).to_uint64())
  }
  self.str_latin1(out)
}

///|
fn Runtime::encode_base64_str(
  self : Runtime,
  buf : Array[Byte],
  off : Int,
  len : Int,
  url : Bool,
  omit : Bool,
) -> Value raise Throw {
  let full = len / 3
  let rem = len % 3
  let tail = if rem == 0 { 0 } else if omit { rem + 1 } else { 4 }
  let out_len = full.to_uint64() * 4UL + tail.to_uint64()
  self.check_string_len(out_len, false)
  let alpha = if url { b64_url_chars } else { b64_std_chars }
  let out : Array[Byte] = Array(capacity=out_len.to_int())
  let mut i = 0
  let mut processed = 0
  let limit = full * 3
  while i < limit {
    let n = (buf[off + i].to_int() << 16) |
      (buf[off + i + 1].to_int() << 8) |
      buf[off + i + 2].to_int()
    out.push(alpha[(n >> 18) & 63])
    out.push(alpha[(n >> 12) & 63])
    out.push(alpha[(n >> 6) & 63])
    out.push(alpha[n & 63])
    i = i + 3
    processed = processed + 3
    if processed >= 1024 {
      self.poll_work(((processed + 7) / 8).to_uint64())
      processed = 0
    }
  }
  if processed >= 16 {
    self.poll_work(((processed + 7) / 8).to_uint64())
  }
  if rem == 1 {
    let n = buf[off + i].to_int() << 16
    out.push(alpha[(n >> 18) & 63])
    out.push(alpha[(n >> 12) & 63])
    if !omit {
      out.push(b'=')
      out.push(b'=')
    }
  } else if rem == 2 {
    let n = (buf[off + i].to_int() << 16) | (buf[off + i + 1].to_int() << 8)
    out.push(alpha[(n >> 18) & 63])
    out.push(alpha[(n >> 12) & 63])
    out.push(alpha[(n >> 6) & 63])
    if !omit {
      out.push(b'=')
    }
  }
  self.str_latin1(out)
}

///|
fn Runtime::byte_encoding(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let v = self.this_val(a)
  if id >= 122U &&
    (self.class_of(v) != CLASS_TYPED_ARRAY || self.hidden(v, 3U).ix() != 1U) {
    raise self.type_error("Expected a Uint8Array")
  }
  if (id == 122U || id == 123U) && self.immutable_view(v) {
    raise self.type_error("Immutable buffer")
  }
  let input = self.arg(a, 0U)
  if id < 124U && !input.is_string() {
    raise self.type_error("Expected a string")
  }
  let mut url = false
  let mut omit = false
  let mut last = "loose"
  if id % 2U == 1U {
    let options = self.arg(a, if id == 125U { 0U } else { 1U })
    if !options.is_undefined() {
      if !options.is_object() {
        raise self.type_error("Invalid Base64 options")
      }
      let alphabet = self.get_str(options, "alphabet")
      if !alphabet.is_undefined() {
        if !alphabet.is_string() {
          raise self.type_error("Invalid alphabet")
        }
        let name = self.to_mbt_string(alphabet)
        if name == "base64url" {
          url = true
        } else if name != "base64" {
          raise self.type_error("Invalid alphabet")
        }
      }
      if id == 125U {
        let op = self.get_str(options, "omitPadding")
        omit = self.truthy(op)
      } else {
        let op = self.get_str(options, "lastChunkHandling")
        if !op.is_undefined() {
          if !op.is_string() {
            raise self.type_error("Expected lastChunkHandling string")
          }
          last = self.to_mbt_string(op)
          if last != "loose" && last != "strict" && last != "stop-before-partial" {
            raise self.type_error("Invalid lastChunkHandling")
          }
        }
      }
    }
  }
  let mut span : ByteSpan = { index: 0U, off: 0UL, bytes: self.heap_limit }
  if id >= 122U {
    match self.view_span(v) {
      Some(s) => span = s
      None => raise self.type_error("Invalid view")
    }
  }
  if id >= 124U {
    let buf = self.buffers[u32i(span.index)]
    if id == 124U {
      return self.encode_hex_str(buf, span.off.to_int(), span.bytes.to_int())
    }
    return self.encode_base64_str(
      buf,
      span.off.to_int(),
      span.bytes.to_int(),
      url,
      omit,
    )
  }
  let chars = self.chars(input)
  let bytes : Array[Byte] = []
  let read = if id % 2U == 0U {
    if id < 122U && chars.len % 2U == 0U {
      let need = (chars.len / 2U).to_uint64()
      self.check_array_len(need)
      self.check_buffer_size(need)
    }
    self.decode_hex(
      chars,
      if id >= 122U { span.bytes } else { 0xFFFF_FFFF_FFFF_FFFFUL },
      bytes,
    )
  } else {
    let max_arr = self.max_allowed_array_len()
    let avail_buf = if self.heap_limit > self.buffer_bytes {
      self.heap_limit - self.buffer_bytes
    } else {
      0UL
    }
    let lim_a = if max_arr < avail_buf { max_arr } else { avail_buf }
    let max_bytes = if lim_a < 0x7FFF_FFFFUL { lim_a } else { 0x7FFF_FFFFUL }
    self.decode_base64(
      chars,
      if id >= 122U { span.bytes } else { 0xFFFF_FFFF_FFFF_FFFFUL },
      id < 122U,
      max_bytes,
      url,
      last,
      bytes,
    )
  }
  if id >= 122U {
    // setFrom* commits every complete chunk preceding an error.
    let dst = self.buffers[u32i(span.index)]
    let off = span.off.to_int()
    let blen_i = bytes.length()
    for j = 0; j < blen_i; j = j + 1 {
      dst[off + j] = bytes[j]
      if (j & 1023) == 1023 {
        self.poll_work(128UL)
      }
    }
    let rem_w = blen_i & 1023
    if rem_w >= 32 {
      self.poll_work(((rem_w + 7) / 8).to_uint64())
    }
  }
  let n = match read {
    Some(cnt) => cnt
    None => raise self.syntax_error("Invalid byte encoding")
  }
  if id >= 122U {
    let result = self.new_object()
    let read_key = self.key("read")
    self.define_prop(result, read_key, Value::uint(n.to_uint64()))
    let written_key = self.key("written")
    self.define_prop(
      result,
      written_key,
      Value::uint(bytes.length().to_uint64()),
    )
    return result
  }
  let blen = bytes.length().to_uint64()
  self.check_array_len(blen)
  let result = self.typed_alloc(self.proto(P_INT8_ARRAY + 1U), 1U, blen)
  let index = u32i(self.hidden(self.hidden(result, 0U), 0U).ix())
  // Copy into the exact-sized destination array allocated by `typed_alloc`
  // so `buffer_caps[index]` matches actual backing-store capacity exactly.
  let dst = self.buffers[index]
  let blen_i = bytes.length()
  for j = 0; j < blen_i; j = j + 1 {
    dst[j] = bytes[j]
    if (j & 1023) == 1023 {
      self.poll_work(128UL)
    }
  }
  let rem_c = blen_i & 1023
  if rem_c >= 32 {
    self.poll_work(((rem_c + 7) / 8).to_uint64())
  }
  result
}

///|
fn hex_nibble(c : UInt32) -> Byte? {
  if c >= 48U && c <= 57U {
    return Some((c - 48U).to_byte())
  }
  let ch = c | 32U
  if ch >= 97U && ch <= 102U {
    return Some((ch - 97U + 10U).to_byte())
  }
  None
}

///|
fn Runtime::decode_hex(
  self : Runtime,
  c : Chars,
  cap : UInt64,
  out : Array[Byte],
) -> UInt32? raise Throw {
  if c.len % 2U != 0U {
    return None
  }
  let mut i = 0U
  let mut batch = 0U
  while i < c.len && out.length().to_uint64() < cap {
    let hi = match hex_nibble(self.unit(c, i)) {
      Some(v) => v
      None => {
        if batch >= 16U {
          self.poll_work(((batch + 7U) / 8U).to_uint64())
        }
        return None
      }
    }
    let lo = match hex_nibble(self.unit(c, i + 1U)) {
      Some(v) => v
      None => {
        if batch >= 16U {
          self.poll_work(((batch + 7U) / 8U).to_uint64())
        }
        return None
      }
    }
    out.push(((hi.to_uint() << 4) | lo.to_uint()).to_byte())
    i = i + 2U
    batch = batch + 2U
    if batch >= 1024U {
      self.poll_work((batch / 8U).to_uint64())
      batch = 0U
    }
  }
  if batch >= 16U {
    self.poll_work(((batch + 7U) / 8U).to_uint64())
  }
  Some(i)
}

///|
fn b64_sextet(c : UInt32, url : Bool) -> UInt32? {
  if c >= 65U && c <= 90U {
    return Some(c - 65U)
  }
  if c >= 97U && c <= 122U {
    return Some(c - 97U + 26U)
  }
  if c >= 48U && c <= 57U {
    return Some(c - 48U + 52U)
  }
  if c == (if url { 45U } else { 43U }) {
    return Some(62U)
  }
  if c == (if url { 95U } else { 47U }) {
    return Some(63U)
  }
  None
}

///|
fn Runtime::skip_b64_space(
  self : Runtime,
  c : Chars,
  start : UInt32,
) -> UInt32 raise Throw {
  let mut i = start
  let mut skipped = 0U
  while i < c.len {
    let u = self.unit(c, i)
    if u == 9U || u == 10U || u == 12U || u == 13U || u == 32U {
      i = i + 1U
      skipped = skipped + 1U
      if (skipped & 1023U) == 0U {
        self.poll_work(128UL)
      }
    } else {
      break
    }
  }
  let rem = skipped & 1023U
  if rem >= 32U {
    self.poll_work(((rem + 7U) / 8U).to_uint64())
  }
  i
}

///|
fn Runtime::decode_base64(
  self : Runtime,
  c : Chars,
  cap : UInt64,
  enforce_max : Bool,
  max_bytes : UInt64,
  url : Bool,
  last : String,
  out : Array[Byte],
) -> UInt32? raise Throw {
  let mut i = 0U
  let mut committed = 0U
  let mut chunks = 0U
  while out.length().to_uint64() < cap {
    let mut n = 0U
    let mut bits = 0U
    while n < 4U {
      i = self.skip_b64_space(c, i)
      if i == c.len {
        if n == 0U {
          return Some(i)
        }
        if last == "stop-before-partial" {
          return Some(committed)
        }
        if last == "strict" || n == 1U {
          return None
        }
        break
      }
      let ch = self.unit(c, i)
      if ch == 61U {
        if n < 2U {
          return None
        }
        i = i + 1U
        i = self.skip_b64_space(c, i)
        if n == 2U {
          if i == c.len && last == "stop-before-partial" {
            return Some(committed)
          }
          if i == c.len || self.unit(c, i) != 61U {
            return None
          }
          i = i + 1U
          i = self.skip_b64_space(c, i)
        }
        if i < c.len {
          return None
        }
        if last == "strict" && (bits & (if n == 2U { 15U } else { 3U })) != 0U {
          return None
        }
        break
      }
      if n.to_uint64() > cap - out.length().to_uint64() {
        return Some(committed)
      }
      let s = match b64_sextet(ch, url) {
        Some(v) => v
        None => return None
      }
      bits = (bits << 6) | s
      n = n + 1U
      i = i + 1U
    }
    bits = bits << ((4U - n) * 6U).reinterpret_as_int()
    out.push((bits >> 16).to_byte())
    if n > 2U {
      out.push((bits >> 8).to_byte())
    }
    if n > 3U {
      out.push(bits.to_byte())
    }
    if enforce_max && out.length().to_uint64() > max_bytes {
      self.check_array_len(out.length().to_uint64())
      self.check_buffer_size(out.length().to_uint64())
      raise self.range_error("Invalid buffer length")
    }
    committed = i
    chunks = chunks + 1U
    if (chunks & 255U) == 0U {
      self.poll_work(128UL)
    }
  }
  let rem_ch = chunks & 255U
  if rem_ch >= 8U {
    self.poll_work(((rem_ch + 1U) / 2U).to_uint64())
  }
  Some(committed)
}
