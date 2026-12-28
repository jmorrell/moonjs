// Map, Set, WeakMap, WeakSet constructors, prototype methods, iterators, and groupBy.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_collections.blood.

///|
/// Operation numbers 0..31 on Map, +32 on Set, +64 on WeakMap, +96 on WeakSet.
fn Runtime::install_collections(self : Runtime) -> Unit {
  let m = self.add_mod({ f: collection_dispatch })
  self.install_collection(m, "Map", 0U)
  self.install_collection(m, "Set", 32U)
  self.install_set_ops(m)
  self.install_collection(m, "WeakMap", 64U)
  self.install_collection(m, "WeakSet", 96U)
  self.install_weak()
  let obj = try {
    self.get(self.proto(P_OBJECT), sym_constructor)
  } catch {
    _ => val_undefined
  }
  if obj.is_object() {
    self.install(obj, m, [def_method("groupBy", 23U, len=2U)])
  }
}

///|
fn Runtime::install_collection(
  self : Runtime,
  m : UInt32,
  name : String,
  offset : UInt32,
) -> Unit {
  let is_set = (offset & 32U) != 0U
  let proto = self.proto(P_MAP + offset / 32U)
  let ctor = self.new_ctor(m, offset, name, 0U, proto)
  self.define_global(name, ctor)
  self.set_tag(proto, name)
  self.install(proto, m, [
    def_method("delete", offset + 1U, len=1U),
    def_method("has", offset + 2U, len=1U),
  ])
  if is_set {
    self.install(proto, m, [def_method("add", offset + 3U, len=1U)])
  } else {
    self.install(proto, m, [
      def_method("set", offset + 3U, len=2U),
      def_method("get", offset + 4U, len=1U),
      def_method("getOrInsert", offset + 5U, len=2U),
      def_method("getOrInsertComputed", offset + 6U, len=2U),
    ])
  }
  if offset >= 64U {
    return
  }
  if !is_set {
    self.install(ctor, m, [def_method("groupBy", 22U, len=2U)])
  }
  self.install(ctor, m, [def_getter("@@species", 7U)])
  self.install(proto, m, [
    def_method("clear", offset + 8U),
    def_getter("size", offset + 9U),
    def_method("forEach", offset + 10U, len=1U, safe=true),
  ])
  let entries = self.new_native(m, offset + 11U, "entries", 0U)
  let values = self.new_native(m, offset + 12U, "values", 0U)
  let keys = if is_set {
    values
  } else {
    self.new_native(m, offset + 13U, "keys", 0U)
  }
  self.define_flags(proto, sym_entries, entries, HIDDEN)
  self.define_flags(proto, self.key("values"), values, HIDDEN)
  self.define_flags(proto, sym_keys, keys, HIDDEN)
  self.define_flags(
    proto,
    sym_at_iterator,
    if is_set { values } else { entries },
    HIDDEN,
  )
  let ip = self.proto(if is_set { P_SET_ITERATOR } else { P_MAP_ITERATOR })
  self.set_tag(ip, "\{name} Iterator")
  self.install(ip, m, [def_method("next", offset + 14U)])
}

///|
fn collection_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let result = try {
    rt.collection_call(id, { base, argc })
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = result
  true
}

///|
fn Runtime::add_collection_item(
  self : Runtime,
  o : Value,
  adder : Value,
  item : Value,
  is_set : Bool,
) -> Unit raise Throw {
  if is_set {
    let _ = self.call(adder, o, [item])
  } else {
    if !item.is_object() {
      raise self.type_error("Map iterator value is not an entry object")
    }
    let k = self.get(item, Key::index(0U))
    let v = self.get(item, Key::index(1U))
    let _ = self.call(adder, o, [k, v])
  }
}

///|
fn Runtime::fill_collection(
  self : Runtime,
  o : Value,
  input : Value,
  is_set : Bool,
) -> Value raise Throw {
  if input.is_nullish() {
    return o
  }
  let add = self.get(o, if is_set { sym_add } else { sym_set })
  if !self.is_callable(add) {
    raise self.type_error("Collection adder is not callable")
  }
  let it = self.iterate(input)
  while true {
    match self.step(it) {
      None => break
      Some(x) => {
        errdefer {
          self.close_after_throw(it)
        }
        self.add_collection_item(o, add, x, is_set)
      }
    }
  }
  o
}

///|
fn Runtime::collection_next(
  self : Runtime,
  this : Value,
  kind : UInt32,
) -> Value raise Throw {
  if !self.is_state(this, kind) {
    raise self.type_error("Incompatible iterator receiver")
  }
  let o = self.hidden(this, 1U)
  if !o.is_undefined() {
    let cursor : OrderedCursor = {
      index: self.hidden(this, 2U).ix(),
      serial: self.hidden(this, 3U).bits,
    }
    let p = self.ordered_next(o, cursor)
    if p != 0U {
      self.set_hidden(this, 2U, Value::raw(cursor.index.to_uint64()))
      self.set_hidden(this, 3U, Value::raw(cursor.serial))
      let k = self.val(p)
      let v = self.val(p + 1U)
      let item = match self.hidden(this, 4U).bits {
        11UL => {
          self.check_array_len(2UL)
          self.new_array([k, v])
        }
        12UL => v
        _ => k
      }
      return self.iter_result(item, false)
    }
    self.set_hidden(this, 1U, val_undefined)
  }
  self.iter_result(val_undefined, true)
}

///|
fn Runtime::collection_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let op = id & 31U
  let is_set = (id & 32U) != 0U
  let cls = if is_set { CLASS_SET } else { CLASS_MAP }
  let kind = if is_set { STATE_SET_ITERATOR } else { STATE_MAP_ITERATOR }
  let this = self.this_val(a)
  let x = self.arg(a, 0U)
  let y = self.arg(a, 1U)
  if id >= 64U {
    return self.weak_call(op, is_set, this, x, y)
  }
  if op == 0U {
    if self.new_target.is_undefined() {
      raise self.type_error("Collection requires new")
    }
    let proto = self.proto_from_new_target(P_MAP + id / 32U)
    let o = self.ordered_new(proto, cls)
    return self.fill_collection(o, x, is_set)
  }
  if op == 22U || op == 23U {
    return self.group_items(x, y, op == 22U)
  }
  if op == 7U {
    return this
  }
  if op == 14U {
    return self.collection_next(this, kind)
  }
  if self.class_of(this) != cls {
    raise self.type_error("Incompatible collection receiver")
  }
  if op == 8U {
    let old = self.hidden(this, 0U).ix()
    if old != 0U {
      self.retire(old, old + 1U + self.list_cap(old))
    }
    for i = 0U; i < 4U; i = i + 1U {
      self.set_hidden(this, i, Value::raw(0UL))
    }
    return val_undefined
  }
  if op == 9U {
    return Value::uint(self.ordered_size(this).to_uint64())
  }
  if op == 10U {
    if !self.is_callable(x) {
      raise self.type_error("Callback is not callable")
    }
    let cursor = OrderedCursor::new()
    while true {
      let at = self.ordered_next(this, cursor)
      if at == 0U {
        break
      }
      let _ = self.call_open(x, y, [self.val(at + 1U), self.val(at), this])
    }
    return val_undefined
  }
  if op >= 15U {
    return self.set_op(op, this, x)
  }
  if op >= 11U {
    let ip = self.proto(if is_set { P_SET_ITERATOR } else { P_MAP_ITERATOR })
    return self.new_state_object(ip, kind, [
      this,
      Value::raw(0UL),
      Value::raw(0UL),
      Value::raw(op.to_uint64()),
    ])
  }
  if op == 6U && !self.is_callable(y) {
    raise self.type_error("Callback is not callable")
  }
  let k = collection_key(x)
  let mut p = self.ordered_find(this, k)
  if op <= 2U {
    if op == 1U && p != 0U {
      self.ordered_remove(this, p)
    }
    return Value::bool(p != 0U)
  }
  if op != 3U && p != 0U {
    return self.val(p + 1U)
  }
  if op == 4U {
    return val_undefined
  }
  let mut v = if is_set { k } else { y }
  if op == 6U {
    v = self.call(y, val_undefined, [k])
    p = self.ordered_find(this, k)
  }
  if p == 0U {
    self.ordered_insert(this, k, v)
  } else {
    self.set_val(p + 1U, v)
  }
  if op == 3U { this } else { v }
}
