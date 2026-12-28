// ES6+ classes, inheritance, fields, private members, auto-accessors, and NamedEvaluation.
// Ported from .upstream/blood-browser/pkg/engine/js/class.blood.

///|
const AUTO_SLOT : UInt32 = 4U

///|
fn Runtime::make_class(
  self : Runtime,
  unit : UInt32,
  id : UInt32,
  parent : Value,
  env : Value,
) -> Value raise Throw {
  let c = self.units[u32i(unit)].tree.classes[u32i(id)]
  let name = if c.name == NIL {
    empty_string
  } else {
    self.unit_name(unit, c.name)
  }
  let mut base = self.proto(P_FUNCTION)
  let mut proto = self.proto(P_OBJECT)
  if c.heritage != NIL {
    if parent.is_null() {
      proto = val_null
    } else {
      if !self.is_constructor(parent) {
        raise self.type_error("Invalid class heritage")
      }
      proto = self.get(parent, sym_prototype)
      if !proto.is_null() && !proto.is_object() {
        raise self.type_error("Invalid superclass prototype")
      }
      base = parent
    }
  }
  let fields = self.new_array([])
  let statics = self.new_array([])
  let ctor = if c.ctor == NIL {
    let f = self.native_cell(
      self.class_mod,
      0U,
      0U,
      NATIVE_CTOR,
      name,
      [
        parent,
        fields,
        statics,
        Value::raw(unit.to_uint64()),
        Value::raw(id.to_uint64()),
      ],
    )
    self.unlazy(f.ix())
    f
  } else {
    let number = self.units[u32i(unit)].first + c.ctor
    let f = self.closure(number, env)
    self.set_hidden(f, 3U, fields)
    self.set_hidden(f, 4U, name)
    self.set_hidden(f, 5U, statics)
    self.unlazy(f.ix())
    f
  }
  self.change_proto(ctor.ix(), base.ix())
  let p = self.new_object_with(proto, CLASS_OBJECT, 0U)
  self.define_flags(p, sym_constructor, ctor, HIDDEN)
  self.define_flags(ctor, sym_prototype, p, 0U)
  if c.ctor != NIL {
    self.set_hidden(ctor, 2U, p)
  }
  ctor
}

///|
fn Runtime::default_class(self : Runtime, f : Value) -> (UInt32, UInt32)? {
  if self.class_of(f) != CLASS_NATIVE {
    return None
  }
  let raw = self.hidden(f, 0U).bits
  if (raw & 0xFFFUL).to_uint() != self.class_mod ||
    ((raw >> 36) & 15UL).to_uint() != NATIVE_CTOR {
    return None
  }
  Some(
    (self.hidden(f, 5U).bits.to_uint(), self.hidden(f, 6U).bits.to_uint()),
  )
}

///|
fn Runtime::static_list(self : Runtime, ctor : Value) -> Value {
  if self.class_of(ctor) == CLASS_FUNCTION {
    self.hidden(ctor, 5U)
  } else if self.default_class(ctor) is Some(_) {
    self.hidden(ctor, 4U)
  } else {
    val_undefined
  }
}

///|
fn Runtime::set_home(
  self : Runtime,
  f : Value,
  home : Value,
  key : Key,
) -> Unit {
  if self.class_of(f) != CLASS_FUNCTION {
    return
  }
  self.set_hidden(f, 2U, home)
  let info = self.funcs[u32i(self.hidden(f, 0U).ix())]
  let kind = self.units[u32i(info.unit)].tree.funcs[u32i(info.index)].kind
  let mut name = self.property_name(key)
  if kind == @parse.FuncKind::Getter || kind == @parse.FuncKind::Setter {
    let t = self.to_mbt_string(name)
    name = self.str(
      if kind == @parse.FuncKind::Getter { "get \{t}" } else { "set \{t}" },
    )
  }
  self.set_hidden(f, 4U, name)
}

///|
fn Runtime::add_member(
  self : Runtime,
  unit : UInt32,
  id : UInt32,
  ctor : Value,
  name : Value,
  env : Value,
) -> Unit raise Throw {
  if self.class_of(ctor) != CLASS_FUNCTION && self.default_class(ctor) is None {
    raise self.type_error("Invalid class constructor")
  }
  let mem = self.units[u32i(unit)].tree.members[u32i(id)]
  let proto = self.get(ctor, sym_prototype)
  let obj = if mem.is_static { ctor } else { proto }
  if !obj.is_object() {
    raise self.type_error("Invalid class prototype")
  }
  let key = self.to_key(name)
  if mem.is_static && key == sym_prototype {
    raise self.type_error("Invalid static member")
  }
  let mut f = val_undefined
  if mem.func != NIL {
    if !env.is_nullish() && self.class_of(env) != CLASS_ENV {
      raise self.type_error("Invalid lexical environment")
    }
    let number = self.units[u32i(unit)].first + mem.func
    f = self.closure(number, env)
    self.set_home(f, obj, key)
  }
  if mem.private ||
    mem.kind == @parse.MemberKind::Field ||
    mem.kind == @parse.MemberKind::StaticBlock ||
    mem.kind == @parse.MemberKind::Accessor {
    let fields = if mem.is_static {
      self.static_list(ctor)
    } else {
      self.hidden(ctor, 3U)
    }
    if self.class_of(fields) != CLASS_ARRAY {
      raise self.type_error("Invalid class field list")
    }
    let mut k = if mem.kind == @parse.MemberKind::StaticBlock {
      val_undefined
    } else {
      self.key_value(key)
    }
    if mem.kind == @parse.MemberKind::Accessor {
      k = self.auto_accessor(obj, fields, key, mem.private)
    }
    self.array_push(fields, k)
    self.array_push(fields, f)
    let kind : UInt64 = match mem.kind {
      @parse.MemberKind::Method => 1UL
      @parse.MemberKind::Getter => 2UL
      @parse.MemberKind::Setter => 3UL
      @parse.MemberKind::Accessor => AUTO_SLOT.to_uint64()
      _ => 0UL
    }
    self.array_push(fields, Value::raw(kind))
  } else if mem.kind == @parse.MemberKind::Method {
    self.define_flags(obj, key, f, HIDDEN)
  } else {
    let getter = mem.kind == @parse.MemberKind::Getter
    let d : Desc = {
      get: if getter { f } else { val_undefined },
      set: if getter { val_undefined } else { f },
      value: val_undefined,
      flags: HAS_CONFIGURABLE |
      CONFIGURABLE |
      HAS_ENUMERABLE |
      (if getter { HAS_GET } else { HAS_SET }),
    }
    let _ = self.define_own(obj.ix(), key, d)
  }
}

///|
fn Runtime::auto_accessor(
  self : Runtime,
  obj : Value,
  fields : Value,
  key : Key,
  private : Bool,
) -> Value raise Throw {
  let name = self.property_name(key)
  let storage : Value = { bits: self.new_private_name(name).bits }
  let text = self.to_mbt_string(name)
  let getter = self.new_native_with(
    self.class_mod,
    1U,
    "get \{text}",
    0U,
    [storage],
  )
  let setter = self.new_native_with(
    self.class_mod,
    2U,
    "set \{text}",
    1U,
    [storage],
  )
  if private {
    let mem_key = self.key_value(key)
    self.array_push(fields, mem_key)
    self.array_push(fields, getter)
    self.array_push(fields, Value::raw(AUTO_SLOT.to_uint64() | 2UL))
    self.array_push(fields, mem_key)
    self.array_push(fields, setter)
    self.array_push(fields, Value::raw(AUTO_SLOT.to_uint64() | 3UL))
  } else {
    let _ = self.define_own(
      obj.ix(),
      key,
      Desc::accessor(getter, setter, CONFIGURABLE),
    )
  }
  storage
}

///|
fn Runtime::init_fields(
  self : Runtime,
  obj : Value,
  fields : Value,
) -> Unit raise Throw {
  if !obj.is_object() || self.class_of(fields) != CLASS_ARRAY {
    return
  }
  let list = self.elems(fields.ix())
  let n = self.array_len(fields.ix()) / 3U
  if n == 0U || list == 0U || n * 3U > self.list_cap(list) {
    return
  }
  for pass = 0U; pass < 2U; pass = pass + 1U {
    for i = 0U; i < n; i = i + 1U {
      let tag = self.list_get(list, i * 3U + 2U).ix()
      let kind = tag & AUTO_SLOT.lnot()
      if (kind == 0U) != (pass == 1U) {
        continue
      }
      let key = self.list_get(list, i * 3U)
      let init = self.list_get(list, i * 3U + 1U)
      let value = if kind == 0U && !init.is_undefined() {
        self.call(init, obj, [])
      } else {
        init
      }
      if key.is_undefined() {
        continue
      }
      let k = self.to_key(key)
      if kind == 0U && self.class_of(init) == CLASS_FUNCTION {
        let info = self.funcs[u32i(self.hidden(init, 0U).ix())]
        if info.names_value {
          self.name_value(value, k)
        }
      }
      if self.is_private(k) {
        self.install_private(obj, k, kind, value, (tag & AUTO_SLOT) != 0U)
      } else {
        self.create(obj, k, value)
      }
    }
  }
}

///|
fn Runtime::is_private(self : Runtime, k : Key) -> Bool {
  k.is_symbol() && (self.heap[u32i(k.ix())] & HF_PRIVATE) != 0UL
}

///|
fn Runtime::install_private(
  self : Runtime,
  obj : Value,
  k : Key,
  kind : UInt32,
  v : Value,
  internal : Bool,
) -> Unit raise Throw {
  if !internal && (self.heap[u32i(obj.ix())] & HF_NO_EXTEND) != 0UL {
    raise self.type_error("Cannot add private member")
  }
  let record = match self.private_slots.get(obj.ix()) {
    Some(r) => r
    None => {
      let r = self.new_object_with(val_null, CLASS_OBJECT, 0U)
      self.private_slots.set(obj.ix(), r)
      r
    }
  }
  match self.ordinary_get_own(record.ix(), k) {
    Some(d) =>
      if kind < 2U ||
        !d.is_accessor() ||
        !(if kind == 2U { d.get } else { d.set }).is_undefined() {
        raise self.type_error("Duplicate private member")
      }
    None => ()
  }
  if kind < 2U {
    self.define_flags(record, k, v, if kind == 0U { WRITABLE } else { 0U })
  } else {
    let d : Desc = {
      get: if kind == 2U { v } else { val_undefined },
      set: if kind == 3U { v } else { val_undefined },
      value: val_undefined,
      flags: HAS_CONFIGURABLE |
      CONFIGURABLE |
      (if kind == 2U { HAS_GET } else { HAS_SET }),
    }
    let _ = self.ordinary_define(record.ix(), k, d)
  }
}

///|
fn Runtime::private_access(
  self : Runtime,
  obj : Value,
  k : Key,
  write : Bool,
  value : Value,
) -> Value raise Throw {
  if !obj.is_object() {
    raise self.type_error("Invalid private field receiver")
  }
  let record = match self.private_slots.get(obj.ix()) {
    Some(r) => r
    None => raise self.type_error("Private member not present")
  }
  let d = match self.ordinary_get_own(record.ix(), k) {
    Some(desc) => desc
    None => raise self.type_error("Private member not present")
  }
  if d.is_accessor() {
    let f = if write { d.set } else { d.get }
    if f.is_undefined() {
      raise self.type_error("Missing private accessor")
    }
    if write {
      return self.call(f, obj, [value])
    }
    return self.call(f, obj, [])
  }
  if !write {
    return d.value
  }
  if (d.flags & WRITABLE) == 0U {
    raise self.type_error("Cannot overwrite private method")
  }
  self.set(record, k, value)
  value
}

///|
fn Runtime::default_ctor(self : Runtime, a : Args) -> Value raise Throw {
  let f = self.callee(a)
  let target = self.new_target
  if target.is_undefined() {
    raise self.type_error("Class constructor requires new")
  }
  let parent = self.hidden(f, 2U)
  let obj = if parent.is_undefined() {
    let p = self.proto_from_new_target(P_OBJECT)
    self.new_object_with(p, CLASS_OBJECT, 0U)
  } else {
    if !self.is_constructor(parent) {
      raise self.type_error("Invalid superclass")
    }
    let args : Array[Value] = Array(capacity=u32i(a.argc))
    for i = 0U; i < a.argc; i = i + 1U {
      args.push(self.stack[u32i(a.base + i)])
    }
    self.apply(parent, val_undefined, args, target)
  }
  let fields = self.hidden(f, 3U)
  self.init_fields(obj, fields)
  obj
}

///|
fn class_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let a : Args = { base, argc }
  let result = try {
    if id == 0U {
      rt.default_ctor(a)
    } else {
      let key : Key = { bits: rt.hidden(rt.callee(a), 2U).bits }
      rt.private_access(rt.this_val(a), key, id == 2U, rt.arg(a, 0U))
    }
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = if id == 2U { val_undefined } else { result }
  true
}

///|
fn Runtime::property_name(self : Runtime, key : Key) -> Value {
  if !key.is_symbol() {
    return self.key_value(key)
  }
  let description = self.val(key.ix() + 1U)
  if !description.is_string() {
    return empty_string
  }
  if (self.heap[u32i(key.ix())] & HF_PRIVATE) != 0UL {
    return description
  }
  let s = self.to_mbt_string(description)
  self.str("[\{s}]")
}

///|
fn Runtime::name_value(self : Runtime, value : Value, key : Key) -> Unit {
  let name = self.property_name(key)
  if self.class_of(value) == CLASS_FUNCTION &&
    (self.heap[u32i(value.ix())] & HF_LAZY) != 0UL {
    self.set_hidden(value, 4U, name)
  } else if self.is_callable(value) {
    match self.ordinary_get_own(value.ix(), sym_name) {
      Some(d) =>
        if d.value == empty_string && (d.flags & 7U) == CONFIGURABLE {
          self.define_flags(value, sym_name, name, CONFIGURABLE)
        }
      None => ()
    }
  }
}
