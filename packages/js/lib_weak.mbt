// WeakMap, WeakSet, WeakRef, and FinalizationRegistry built-ins.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_weak.blood.
//
// An ephemeron table uses CLASS_WEAK_MAP for both WeakMap and WeakSet.
// The collector replaces dead keys with NULL, leaving the probe chain intact.
// Slot 0=table list, slot 1=occupied buckets including tombstones, slot 2=is_set bool.

///|
fn Runtime::weak_key(self : Runtime, x : Value) -> Bool {
  x.is_object() || (x.is_symbol() && !self.symbol_set.contains(x.bits))
}

///|
fn Runtime::weak_slot(self : Runtime, list : UInt32, key : Value) -> UInt32 {
  let mask = self.list_cap(list) / 2U - 1U
  let mut i = lib_mix(key.ix()) & mask
  let mut deleted = 0U
  while true {
    let p = list + 1U + 2U * i
    let k = self.val(p)
    if k == key {
      return p
    }
    if k.is_empty() {
      return if deleted != 0U { deleted } else { p }
    }
    if k.is_null() && deleted == 0U {
      deleted = p
    }
    i = (i + 1U) & mask
  }
  0U
}

///|
fn Runtime::weak_grow(self : Runtime, o : Value) -> Unit raise Throw {
  let old = self.hidden(o, 0U).ix()
  let n = self.list_cap(old) / 2U
  let mut live = 0U
  for i = 0U; i < n; i = i + 1U {
    let x = self.list_get(old, i * 2U)
    if x.is_object() || x.is_symbol() {
      live = live + 1U
    }
  }
  self.check_array_len(live.to_uint64() + 1UL)
  let grown = if live > n / 4U { 2U * n } else { n }
  let size = if grown > 8U { grown } else { 8U }
  if size > 8388608U || size.to_uint64() * 16UL > self.heap_limit {
    raise self.range_error("Weak collection too large")
  }
  let list = self.new_list(size * 2U)
  for i = 0U; i < n; i = i + 1U {
    let x = self.list_get(old, i * 2U)
    if x.is_object() || x.is_symbol() {
      let at = self.weak_slot(list, x)
      self.set_val(at, x)
      self.set_val(at + 1U, self.list_get(old, i * 2U + 1U))
    }
  }
  if old != 0U {
    self.retire(old, old + 1U + self.list_cap(old))
  }
  self.set_hidden(o, 0U, Value::cell(list))
  self.set_hidden(o, 1U, Value::raw(live.to_uint64()))
}

///|
fn Runtime::weak_call(
  self : Runtime,
  op : UInt32,
  is_set : Bool,
  o : Value,
  x : Value,
  y : Value,
) -> Value raise Throw {
  if op == 0U {
    if self.new_target.is_undefined() {
      raise self.type_error("Weak collection requires new")
    }
    let proto = self.proto_from_new_target(
      if is_set { P_WEAK_SET } else { P_WEAK_MAP },
    )
    let obj = self.new_object_with(proto, CLASS_WEAK_MAP, 3U)
    self.set_hidden(obj, 1U, Value::raw(0UL))
    self.set_hidden(obj, 2U, Value::bool(is_set))
    return self.fill_collection(obj, x, is_set)
  }
  if self.class_of(o) != CLASS_WEAK_MAP ||
    self.hidden(o, 2U) != Value::bool(is_set) {
    raise self.type_error("Invalid weak collection receiver")
  }
  if op == 6U && !self.is_callable(y) {
    raise self.type_error("Callback is not callable")
  }
  if !self.weak_key(x) {
    if op == 4U {
      return val_undefined
    }
    if op < 3U {
      return val_false
    }
    raise self.type_error("Invalid weak key")
  }
  let mut table = self.hidden(o, 0U).ix()
  let mut at = if table != 0U { self.weak_slot(table, x) } else { 0U }
  let found = at != 0U && self.val(at) == x
  if op <= 2U {
    if found && op == 1U {
      self.set_val(at, val_null)
      self.set_val(at + 1U, val_empty)
    }
    return Value::bool(found)
  }
  if op != 3U && found {
    return self.val(at + 1U)
  }
  if op == 4U {
    return val_undefined
  }
  let value = if op == 6U {
    self.call(y, val_undefined, [x])
  } else if is_set {
    val_true
  } else {
    y
  }
  table = self.hidden(o, 0U).ix()
  if self.hidden(o, 1U).ix() >= self.list_cap(table) / 4U {
    self.weak_grow(o)
    table = self.hidden(o, 0U).ix()
  }
  at = self.weak_slot(table, x)
  if self.val(at).is_empty() {
    self.set_hidden(o, 1U, Value::raw(self.hidden(o, 1U).bits + 1UL))
  }
  self.set_val(at, x)
  self.set_val(at + 1U, value)
  if op == 3U { o } else { value }
}

///|
fn Runtime::install_weak(self : Runtime) -> Unit {
  let m = self.add_mod({ f: weak_dispatch })
  let p = self.proto(P_WEAK_REF)
  let ctor = self.new_ctor(m, 0U, "WeakRef", 1U, p)
  self.define_global("WeakRef", ctor)
  self.set_tag(p, "WeakRef")
  self.install(p, m, [def_method("deref", 1U)])
  let f = self.proto(P_FINALIZATION_REGISTRY)
  let reg = self.new_ctor(m, 2U, "FinalizationRegistry", 1U, f)
  self.define_global("FinalizationRegistry", reg)
  self.set_tag(f, "FinalizationRegistry")
  self.install(f, m, [
    def_method("register", 3U, len=2U),
    def_method("unregister", 4U, len=1U),
  ])
}

///|
fn weak_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let result = try {
    rt.weak_reference(id, { base, argc })
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = result
  true
}

///|
fn Runtime::make_weak_ref(self : Runtime, proto : Value, x : Value) -> Value {
  let obj = self.new_object_with(proto, CLASS_WEAK_REF, 2U)
  self.set_hidden(obj, 0U, x)
  obj
}

///|
/// The GC only queues an existing function; no heap allocation or user
/// code until the next job checkpoint. Unregister can still cancel it.
fn Runtime::clear_weak_ref(self : Runtime, o : UInt32) -> Unit {
  self.set_val(o + 2U, val_undefined)
  let cleanup = self.val(o + 3U)
  if cleanup.is_object() {
    self.jobs.push({
      kind: JOB_CALL,
      a: cleanup,
      b: val_undefined,
      c: val_undefined,
      d: val_undefined,
      realm: self.realm,
    })
  }
}

///|
fn Runtime::weak_reference(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let x = self.arg(a, 0U)
  let this = self.this_val(a)
  if id == 0U {
    if self.new_target.is_undefined() || !self.weak_key(x) {
      raise self.type_error("Invalid WeakRef target")
    }
    let proto = self.proto_from_new_target(P_WEAK_REF)
    self.kept.insert(x.bits)
    return self.make_weak_ref(proto, x)
  }
  if id == 1U {
    if self.class_of(this) != CLASS_WEAK_REF {
      raise self.type_error("Invalid WeakRef receiver")
    }
    let obj = self.hidden(this, 0U)
    if !obj.is_undefined() {
      self.kept.insert(obj.bits)
    }
    return obj
  }
  if id == 2U {
    if self.new_target.is_undefined() || !self.is_callable(x) {
      raise self.type_error("Expected cleanup callback")
    }
    let proto = self.proto_from_new_target(P_FINALIZATION_REGISTRY)
    return self.new_state_object(proto, STATE_FINALIZATION, [x, val_undefined])
  }
  if id == 5U {
    let cleanup = self.callee(a)
    if self.shapes[u32i(self.shape_of(cleanup.ix()))].hidden.to_uint() < 8U {
      raise self.type_error("Invalid FinalizationRegistry cleanup state")
    }
    let registry = self.hidden(cleanup, 2U)
    if !registry.is_undefined() {
      if !self.is_state(registry, STATE_FINALIZATION) {
        raise self.type_error("Invalid FinalizationRegistry cleanup state")
      }
      let held = self.hidden(cleanup, 3U)
      let _ = self.unlink_registration(registry, cleanup, true)
      let _ = self.call(self.hidden(registry, 1U), val_undefined, [held])
    }
    return val_undefined
  }
  if !self.is_state(this, STATE_FINALIZATION) || !self.weak_key(x) {
    raise self.type_error("Invalid registry or target")
  }
  if id == 4U {
    return Value::bool(self.unlink_registration(this, x, false))
  }
  let held = self.arg(a, 1U)
  let token = self.arg(a, 2U)
  if held == x || (!token.is_undefined() && !self.weak_key(token)) {
    raise self.type_error("Invalid registration")
  }
  let target = self.make_weak_ref(val_null, x)
  let weak = if token.is_undefined() {
    val_undefined
  } else {
    self.make_weak_ref(val_null, token)
  }
  let m = self.hidden(self.callee(a), 0U).ix() & 4095U
  let head = self.hidden(this, 2U)
  // Doubly-linked registration node: [registry, held, weak_token, next, target, prev]
  let cleanup = self.new_native_with(m, 5U, "", 0U, [
    this,
    held,
    weak,
    head,
    target,
    val_undefined,
  ])
  if head.is_object() {
    self.set_hidden(head, 7U, cleanup)
  }
  self.set_hidden(target, 1U, cleanup)
  self.set_hidden(this, 2U, cleanup)
  val_undefined
}

///|
fn Runtime::unlink_node(
  self : Runtime,
  reg : Value,
  cur : Value,
) -> Unit {
  let next = self.hidden(cur, 5U)
  let prev = self.hidden(cur, 7U)
  if prev.is_object() {
    self.set_hidden(prev, 5U, next)
  } else {
    self.set_hidden(reg, 2U, next)
  }
  if next.is_object() {
    self.set_hidden(next, 7U, prev)
  }
  self.set_hidden(self.hidden(cur, 6U), 1U, val_undefined)
  for i = 2U; i < 8U; i = i + 1U {
    self.set_hidden(cur, i, val_undefined)
  }
}

///|
fn Runtime::unlink_registration(
  self : Runtime,
  reg : Value,
  key : Value,
  single : Bool,
) -> Bool raise Throw {
  if single {
    if key.is_object() && self.hidden(key, 2U) == reg {
      self.unlink_node(reg, key)
      return true
    }
    return false
  }
  let mut cur = self.hidden(reg, 2U)
  let mut removed = false
  let mut scanned = 0UL
  while cur.is_object() {
    scanned = scanned + 1UL
    if (scanned & 255UL) == 0UL {
      self.poll_work(32UL)
    }
    let next = self.hidden(cur, 5U)
    let weak = self.hidden(cur, 4U)
    if weak.is_object() && self.hidden(weak, 0U) == key {
      self.unlink_node(reg, cur)
      removed = true
    }
    cur = next
  }
  let rem = scanned & 255UL
  if rem >= 32UL {
    self.poll_work(rem / 8UL)
  }
  removed
}
