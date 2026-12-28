// Error constructors, stack formatting, source locations, and diagnostics.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_error.blood.

///|
fn Runtime::install_error_extras(
  self : Runtime,
  m : UInt32,
  f : Value,
) -> Unit {
  self.set_intrinsic(F_STACK_ERROR, f)
  self.install(self.proto(P_ERROR), m, [
    def_getter("stack", 102U),
    def_setter("stack", 103U),
  ])
  self.install(f, m, [
    def_method("captureStackTrace", 100U, len=2U),
    def_method("isError", 101U, len=1U),
  ])
  self.define_flags(f, self.key("stackTraceLimit"), Value::int(10), HIDDEN)
}

///|
fn Runtime::error_builtin(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let first = self.arg(a, 0U)
  if id >= 102U {
    let o = self.this_val(a)
    if !o.is_object() {
      raise self.type_error("Invalid stack receiver")
    }
    if id == 102U {
      return if self.class_of(o) == CLASS_ERROR {
        self.hidden(o, 0U)
      } else {
        val_undefined
      }
    }
    if !self.proto(F_STACK_SET).is_undefined() {
      if self.class_of(o) == CLASS_ERROR {
        self.set_hidden(o, 0U, first)
      }
      return val_undefined
    }
    if !first.is_string() {
      raise self.type_error("Stack must be a string")
    }
    if o == self.proto(P_ERROR) {
      raise self.type_error("Read-only property")
    }
    if self.get_own(o.ix(), sym_stack) is Some(_) {
      self.set(o, sym_stack, first)
    } else {
      self.create(o, sym_stack, first)
    }
    return val_undefined
  }
  if id == 101U {
    return Value::bool(self.class_of(first) == CLASS_ERROR)
  }
  if id == 100U {
    if !first.is_object() {
      raise self.type_error("Invalid stack trace target")
    }
    let stack = self.stack_text(first, self.arg(a, 1U))
    if !self.define_own(first.ix(), sym_stack, Desc::data(stack, HIDDEN)) {
      raise self.type_error("Cannot install stack")
    }
    return val_undefined
  }
  let p = self.proto_from_new_target(id)
  let e = self.new_object_with(p, CLASS_ERROR, 1U)
  let offset = if id == P_SUPPRESSED_ERROR {
    2U
  } else if id == P_AGGREGATE_ERROR {
    1U
  } else {
    0U
  }
  let msg = self.arg(a, offset)
  if !msg.is_undefined() {
    self.define_flags(e, sym_message, self.to_string(msg), HIDDEN)
  }
  if id == P_SUPPRESSED_ERROR {
    self.define_flags(e, sym_error, first, HIDDEN)
    self.define_flags(e, sym_suppressed, self.arg(a, 1U), HIDDEN)
  } else {
    let options = self.arg(a, offset + 1U)
    if options.is_object() && self.has(options, sym_cause) {
      let cause = self.get(options, sym_cause)
      self.define_flags(e, sym_cause, cause, HIDDEN)
    }
    if id == P_AGGREGATE_ERROR {
      let errors = self.iterate_to_vec(first)
      self.check_array_len(errors.length().to_uint64())
      let list = self.new_array(errors)
      self.define_flags(e, sym_errors, list, HIDDEN)
    }
  }
  self.capture_stack(e)
  e
}

///|
fn Runtime::stack_data(self : Runtime, o : Value, k : Key) -> Value {
  let mut obj = o
  for _i = 0; _i < 32; _i = _i + 1 {
    if !obj.is_object() || self.class_of(obj) == CLASS_PROXY {
      break
    }
    match self.ordinary_get_own(obj.ix(), k) {
      Some(d) => return d.value
      None => ()
    }
    let parent = self.shapes[u32i(self.shape_of(obj.ix()))].proto
    if parent == 0U {
      break
    }
    obj = Value::object(parent)
  }
  val_undefined
}

///|
fn Runtime::stack_position(self : Runtime, f : Frame, info : Func) -> UInt32 {
  let mut lo = 0
  let mut hi = self.call_positions.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    let pair = self.call_positions[mid]
    if pair.0 == f.pc {
      return pair.1
    }
    if pair.0 < f.pc {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  self.units[u32i(info.unit)].tree.funcs[u32i(info.index)].from
}

///|
fn source_url(b : ArrayView[Byte]) -> String {
  let mark : ReadOnlyArray[Byte] = [
    b'#', b' ', b's', b'o', b'u', b'r', b'c', b'e', b'U', b'R', b'L', b'=',
  ]
  let from = if b.length() > 2048 { b.length() - 2048 } else { 0 }
  let mut i = b.length()
  while i > from + mark.length() {
    i = i - 1
    if b[i] != b'=' || i < mark.length() + 1 {
      continue
    }
    let at = i + 1 - mark.length()
    if at < 2 || b[at - 1] != b'/' || b[at - 2] != b'/' {
      continue
    }
    let mut same = b[at] == b'#' || b[at] == b'@'
    for k = 1; k < mark.length(); k = k + 1 {
      if b[at + k] != mark[k] {
        same = false
        break
      }
    }
    if !same {
      continue
    }
    let mut z = i + 1
    while z < b.length() && b[z] != b'\n' && b[z] != b'\r' {
      z = z + 1
    }
    let sb = StringBuilder()
    for k = i + 1; k < z; k = k + 1 {
      sb.write_char(b[k].to_int().unsafe_to_char())
    }
    let clean = sb.to_string().trim().to_owned()
    if clean.contains(" ") || clean.contains("'") || clean.contains("\"") {
      return ""
    }
    return clean
  }
  ""
}

///|
fn Runtime::value_text(self : Runtime, v : Value) -> String {
  if v.is_string() {
    return self.to_mbt_string(v)
  }
  if v.is_symbol() {
    return self.key_text({ bits: v.bits })
  }
  if v.is_object() {
    return if self.class_of(v) == CLASS_ARRAY {
      "[object Array]"
    } else {
      "#<Object>"
    }
  }
  try {
    self.to_text(v)
  } catch {
    _ => "value"
  }
}

///|
fn name_byte(c : Byte) -> Bool {
  (c >= b'a' && c <= b'z') ||
  (c >= b'A' && c <= b'Z') ||
  (c >= b'0' && c <= b'9') ||
  c == b'_' ||
  c == b'$' ||
  c == b'#' ||
  c >= b'\x80'
}

///|
fn Runtime::callee_text(self : Runtime, made : Bool) -> String {
  let none = "(intermediate value)"
  if self.frames.is_empty() {
    return none
  }
  let frame = self.frames[self.frames.length() - 1]
  let info = self.funcs[u32i(frame.func)]
  let pos = u32i(self.stack_position(frame, info))
  let b = self.units[u32i(info.unit)].tree.text()
  let mut i = pos
  if made &&
    i + 3 < b.length() &&
    b[i] == b'n' &&
    b[i + 1] == b'e' &&
    b[i + 2] == b'w' {
    i = i + 3
    while i < b.length() && b[i] <= b' ' {
      i = i + 1
    }
  }
  let mut end = i
  while end < b.length() && (name_byte(b[end]) || (made && b[end] == b'.')) {
    end = end + 1
  }
  if end == i {
    return none
  }
  let mut from = i
  let mut more = false
  while true {
    let mut k = from
    while k > 0 && b[k - 1] <= b' ' {
      k = k - 1
    }
    if made || k == 0 || b[k - 1] != b'.' {
      break
    }
    k = k - 1
    if k > 0 && b[k - 1] == b'?' {
      k = k - 1
    }
    while k > 0 && b[k - 1] <= b' ' {
      k = k - 1
    }
    let z = k
    while k > 0 && name_byte(b[k - 1]) {
      k = k - 1
    }
    if k == z {
      more = true
      break
    }
    from = k
  }
  let sb = StringBuilder()
  for k = from; k < end; k = k + 1 {
    if b[k] > b' ' {
      sb.write_char(b[k].to_int().unsafe_to_char())
    }
  }
  let out = sb.to_string()
  if more {
    "\{none}.\{out}"
  } else {
    out
  }
}

///|
fn line_starts(bytes : ArrayView[Byte]) -> Array[UInt32] {
  let out : Array[UInt32] = [0U]
  let n = bytes.length()
  for i = 0; i < n; i = i + 1 {
    let c = bytes[i]
    if c == b'\n' || (c == b'\r' && (i + 1 == n || bytes[i + 1] != b'\n')) {
      out.push(i2u32(i + 1))
    }
    if c == b'\xE2' &&
      i + 2 < n &&
      bytes[i + 1] == b'\x80' &&
      (bytes[i + 2] == b'\xA8' || bytes[i + 2] == b'\xA9') {
      out.push(i2u32(i + 3))
    }
  }
  out
}

///|
fn utf16_span(bytes : ArrayView[Byte]) -> Int {
  let mut count = 0
  for i = 0; i < bytes.length(); i = i + 1 {
    let c = bytes[i]
    if c < b'\x80' || c >= b'\xC0' {
      count = count + (if c >= b'\xF0' { 2 } else { 1 })
    }
  }
  count
}

///|
fn Runtime::source_location(
  self : Runtime,
  u : ScriptUnit,
  pos : UInt32,
) -> (String, UInt32, UInt32) {
  let file = if u.origin != "" && (u.name == "<eval>" || u.name == "<Function>") {
    "\{u.origin}, <anonymous>"
  } else if u.name.length() == 0 {
    "<anonymous>"
  } else {
    u.name
  }
  match u.loc_cache.get(pos) {
    Some((line, col)) => return (file, line, col)
    None => ()
  }
  let bytes = u.tree.text()
  if u.lines.is_empty() {
    u.lines = line_starts(bytes)
    self.charge_metadata(u.lines.length().to_uint64() * 4UL)
    if bytes.length() >= 64 {
      self.debit_work(bytes.length().to_uint64() / 16UL)
    }
  }
  let mut lo = 0
  let mut hi = u.lines.length()
  while hi - lo > 1 {
    let mid = (lo + hi) / 2
    if u.lines[mid] <= pos {
      lo = mid
    } else {
      hi = mid
    }
  }
  let p = u32i(pos)
  let end = if p < bytes.length() { p } else { bytes.length() }
  let start = u32i(u.lines[lo])
  let span_len = if end > start { end - start } else { 0 }
  let col = 1 + utf16_span(bytes[start:end])
  if span_len >= 64 {
    self.debit_work(span_len.to_uint64() / 16UL)
  }
  let line_u = i2u32(lo + 1)
  let col_u = i2u32(col)
  if u.loc_cache.length() < 4096 {
    u.loc_cache.set(pos, (line_u, col_u))
  }
  (file, line_u, col_u)
}

///|
fn Runtime::stack_location(self : Runtime, u : ScriptUnit, pos : UInt32) -> String {
  let (file, line, col) = self.source_location(u, pos)
  "\{file}:\{line}:\{col}"
}

///|
fn Runtime::source_error(
  self : Runtime,
  message : String,
  _bytes : ArrayView[Byte],
  _name : String,
  _pos : UInt32,
) -> Throw {
  Throw(self.new_error(P_SYNTAX_ERROR, message))
}

///|
fn trunc_str(s : String, max_len : Int) -> String {
  if max_len <= 0 {
    return ""
  }
  if s.length() <= max_len {
    return s
  }
  if max_len <= 3 {
    return s[:max_len].to_owned()
  }
  let mut cut = max_len - 3
  if cut > 0 && cut < s.length() {
    let u = s.code_unit_at(cut - 1).to_int()
    if u >= 0xD800 && u < 0xDC00 {
      cut = cut - 1
    }
  }
  s[:cut].to_owned() + "..."
}

///|
fn Runtime::str_prefix(self : Runtime, v : Value, max_len : Int) -> String {
  if !v.is_string() || max_len <= 0 {
    return ""
  }
  let slen = u32i(self.str_len(v))
  let mut truncated = slen > max_len
  let target = if truncated {
    if max_len > 3 { max_len - 3 } else { max_len }
  } else {
    slen
  }
  if target == 0 {
    return if truncated && max_len > 3 { "..." } else { "" }
  }
  let units : Array[UInt16] = Array(capacity=target)
  let todo : Array[UInt32] = [v.ix()]
  let mut steps = 0
  while !todo.is_empty() && units.length() < target {
    steps = steps + 1
    if steps > 4096 {
      truncated = true
      break
    }
    let cell = todo.pop().unwrap()
    let idx = u32i(cell)
    let h = self.heap[idx]
    let len = h.to_uint()
    if len == 0U {
      continue
    }
    if (h & HF_ROPE) != 0UL {
      let pair = self.heap[idx + 1]
      let left = pair.to_uint()
      let right = (pair >> 32).to_uint()
      todo.push(right)
      todo.push(left)
    } else {
      let off = self.heap[idx + 1].to_uint()
      let wide = (h & HF_WIDE) != 0UL
      let rem = target - units.length()
      let take = if u32i(len) < rem { u32i(len) } else { rem }
      if wide {
        for i = 0; i < take; i = i + 1 {
          units.push(self.wide[u32i(off) + i])
        }
      } else {
        for i = 0; i < take; i = i + 1 {
          units.push(self.latin[u32i(off) + i].to_uint16())
        }
      }
    }
  }
  let mut out_len = units.length()
  if truncated && out_len > 0 {
    let last = units[out_len - 1].to_int()
    if last >= 0xD800 && last < 0xDC00 {
      out_len = out_len - 1
    }
  }
  let sb = StringBuilder(capacity=out_len + 3)
  for i = 0; i < out_len; i = i + 1 {
    sb.write_char(units[i].to_int().unsafe_to_char())
  }
  if truncated && max_len > 3 {
    sb.write_string("...")
  }
  sb.to_string()
}

///|
fn Runtime::max_diag_len(self : Runtime) -> Int {
  let mut cap = self.max_allowed_string_len()
  let heap_cap = self.heap_limit / 32UL
  if heap_cap < cap {
    cap = heap_cap
  }
  if cap > 16_384UL {
    cap = 16_384UL
  }
  if cap < 64UL {
    let ml = self.max_allowed_string_len()
    if ml < 64UL { ml.to_int() } else { 64 }
  } else {
    cap.to_int()
  }
}

///|
fn Runtime::error_summary(self : Runtime, e : Value) -> String {
  let diag_cap = self.max_diag_len()
  let name_cap = if diag_cap < 256 { diag_cap } else { 256 }
  let msg_cap = if diag_cap / 2 < 1024 { diag_cap / 2 } else { 1024 }
  let name = self.stack_data(e, sym_name)
  let msg = self.stack_data(e, sym_message)
  let text = if name.is_string() {
    self.str_prefix(name, name_cap)
  } else {
    "Error"
  }
  if msg.is_string() && self.str_len(msg) != 0U {
    let m = self.str_prefix(msg, msg_cap)
    if text.length() > 0 {
      trunc_str("\{text}: \{m}", diag_cap)
    } else {
      trunc_str(m, diag_cap)
    }
  } else {
    trunc_str(text, diag_cap)
  }
}

///|
fn Runtime::eval_origin(self : Runtime) -> String {
  if self.frames.is_empty() {
    return ""
  }
  let frame = self.frames[self.frames.length() - 1]
  let info = self.funcs[u32i(frame.func)]
  let func = self.stack[u32i(frame.base + 3U)]
  let label = if self.class_of(func) == CLASS_FUNCTION {
    self.hidden(func, 4U)
  } else {
    val_undefined
  }
  let name = if label.is_string() && self.str_len(label) != 0U {
    self.str_prefix(label, 128)
  } else {
    "<anonymous>"
  }
  let u = self.units[u32i(info.unit)]
  let place = if u.origin != "" {
    trunc_str(u.origin, 256)
  } else {
    let pos = self.stack_position(frame, info)
    let at = self.stack_location(u, pos)
    let trimmed = if at.has_prefix("<anonymous>:") {
      at[11:].to_owned()
    } else {
      at
    }
    trunc_str(trimmed, 256)
  }
  trunc_str("eval at \{name} (\{place})", 384)
}

///|
fn Runtime::receiver_name(
  self : Runtime,
  frame : Frame,
  info : Func,
) -> String {
  if info.kind == @parse.FuncKind::Arrow ||
    info.index == 0U ||
    (frame.flags & FRAME_CONSTRUCT) != 0U {
    return ""
  }
  let this = self.stack[u32i(frame.base + 2U)]
  if !this.is_object() ||
    this == self.global() ||
    self.class_of(this) == CLASS_GLOBAL ||
    self.class_of(this) == CLASS_PROXY {
    return ""
  }
  if self.is_callable(this) {
    let own = self.stack_data(this, sym_name)
    return if own.is_string() && self.str_len(own) != 0U {
      self.str_prefix(own, 128)
    } else {
      "Function"
    }
  }
  let mut o = this
  for _i = 0; _i < 64; _i = _i + 1 {
    let c = self.stack_data(o, sym_constructor)
    if c.is_object() {
      let n = self.stack_data(c, sym_name)
      if n.is_string() && self.str_len(n) != 0U {
        return self.str_prefix(n, 128)
      }
    }
    let next = try {
      self.proto_of(o.ix())
    } catch {
      _ => return "Object"
    }
    o = next
    if !o.is_object() || self.class_of(o) == CLASS_PROXY {
      break
    }
  }
  "Object"
}

///|
fn Runtime::stack_text(self : Runtime, e : Value, skip : Value) -> Value {
  let max_stack = self.max_diag_len()
  let sb = StringBuilder()
  let summary = trunc_str(self.error_summary(e), max_stack)
  sb.write_string(summary)
  let mut cur_len = summary.length()
  let key = self.key("stackTraceLimit")
  let limit = self.stack_data(self.proto(F_STACK_ERROR), key)
  let mut left = if limit.is_number() {
    let l = limit.as_num().to_int()
    if l < 0 {
      0
    } else if l > 256 {
      256
    } else {
      l
    }
  } else {
    10
  }
  let mut skipping = self.is_callable(skip)
  let nframes = self.frames.length()
  for i = 0; i < nframes; i = i + 1 {
    if left == 0 || cur_len >= max_stack {
      break
    }
    let frame = self.frames[nframes - 1 - i]
    let func = self.stack[u32i(frame.base + 3U)]
    if skipping {
      if func == skip {
        skipping = false
      }
      continue
    }
    let info = self.funcs[u32i(frame.func)]
    let pos = self.stack_position(frame, info)
    let u = self.units[u32i(info.unit)]
    let loc = trunc_str(self.stack_location(u, pos), 256)
    let label = if self.class_of(func) == CLASS_FUNCTION {
      self.hidden(func, 4U)
    } else {
      val_undefined
    }
    let mut name = if label.is_string() {
      self.str_prefix(label, 128)
    } else {
      ""
    }
    if (name == "" || name == "anonymous") && u.origin != "" {
      name = "eval"
    }
    let owner = self.receiver_name(frame, info)
    if owner != "" {
      name = if name == "" {
        "\{owner}.<anonymous>"
      } else if name.has_prefix(owner) {
        name
      } else {
        "\{owner}.\{name}"
      }
    }
    let line = if (frame.flags & FRAME_CONSTRUCT) != 0U {
      let fn_name = if name == "" { "<anonymous>" } else { name }
      "\n    at new \{fn_name} (\{loc})"
    } else if name != "" {
      "\n    at \{name} (\{loc})"
    } else {
      "\n    at \{loc}"
    }
    if cur_len + line.length() > max_stack {
      break
    }
    sb.write_string(line)
    cur_len = cur_len + line.length()
    left = left - 1
  }
  self.str(sb.to_string())
}
