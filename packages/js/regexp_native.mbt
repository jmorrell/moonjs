// RegExp built-in constructor, prototype, program cache, Annex B statics,
// RegExp.escape, and ReDoS step-budget enforcement.
// Ported from .upstream/blood-browser/pkg/engine/js/regexp_native.blood.
//
// RegExp objects keep their original source, original flags and a cache ticket in
// hidden slots 0..2. Slot 3 identifies the creating realm's intrinsic constructor
// for Annex B; subclass instances have no legacy privileges. The program cache
// holds no JS references and needs no GC hooks.

///|
const RX_KEPT : UInt64 = 512UL

///|
const RX_BYTES : UInt64 = 4_194_304UL

///|
let rx_flag_names : ReadOnlyArray[String] = [
  "hasIndices", "global", "ignoreCase", "multiline", "dotAll", "unicode", "unicodeSets",
  "sticky",
]

///|
let rx_letters : String = "dgimsuvy"

///|
let rx_legacy_names : ReadOnlyArray[String] = [
  "input", "lastMatch", "lastParen", "leftContext", "rightContext", "$1", "$2",
  "$3", "$4", "$5", "$6", "$7", "$8", "$9", "$_", "$&", "$+", "$`", "$'",
]

///|
fn rx_flag_key(i : Int) -> Key {
  match i {
    0 => sym_has_indices
    1 => sym_global
    2 => sym_ignore_case
    3 => sym_multiline
    4 => sym_dot_all
    5 => sym_unicode
    6 => sym_unicode_sets
    _ => sym_sticky
  }
}

///|
fn Runtime::rx_units(self : Runtime, c : Chars) -> ArrayView[UInt16] {
  if c.len == 0U {
    self.wide[0:0]
  } else {
    let start = u32i(c.off)
    self.wide[start:start + u32i(c.len)]
  }
}

///|
fn Runtime::rx_narrow(self : Runtime, c : Chars) -> ArrayView[Byte] {
  if c.len == 0U {
    self.latin[0:0]
  } else {
    let start = u32i(c.off)
    self.latin[start:start + u32i(c.len)]
  }
}

///|
fn Runtime::install_regexp(self : Runtime) -> Unit {
  let m = self.add_mod({ f: rx_dispatch })
  let proto = self.proto(P_REGEXP)
  let ctor = self.new_ctor(m, 0U, "RegExp", 2U, proto)
  self.set_intrinsic(F_REGEXP, ctor)
  self.define_global("RegExp", ctor)
  self.install(proto, m, [
    def_method("exec", 1U, len=1U),
    def_method("test", 2U, len=1U),
    def_method("toString", 3U),
    def_getter("source", 4U),
    def_getter("flags", 5U),
    def_method("compile", 6U, len=2U),
    def_method("@@match", 10U, len=1U),
    def_method("@@matchAll", 11U, len=1U),
    def_method("@@search", 12U, len=1U),
    def_method("@@replace", 13U, len=2U),
    def_method("@@split", 14U, len=2U),
  ])
  let exec = try {
    self.get(proto, sym_exec)
  } catch {
    _ => val_undefined
  }
  self.set_intrinsic(F_RX_EXEC, exec)
  self.install(ctor, m, [
    def_method("escape", 7U, len=1U),
    def_getter("@@species", 8U),
  ])
  self.install(self.proto(P_STRING), m, [
    def_method("match", 20U, len=1U),
    def_method("matchAll", 21U, len=1U),
    def_method("search", 22U, len=1U),
    def_method("replace", 23U, len=2U),
    def_method("split", 24U, len=2U),
    def_method("replaceAll", 25U, len=2U),
  ])
  let iter = self.proto(P_REGEXP_STRING_ITERATOR)
  self.install(iter, m, [def_method("next", 15U)])
  self.set_tag(iter, "RegExp String Iterator")
  for i = 0; i < rx_flag_names.length(); i = i + 1 {
    self.install(proto, m, [def_getter(rx_flag_names[i], 30U + i2u32(i))])
  }
  let statics = self.new_object_with(val_null, CLASS_OBJECT, 14U)
  self.set_intrinsic(REGEXP_STATICS, statics)
  for i = 0; i < rx_legacy_names.length(); i = i + 1 {
    let k = i2u32(i % 14)
    self.set_hidden(statics, k, empty_string)
    self.install(ctor, m, [def_getter(rx_legacy_names[i], 40U + k)])
    if k == 0U {
      self.install(ctor, m, [def_setter(rx_legacy_names[i], 54U)])
    }
  }
}

///|
fn rx_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let a : Args = { base, argc }
  let v = try {
    rt.rx_call(id, a)
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
/// The flags of a regular expression that has no properties of its own, while
/// the getters that spell them are the original ones. `replace`, `split` and
/// `matchAll` ask for them on every call.
fn Runtime::rx_plain_flags(self : Runtime, o : Value) -> Value? {
  let proto = self.proto(P_REGEXP).ix()
  if self.class_of(o) != CLASS_REGEXP {
    return None
  }
  let own = self.shapes[u32i(self.shape_of(o.ix()))]
  if own.count != 1U || own.proto != proto {
    return None
  }
  let m = self.heap[u32i(self.proto(F_REGEXP).ix() + 2U)] & 4095UL
  let shape = self.shape_of(proto)
  for i = 0; i < rx_flag_names.length(); i = i + 1 {
    let pos = self.find_prop(shape, rx_flag_key(i))
    if pos == NIL {
      return None
    }
    let p = self.prop_at(shape, pos)
    if (p.flags & ACCESSOR) == 0U {
      return None
    }
    let acc = self.heap[u32i(self.slot_at(proto, shape, p.slot))].to_uint()
    let f : Value = { bits: self.heap[u32i(acc + 1U)] }
    if self.class_of(f) != CLASS_NATIVE ||
      (self.heap[u32i(f.ix() + 2U)] & 0x0FFF_FFFFUL) !=
      (m | ((30UL + i.to_uint64()) << 12)) {
      return None
    }
  }
  let flags = self.hidden(o, 1U)
  if !flags.is_string() {
    return None
  }
  // They were given in any order, but are read in this one.
  let c = self.chars(flags)
  for i = 1U; i < c.len; i = i + 1U {
    if self.unit(c, i - 1U) >= self.unit(c, i) {
      return None
    }
  }
  Some(flags)
}

///|
fn Runtime::rx_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let o = self.this_val(a)
  let x = self.arg(a, 0U)
  let y = self.arg(a, 1U)
  if id == 0U {
    return self.rx_ctor(x, y)
  }
  if id == 7U {
    return self.rx_escape(x)
  }
  if id == 8U {
    return o
  }
  if id >= 20U && id <= 25U {
    return self.rx_string(id, o, x, y)
  }
  if id >= 40U {
    if o != self.proto(F_REGEXP) {
      raise self.type_error("Invalid RegExp static receiver")
    }
    let state = self.proto(REGEXP_STATICS)
    if id != 54U {
      let value = self.hidden(state, id - 40U)
      if value.is_undefined() {
        raise self.type_error("Invalidated RegExp static property")
      }
      return value
    }
    let text = self.to_string(x)
    self.set_hidden(state, 0U, text)
    return val_undefined
  }
  if !o.is_object() {
    raise self.type_error("RegExp method requires an object")
  }
  if id == 15U {
    return self.rx_next(o)
  }
  if id >= 10U && id <= 14U {
    let text = self.to_string(x)
    return self.rx_symbol(id, o, text, y)
  }
  if id == 2U {
    let text = self.to_string(x)
    return Value::bool(!self.rx_dispatch_exec(o, text, true).is_null())
  }
  if id == 3U {
    let s = self.to_string(self.get(o, sym_source))
    let flags = self.to_string(self.get(o, sym_flags))
    let slash = self.str_unit(47U)
    let left = self.concat(slash, s)
    let right = self.concat(slash, flags)
    return self.concat(left, right)
  }
  if id == 5U {
    match self.rx_plain_flags(o) {
      Some(v) => return v
      None => ()
    }
    let b = StrBuf::new()
    for i = 0; i < rx_flag_names.length(); i = i + 1 {
      let on = self.get(o, rx_flag_key(i))
      if self.truthy(on) {
        b.push_unit(rx_letters.code_unit_at(i).to_uint())
      }
    }
    return self.build_str(b)
  }
  if self.class_of(o) != CLASS_REGEXP {
    if o == self.proto(P_REGEXP) {
      if id == 4U {
        return self.str("(?:)")
      }
      if id >= 30U {
        return val_undefined
      }
    }
    raise self.type_error("Incompatible RegExp receiver")
  }
  if id == 1U {
    let text = self.to_string(x)
    return self.rx_builtin_exec(o, text, false)
  }
  if id == 4U {
    return self.rx_source(self.hidden(o, 0U))
  }
  if id == 6U {
    if self.hidden(o, 3U) != self.proto(F_REGEXP) {
      raise self.type_error("Invalid RegExp.compile receiver")
    }
    if self.class_of(x) == CLASS_REGEXP {
      if !y.is_undefined() {
        raise self.type_error("Cannot supply flags when compiling a RegExp")
      }
      return self.rx_init(o, self.hidden(x, 0U), self.hidden(x, 1U))
    }
    return self.rx_init(o, x, y)
  }
  let flag = rx_letters.code_unit_at(u32i(id - 30U)).to_uint()
  Value::bool(self.rx_has(self.hidden(o, 1U), flag))
}

///|
fn Runtime::rx_has(self : Runtime, s : Value, flag : UInt32) -> Bool {
  let c = self.chars(s)
  for i = 0U; i < c.len; i = i + 1U {
    if self.unit(c, i) == flag {
      return true
    }
  }
  false
}

///|
/// IsRegExp, including objects opting in or out with Symbol.match.
fn Runtime::is_regexp(self : Runtime, v : Value) -> Bool raise Throw {
  if !v.is_object() {
    return false
  }
  let m = self.get(v, sym_at_match)
  if m.is_undefined() {
    self.class_of(v) == CLASS_REGEXP
  } else {
    self.truthy(m)
  }
}

///|
fn Runtime::rx_ctor(
  self : Runtime,
  p : Value,
  f : Value,
) -> Value raise Throw {
  let target = self.new_target
  let is_re = self.is_regexp(p)
  if target.is_undefined() &&
    is_re &&
    f.is_undefined() &&
    self.get(p, sym_constructor) == self.proto(F_REGEXP) {
    return p
  }
  let mut pattern = p
  let mut flags = f
  if self.class_of(p) == CLASS_REGEXP {
    pattern = self.hidden(p, 0U)
    if f.is_undefined() {
      flags = self.hidden(p, 1U)
    }
  } else if is_re {
    pattern = self.get(p, sym_source)
    if f.is_undefined() {
      flags = self.get(p, sym_flags)
    }
  }
  let proto = self.proto_from_new_target(P_REGEXP)
  self.rx_create(
    proto,
    pattern,
    flags,
    target.is_undefined() || target == self.proto(F_REGEXP),
  )
}

///|
fn Runtime::new_regexp(
  self : Runtime,
  pattern : Value,
  flags : Value,
) -> Value raise Throw {
  self.rx_create(self.proto(P_REGEXP), pattern, flags, true)
}

///|
/// Each evaluation of a literal makes an object of its own.
fn Runtime::regexp_literal(
  self : Runtime,
  pattern : Value,
  flags : Value,
) -> Value {
  // The parser has checked it. Many are never used, so compiling waits for the first use.
  let o = self.new_object_with(self.proto(P_REGEXP), CLASS_REGEXP, 4U)
  self.set_hidden(o, 0U, pattern)
  self.set_hidden(o, 1U, flags)
  self.set_hidden(o, 3U, self.proto(F_REGEXP))
  self.define_flags(o, sym_last_index, Value::int(0), WRITABLE)
  o
}

///|
fn Runtime::rx_create(
  self : Runtime,
  proto : Value,
  p : Value,
  f : Value,
  legacy : Bool,
) -> Value raise Throw {
  let o = self.new_object_with(proto, CLASS_REGEXP, 4U)
  if legacy {
    self.set_hidden(o, 3U, self.proto(F_REGEXP))
  }
  self.define_flags(o, sym_last_index, Value::int(0), WRITABLE)
  self.rx_init(o, p, f)
}

///|
fn Runtime::rx_init(
  self : Runtime,
  o : Value,
  p : Value,
  f : Value,
) -> Value raise Throw {
  let source = if p.is_undefined() { empty_string } else { self.to_string(p) }
  let flags = if f.is_undefined() { empty_string } else { self.to_string(f) }
  let _ = self.rx_compile(o, source, flags)
  self.set(o, sym_last_index, Value::int(0))
  o
}

///|
/// A cache hit needs no temporary UTF-16 copy, even for Latin-1 subjects.
fn Runtime::rx_same_pattern(
  self : Runtime,
  c : Chars,
  pattern : Array[UInt16],
) -> Bool {
  let len = u32i(c.len)
  if pattern.length() != len {
    return false
  }
  let off = u32i(c.off)
  if c.wide {
    for i = 0; i < len; i = i + 1 {
      if self.wide[off + i] != pattern[i] {
        return false
      }
    }
    return true
  }
  for i = 0; i < len; i = i + 1 {
    if self.latin[off + i].to_uint16() != pattern[i] {
      return false
    }
  }
  true
}

///|
/// Recent compiled patterns shared by copies, literals and species constructors.
/// Cache by contents, never by the GC cell index (which can be recycled).
fn Runtime::rx_compile(
  self : Runtime,
  o : Value,
  p : Value,
  f : Value,
) -> Int raise Throw {
  if self.str_len(f) > 8U {
    raise self.syntax_error("Invalid regular expression flags")
  }
  let flags = self.to_mbt_string(f)
  let c = self.chars(p)
  if c.len > 1_048_576U {
    raise self.syntax_error("Regular expression too large")
  }
  let pat_len = c.len.to_uint64()
  self.poll_work(1UL + pat_len / 4UL)
  let hash = self.rx_pattern_hash(c, flags)
  match self.regexp_cache.places.get(hash) {
    Some(place) => {
      let idx = u32i(place)
      if idx < self.regexp_cache.programs.length() {
        let entry = self.regexp_cache.programs[idx]
        if entry.flags == flags && self.rx_same_pattern(c, entry.pattern) {
          let seal = rx_seal(entry.ticket, place)
          self.set_hidden(o, 0U, p)
          self.set_hidden(o, 1U, f)
          self.set_hidden(o, 2U, seal)
          return idx
        }
      }
    }
    None => ()
  }
  let len = u32i(c.len)
  if pat_len * 8UL > self.heap_limit {
    raise self.range_error("Regular expression exceeds heap limit")
  }
  let units : Array[UInt16] = Array(capacity=len)
  for i = 0U; i < c.len; i = i + 1U {
    units.push(self.unit(c, i).to_uint16())
  }
  let rem_steps = if self.steps_remaining > 0UL {
    self.steps_remaining
  } else {
    1UL
  }
  let compile_budget = if rem_steps < 16_000_000UL {
    rem_steps
  } else {
    16_000_000UL
  }
  let max_code_u64 = self.heap_limit / 128UL
  let max_code = if max_code_u64 < 256UL {
    256
  } else if max_code_u64 > 524_288UL {
    524_288
  } else {
    max_code_u64.to_int()
  }
  let work_used : FixedArray[UInt64] = [0UL]
  let program = try {
    @regexp.compile_accounted(
      units[:],
      flags,
      compile_budget,
      max_code,
      work_used,
    )
  } catch {
    @regexp.RegExpError(message~, ..) => {
      if work_used[0] > 0UL {
        self.poll_work(work_used[0])
      }
      if message == "Regular expression too large" {
        self.poll_work(compile_budget)
        raise self.range_error("Regular expression too large")
      }
      raise self.syntax_error("Invalid regular expression: \{message}")
    }
  }
  if work_used[0] > 0UL {
    self.poll_work(work_used[0])
  }
  let k = self.regexp_cache.ticket + 1UL
  self.regexp_cache.ticket = k
  let weight = units.length().to_uint64() * 2UL + program.weight()
  let cache_cap = if self.heap_limit / 4UL < RX_BYTES {
    self.heap_limit / 4UL
  } else {
    RX_BYTES
  }
  if weight > self.heap_limit / 2UL {
    raise self.range_error("Regular expression exceeds heap limit")
  }
  let mut count = self.regexp_cache.programs.length().to_uint64()
  let at = (k % RX_KEPT).to_int()
  if count >= RX_KEPT {
    let old = self.regexp_cache.programs[at]
    self.regexp_cache.weight = if old.weight >= self.regexp_cache.weight {
      0UL
    } else {
      self.regexp_cache.weight - old.weight
    }
    match self.regexp_cache.places.get(old.hash) {
      Some(p) => if p == i2u32(at) { self.regexp_cache.places.remove(old.hash) }
      None => ()
    }
  }
  // Property escapes expand far beyond their source.
  if self.regexp_cache.weight + weight > cache_cap {
    self.regexp_cache.programs.clear()
    self.regexp_cache.places.clear()
    self.regexp_cache.weight = 0UL
    count = 0UL
  }
  self.regexp_cache.weight = self.regexp_cache.weight + weight
  self.charge(weight)
  let entry : RxEntry = { pattern: units, flags, program, hash, ticket: k, weight }
  let slot = if count < RX_KEPT {
    self.regexp_cache.programs.push(entry)
    count.to_int()
  } else {
    self.regexp_cache.programs[at] = entry
    at
  }
  self.regexp_cache.places.set(hash, i2u32(slot))
  self.set_hidden(o, 0U, p)
  self.set_hidden(o, 1U, f)
  self.set_hidden(o, 2U, rx_seal(k, i2u32(slot)))
  slot
}

///|
/// A program's number and place in one hidden slot. Numbers begin with 1.
fn rx_seal(ticket : UInt64, place : UInt32) -> Value {
  Value::raw((ticket << 10) | place.to_uint64())
}

///|
/// Hash of the length, the flags and both ends of a pattern. The rest is compared.
fn Runtime::rx_pattern_hash(
  self : Runtime,
  c : Chars,
  flags : String,
) -> UInt64 {
  let mut h = c.len.to_uint64() + 1UL
  for i = 0; i < flags.length(); i = i + 1 {
    h = (h ^ flags.code_unit_at(i).to_uint64()) * 0x9E37_79B9_7F4A_7C15UL
  }
  let n = if c.len < 24U { c.len } else { 24U }
  for i = 0U; i < n; i = i + 1U {
    h = (h ^ self.unit(c, i).to_uint64()) * 0x9E37_79B9_7F4A_7C15UL
    h = ((h ^ (h >> 29)) ^ self.unit(c, c.len - 1U - i).to_uint64()) *
      0xC2B2_AE3D_27D4_EB4FUL
  }
  h ^ (h >> 32)
}

///|
/// RegExpExec respects any callable exec, even on a non-RegExp.
fn Runtime::rx_exec(
  self : Runtime,
  o : Value,
  text : Value,
) -> Value raise Throw {
  self.rx_dispatch_exec(o, text, false)
}

///|
/// Always do Get(exec), including getters. Only the original intrinsic
/// can skip constructing a result array when the caller just needs a bit.
fn Runtime::rx_dispatch_exec(
  self : Runtime,
  o : Value,
  text : Value,
  testing : Bool,
) -> Value raise Throw {
  let exec = self.get(o, sym_exec)
  if (!testing || exec != self.proto(F_RX_EXEC)) && self.is_callable(exec) {
    let result = self.call(exec, o, [text])
    if !result.is_object() && !result.is_null() {
      raise self.type_error("RegExp exec must return an object or null")
    }
    return result
  }
  if self.class_of(o) != CLASS_REGEXP {
    raise self.type_error("Incompatible RegExp receiver")
  }
  self.rx_builtin_exec(o, text, testing)
}

///|
fn Runtime::rx_builtin_exec(
  self : Runtime,
  o : Value,
  text : Value,
  testing : Bool,
) -> Value raise Throw {
  let index = self.to_length(self.get(o, sym_last_index))
  let seal = self.hidden(o, 2U)
  let mut slot = if seal.is_undefined() {
    RX_KEPT.to_int()
  } else {
    (seal.bits & (RX_KEPT * 2UL - 1UL)).to_int()
  }
  if slot >= self.regexp_cache.programs.length() ||
    rx_seal(self.regexp_cache.programs[slot].ticket, i2u32(slot)) != seal {
    slot = self.rx_compile(o, self.hidden(o, 0U), self.hidden(o, 1U))
  }
  let c = self.chars(text)
  let r = self.regexp_cache.programs[slot].program
  let update = r.flags.global || r.flags.sticky
  let start = if update { index } else { 0UL }
  // Enforce VM step budget and heap-proportional backtrack/memo caps before exec.
  self.poll()
  let rem = if self.steps_remaining > 0UL { self.steps_remaining } else { 1UL }
  let budget = if rem < @regexp.STEPS { rem } else { @regexp.STEPS }
  let used_bytes = self.live_bytes + self.debt
  let avail_bytes = if used_bytes < self.heap_limit {
    self.heap_limit - used_bytes
  } else {
    65536UL
  }
  // Each backtrack frame is ~13 bytes (1 + 4 + 4 + 4); keep scratch well inside remaining heap.
  let max_stack_u64 = avail_bytes / 64UL
  let max_stack = if max_stack_u64 < 512UL {
    512
  } else if max_stack_u64 > 262_144UL {
    262_144
  } else {
    max_stack_u64.to_int()
  }
  // Memo bitset uses 1 bit per state; cap at min(2 MiB, avail_bytes / 8).
  let max_seen_bytes = avail_bytes / 8UL
  let max_seen_bits = if max_seen_bytes < 4096UL {
    32768UL
  } else if max_seen_bytes > 2_097_152UL {
    16_777_216UL
  } else {
    max_seen_bytes * 8UL
  }
  self.regexp_cache.scratch.set_limits(max_stack, max_seen_bits)
  let result = if c.wide {
    r.exec(
      self.rx_units(c),
      start,
      self.regexp_cache.caps,
      self.regexp_cache.scratch,
      budget,
    )
  } else {
    r.exec(
      self.rx_narrow(c),
      start,
      self.regexp_cache.caps,
      self.regexp_cache.scratch,
      budget,
    )
  }
  let used = self.regexp_cache.scratch.steps_used(budget)
  self.regexp_cache.scratch.shrink()
  if result == @regexp.Outcome::Budget {
    let debit = if used > 0UL { used } else { budget }
    self.steps_executed = self.steps_executed + debit
    self.steps_remaining = if debit >= self.steps_remaining {
      0UL
    } else {
      self.steps_remaining - debit
    }
    self.terminated = true
    self.termination_reason = "RegExp execution step limit exceeded"
    raise self.range_error("RegExp execution step limit exceeded")
  }
  self.poll_work(if used > 0UL { used } else { 1UL })
  if self.fuel <= 0 {
    self.refuel()
  }
  if update {
    let end = if result == @regexp.Outcome::Match {
      self.regexp_cache.caps[1].reinterpret_as_uint64()
    } else {
      0UL
    }
    self.set(o, sym_last_index, Value::uint(end))
  }
  if result != @regexp.Outcome::Match {
    return val_null
  }
  let owner = self.hidden(o, 3U)
  if testing {
    self.rx_statics(r, text, self.regexp_cache.caps, owner, [])
    return val_true
  }
  self.rx_result(r, text, self.regexp_cache.caps, owner)
}

///|
fn Runtime::rx_result(
  self : Runtime,
  r : @regexp.Regex,
  text : Value,
  caps : Array[Int64],
  owner : Value,
) -> Value raise Throw {
  let groups_n = caps.length() / 2
  self.check_array_len(groups_n.to_uint64())
  let from = caps[0].to_uint()
  let items : Array[Value] = Array(capacity=groups_n)
  let pairs : Array[Value] = if r.flags.indices {
    Array(capacity=groups_n)
  } else {
    []
  }
  for g = 0; g < groups_n; g = g + 1 {
    let a = caps[g * 2]
    let b = caps[g * 2 + 1]
    let part = if a < 0L {
      val_undefined
    } else {
      self.substring(text, a.to_uint(), b.to_uint())
    }
    items.push(part)
    if r.flags.indices {
      if a >= 0L {
        self.check_array_len(2UL)
      }
      pairs.push(
        if a < 0L {
          val_undefined
        } else {
          self.new_array([
            Value::uint(a.reinterpret_as_uint64()),
            Value::uint(b.reinterpret_as_uint64()),
          ])
        },
      )
    }
  }
  self.rx_statics(r, text, caps, owner, items)
  let a = self.new_array(items)
  self.define_prop(a, sym_index, Value::uint(from.to_uint64()))
  self.define_prop(a, sym_input, text)
  self.define_prop(a, sym_groups, self.rx_groups(r, items))
  if r.flags.indices {
    let d = self.new_array(pairs)
    self.define_prop(d, sym_groups, self.rx_groups(r, pairs))
    self.define_prop(a, sym_indices, d)
  }
  a
}

///|
fn Runtime::rx_groups(
  self : Runtime,
  r : @regexp.Regex,
  items : ArrayView[Value],
) -> Value {
  if r.group_names.is_empty() {
    return val_undefined
  }
  let groups = self.new_object_with(val_null, CLASS_OBJECT, 0U)
  for i = 0; i < r.group_names.length(); i = i + 1 {
    let g = r.group_names[i]
    let key = self.key(g.name)
    let item = items[u32i(g.group)]
    if !item.is_undefined() || self.ordinary_get_own(groups.ix(), key) is None {
      self.define_prop(groups, key, item)
    }
  }
  groups
}

///|
fn rx_hex(b : StrBuf, c : UInt32, n : UInt32) -> Unit {
  let digits = "0123456789abcdef"
  b.push_ascii(if n == 2U { "\\x" } else { "\\u" })
  for i = 0U; i < n; i = i + 1U {
    let shift = u32i((n - 1U - i) * 4U)
    let nib = u32i((c >> shift) & 15U)
    b.push_unit(digits.code_unit_at(nib).to_uint())
  }
}

///|
fn Runtime::rx_escape(self : Runtime, x : Value) -> Value raise Throw {
  if !x.is_string() {
    raise self.type_error("RegExp.escape requires a string")
  }
  let text = self.chars(x)
  let max_len = self.max_allowed_string_len()
  let b = StrBuf::new()
  let mut i = 0U
  while i < text.len {
    if (i & 1023U) == 0U {
      self.poll()
    }
    let c = self.unit(text, i)
    let first = i == 0U
    i = i + 1U
    if first &&
      ((c >= 48U && c <= 57U) || ((c | 32U) >= 97U && (c | 32U) <= 122U)) {
      rx_hex(b, c, 2U)
    } else {
      match c {
        94U
        | 36U
        | 92U
        | 46U
        | 42U
        | 43U
        | 63U
        | 40U
        | 41U
        | 91U
        | 93U
        | 123U
        | 125U
        | 124U
        | 47U => {
          b.push_unit(92U)
          b.push_unit(c)
        }
        44U
        | 45U
        | 61U
        | 60U
        | 62U
        | 35U
        | 38U
        | 33U
        | 37U
        | 58U
        | 59U
        | 64U
        | 126U
        | 39U
        | 34U
        | 96U
        | 32U
        | 160U => rx_hex(b, c, 2U)
        9U => b.push_ascii("\\t")
        10U => b.push_ascii("\\n")
        11U => b.push_ascii("\\v")
        12U => b.push_ascii("\\f")
        13U => b.push_ascii("\\r")
        0x1680U
        | 0x2028U
        | 0x2029U
        | 0x202FU
        | 0x205FU
        | 0x3000U
        | 0xFEFFU => rx_hex(b, c, 4U)
        _ =>
          if c >= 0xD800U &&
            c < 0xDC00U &&
            i < text.len &&
            self.unit(text, i) >= 0xDC00U &&
            self.unit(text, i) < 0xE000U {
            b.push_unit(c)
            b.push_unit(self.unit(text, i))
            i = i + 1U
          } else if (c >= 0xD800U && c < 0xE000U) ||
            (c >= 0x2000U && c <= 0x200AU) {
            rx_hex(b, c, 4U)
          } else {
            b.push_unit(c)
          }
      }
    }
    if b.len().to_uint64() > max_len {
      raise self.range_error("Invalid string length")
    }
  }
  self.check_string_len(b.len().to_uint64(), b.is_wide)
  self.build_str(b)
}

///|
/// EscapeRegExpPattern: keep escapes and slashes in classes intact.
fn Runtime::rx_source(self : Runtime, x : Value) -> Value raise Throw {
  let text = self.chars(x)
  if text.len == 0U {
    return self.str("(?:)")
  }
  let max_len = self.max_allowed_string_len()
  let b = StrBuf::new()
  let mut escaped = false
  let mut inside = false
  for i = 0U; i < text.len; i = i + 1U {
    if (i & 1023U) == 0U {
      self.poll()
    }
    let c = self.unit(text, i)
    if c == 10U || c == 13U || c == 0x2028U || c == 0x2029U {
      if !escaped {
        b.push_unit(92U)
      }
      b.push_ascii(
        match c {
          10U => "n"
          13U => "r"
          0x2028U => "u2028"
          _ => "u2029"
        },
      )
    } else {
      if !escaped {
        if c == 91U {
          inside = true
        }
        if c == 93U {
          inside = false
        }
        if c == 47U && !inside {
          b.push_unit(92U)
        }
      }
      b.push_unit(c)
    }
    escaped = !escaped && c == 92U
    if b.len().to_uint64() > max_len {
      raise self.range_error("Invalid string length")
    }
  }
  self.check_string_len(b.len().to_uint64(), b.is_wide)
  self.build_str(b)
}

///|
/// With test() there are no result items; materialize at most the groups
/// observable through the legacy properties, even for /d.
fn Runtime::rx_statics(
  self : Runtime,
  r : @regexp.Regex,
  text : Value,
  caps : Array[Int64],
  owner : Value,
  items : ArrayView[Value],
) -> Unit {
  let statics = self.proto(REGEXP_STATICS)
  let from = caps[0].to_uint()
  let to = caps[1].to_uint()
  if owner.is_undefined() {
    for i = 0U; i < 14U; i = i + 1U {
      self.set_hidden(statics, i, val_undefined)
    }
  } else if owner == self.proto(F_REGEXP) {
    self.set_hidden(statics, 0U, text)
    self.set_hidden(statics, 3U, self.substring(text, 0U, from))
    self.set_hidden(statics, 4U, self.substring(text, to, self.str_len(text)))
    self.set_hidden(
      statics,
      1U,
      if items.is_empty() { self.substring(text, from, to) } else { items[0] },
    )
    for i = 0U; i < 10U; i = i + 1U {
      let g = if i == 0U { r.group_count } else { i }
      let mut v = val_undefined
      if g > 0U && g <= r.group_count {
        let gi = u32i(g)
        if !items.is_empty() {
          v = items[gi]
        } else if caps[gi * 2] >= 0L {
          v = self.substring(
            text,
            caps[gi * 2].to_uint(),
            caps[gi * 2 + 1].to_uint(),
          )
        }
      }
      self.set_hidden(
        statics,
        if i == 0U { 2U } else { i + 4U },
        if v.is_undefined() { empty_string } else { v },
      )
    }
  }
}
