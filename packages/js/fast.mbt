// Fast paths for inline caches, numeric leaves, transitions, for-in shapes, and accessors.
// Ported from .upstream/blood-browser/pkg/engine/js/fast.blood.

///|
const Q_HAS_INSTANCE : Byte = b'\x0F'

///|
const Q_TYPED_LENGTH : Byte = b'\x10'

///|
fn rhs_reg(r : UInt32) -> UInt32 {
  if r < 128U {
    r
  } else {
    r | 0x8000_0000U
  }
}

///|
fn Runtime::operand(self : Runtime, base : UInt32, c : UInt32) -> Value {
  if c < 128U {
    return self.stack[u32i(base + c)]
  }
  if c < RHS_CONST {
    return Value::int((c - 128U).reinterpret_as_int())
  }
  if c < 0x8000_0000U {
    return self.consts[u32i(c & RHS_CONST.lnot())]
  }
  self.stack[u32i(base + (c & 0x7FFF_FFFFU))]
}

///|
fn Runtime::step_slow(
  self : Runtime,
  v : Value,
  op : UInt32,
) -> Value raise Throw {
  let x = self.to_numeric(v)
  let one = if x.is_bigint() {
    self.new_bigint(false, [1UL])
  } else {
    Value::int(1)
  }
  self.binary(op, x, one)
}

///|
fn numeric_leaf(
  code : Array[UInt32],
  values : Array[Value],
  first : UInt32,
) -> UInt32 {
  let mut i = 0
  while i < code.length() && (code[i] & 255U) == OP_ARG {
    let iu = i2u32(i)
    if i >= 8 || (code[i] >> 8) != ((iu + 5U) | (iu << 8)) {
      return 0U
    }
    i = i + 1
  }
  let argc = i2u32(i)
  if argc == 0U {
    return 0U
  }
  let mut reg = NIL
  let mut literal = 0U
  if i < code.length() && (code[i] & 127U) == OP_LOAD {
    let ins = code[i]
    reg = (ins >> 8) & 255U
    let mut index = ins >> 16
    i = i + 1
    if (ins & 128U) != 0U {
      if i + 3 > code.length() {
        return 0U
      }
      reg = code[i]
      index = code[i + 1] | (code[i + 2] << 8)
      i = i + 3
    }
    if index < first || (index - first) >= i2u32(values.length()) {
      return 0U
    }
    let v = values[u32i(index - first)]
    if !v.is_int() || v.ix() >= 128U {
      return 0U
    }
    literal = v.ix() + 128U
  }
  if i + 2 > code.length() {
    return 0U
  }
  let ins = code[i]
  let op = ins & 255U
  if op < OP_BIN ||
    op >= OP_BIN + 20U ||
    code[i + 1] != (OP_RET | (ins & 0xFF00U)) {
    return 0U
  }
  let b = (ins >> 16) & 255U
  let c = ins >> 24
  let x = if b == reg {
    literal
  } else if b >= 5U && b < 5U + argc {
    b - 5U
  } else {
    return 0U
  }
  let y = if c >= 128U {
    c
  } else if c == reg {
    literal
  } else if c >= 5U && c < 5U + argc {
    c - 5U
  } else {
    return 0U
  }
  op | (x << 8) | (y << 16)
}

///|
fn leaf_value(leaf : UInt32, args : ArrayView[Value]) -> Value {
  let a = (leaf >> 8) & 255U
  let b = leaf >> 16
  let x = if a >= 128U {
    Value::int((a - 128U).reinterpret_as_int())
  } else if u32i(a) < args.length() {
    args[u32i(a)]
  } else {
    return val_empty
  }
  let y = if b >= 128U {
    Value::int((b - 128U).reinterpret_as_int())
  } else if u32i(b) < args.length() {
    args[u32i(b)]
  } else {
    return val_empty
  }
  if !x.is_number() || !y.is_number() {
    return val_empty
  }
  numeric_op((leaf & 255U) - OP_BIN, x.as_num(), y.as_num())
}

///|
fn Runtime::cache_transition(
  self : Runtime,
  site : UInt32,
  before : UInt32,
  after : UInt32,
  key : Key,
) -> Unit {
  let s = self.shapes[u32i(before)]
  if (s.flags & (SF_DICT | SF_NO_EXTEND)) != b'\x00' ||
    s.hidden != b'\x00' ||
    s.count >= s.inline_slots.to_uint() ||
    key.is_index() {
    return
  }
  if self.find_transition(before, key.bits, PLAIN) != after {
    return
  }
  let mut at = s.proto
  for _i = 0; _i < 8; _i = _i + 1 {
    if at == 0U {
      let st = self.sites[u32i(site)]
      st.inherited = before
      st.holder = 0U
      st.slot = after
      st.epoch = self.epoch
      return
    }
    if is_exotic(self.kind_of(at)) || (self.heap[u32i(at)] & HF_LAZY) != 0UL {
      return
    }
    let shape = self.shape_of(at)
    if self.find_prop(shape, key) != NIL {
      return
    }
    self.heap[u32i(at)] = self.heap[u32i(at)] | HF_WATCHED
    at = self.shapes[u32i(shape)].proto
  }
}

///|
fn Runtime::enumeration_shape(self : Runtime, src : Value) -> UInt32 {
  // In resumable sessions, force the portable state-object enumeration path so
  // `for..in` loops paused across `await` never hold runtime-local shape IDs.
  if self.baseline_end != 0U ||
    self.class_of(src) != CLASS_OBJECT ||
    self.elems(src.ix()) != 0U {
    return 0U
  }
  let shape = self.shape_of(src.ix())
  let s = self.shapes[u32i(shape)]
  if (s.flags & (SF_DICT | SF_INDEXES)) != b'\x00' || s.count > 65535U {
    return 0U
  }
  if s.proto != 0U {
    if s.proto != self.proto(P_OBJECT).ix() || self.elems(s.proto) != 0U {
      return 0U
    }
    let parent = self.shapes[u32i(self.shape_of(s.proto))]
    if parent.proto != 0U || parent.count > 64U {
      return 0U
    }
    let pprops = self.tables[u32i(parent.table)].props
    for i = 0U; i < parent.count; i = i + 1U {
      let p = pprops[u32i(i)]
      if p.key != 0UL && (p.flags & ENUMERABLE) != 0U {
        return 0U
      }
    }
  }
  let props = self.tables[u32i(s.table)].props
  for i = 0U; i < s.count; i = i + 1U {
    let p = props[u32i(i)]
    if (p.flags & ENUMERABLE) == 0U || (p.key >> 48) != TAG_STRING {
      return 0U
    }
  }
  shape
}

///|
fn Runtime::accessor_hit(
  self : Runtime,
  site : UInt32,
  o : Value,
  x : Value,
  get : Bool,
  strict : Bool,
) -> Value raise Throw {
  let st = self.sites[u32i(site)]
  let at = st.holder
  let addr = if st.slot == OWN_ACCESS {
    self.own_address(o.ix(), at)
  } else {
    at
  }
  let pair = self.heap[u32i(addr)].to_uint()
  let f : Value = { bits: self.heap[u32i(pair + (if get { 1U } else { 2U }))] }
  if f.is_undefined() {
    if !get && strict {
      let name = self.key_text(st.key)
      raise self.type_error(
        "Cannot assign to read only property '\{name}' of object",
      )
    }
    return val_undefined
  }
  self.call_accessor(f, o, x, get)
}

///|
fn Runtime::call_getter(
  self : Runtime,
  f : Value,
  o : Value,
) -> Value raise Throw {
  if f.is_undefined() {
    val_undefined
  } else {
    self.call_accessor(f, o, val_undefined, true)
  }
}

///|
fn Runtime::call_accessor(
  self : Runtime,
  f : Value,
  o : Value,
  x : Value,
  get : Bool,
) -> Value raise Throw {
  if !f.is_object() || (self.heap[u32i(f.ix())] >> 32).to_byte() != CLASS_NATIVE {
    if get {
      return self.call(f, o, [])
    }
    return self.call(f, o, [x])
  }
  let top = self.top
  let argc = if get { 0U } else { 1U }
  if top.to_uint64() + 2UL + argc.to_uint64() > self.max_stack.to_uint64() {
    raise self.range_error("Maximum call stack size exceeded")
  }
  if get &&
    self.class_of(o) == CLASS_TYPED_ARRAY &&
    self.quick_number(f) == Q_TYPED_LENGTH {
    return Value::uint(self.typed_length(o))
  }
  self.top = top + 2U + argc
  self.reserve_stack(self.top)
  self.stack[u32i(top)] = f
  self.stack[u32i(top + 1U)] = o
  if !get {
    self.stack[u32i(top + 2U)] = x
  }
  let res = {
    errdefer {
      self.top = top
    }
    self.native_window(f, top + 2U, argc, val_undefined, true)
  }
  self.top = top
  res
}

///|
fn Runtime::method_lookup(
  self : Runtime,
  site : UInt32,
  receiver : Value,
) -> Value raise Throw {
  let at = self.cached_slot(site, receiver, true)
  if at == NIL {
    return self.accessor_hit(site, receiver, val_undefined, true, false)
  }
  if at != 0U {
    return self.val(at)
  }
  let key = self.sites[u32i(site)].key
  let value = self.get(receiver, key)
  self.fill_site(site, receiver)
  value
}

///|
fn Runtime::quick_number(self : Runtime, f : Value) -> Byte {
  let raw = self.heap[u32i(f.ix() + 2U)]
  let m = (raw & 4095UL).to_int()
  let id = ((raw >> 12) & 65535UL).to_int()
  if m < 32 && id < 64 && self.quick.length() > ((m << 6) | id) {
    self.quick[(m << 6) | id]
  } else {
    b'\x00'
  }
}
