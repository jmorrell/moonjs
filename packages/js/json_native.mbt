// JSON intrinsic object: JSON.parse (with reviver + source text access),
// JSON.stringify (with replacer, space, toJSON, circular detection),
// JSON.rawJSON, and JSON.isRawJSON with full SandboxLimits enforcement.
// Ported from .upstream/blood-browser/pkg/engine/js/json_native.blood.

///|
const RAW_JSON : UInt32 = 90U

///|
const JSON_MAX_NESTING : UInt32 = 1500U

///|
fn Runtime::install_json(self : Runtime) -> Unit {
  let m = self.add_mod({ f: json_dispatch })
  let obj = self.new_object()
  self.set_tag(obj, "JSON")
  self.install(obj, m, [
    def_method("parse", 0U, len=2U),
    def_method("stringify", 1U, len=3U),
    def_method("rawJSON", 2U, len=1U),
    def_method("isRawJSON", 3U, len=1U),
  ])
  self.define_global("JSON", obj)
}

///|
fn json_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let result = try {
    rt.json_call(id, { base, argc })
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = result
  true
}

///|
fn Runtime::json_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let arg = self.arg(a, 0U)
  if id == 1U {
    return self.json_stringify(arg, self.arg(a, 1U), self.arg(a, 2U))
  }
  if id == 3U {
    return Value::bool(self.is_state(arg, RAW_JSON))
  }
  let text = self.to_string(arg)
  let slen = self.str_len(text).to_uint64()
  if slen >= 64UL {
    self.poll_work(1UL + slen / 8UL)
  }
  let b = self.to_wtf8(text)
  if id == 2U {
    let ok_depth = try {
      json_validate_with_depth(b, self.max_value_depth())
    } catch {
      JsonBad(_) => raise self.syntax_error(json_message(b))
    }
    if !ok_depth {
      raise self.range_error("Maximum value depth exceeded")
    }
    let t = self.json_token(b, 0)
    if t.start != 0 ||
      t.end != b.length() ||
      t.kind == JObject ||
      t.kind == JArray {
      raise self.syntax_error("Expected a JSON primitive")
    }
    let raw = self.new_state_object(val_null, RAW_JSON, [text])
    let k = self.key("rawJSON")
    self.define_flags(raw, k, text, ENUMERABLE)
    let _ = self.prevent_extensions(raw.ix())
    return raw
  }
  self.json_parse(b, self.arg(a, 1U))
}

///|
fn Runtime::json_token(
  self : Runtime,
  b : ArrayView[Byte],
  at : Int,
) -> JsonToken raise Throw {
  try {
    json_scan(b, at)
  } catch {
    JsonBad(_) => raise self.syntax_error("Invalid JSON")
  }
}

///|
#derive(Eq, Hash)
priv struct JsonPlace {
  holder : UInt32
  key : UInt64
}

///|
priv struct JsonSource {
  value : Value
  start : Int
  end : Int
}

///|
/// Parse WTF-8 JSON bytes into the JS heap with full grammar validation,
/// optional reviver + ES2026 source text access, and SandboxLimits enforcement
/// (`max_value_depth`, `max_string_len`, `max_array_len`, and periodic `poll()`).
fn Runtime::json_parse(
  self : Runtime,
  b : ArrayView[Byte],
  reviver : Value,
) -> Value raise Throw {
  self.poll_work(1UL + b.length().to_uint64() / 16UL)
  let ok_depth = try {
    json_validate_with_depth(b, self.max_value_depth())
  } catch {
    JsonBad(_) => raise self.syntax_error(json_message(b))
  }
  if !ok_depth {
    raise self.range_error("Maximum value depth exceeded")
  }
  let revive = self.is_callable(reviver)
  let sources : Map[JsonPlace, JsonSource] = Map([])
  let mut sources_bytes = 0UL
  let empty = self.key("")
  self.no_gc = self.no_gc + 1U
  let root = {
    errdefer {
      self.no_gc = self.no_gc - 1U
    }
    let root = self.new_object()
    let stack : Array[Value] = []
    let mut holder = root
    let mut key = empty
    let scratch : Array[UInt16] = []
    let mut at = 0
    let mut tokens = 0U
    while at < b.length() {
      tokens = tokens + 1U
      if (tokens & 1023U) == 0U {
        self.poll_work(128UL)
      } else if self.debt >= self.heap_limit {
        self.poll()
      }
      let t = self.json_token(b, at)
      at = t.end
      let v = match t.kind {
        JEof => break
        JComma | JColon => continue
        JEndObject | JEndArray => {
          holder = match stack.pop() {
            Some(prev) => prev
            None => root
          }
          continue
        }
        JObject => {
          self.check_value_depth(stack.length())
          self.new_object()
        }
        JArray => {
          self.check_value_depth(stack.length())
          self.new_array([])
        }
        JNull => val_null
        JTrue => val_true
        JFalse => val_false
        JNumber => {
          let num_bytes = Bytes::from_array(b[t.start:t.end])
          Value::num(@num.decimal_value(num_bytes, 0, num_bytes.length()))
        }
        JString =>
          if !t.escaped {
            let slice = b[t.start + 1:t.end - 1]
            if slice.length().to_uint64() > self.max_allowed_string_len() {
              let mut units = 0UL
              for i = 0; i < slice.length(); i = i + 1 {
                if (slice[i] & b'\xC0') != b'\x80' {
                  units = units + (if slice[i] >= b'\xF0' { 2UL } else { 1UL })
                }
              }
              self.check_string_len(units, true)
            }
            self.str_wtf8(slice)
          } else {
            scratch.clear()
            try {
              json_unquote(b[t.start:t.end], scratch)
            } catch {
              JsonBad(_) => raise self.syntax_error("Invalid string")
            }
            self.check_string_len(scratch.length().to_uint64(), true)
            self.str_utf16(scratch)
          }
      }
      let array = self.class_of(holder) == CLASS_ARRAY
      if array {
        key = Key::index(self.array_len(holder.ix()))
        self.array_push_checked(holder, v)
      } else {
        if holder != root && key.bits == 0UL {
          key = self.key_of(v)
          continue
        }
        self.define_prop(holder, key, v)
      }
      if revive && !v.is_object() {
        sources_bytes = sources_bytes + 64UL
        self.charge(64UL)
        if sources_bytes > self.heap_limit {
          self.terminated = true
          self.termination_reason = "JavaScript heap limit exceeded"
          raise self.range_error("JavaScript heap limit exceeded")
        }
        sources.set(
          JsonPlace::{ holder: holder.ix(), key: key.bits },
          JsonSource::{ value: v, start: t.start, end: t.end },
        )
      }
      key = { bits: 0UL }
      if v.is_object() {
        stack.push(holder)
        holder = v
      }
    }
    let rem_tok = tokens & 1023U
    if rem_tok >= 32U {
      self.poll_work(((rem_tok + 7U) / 8U).to_uint64())
    }
    root
  }
  self.no_gc = self.no_gc - 1U
  if !revive {
    return self.get(root, empty)
  }
  let root_r = self.root(root)
  let res = {
    errdefer {
      self.unroot(root_r)
    }
    self.json_revive(root, empty, reviver, b, sources, 0)
  }
  self.unroot(root_r)
  res
}

///|
fn Runtime::json_enumerable_names(
  self : Runtime,
  obj : Value,
) -> Array[Key] raise Throw {
  let result : Array[Key] = []
  let keys = self.own_keys(obj.ix())
  for i = 0; i < keys.length(); i = i + 1 {
    if (i & 1023) == 0 {
      self.poll()
    }
    let k = keys[i]
    if k.is_symbol() {
      continue
    }
    match self.get_own(obj.ix(), k) {
      Some(d) =>
        if (d.flags & ENUMERABLE) != 0U {
          result.push(k)
        }
      None => ()
    }
  }
  result
}

///|
fn Runtime::json_revive(
  self : Runtime,
  obj : Value,
  key : Key,
  reviver : Value,
  b : ArrayView[Byte],
  sources : Map[JsonPlace, JsonSource],
  depth : Int,
) -> Value raise Throw {
  self.check_value_depth(depth)
  if self.nesting >= JSON_MAX_NESTING {
    raise self.range_error("Maximum call stack size exceeded")
  }
  self.nesting = self.nesting + 1U
  let res = {
    errdefer {
      self.nesting = self.nesting - 1U
    }
    let v = self.get(obj, key)
    let context = self.new_object()
    if v.is_object() {
      let array = self.is_array(v)
      let keys : Array[Key] = if array {
        []
      } else {
        self.json_enumerable_names(v)
      }
      let n = if array { self.length_of(v) } else { keys.length().to_uint64() }
      for i = 0UL; i < n; i = i + 1UL {
        if (i & 1023UL) == 0UL {
          self.poll()
        }
        let k = if array { self.key_at(i) } else { keys[i.to_int()] }
        let child = self.json_revive(v, k, reviver, b, sources, depth + 1)
        if child.is_undefined() {
          let _ = self.delete(v, k)
        } else {
          let _ = self.define_own(v.ix(), k, Desc::data(child, PLAIN))
        }
      }
    } else {
      match sources.get(JsonPlace::{ holder: obj.ix(), key: key.bits }) {
        Some(src) =>
          if self.same_value(v, src.value) {
            let slice = b[src.start:src.end]
            self.check_string_len(slice.length().to_uint64(), false)
            let text = self.str_wtf8(slice)
            let k = self.key("source")
            self.define_prop(context, k, text)
          }
        None => ()
      }
    }
    let name = self.key_value(key)
    self.call(reviver, obj, [name, v, context])
  }
  self.nesting = self.nesting - 1U
  res
}

///|
priv struct JsonWriter {
  out : Array[Byte]
  mut out_units : UInt64
  gap : Array[Byte]
  gap_units : UInt64
  path : Array[Value]
  replacer : Value
  filter : Bool
  names : Array[Key]
  max_out : UInt64
  max_bytes : UInt64
  mut work_pending : UInt64
}

///|
fn json_push_str(out : Array[Byte], s : String) -> Unit {
  for i = 0; i < s.length(); i = i + 1 {
    out.push(s.code_unit_at(i).to_byte())
  }
}

///|
fn json_push_bytes(out : Array[Byte], b : ArrayView[Byte]) -> Unit {
  for i = 0; i < b.length(); i = i + 1 {
    out.push(b[i])
  }
}

///|
fn Runtime::json_reserve_out(
  self : Runtime,
  w : JsonWriter,
  extra_units : UInt64,
  extra_bytes? : UInt64 = extra_units,
) -> Unit raise Throw {
  if extra_units > w.max_out || w.out_units > w.max_out - extra_units {
    self.check_string_len(w.max_out + 1UL, false)
    raise self.range_error("Invalid string length")
  }
  let cur_b = w.out.length().to_uint64()
  if extra_bytes > w.max_bytes || cur_b > w.max_bytes - extra_bytes {
    self.terminated = true
    self.termination_reason = "JavaScript heap limit exceeded"
    raise self.range_error("JavaScript heap limit exceeded")
  }
}

///|
fn Runtime::json_stringify(
  self : Runtime,
  v : Value,
  replacer : Value,
  space : Value,
) -> Value raise Throw {
  let callable = self.is_callable(replacer)
  let filter = !callable && self.is_array(replacer)
  let names : Array[Key] = []
  if filter {
    let count = self.length_of(replacer)
    let seen : Set[UInt64] = Set([])
    for i = 0UL; i < count; i = i + 1UL {
      if (i & 1023UL) == 0UL {
        self.poll()
      }
      let idx = self.key_at(i)
      let x = self.get(replacer, idx)
      let cls = self.class_of(x)
      if x.is_number() ||
        x.is_string() ||
        cls == CLASS_STRING ||
        cls == CLASS_NUMBER {
        let s = self.to_string(x)
        let k = self.key_of(s)
        if !seen.contains(k.bits) {
          seen.insert(k.bits)
          names.push(k)
        }
      }
    }
  }
  let pad = match self.class_of(space) {
    CLASS_NUMBER => Value::num(self.to_number(space))
    CLASS_STRING => self.to_string(space)
    _ => space
  }
  let mut gap : Array[Byte] = []
  let mut gap_units = 0UL
  if pad.is_number() {
    let n = pad.as_num()
    let count = if !(n > 0.0) {
      0
    } else if n >= 10.0 {
      10
    } else {
      n.to_int()
    }
    gap = Array::make(count, b' ')
    gap_units = count.to_uint64()
  } else if pad.is_string() {
    let len = self.str_len(pad)
    let take = if len < 10U { len } else { 10U }
    let prefix = self.substring(pad, 0U, take)
    gap = self.to_wtf8(prefix)
    gap_units = take.to_uint64()
  }
  let w : JsonWriter = {
    out: [],
    out_units: 0UL,
    gap,
    gap_units,
    path: [],
    replacer: if callable { replacer } else { val_undefined },
    filter,
    names,
    max_out: self.max_allowed_string_len(),
    max_bytes: self.heap_limit,
    work_pending: 0UL,
  }
  let root = self.new_object()
  let empty = self.key("")
  self.define_prop(root, empty, v)
  let ok = self.json_write(w, root, empty, 0)
  if w.work_pending > 0UL {
    self.poll_work(w.work_pending)
    w.work_pending = 0UL
  }
  if !ok {
    return val_undefined
  }
  self.check_string_len(w.out_units, false)
  self.str_wtf8(w.out)
}

///|
fn Runtime::json_indent(self : Runtime, w : JsonWriter) -> Unit raise Throw {
  if !w.gap.is_empty() {
    let depth_n = w.path.length().to_uint64()
    let add_units = 1UL + depth_n * w.gap_units
    let add_bytes = 1UL + depth_n * w.gap.length().to_uint64()
    self.json_reserve_out(w, add_units, extra_bytes=add_bytes)
    w.out.push(b'\n')
    for _i = 0; _i < w.path.length(); _i = _i + 1 {
      json_push_bytes(w.out, w.gap)
    }
    w.out_units = w.out_units + add_units
  }
}

///|
/// Exact UTF-16 code units and upper-bound WTF-8 bytes `json_quote` writes.
fn Runtime::json_quoted_metrics(self : Runtime, c : Chars) -> (UInt64, UInt64) {
  let mut units = 2UL
  let mut bytes = 2UL
  for i = 0U; i < c.len; i = i + 1U {
    let u = self.unit(c, i)
    if u == 8U || u == 9U || u == 10U || u == 12U || u == 13U || u == 34U || u == 92U {
      units = units + 2UL
      bytes = bytes + 2UL
    } else if u < 32U || (u >= 0xD800U && u <= 0xDFFFU) {
      if u >= 0xD800U && u <= 0xDBFFU && i + 1U < c.len {
        let lo = self.unit(c, i + 1U)
        if lo >= 0xDC00U && lo <= 0xDFFFU {
          // Valid surrogate pair: 2 UTF-16 code units -> 4 UTF-8 bytes
          units = units + 1UL
          bytes = bytes + 2UL
          continue
        }
      }
      if u >= 0xDC00U && u <= 0xDFFFU && i > 0U {
        let hi = self.unit(c, i - 1U)
        if hi >= 0xD800U && hi <= 0xDBFFU {
          units = units + 1UL
          bytes = bytes + 2UL
          continue
        }
      }
      units = units + 6UL
      bytes = bytes + 6UL
    } else if u < 128U {
      units = units + 1UL
      bytes = bytes + 1UL
    } else if u < 2048U {
      units = units + 1UL
      bytes = bytes + 2UL
    } else {
      units = units + 1UL
      bytes = bytes + 3UL
    }
  }
  (units, bytes)
}

///|
fn Runtime::json_quote(
  self : Runtime,
  w : JsonWriter,
  v : Value,
) -> Unit raise Throw {
  let c = self.chars(v)
  // Charge fuel proportional to quoted string length so large strings cannot
  // bypass step limits.
  if c.len >= 32U {
    self.poll_work(1UL + c.len.to_uint64() / 16UL)
  }
  // Lower bound check in O(1) before scanning or quoting.
  self.json_reserve_out(w, c.len.to_uint64() + 2UL)
  let (q_units, q_bytes) = self.json_quoted_metrics(c)
  self.json_reserve_out(w, q_units, extra_bytes=q_bytes)
  let off = u32i(c.off)
  let len = u32i(c.len)
  if c.wide {
    json_quote_utf16(w.out, self.wide[off:off + len])
  } else {
    json_quote_latin1(w.out, self.latin[off:off + len])
  }
  w.out_units = w.out_units + q_units
}

///|
fn Runtime::json_prepare_value(
  self : Runtime,
  w : JsonWriter,
  obj : Value,
  k : Key,
  depth : Int,
) -> Value? raise Throw {
  self.check_value_depth(depth)
  let mut v = self.get(obj, k)
  if v.is_object() || v.is_bigint() {
    let to_json = self.get_str(v, "toJSON")
    if self.is_callable(to_json) {
      let name = self.key_value(k)
      v = self.call(to_json, v, [name])
    }
  }
  if !w.replacer.is_undefined() {
    let name = self.key_value(k)
    v = self.call(w.replacer, obj, [name, v])
  }
  match self.class_of(v) {
    CLASS_NUMBER => v = Value::num(self.to_number(v))
    CLASS_STRING => v = self.to_string(v)
    CLASS_BOOLEAN | CLASS_BIGINT => v = self.hidden(v, 0U)
    _ => ()
  }
  if v.is_string() ||
    v.is_number() ||
    v.is_null() ||
    v.is_bool() ||
    v.is_bigint() ||
    self.is_state(v, RAW_JSON) ||
    (v.is_object() && !self.is_callable(v)) {
    Some(v)
  } else {
    None
  }
}

///|
fn Runtime::json_emit_value(
  self : Runtime,
  w : JsonWriter,
  v : Value,
  depth : Int,
) -> Unit raise Throw {
  if v.is_string() {
    self.json_quote(w, v)
  } else if v.is_number() {
    let x = v.as_num()
    if x.is_finite() {
      let text = @num.to_text(x)
      let n = text.length().to_uint64()
      self.json_reserve_out(w, n)
      json_push_str(w.out, text)
      w.out_units = w.out_units + n
    } else {
      self.json_reserve_out(w, 4UL)
      json_push_str(w.out, "null")
      w.out_units = w.out_units + 4UL
    }
  } else if v.is_null() {
    self.json_reserve_out(w, 4UL)
    json_push_str(w.out, "null")
    w.out_units = w.out_units + 4UL
  } else if v.is_bool() {
    if v == val_true {
      self.json_reserve_out(w, 4UL)
      json_push_str(w.out, "true")
      w.out_units = w.out_units + 4UL
    } else {
      self.json_reserve_out(w, 5UL)
      json_push_str(w.out, "false")
      w.out_units = w.out_units + 5UL
    }
  } else if v.is_bigint() {
    raise self.type_error("Cannot serialize BigInt")
  } else if self.is_state(v, RAW_JSON) {
    let raw_v = self.hidden(v, 1U)
    let raw_u = self.str_len(raw_v).to_uint64()
    self.json_reserve_out(w, raw_u)
    let raw = self.to_wtf8(raw_v)
    self.json_reserve_out(w, raw_u, extra_bytes=raw.length().to_uint64())
    json_push_bytes(w.out, raw)
    w.out_units = w.out_units + raw_u
  } else {
    self.json_container(w, v, depth)
  }
}

///|
fn Runtime::json_write(
  self : Runtime,
  w : JsonWriter,
  obj : Value,
  k : Key,
  depth : Int,
) -> Bool raise Throw {
  match self.json_prepare_value(w, obj, k, depth) {
    Some(v) => {
      self.json_emit_value(w, v, depth)
      true
    }
    None => false
  }
}

///|
fn Runtime::json_container(
  self : Runtime,
  w : JsonWriter,
  v : Value,
  depth : Int,
) -> Unit raise Throw {
  if w.path.contains(v) {
    raise self.type_error("Converting circular structure to JSON")
  }
  self.check_value_depth(depth)
  if self.nesting >= JSON_MAX_NESTING {
    raise self.range_error("Maximum call stack size exceeded")
  }
  self.nesting = self.nesting + 1U
  {
    errdefer {
      self.nesting = self.nesting - 1U
    }
    let array = self.is_array(v)
    let keys : Array[Key] = if array || w.filter {
      []
    } else {
      self.json_enumerable_names(v)
    }
    let count = if array {
      self.length_of(v)
    } else if w.filter {
      w.names.length().to_uint64()
    } else {
      keys.length().to_uint64()
    }
    w.path.push(v)
    self.json_reserve_out(w, 1UL)
    w.out.push(if array { b'[' } else { b'{' })
    w.out_units = w.out_units + 1UL
    let mut any = false
    for i = 0UL; i < count; i = i + 1UL {
      w.work_pending = w.work_pending + 1UL
      if w.work_pending >= 128UL {
        self.poll_work(w.work_pending)
        w.work_pending = 0UL
      }
      let k = if array {
        self.key_at(i)
      } else if w.filter {
        w.names[i.to_int()]
      } else {
        keys[i.to_int()]
      }
      if !array {
        // Resolve getter / toJSON / replacer BEFORE writing comma, indent, or key
        // so omitted properties (undefined / function / symbol) never trip maxStringLen.
        match self.json_prepare_value(w, v, k, depth + 1) {
          None => continue
          Some(resolved) => {
            if any {
              self.json_reserve_out(w, 1UL)
              w.out.push(b',')
              w.out_units = w.out_units + 1UL
            }
            self.json_indent(w)
            let name = self.key_value(k)
            self.json_quote(w, name)
            let sep_len = if !w.gap.is_empty() { 2UL } else { 1UL }
            self.json_reserve_out(w, sep_len)
            w.out.push(b':')
            if !w.gap.is_empty() {
              w.out.push(b' ')
            }
            w.out_units = w.out_units + sep_len
            self.json_emit_value(w, resolved, depth + 1)
          }
        }
      } else {
        if any {
          self.json_reserve_out(w, 1UL)
          w.out.push(b',')
          w.out_units = w.out_units + 1UL
        }
        self.json_indent(w)
        match self.json_prepare_value(w, v, k, depth + 1) {
          Some(resolved) => self.json_emit_value(w, resolved, depth + 1)
          None => {
            self.json_reserve_out(w, 4UL)
            json_push_str(w.out, "null")
            w.out_units = w.out_units + 4UL
          }
        }
      }
      any = true
    }
    w.path.truncate(w.path.length() - 1)
    if any {
      self.json_indent(w)
    }
    self.json_reserve_out(w, 1UL)
    w.out.push(if array { b']' } else { b'}' })
    w.out_units = w.out_units + 1UL
  }
  self.nesting = self.nesting - 1U
}
