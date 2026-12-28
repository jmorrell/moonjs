// Unified, bounded, unforgeable structured wire JSON codec for `JsValue`.
// Shared by `packages/js/snapshot.mbt` (MJSN v1 pending host calls & completion values)
// and `packages/wasm/lib.mbt` (all WasmGC <-> TypeScript host boundaries).

///|
pub fn json_quote(s : String) -> String {
  let sb = StringBuilder(capacity=s.length() + 4)
  sb.write_char('"')
  for i = 0; i < s.length(); i = i + 1 {
    let u = s.code_unit_at(i).to_int()
    if u == 34 {
      sb.write_string("\\\"")
    } else if u == 92 {
      sb.write_string("\\\\")
    } else if u == 10 {
      sb.write_string("\\n")
    } else if u == 13 {
      sb.write_string("\\r")
    } else if u == 9 {
      sb.write_string("\\t")
    } else if u < 32 {
      sb.write_string("\\u00")
      let hex = "0123456789abcdef"
      sb.write_char(hex.code_unit_at((u >> 4) & 15).to_int().unsafe_to_char())
      sb.write_char(hex.code_unit_at(u & 15).to_int().unsafe_to_char())
    } else {
      sb.write_char(u.unsafe_to_char())
    }
  }
  sb.write_char('"')
  sb.to_string()
}

///|
pub fn write_json_str_array(items : Array[String], sb : StringBuilder) -> Unit {
  sb.write_char('[')
  for i = 0; i < items.length(); i = i + 1 {
    if i > 0 {
      sb.write_char(',')
    }
    sb.write_string(json_quote(items[i]))
  }
  sb.write_char(']')
}

///|
let wire_b64_alphabet : String = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

///|
pub fn write_base64(bs : Bytes, sb : StringBuilder) -> Unit {
  let n = bs.length()
  let mut i = 0
  while i + 3 <= n {
    let triple = (bs[i].to_int() << 16) |
      (bs[i + 1].to_int() << 8) |
      bs[i + 2].to_int()
    sb.write_char(
      wire_b64_alphabet
      .code_unit_at((triple >> 18) & 63)
      .to_int()
      .unsafe_to_char(),
    )
    sb.write_char(
      wire_b64_alphabet
      .code_unit_at((triple >> 12) & 63)
      .to_int()
      .unsafe_to_char(),
    )
    sb.write_char(
      wire_b64_alphabet
      .code_unit_at((triple >> 6) & 63)
      .to_int()
      .unsafe_to_char(),
    )
    sb.write_char(
      wire_b64_alphabet.code_unit_at(triple & 63).to_int().unsafe_to_char(),
    )
    i = i + 3
  }
  let rem = n - i
  if rem == 1 {
    let b0 = bs[i].to_int()
    sb.write_char(
      wire_b64_alphabet.code_unit_at((b0 >> 2) & 63).to_int().unsafe_to_char(),
    )
    sb.write_char(
      wire_b64_alphabet.code_unit_at((b0 << 4) & 63).to_int().unsafe_to_char(),
    )
    sb.write_string("==")
  } else if rem == 2 {
    let b0 = bs[i].to_int()
    let b1 = bs[i + 1].to_int()
    sb.write_char(
      wire_b64_alphabet.code_unit_at((b0 >> 2) & 63).to_int().unsafe_to_char(),
    )
    sb.write_char(
      wire_b64_alphabet
      .code_unit_at(((b0 << 4) | (b1 >> 4)) & 63)
      .to_int()
      .unsafe_to_char(),
    )
    sb.write_char(
      wire_b64_alphabet.code_unit_at((b1 << 2) & 63).to_int().unsafe_to_char(),
    )
    sb.write_char('=')
  }
}

///|
fn wire_b64_val(c : Int) -> Int {
  if c >= 65 && c <= 90 {
    c - 65
  } else if c >= 97 && c <= 122 {
    c - 71
  } else if c >= 48 && c <= 57 {
    c + 4
  } else if c == 43 {
    62
  } else if c == 47 {
    63
  } else {
    -1
  }
}

///|
priv suberror WireErr {
  WireErr(String)
}

///|
fn decode_base64_strict_inner(
  s : String,
  max_bytes : Int,
) -> Bytes raise WireErr {
  let n = s.length()
  if n == 0 {
    return Bytes::make(0, b'\x00')
  }
  if (n & 3) != 0 {
    raise WireErr("Malformed base64 payload")
  }
  let mut pad = 0
  if s.code_unit_at(n - 1).to_int() == 61 {
    pad = pad + 1
    if s.code_unit_at(n - 2).to_int() == 61 {
      pad = pad + 1
    }
  }
  let out_len = (n / 4) * 3 - pad
  if out_len > max_bytes {
    raise WireErr("Array length exceeds sandbox limit")
  }
  let buf = FixedArray::make(out_len, b'\x00')
  let mut oi = 0
  let mut i = 0
  while i < n {
    let c0 = wire_b64_val(s.code_unit_at(i).to_int())
    let c1 = wire_b64_val(s.code_unit_at(i + 1).to_int())
    let last_quad = i + 4 == n
    let u2 = s.code_unit_at(i + 2).to_int()
    let u3 = s.code_unit_at(i + 3).to_int()
    let c2 = if last_quad && pad == 2 && u2 == 61 {
      0
    } else {
      wire_b64_val(u2)
    }
    let c3 = if last_quad && pad >= 1 && u3 == 61 {
      0
    } else {
      wire_b64_val(u3)
    }
    if c0 < 0 || c1 < 0 || c2 < 0 || c3 < 0 {
      raise WireErr("Invalid base64 character")
    }
    if last_quad &&
      ((pad == 1 && (c2 & 3) != 0) || (pad == 2 && (c1 & 15) != 0)) {
      raise WireErr("Non-canonical base64 padding bits")
    }
    let triple = (c0 << 18) | (c1 << 12) | (c2 << 6) | c3
    if oi < out_len {
      buf[oi] = ((triple >> 16) & 255).to_byte()
      oi = oi + 1
    }
    if oi < out_len {
      buf[oi] = ((triple >> 8) & 255).to_byte()
      oi = oi + 1
    }
    if oi < out_len {
      buf[oi] = (triple & 255).to_byte()
      oi = oi + 1
    }
    i = i + 4
  }
  Bytes::from_array(buf)
}

///|
pub fn decode_base64_strict(
  s : String,
  max_bytes : Int,
) -> Result[Bytes, String] {
  try Ok(decode_base64_strict_inner(s, max_bytes)) catch {
    WireErr(msg) => Err(msg)
  }
}

///|
fn write_tagged_str(tag : String, s : String, sb : StringBuilder) -> Unit {
  sb.write_string("{\"$t\":\"\{tag}\",\"v\":")
  sb.write_string(json_quote(s))
  sb.write_char('}')
}

///|
pub fn write_js_value_wire_json(v : JsValue, sb : StringBuilder) -> Unit {
  match v {
    JsValue::Undefined => sb.write_string("{\"$t\":\"undef\"}")
    JsValue::Null => sb.write_string("null")
    JsValue::Bool(b) => sb.write_string(if b { "true" } else { "false" })
    JsValue::Number(n) =>
      if n.is_nan() {
        write_tagged_str("num", "NaN", sb)
      } else if n.is_inf() {
        write_tagged_str(
          "num",
          if n > 0.0 { "Infinity" } else { "-Infinity" },
          sb,
        )
      } else if n.reinterpret_as_uint64() == 0x8000_0000_0000_0000UL {
        write_tagged_str("num", "-0", sb)
      } else {
        sb.write_string(n.to_string())
      }
    JsValue::String(s) => sb.write_string(json_quote(s))
    JsValue::BigInt(s) => write_tagged_str("bigint", s, sb)
    JsValue::Symbol(s) => write_tagged_str("symbol", s, sb)
    JsValue::Array(items) => write_js_values_wire_json(items, sb)
    JsValue::Object(map) => {
      sb.write_string("{\"$t\":\"obj\",\"v\":{")
      let mut first = true
      map.each(fn(k, val) {
        if !first {
          sb.write_char(',')
        }
        first = false
        sb.write_string(json_quote(k))
        sb.write_char(':')
        write_js_value_wire_json(val, sb)
      })
      sb.write_string("}}")
    }
    JsValue::Bytes(bs) => {
      sb.write_string("{\"$t\":\"ab\",\"v\":\"")
      write_base64(bs, sb)
      sb.write_string("\"}")
    }
    JsValue::TypedArray(kind, bs) => {
      sb.write_string("{\"$t\":\"ta\",\"k\":")
      sb.write_string(json_quote(kind))
      sb.write_string(",\"v\":\"")
      write_base64(bs, sb)
      sb.write_string("\"}")
    }
    JsValue::Date(ms) => {
      sb.write_string("{\"$t\":\"date\",\"v\":")
      if ms.is_nan() || ms.is_inf() {
        sb.write_string("\"NaN\"")
      } else {
        sb.write_string(ms.to_string())
      }
      sb.write_char('}')
    }
    JsValue::RegExp(source, flags) => {
      sb.write_string("{\"$t\":\"regexp\",\"s\":")
      sb.write_string(json_quote(source))
      sb.write_string(",\"f\":")
      sb.write_string(json_quote(flags))
      sb.write_char('}')
    }
    JsValue::Map(entries) => {
      sb.write_string("{\"$t\":\"map\",\"v\":[")
      for i = 0; i < entries.length(); i = i + 1 {
        if i > 0 {
          sb.write_char(',')
        }
        sb.write_char('[')
        write_js_value_wire_json(entries[i].0, sb)
        sb.write_char(',')
        write_js_value_wire_json(entries[i].1, sb)
        sb.write_char(']')
      }
      sb.write_string("]}")
    }
    JsValue::Set(items) => {
      sb.write_string("{\"$t\":\"set\",\"v\":")
      write_js_values_wire_json(items, sb)
      sb.write_char('}')
    }
    JsValue::Error(name, message) => {
      sb.write_string("{\"$t\":\"err\",\"n\":")
      sb.write_string(json_quote(name))
      sb.write_string(",\"m\":")
      sb.write_string(json_quote(message))
      sb.write_char('}')
    }
    JsValue::DomException(name, message) => {
      sb.write_string("{\"$t\":\"err\",\"n\":")
      sb.write_string(json_quote(name))
      sb.write_string(",\"m\":")
      sb.write_string(json_quote(message))
      sb.write_string(",\"d\":1}")
    }
  }
}

///|
pub fn write_js_values_wire_json(
  items : ArrayView[JsValue],
  sb : StringBuilder,
) -> Unit {
  sb.write_char('[')
  for i = 0; i < items.length(); i = i + 1 {
    if i > 0 {
      sb.write_char(',')
    }
    write_js_value_wire_json(items[i], sb)
  }
  sb.write_char(']')
}

///|
pub fn js_value_to_wire_json(v : JsValue) -> String {
  let sb = StringBuilder()
  write_js_value_wire_json(v, sb)
  sb.to_string()
}

///|
pub fn js_values_to_wire_json(items : ArrayView[JsValue]) -> String {
  let sb = StringBuilder()
  write_js_values_wire_json(items, sb)
  sb.to_string()
}

///|
pub fn parse_int_strict(s : String) -> Int? {
  let n = s.length()
  if n == 0 || n > 11 {
    return None
  }
  let mut neg = false
  let mut i = 0
  if s.code_unit_at(0).to_int() == 45 {
    neg = true
    i = 1
    if n == 1 {
      return None
    }
  }
  let mut acc = 0L
  while i < n {
    let c = s.code_unit_at(i).to_int()
    if c < 48 || c > 57 {
      return None
    }
    acc = acc * 10L + (c - 48).to_int64()
    if acc > 0x8000_0000L {
      return None
    }
    i = i + 1
  }
  let signed = if neg { -acc } else { acc }
  if signed < -0x8000_0000L || signed > 0x7FFF_FFFFL {
    return None
  }
  Some(signed.to_int())
}

///|
pub fn parse_u64_decimal(s : String) -> UInt64? {
  if s.is_empty() || s.length() > 20 {
    return None
  }
  let mut acc = 0UL
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c < 48 || c > 57 {
      return None
    }
    let d = (c - 48).to_uint64()
    if acc > (0xFFFF_FFFF_FFFF_FFFFUL - d) / 10UL {
      return None
    }
    acc = acc * 10UL + d
  }
  Some(acc)
}

///|
fn wire_typed_array_kind(name : String) -> Int? {
  for i = 0; i < typed_names.length(); i = i + 1 {
    if typed_names[i] == name {
      return Some(i)
    }
  }
  None
}

///|
priv struct WireJsonParser {
  s : String
  mut pos : Int
  tagged : Bool
  max_depth : Int
  max_string_len : Int
  max_array_len : Int
  max_nodes : Int
  max_bytes : UInt64
  mut nodes : Int
  mut bytes : UInt64
}

///|
fn make_wire_parser(
  s : String,
  limits : SandboxLimits,
  tagged : Bool,
) -> WireJsonParser {
  let max_bytes = if limits.heap_limit < 65536 {
    65536UL
  } else {
    limits.heap_limit.to_uint64()
  }
  let mut max_nodes = max_bytes / 16UL
  if max_nodes > 262_144UL {
    max_nodes = 262_144UL
  }
  let max_depth = if limits.max_value_depth < 0 {
    0
  } else if limits.max_value_depth > 1024 {
    1024
  } else {
    limits.max_value_depth
  }
  {
    s,
    pos: 0,
    tagged,
    max_depth,
    max_string_len: if limits.max_string_len < 0 {
      0
    } else {
      limits.max_string_len
    },
    max_array_len: if limits.max_array_len < 0 {
      0
    } else {
      limits.max_array_len
    },
    max_nodes: max_nodes.to_int(),
    max_bytes,
    nodes: 0,
    bytes: 0UL,
  }
}

///|
fn WireJsonParser::charge(
  self : WireJsonParser,
  extra_bytes : UInt64,
) -> Unit raise WireErr {
  self.nodes = self.nodes + 1
  self.bytes = self.bytes + 16UL + extra_bytes
  if self.nodes > self.max_nodes || self.bytes > self.max_bytes {
    raise WireErr("Wire payload exceeds sandbox limit")
  }
}

///|
fn WireJsonParser::charge_bytes(
  self : WireJsonParser,
  extra_bytes : UInt64,
) -> Unit raise WireErr {
  self.bytes = self.bytes + extra_bytes
  if self.bytes > self.max_bytes {
    raise WireErr("Wire payload exceeds sandbox limit")
  }
}

///|
fn WireJsonParser::skip_ws(self : WireJsonParser) -> Unit {
  while self.pos < self.s.length() {
    let c = self.s.code_unit_at(self.pos).to_int()
    if c == 32 || c == 9 || c == 10 || c == 13 {
      self.pos = self.pos + 1
    } else {
      break
    }
  }
}

///|
fn wire_hex_digit(h : Int) -> Int? {
  if h >= 48 && h <= 57 {
    Some(h - 48)
  } else if h >= 65 && h <= 70 {
    Some(h - 55)
  } else if h >= 97 && h <= 102 {
    Some(h - 87)
  } else {
    None
  }
}

///|
fn WireJsonParser::parse_str(
  self : WireJsonParser,
  limit : Int,
) -> String raise WireErr {
  if self.pos >= self.s.length() ||
    self.s.code_unit_at(self.pos).to_int() != 34 {
    raise WireErr("Expected string")
  }
  self.pos = self.pos + 1
  let sb = StringBuilder()
  let mut out_len = 0
  while self.pos < self.s.length() {
    let u = self.s.code_unit_at(self.pos).to_int()
    self.pos = self.pos + 1
    if u == 34 {
      return sb.to_string()
    }
    out_len = out_len + 1
    if out_len > limit {
      raise WireErr("Invalid string length")
    }
    if u == 92 {
      if self.pos >= self.s.length() {
        raise WireErr("Unterminated escape sequence")
      }
      let esc = self.s.code_unit_at(self.pos).to_int()
      self.pos = self.pos + 1
      match esc {
        34 => sb.write_char('"')
        92 => sb.write_char('\\')
        47 => sb.write_char('/')
        98 => sb.write_char('\b')
        102 => sb.write_char('\u{0C}')
        110 => sb.write_char('\n')
        114 => sb.write_char('\r')
        116 => sb.write_char('\t')
        117 => {
          if self.pos + 4 > self.s.length() {
            raise WireErr("Truncated unicode escape")
          }
          let mut v = 0
          for j = 0; j < 4; j = j + 1 {
            match wire_hex_digit(self.s.code_unit_at(self.pos + j).to_int()) {
              Some(d) => v = (v << 4) | d
              None => raise WireErr("Invalid unicode escape")
            }
          }
          self.pos = self.pos + 4
          sb.write_char(v.unsafe_to_char())
        }
        _ => raise WireErr("Invalid escape character")
      }
    } else if u < 32 {
      raise WireErr("Unescaped control character in string")
    } else {
      sb.write_char(u.unsafe_to_char())
    }
  }
  raise WireErr("Unterminated string")
}

///|
fn WireJsonParser::decode_raw_obj(
  self : WireJsonParser,
  map : Map[String, JsValue],
) -> JsValue raise WireErr {
  if !self.tagged {
    return JsValue::Object(map)
  }
  match map.get("$t") {
    Some(JsValue::String("undef")) => JsValue::Undefined
    Some(JsValue::String("num")) =>
      match map.get("v") {
        Some(JsValue::String("NaN")) =>
          JsValue::Number((0x7FF8_0000_0000_0000UL).reinterpret_as_double())
        Some(JsValue::String("Infinity")) =>
          JsValue::Number((0x7FF0_0000_0000_0000UL).reinterpret_as_double())
        Some(JsValue::String("-Infinity")) =>
          JsValue::Number((0xFFF0_0000_0000_0000UL).reinterpret_as_double())
        Some(JsValue::String("-0")) =>
          JsValue::Number((0x8000_0000_0000_0000UL).reinterpret_as_double())
        _ => raise WireErr("Malformed num wire tag")
      }
    Some(JsValue::String("bigint")) =>
      match map.get("v") {
        Some(JsValue::String(bs)) => {
          if bs.length() > self.max_string_len {
            raise WireErr("Invalid string length")
          }
          self.charge_bytes(bs.length().to_uint64() * 2UL)
          JsValue::BigInt(bs)
        }
        _ => raise WireErr("Malformed bigint wire tag")
      }
    Some(JsValue::String("symbol")) =>
      match map.get("v") {
        Some(JsValue::String(ss)) => {
          if ss.length() > self.max_string_len {
            raise WireErr("Invalid string length")
          }
          self.charge_bytes(ss.length().to_uint64() * 2UL)
          JsValue::Symbol(ss)
        }
        _ => raise WireErr("Malformed symbol wire tag")
      }
    Some(JsValue::String("ab")) =>
      match map.get("v") {
        Some(JsValue::String(b64)) => {
          let bs = decode_base64_strict_inner(b64, self.max_array_len)
          self.charge_bytes(bs.length().to_uint64())
          JsValue::Bytes(bs)
        }
        _ => raise WireErr("Malformed ab wire tag")
      }
    Some(JsValue::String("bytes")) =>
      match map.get("v") {
        Some(JsValue::String(b64)) => {
          let bs = decode_base64_strict_inner(b64, self.max_array_len)
          self.charge_bytes(bs.length().to_uint64())
          JsValue::TypedArray("Uint8Array", bs)
        }
        Some(JsValue::Array(xs)) => {
          let buf = FixedArray::make(xs.length(), b'\x00')
          for i = 0; i < xs.length(); i = i + 1 {
            match xs[i] {
              JsValue::Number(n) => {
                if !n.is_finite() || n < 0.0 || n > 255.0 || n.trunc() != n {
                  raise WireErr("Byte element out of range [0, 255]")
                }
                buf[i] = n.to_int().to_byte()
              }
              _ => raise WireErr("Malformed byte element")
            }
          }
          JsValue::TypedArray("Uint8Array", Bytes::from_array(buf))
        }
        _ => raise WireErr("Malformed bytes wire tag")
      }
    Some(JsValue::String("ta")) =>
      match (map.get("k"), map.get("v")) {
        (Some(JsValue::String(kind)), Some(JsValue::String(b64))) =>
          match wire_typed_array_kind(kind) {
            Some(kidx) => {
              let bs = decode_base64_strict_inner(b64, self.max_array_len)
              let w = typed_widths[kidx].to_int()
              if bs.length() % w != 0 {
                raise WireErr("Misaligned TypedArray wire payload")
              }
              self.charge_bytes(bs.length().to_uint64())
              JsValue::TypedArray(kind, bs)
            }
            None => raise WireErr("Unknown TypedArray wire tag kind")
          }
        _ => raise WireErr("Malformed ta wire tag")
      }
    Some(JsValue::String("date")) =>
      match map.get("v") {
        Some(JsValue::Number(n)) => JsValue::Date(n)
        Some(JsValue::String("NaN")) =>
          JsValue::Date((0x7FF8_0000_0000_0000UL).reinterpret_as_double())
        _ => raise WireErr("Malformed date wire tag")
      }
    Some(JsValue::String("regexp")) =>
      match (map.get("s"), map.get("f")) {
        (Some(JsValue::String(src)), Some(JsValue::String(flg))) => {
          if src.length() > self.max_string_len ||
            flg.length() > self.max_string_len {
            raise WireErr("Invalid string length")
          }
          self.charge_bytes((src.length() + flg.length()).to_uint64() * 2UL)
          JsValue::RegExp(src, flg)
        }
        _ => raise WireErr("Malformed regexp wire tag")
      }
    Some(JsValue::String("map")) =>
      match map.get("v") {
        Some(JsValue::Array(items)) => {
          let entries : Array[(JsValue, JsValue)] = Array(
            capacity=items.length(),
          )
          for item in items {
            match item {
              JsValue::Array(pair) =>
                if pair.length() == 2 {
                  entries.push((pair[0], pair[1]))
                } else {
                  raise WireErr("Malformed map entry wire tag")
                }
              _ => raise WireErr("Malformed map entry wire tag")
            }
          }
          JsValue::Map(entries)
        }
        _ => raise WireErr("Malformed map wire tag")
      }
    Some(JsValue::String("set")) =>
      match map.get("v") {
        Some(JsValue::Array(items)) => JsValue::Set(items)
        _ => raise WireErr("Malformed set wire tag")
      }
    Some(JsValue::String("err")) =>
      match (map.get("n"), map.get("m")) {
        (Some(JsValue::String(name)), Some(JsValue::String(msg))) => {
          if name.length() > self.max_string_len ||
            msg.length() > self.max_string_len {
            raise WireErr("Invalid string length")
          }
          self.charge_bytes((name.length() + msg.length()).to_uint64() * 2UL)
          let is_dom = match map.get("d") {
            Some(JsValue::Number(d)) => d != 0.0
            Some(JsValue::Bool(b)) => b
            _ => false
          }
          if is_dom {
            JsValue::DomException(name, msg)
          } else {
            JsValue::Error(name, msg)
          }
        }
        _ => raise WireErr("Malformed err wire tag")
      }
    Some(JsValue::String("obj")) =>
      match map.get("v") {
        Some(JsValue::Object(inner)) => JsValue::Object(inner)
        _ => raise WireErr("Malformed obj wire tag")
      }
    Some(_) => raise WireErr("Unknown wire tag")
    None => JsValue::Object(map)
  }
}

///|
fn WireJsonParser::parse_raw_obj(
  self : WireJsonParser,
  depth : Int,
  allow_tag_wrapper : Bool,
) -> Map[String, JsValue] raise WireErr {
  self.pos = self.pos + 1
  self.skip_ws()
  let map : Map[String, JsValue] = Map([])
  if self.pos >= self.s.length() {
    raise WireErr("Unterminated object")
  }
  if self.s.code_unit_at(self.pos).to_int() == 125 {
    self.pos = self.pos + 1
    return map
  }
  while true {
    self.skip_ws()
    let key_cap = if allow_tag_wrapper && self.max_string_len < 16 {
      16
    } else {
      self.max_string_len
    }
    let k = self.parse_str(key_cap)
    if !allow_tag_wrapper {
      self.charge_bytes(k.length().to_uint64() * 2UL)
    }
    self.skip_ws()
    if self.pos >= self.s.length() ||
      self.s.code_unit_at(self.pos).to_int() != 58 {
      raise WireErr("Expected ':' in object")
    }
    self.pos = self.pos + 1
    self.skip_ws()
    let v = if allow_tag_wrapper && k == "$t" {
      JsValue::String(self.parse_str(32))
    } else if allow_tag_wrapper &&
      (k == "k" || k == "s" || k == "f" || k == "n" || k == "m") &&
      self.pos < self.s.length() &&
      self.s.code_unit_at(self.pos).to_int() == 34 {
      let lim = if k == "k" { 32 } else { self.max_string_len }
      JsValue::String(self.parse_str(lim))
    } else if allow_tag_wrapper && k == "d" {
      self.parse_val(depth)
    } else if allow_tag_wrapper && k == "v" {
      let c = if self.pos < self.s.length() {
        self.s.code_unit_at(self.pos).to_int()
      } else {
        -1
      }
      if c == 123 {
        JsValue::Object(self.parse_raw_obj(depth, false))
      } else if c == 34 {
        let b64_cap = if self.max_array_len > 0x5FFF_FFFF {
          0x7FFF_FFFF
        } else {
          ((self.max_array_len + 2) / 3) * 4
        }
        let mut lim = if b64_cap > self.max_string_len {
          b64_cap
        } else {
          self.max_string_len
        }
        if lim < 16 {
          lim = 16
        }
        JsValue::String(self.parse_str(lim))
      } else if c == 91 {
        let is_map_or_bytes = match map.get("$t") {
          Some(JsValue::String("map")) | Some(JsValue::String("bytes")) => true
          _ => false
        }
        self.parse_array(depth, !is_map_or_bytes)
      } else {
        self.parse_val(depth)
      }
    } else {
      self.parse_val(depth + 1)
    }
    map.set(k, v)
    self.skip_ws()
    if self.pos >= self.s.length() {
      raise WireErr("Unterminated object")
    }
    let sep = self.s.code_unit_at(self.pos).to_int()
    if sep == 44 {
      self.pos = self.pos + 1
    } else if sep == 125 {
      self.pos = self.pos + 1
      return map
    } else {
      raise WireErr("Expected ',' or '}' in object")
    }
  }
  map
}

///|
fn WireJsonParser::parse_array(
  self : WireJsonParser,
  depth : Int,
  bump_depth : Bool,
) -> JsValue raise WireErr {
  self.pos = self.pos + 1
  self.skip_ws()
  let arr : Array[JsValue] = []
  if self.pos >= self.s.length() {
    raise WireErr("Unterminated array")
  }
  if self.s.code_unit_at(self.pos).to_int() == 93 {
    self.pos = self.pos + 1
    return JsValue::Array(arr)
  }
  let child_depth = if bump_depth { depth + 1 } else { depth }
  while true {
    if arr.length() >= self.max_array_len {
      raise WireErr("Array length exceeds sandbox limit")
    }
    arr.push(self.parse_val(child_depth))
    self.skip_ws()
    if self.pos >= self.s.length() {
      raise WireErr("Unterminated array")
    }
    let sep = self.s.code_unit_at(self.pos).to_int()
    if sep == 44 {
      self.pos = self.pos + 1
    } else if sep == 93 {
      self.pos = self.pos + 1
      return JsValue::Array(arr)
    } else {
      raise WireErr("Expected ',' or ']' in array")
    }
  }
  JsValue::Array(arr)
}

///|
fn WireJsonParser::parse_number(self : WireJsonParser) -> Double raise WireErr {
  let start = self.pos
  let len = self.s.length()
  let max_end = if start + 1024 < len { start + 1024 } else { len }
  if self.pos < max_end && self.s.code_unit_at(self.pos).to_int() == 45 {
    self.pos = self.pos + 1
  }
  if self.pos >= max_end {
    raise WireErr("Invalid number in wire JSON")
  }
  let c0 = self.s.code_unit_at(self.pos).to_int()
  if c0 == 48 {
    self.pos = self.pos + 1
  } else if c0 >= 49 && c0 <= 57 {
    self.pos = self.pos + 1
    while self.pos < max_end {
      let d = self.s.code_unit_at(self.pos).to_int()
      if d >= 48 && d <= 57 {
        self.pos = self.pos + 1
      } else {
        break
      }
    }
  } else {
    raise WireErr("Invalid number in wire JSON")
  }
  if self.pos < max_end && self.s.code_unit_at(self.pos).to_int() == 46 {
    self.pos = self.pos + 1
    let frac_start = self.pos
    while self.pos < max_end {
      let d = self.s.code_unit_at(self.pos).to_int()
      if d >= 48 && d <= 57 {
        self.pos = self.pos + 1
      } else {
        break
      }
    }
    if self.pos == frac_start {
      raise WireErr("Invalid number fraction in wire JSON")
    }
  }
  if self.pos < max_end {
    let e = self.s.code_unit_at(self.pos).to_int()
    if e == 101 || e == 69 {
      self.pos = self.pos + 1
      if self.pos < max_end {
        let sign = self.s.code_unit_at(self.pos).to_int()
        if sign == 43 || sign == 45 {
          self.pos = self.pos + 1
        }
      }
      let exp_start = self.pos
      while self.pos < max_end {
        let d = self.s.code_unit_at(self.pos).to_int()
        if d >= 48 && d <= 57 {
          self.pos = self.pos + 1
        } else {
          break
        }
      }
      if self.pos == exp_start {
        raise WireErr("Invalid number exponent in wire JSON")
      }
    }
  }
  if self.pos == max_end && max_end < len {
    let nxt = self.s.code_unit_at(self.pos).to_int()
    if (nxt >= 48 && nxt <= 57) || nxt == 46 || nxt == 101 || nxt == 69 {
      raise WireErr("Number literal too long in wire JSON")
    }
  }
  let num_str = self.s[start:self.pos].to_owned()
  let bs = Bytes::from_array(string_to_wtf8_bytes(num_str))
  let d = @num.parse_float(bs[:])
  if d.is_nan() {
    raise WireErr("Invalid number in wire JSON")
  }
  d
}

///|
fn WireJsonParser::parse_val(
  self : WireJsonParser,
  depth : Int,
) -> JsValue raise WireErr {
  if depth > self.max_depth {
    raise WireErr("Maximum value depth exceeded")
  }
  self.skip_ws()
  if self.pos >= self.s.length() {
    raise WireErr("Unexpected end of wire JSON")
  }
  let c = self.s.code_unit_at(self.pos).to_int()
  if c == 34 {
    let s = self.parse_str(self.max_string_len)
    self.charge(s.length().to_uint64() * 2UL)
    return JsValue::String(s)
  }
  if c == 91 {
    self.charge(0UL)
    return self.parse_array(depth, true)
  }
  if c == 123 {
    self.charge(0UL)
    let map = self.parse_raw_obj(depth, self.tagged)
    return self.decode_raw_obj(map)
  }
  if c == 116 &&
    self.pos + 4 <= self.s.length() &&
    self.s[self.pos:self.pos + 4] == "true" {
    self.pos = self.pos + 4
    self.charge(0UL)
    return JsValue::Bool(true)
  }
  if c == 102 &&
    self.pos + 5 <= self.s.length() &&
    self.s[self.pos:self.pos + 5] == "false" {
    self.pos = self.pos + 5
    self.charge(0UL)
    return JsValue::Bool(false)
  }
  if c == 110 &&
    self.pos + 4 <= self.s.length() &&
    self.s[self.pos:self.pos + 4] == "null" {
    self.pos = self.pos + 4
    self.charge(0UL)
    return JsValue::Null
  }
  let n = self.parse_number()
  self.charge(0UL)
  JsValue::Number(n)
}

///|
pub fn parse_wire_json(
  s : String,
  limits : SandboxLimits,
) -> Result[JsValue, String] {
  let p = make_wire_parser(s, limits, true)
  try {
    let v = p.parse_val(0)
    p.skip_ws()
    if p.pos != p.s.length() {
      raise WireErr("Trailing characters in wire JSON")
    }
    Ok(v)
  } catch {
    WireErr(msg) => Err(msg)
  }
}

///|
/// Parse a JSON array of structured wire values where each element starts at
/// depth 0 (matches per-argument depth accounting in `PendingHostCall.args`).
pub fn parse_wire_args_json(
  s : String,
  limits : SandboxLimits,
) -> Result[Array[JsValue], String] {
  let p = make_wire_parser(s, limits, true)
  try {
    p.skip_ws()
    if p.pos >= p.s.length() || p.s.code_unit_at(p.pos).to_int() != 91 {
      raise WireErr("Expected JSON array")
    }
    match p.parse_array(0, false) {
      JsValue::Array(items) => {
        p.skip_ws()
        if p.pos != p.s.length() {
          raise WireErr("Trailing characters in wire JSON")
        }
        Ok(items)
      }
      _ => raise WireErr("Expected JSON array")
    }
  } catch {
    WireErr(msg) => Err(msg)
  }
}

///|
/// Parse a plain (untagged) JSON document (used for session config envelopes).
pub fn parse_plain_json(s : String) -> Result[JsValue, String] {
  let limits : SandboxLimits = {
    max_steps: 0UL,
    heap_limit: 64 * 1024 * 1024,
    max_string_len: 16 * 1024 * 1024,
    max_array_len: 1_000_000,
    max_pending_promises: 0,
    max_value_depth: 64,
  }
  let p = make_wire_parser(s, limits, false)
  try {
    let v = p.parse_val(0)
    p.skip_ws()
    if p.pos != p.s.length() {
      raise WireErr("Trailing JSON")
    }
    Ok(v)
  } catch {
    WireErr(msg) => Err(msg)
  }
}

///|
/// Parse a JSON array of `HostCallResolution` objects `[{id, ok, value?, error?}]`
/// where each `value` is parsed as a structured wire value starting at depth 0.
pub fn parse_resolutions_wire_json(
  s : String,
  limits : SandboxLimits,
) -> Result[Array[HostCallResolution], String] {
  let p = make_wire_parser(s, limits, true)
  try {
    p.skip_ws()
    if p.pos >= p.s.length() || p.s.code_unit_at(p.pos).to_int() != 91 {
      raise WireErr("Resolutions must be a JSON array")
    }
    p.pos = p.pos + 1
    p.skip_ws()
    let out : Array[HostCallResolution] = []
    if p.pos < p.s.length() && p.s.code_unit_at(p.pos).to_int() == 93 {
      p.pos = p.pos + 1
      p.skip_ws()
      if p.pos != p.s.length() {
        raise WireErr("Trailing characters in resolutions JSON")
      }
      return Ok(out)
    }
    while true {
      if out.length() >= p.max_array_len {
        raise WireErr("Resolutions count exceeds sandbox limit")
      }
      p.skip_ws()
      if p.pos >= p.s.length() || p.s.code_unit_at(p.pos).to_int() != 123 {
        raise WireErr("Resolution item must be a JSON object")
      }
      p.pos = p.pos + 1
      p.skip_ws()
      let mut pid : Int? = None
      let mut ok_flag : Bool? = None
      let mut value : JsValue = JsValue::Undefined
      let mut err_msg = ""
      if p.pos < p.s.length() && p.s.code_unit_at(p.pos).to_int() == 125 {
        p.pos = p.pos + 1
      } else {
        while true {
          p.skip_ws()
          let key = p.parse_str(32)
          p.skip_ws()
          if p.pos >= p.s.length() || p.s.code_unit_at(p.pos).to_int() != 58 {
            raise WireErr("Expected ':' in resolution object")
          }
          p.pos = p.pos + 1
          p.skip_ws()
          if key == "id" {
            let n = p.parse_number()
            if !n.is_finite() ||
              n.trunc() != n ||
              n < -2147483648.0 ||
              n > 2147483647.0 {
              raise WireErr("Resolution id must be a 32-bit integer")
            }
            pid = Some(n.to_int())
          } else if key == "ok" {
            match p.parse_val(0) {
              JsValue::Bool(b) => ok_flag = Some(b)
              _ => raise WireErr("Resolution ok must be boolean")
            }
          } else if key == "value" {
            // Budget each resolution independently (matching host encodeWireValue per call)
            // while bounding total resolution count by max_array_len.
            p.nodes = 0
            p.bytes = 0UL
            value = p.parse_val(0)
          } else if key == "error" {
            let err_cap = if p.max_string_len > 4096 {
              p.max_string_len
            } else {
              4096
            }
            err_msg = p.parse_str(err_cap)
          } else {
            let _ = p.parse_val(0)
          }
          p.skip_ws()
          if p.pos >= p.s.length() {
            raise WireErr("Unterminated resolution object")
          }
          let sep = p.s.code_unit_at(p.pos).to_int()
          if sep == 44 {
            p.pos = p.pos + 1
          } else if sep == 125 {
            p.pos = p.pos + 1
            break
          } else {
            raise WireErr("Expected ',' or '}' in resolution object")
          }
        }
      }
      let id = match pid {
        Some(v) => v
        None => raise WireErr("Resolution missing numeric id")
      }
      let ok = match ok_flag {
        Some(v) => v
        None => raise WireErr("Resolution missing boolean ok")
      }
      out.push({ promise_id: id, ok, value, error: err_msg })
      p.skip_ws()
      if p.pos >= p.s.length() {
        raise WireErr("Unterminated resolutions array")
      }
      let sep = p.s.code_unit_at(p.pos).to_int()
      if sep == 44 {
        p.pos = p.pos + 1
      } else if sep == 93 {
        p.pos = p.pos + 1
        break
      } else {
        raise WireErr("Expected ',' or ']' in resolutions array")
      }
    }
    p.skip_ws()
    if p.pos != p.s.length() {
      raise WireErr("Trailing characters in resolutions JSON")
    }
    Ok(out)
  } catch {
    WireErr(msg) => Err(msg)
  }
}
