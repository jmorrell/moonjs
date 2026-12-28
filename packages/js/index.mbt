// Fast indexed reads/writes and quick equality/unary checks.
// Ported from .upstream/blood-browser/pkg/engine/js/index.blood.

///|
fn Runtime::index_fast(self : Runtime, obj : Value, key : Value) -> Value {
  if obj.is_string() {
    if !key.is_int() || key.as_int() < 0 || key.ix() >= self.str_len(obj) {
      return val_empty
    }
    let c = self.chars(obj)
    return self.str_unit(self.unit(c, key.ix()))
  }
  if !obj.is_object() {
    return val_empty
  }
  let o = obj.ix()
  let cls = self.kind_of(o)
  if key.is_int() {
    if key.as_int() < 0 {
      return val_empty
    }
    if cls == CLASS_TYPED_ARRAY {
      let v = self.typed_get_quick(o, key.ix())
      return if v.is_empty() {
        self.typed_read(obj, key.ix().to_uint64())
      } else {
        v
      }
    }
    if cls == CLASS_ARRAY {
      let list = self.elems(o)
      if key.ix() < self.list_cap(list) {
        let v = self.list_get(list, key.ix())
        if !v.is_empty() {
          return v
        }
      }
      if self.inherits_elements(o) ||
        (self.shapes[u32i(self.shape_of(o))].flags & SF_INDEXES) != b'\x00' {
        return val_empty
      }
      return val_undefined
    }
    if cls == CLASS_ARGUMENTS {
      let map = self.hidden(obj, 1U).ix()
      if key.ix() < self.list_cap(map) &&
        !self.list_get(map, key.ix()).is_empty() {
        let slot = self.arg_slot(o, { bits: key.bits })
        return if slot != 0U { self.val(slot) } else { val_empty }
      }
    } else if is_exotic(cls) || cls == CLASS_STATE {
      return val_empty
    }
    let list = self.elems(o)
    return if key.ix() < self.list_cap(list) {
      self.list_get(list, key.ix())
    } else {
      val_empty
    }
  }
  if !key.is_string() || (self.heap[u32i(key.ix())] & HF_ATOM) == 0UL {
    return val_empty
  }
  let k : Key = { bits: key.bits }
  if k.bits == sym_caller.bits || k.bits == sym_arguments.bits {
    return val_empty
  }
  let mut at = o
  for _i = 0; _i < 8; _i = _i + 1 {
    let at_cls = self.kind_of(at)
    if is_exotic(at_cls) ||
      (
        (self.heap[u32i(at)] & HF_LAZY) != 0UL &&
        (at_cls == CLASS_STATE || is_lazy_key(k))
      ) {
      return val_empty
    }
    let shape = self.shape_of(at)
    let pos = self.find_prop(shape, k)
    if pos != NIL {
      let p = self.prop_at(shape, pos)
      return if (p.flags & ACCESSOR) == 0U {
        self.val(self.slot_at(at, shape, p.slot))
      } else {
        val_empty
      }
    }
    at = self.shapes[u32i(shape)].proto
    if at == 0U {
      return val_undefined
    }
  }
  val_empty
}

///|
fn Runtime::set_index_fast(
  self : Runtime,
  obj : Value,
  key : Value,
  v : Value,
) -> Bool {
  if !obj.is_object() {
    return false
  }
  let o = obj.ix()
  let cls = self.kind_of(o)
  if key.is_int() {
    if key.as_int() < 0 {
      return false
    }
    if cls == CLASS_TYPED_ARRAY && self.typed_set_quick(o, key.ix(), v) {
      return true
    }
    if cls != CLASS_ARRAY || self.inherits_elements(o) {
      return false
    }
    if (
        self.heap[u32i(o)] &
        (HF_FROZEN_ELEMS | HF_SEALED_ELEMS | HF_NO_EXTEND | HF_FIXED_LENGTH | HF_PROTO)
      ) !=
      0UL {
      return false
    }
    if (self.shapes[u32i(self.shape_of(o))].flags & (SF_INDEXES | SF_NO_EXTEND)) !=
      b'\x00' {
      return false
    }
    let n = self.array_len(o)
    let i = key.ix()
    if i > n || (i < n && i >= self.list_cap(self.elems(o))) {
      return false
    }
    if i == n {
      if n.to_uint64() + 1UL > self.max_allowed_array_len() {
        return false
      }
      self.set_array_len(o, n + 1U)
    }
    self.push_elem(o, i, v)
    return true
  }
  if cls != CLASS_OBJECT ||
    !key.is_string() ||
    (self.heap[u32i(key.ix())] & HF_ATOM) == 0UL {
    return false
  }
  let shape = self.shape_of(o)
  let pos = self.find_prop(shape, { bits: key.bits })
  if pos == NIL {
    return false
  }
  let p = self.prop_at(shape, pos)
  if (p.flags & (ACCESSOR | WRITABLE)) != WRITABLE {
    return false
  }
  self.set_val(self.slot_at(o, shape, p.slot), v)
  true
}

///|
fn Runtime::quick_equal(
  self : Runtime,
  op : UInt32,
  x : Value,
  y : Value,
) -> Value {
  let same = (op & 1U) == 0U
  if x.bits == y.bits {
    return if x.is_number() { val_empty } else { Value::bool(same) }
  }
  if x.is_string() && y.is_string() {
    let a = self.heap[u32i(x.ix())]
    let b = self.heap[u32i(y.ix())]
    return if a.to_uint() != b.to_uint() || (a & b & HF_ATOM) != 0UL {
      Value::bool(!same)
    } else {
      val_empty
    }
  }
  if x.is_bigint() || y.is_bigint() {
    return val_empty
  }
  if op >= 14U {
    return if x.is_number() && y.is_number() {
      val_empty
    } else {
      Value::bool(!same)
    }
  }
  if x.is_nullish() && y.is_nullish() {
    return Value::bool(same)
  }
  if x.is_object() && y.is_object() {
    return Value::bool(!same)
  }
  val_empty
}

///|
fn Runtime::quick_unary(self : Runtime, op : UInt32, x : Value) -> Value {
  match op {
    2U =>
      if x.is_bool() {
        Value::bool(x == val_false)
      } else {
        Value::bool(!self.truthy(x))
      }
    4U => self.type_of(x)
    5U => val_undefined
    1U => if x.is_number() { x } else { val_empty }
    0U =>
      if x.is_int() && (x.ix() & 0x7FFF_FFFFU) != 0U {
        Value::int(-x.as_int())
      } else if x.is_number() {
        Value::num(-x.as_num())
      } else {
        val_empty
      }
    3U => if x.is_int() { Value::int(x.as_int().lnot()) } else { val_empty }
    _ => val_empty
  }
}
