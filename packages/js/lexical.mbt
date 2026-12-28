// Captured variables by address (SCOPED/SET_SCOPED/ENV) and top-level NameIC (TOP/SET_TOP).
// Ported from .upstream/blood-browser/pkg/engine/js/lexical.blood.

///|
const OP_TOP : UInt32 = 75U

///|
const OP_SCOPED : UInt32 = 82U

///|
const OP_SET_SCOPED : UInt32 = 83U

///|
const OP_ENV : UInt32 = 84U

///|
const OP_SET_TOP : UInt32 = 85U

///|
const TOP_OPTIONAL : UInt32 = 128U

///|
const ENV_INLINE : UInt32 = 121U

///|
const ENV_FIRST : UInt32 = 5U

///|
priv struct NameIC {
  scope : UInt32
  owner : UInt32
  slot : UInt32
  module_scope : UInt32
  writable : Bool
  accessor : Bool
}

///|
fn NameIC::empty() -> NameIC {
  {
    scope: 0U,
    owner: 0U,
    slot: 0U,
    module_scope: 0U,
    writable: false,
    accessor: false,
  }
}

///|
fn materialized(u : ScriptUnit, sid : UInt32) -> Bool {
  let s = u.tree.scopes[u32i(sid)]
  if sid == 0U {
    return s.kind != @parse.ScopeKind::Script
  }
  let activation = s.kind == @parse.ScopeKind::Function ||
    s.kind == @parse.ScopeKind::FunctionBody
  s.heap || (activation && s.has_eval)
}

///|
fn addressed(u : ScriptUnit, sid : UInt32) -> Bool {
  let s = u.tree.scopes[u32i(sid)]
  if sid == 0U ||
    !s.heap ||
    s.by_name ||
    s.has_eval ||
    s.kind == @parse.ScopeKind::With {
    return false
  }
  !(
    s.kind == @parse.ScopeKind::FunctionBody &&
    s.parent != NIL &&
    u.tree.scopes[u32i(s.parent)].by_name
  )
}

///|
fn levels_out(b : Builder, u : ScriptUnit, target : UInt32) -> UInt32 {
  let mut depth = 0U
  let mut i = b.envs.length()
  while i > 0 {
    i = i - 1
    if b.envs[i] == target {
      return depth
    }
    depth = depth + 1U
  }
  if b.outer == NIL {
    return NIL
  }
  let mut s = b.outer
  while s != NIL {
    if materialized(u, s) {
      if s == target {
        return depth
      }
      depth = depth + 1U
    }
    s = u.tree.scopes[u32i(s)].parent
  }
  NIL
}

///|
fn address(b : Builder, u : ScriptUnit, binding : UInt32) -> (UInt32, UInt32) {
  if binding == NIL {
    return (NIL, 0U)
  }
  let bind = u.tree.bindings[u32i(binding)]
  if !bind.captured || !addressed(u, bind.scope) {
    return (NIL, 0U)
  }
  (levels_out(b, u, bind.scope), bind.slot)
}

///|
fn top_level(b : Builder, u : ScriptUnit, r : @parse.Ref) -> UInt32 {
  if r.dynamic ||
    !(r.binding == NIL || u.tree.bindings[u32i(r.binding)].scope == 0U) {
    return NIL
  }
  match u.tree.scopes[0].kind {
    @parse.ScopeKind::Script => 0U
    @parse.ScopeKind::Module => {
      if r.binding == NIL {
        return 0U
      }
      let levels = levels_out(b, u, 0U)
      if levels > 100U { NIL } else { levels + 1U }
    }
    _ => NIL
  }
}

///|
fn read_name(
  b : Builder,
  u : ScriptUnit,
  r : @parse.Ref,
  dst : UInt32,
  optional : Bool,
) -> Unit {
  let (levels, slot) = address(b, u, r.binding)
  if levels != NIL {
    b.emit(OP_SCOPED, dst, levels, slot)
    return
  }
  let top = top_level(b, u, r)
  if top != NIL {
    b.emit(OP_TOP, dst, r.name, if optional { top | TOP_OPTIONAL } else { top })
  } else {
    b.emit(OP_READ, dst, r.name, if optional { 1U } else { 0U })
  }
}

///|
fn write_name(
  b : Builder,
  u : ScriptUnit,
  r : @parse.Ref,
  src : UInt32,
  init : Bool,
) -> Unit {
  let (levels, slot) = address(b, u, r.binding)
  if levels != NIL {
    let bind = u.tree.bindings[u32i(r.binding)]
    let mode = binding_mode(u.tree.scopes[u32i(bind.scope)].kind, bind.kind)
    if !init && (mode == 2U || mode == 4U) {
      let reg = b.reg()
      b.emit(OP_SCOPED, reg, levels, slot)
      b.emit(
        OP_CONST_ERR,
        reg,
        r.name,
        if bind.kind == @parse.BindKind::FunctionName { 1U } else { 0U },
      )
      return
    }
    b.emit(OP_SET_SCOPED, src, levels * 2U + (if init { 1U } else { 0U }), slot)
    return
  }
  let top = if init { NIL } else { top_level(b, u, r) }
  if top != NIL {
    b.emit(OP_SET_TOP, src, r.name, top)
  } else {
    b.emit(OP_WRITE, src, r.name, if init { 1U } else { 0U })
  }
}

///|
fn binding_mode(scope : @parse.ScopeKind, kind : @parse.BindKind) -> UInt32 {
  if scope == @parse.ScopeKind::Script &&
    (kind == @parse.BindKind::Var || kind == @parse.BindKind::Function) {
    1U
  } else if kind == @parse.BindKind::FunctionName {
    4U
  } else if kind == @parse.BindKind::Const ||
    kind == @parse.BindKind::Import ||
    (kind == @parse.BindKind::Class && scope == @parse.ScopeKind::Class) {
    2U
  } else if (
      scope == @parse.ScopeKind::Function ||
      scope == @parse.ScopeKind::FunctionBody
    ) &&
    (
      kind == @parse.BindKind::Param ||
      kind == @parse.BindKind::Var ||
      kind == @parse.BindKind::Function ||
      kind == @parse.BindKind::Arguments
    ) {
    3U
  } else {
    0U
  }
}

///|
fn Runtime::build_env_shape(self : Runtime, props : Array[Prop]) -> UInt32 {
  let inl = if props.length() < 121 { i2u32(props.length()) } else { 121U }
  let root = self.root_shape(0U, CLASS_ENV, 3U, inl)
  if props.is_empty() {
    return root
  }
  let t : PropTable = {
    props: Array(capacity=props.length()),
    index: [],
    live: 0U,
    marked: false,
  }
  for i = 0; i < props.length(); i = i + 1 {
    push_prop(t, props[i])
  }
  self.tables.push(t)
  self.charge_metadata(props.length().to_uint64() * 24UL + 80UL)
  let s = self.shapes[u32i(root)]
  self.add_shape({
    proto: s.proto,
    table: i2u32(self.tables.length() - 1),
    count: i2u32(props.length()),
    class: s.class,
    flags: s.flags,
    words: s.words,
    hidden: s.hidden,
    inline_slots: s.inline_slots,
    marked: false,
  })
}

///|
fn Runtime::scope_shape(
  self : Runtime,
  unit : UInt32,
  sid : UInt32,
) -> UInt32 {
  let u = self.units[u32i(unit)]
  let scope = u.tree.scopes[u32i(sid)]
  let list = u.tree.list(scope.bindings)
  let props : Array[Prop] = []
  for i = 0; i < list.length(); i = i + 1 {
    let bind = u.tree.bindings[u32i(list[i])]
    if !bind.captured {
      continue
    }
    let flags = match binding_mode(scope.kind, bind.kind) {
      2U => CONFIGURABLE
      3U => WRITABLE | ENUMERABLE
      4U => ENUMERABLE
      _ => HIDDEN
    }
    props.push({
      key: self.unit_key(unit, bind.name).bits,
      slot: bind.slot,
      flags,
    })
  }
  self.build_env_shape(props)
}

///|
fn Runtime::new_env_scope(
  self : Runtime,
  parent : Value,
  shape : UInt32,
  marker : UInt32,
) -> Value {
  let o = self.new_cell(shape)
  self.heap[u32i(o + 2U)] = parent.bits
  self.heap[u32i(o + 4U)] = Value::raw((marker & 127U).to_uint64()).bits
  let s = self.shapes[u32i(shape)]
  let n = s.count
  if n > ENV_INLINE {
    let list = self.new_list(n - ENV_INLINE)
    self.heap[u32i(o + 1U)] = list.to_uint64() << 32
    for i = 0U; i < n - ENV_INLINE; i = i + 1U {
      self.heap[u32i(list + 1U + i)] = val_undefined.bits
    }
  }
  if (marker & 128U) != 0U {
    let props = self.tables[u32i(s.table)].props
    for i = 0U; i < n; i = i + 1U {
      if (props[u32i(i)].flags & ENUMERABLE) == 0U {
        let at = self.env_slot(o, i)
        self.heap[u32i(at)] = val_empty.bits
      }
    }
  }
  Value::object(o)
}

///|
fn Runtime::env_slot(self : Runtime, env : UInt32, slot : UInt32) -> UInt32 {
  if slot < ENV_INLINE {
    env + ENV_FIRST + slot
  } else {
    (self.heap[u32i(env + 1U)] >> 32).to_uint() + 1U + slot - ENV_INLINE
  }
}

///|
fn Runtime::env_slot_checked(
  self : Runtime,
  env : UInt32,
  slot : UInt32,
) -> UInt32 {
  if env == 0U {
    return 0U
  }
  let s = self.shapes[u32i(self.shape_of(env))]
  if slot < ENV_INLINE {
    if slot >= s.inline_slots.to_uint() {
      return 0U
    }
    return env + ENV_FIRST + slot
  }
  let list = (self.heap[u32i(env + 1U)] >> 32).to_uint()
  let idx = slot - ENV_INLINE
  if list == 0U || idx >= self.list_cap(list) {
    return 0U
  }
  list + 1U + idx
}

///|
fn Runtime::scope_out(self : Runtime, env : Value, levels : UInt32) -> UInt32 {
  if self.class_of(env) != CLASS_ENV {
    return 0U
  }
  let mut e = env.ix()
  for _i = 0U; _i < levels; _i = _i + 1U {
    let next : Value = { bits: self.heap[u32i(e + 2U)] }
    if self.class_of(next) != CLASS_ENV {
      return 0U
    }
    e = next.ix()
  }
  e
}

///|
fn Runtime::copy_scope(self : Runtime, env : Value) -> Value raise Throw {
  if self.class_of(env) != CLASS_ENV {
    raise self.type_error("Invalid lexical environment")
  }
  let shape = self.shape_of(env.ix())
  let s = self.shapes[u32i(shape)]
  if (s.flags & SF_DICT) == b'\x00' {
    let out = self.new_cell(shape)
    let words = s.words.to_uint()
    for i = 2U; i < words; i = i + 1U {
      self.heap[u32i(out + i)] = self.heap[u32i(env.ix() + i)]
    }
    let list = (self.heap[u32i(env.ix() + 1U)] >> 32).to_uint()
    if list != 0U {
      let n = self.list_cap(list)
      let to = self.new_list(n)
      for i = 1U; i <= n; i = i + 1U {
        self.heap[u32i(to + i)] = self.heap[u32i(list + i)]
      }
      self.heap[u32i(out + 1U)] = to.to_uint64() << 32
    }
    return Value::object(out)
  }
  let o = self.new_object_with(val_null, CLASS_ENV, 3U)
  self.set_hidden(o, 0U, self.hidden(env, 0U))
  let keys = self.own_keys(env.ix())
  for i = 0; i < keys.length(); i = i + 1 {
    let k = keys[i]
    match self.get_own(env.ix(), k) {
      Some(d) => {
        let _ = self.ordinary_define(o.ix(), k, d)
      }
      None => ()
    }
  }
  o
}

///|
fn Runtime::top_scope(self : Runtime, env : Value, c : UInt32) -> UInt32 {
  let level = c & 127U
  if level == 0U {
    self.realms[u32i(self.realm)].lexical.ix()
  } else {
    self.scope_out(env, level - 1U)
  }
}

///|
fn Runtime::top_slot(
  self : Runtime,
  unit : UInt32,
  env : Value,
  name : UInt32,
  c : UInt32,
) -> UInt32 {
  let hit = self.units[u32i(unit)].bindings[u32i(name)]
  if hit.scope == 0U {
    return 0U
  }
  let at = self.top_scope(env, c)
  if at == 0U || self.shape_of(at) != hit.scope {
    return 0U
  }
  if hit.owner == 0U {
    return self.slot_at(at, hit.scope, hit.slot)
  }
  let target = if hit.module_scope != 0U {
    hit.module_scope
  } else {
    self.global().ix()
  }
  if self.shape_of(target) != hit.owner {
    return 0U
  }
  self.slot_at(target, hit.owner, hit.slot)
}

///|
fn Runtime::remember_top(
  self : Runtime,
  unit : UInt32,
  name : UInt32,
  start : Value,
  obj : Value,
  pos : UInt32,
) -> Unit {
  if self.class_of(start) != CLASS_ENV || self.hidden(start, 1U).is_object() {
    return
  }
  let scope = self.shape_of(start.ix())
  let shape = self.shape_of(obj.ix())
  let p = self.prop_at(shape, pos)
  let mut hit : NameIC = {
    scope,
    owner: 0U,
    slot: p.slot,
    module_scope: 0U,
    writable: (p.flags & WRITABLE) != 0U,
    accessor: (p.flags & ACCESSOR) != 0U,
  }
  if obj == start {
    if hit.accessor {
      let (from, key) = self.import_source(
        self.val(self.slot_at(obj.ix(), shape, p.slot)),
      )
      if from == 0U {
        return
      }
      let there = self.shape_of(from)
      let at = self.find_prop(there, key)
      if at == NIL {
        return
      }
      let q = self.prop_at(there, at)
      if (q.flags & ACCESSOR) != 0U {
        return
      }
      if (self.shapes[u32i(there)].flags & SF_DICT) != b'\x00' {
        self.shapes[u32i(there)].flags = self.shapes[u32i(there)].flags |
          SF_CACHED
      }
      hit = {
        scope,
        owner: there,
        slot: q.slot,
        module_scope: from,
        writable: false,
        accessor: false,
      }
    }
  } else {
    if start != self.realms[u32i(self.realm)].lexical ||
      obj != self.global() ||
      self.class_of(obj) != CLASS_GLOBAL {
      return
    }
    if (self.shapes[u32i(scope)].flags & SF_DICT) != b'\x00' {
      self.shapes[u32i(scope)].flags = self.shapes[u32i(scope)].flags |
        SF_CACHED_MISS
    }
    hit = {
      scope: hit.scope,
      owner: shape,
      slot: hit.slot,
      module_scope: 0U,
      writable: hit.writable,
      accessor: hit.accessor,
    }
  }
  if (self.shapes[u32i(shape)].flags & SF_DICT) != b'\x00' {
    self.shapes[u32i(shape)].flags = self.shapes[u32i(shape)].flags | SF_CACHED
  }
  self.units[u32i(unit)].bindings[u32i(name)] = hit
}

///|
fn Runtime::top_slow(
  self : Runtime,
  frame : Frame,
  op : UInt32,
  dst : UInt32,
  name : UInt32,
  c : UInt32,
) -> Unit raise Throw {
  let info = self.funcs[u32i(frame.func)]
  let unit = info.unit
  let strict = info.strict
  let env = self.stack[u32i(frame.base + 1U)]
  let key = self.unit_key(unit, name)
  if op == OP_TOP && self.units[u32i(unit)].bindings[u32i(name)].accessor {
    let at = self.top_slot(unit, env, name, c)
    if at != 0U {
      let pair = self.heap[u32i(at)].to_uint()
      let v = self.call_getter(
        { bits: self.heap[u32i(pair + 1U)] },
        self.global(),
      )
      self.stack[u32i(dst)] = v
      return
    }
  }
  let start_addr = self.top_scope(env, c)
  if start_addr == 0U {
    raise self.type_error("Invalid lexical environment")
  }
  let start = Value::object(start_addr)
  let (obj, pos) = self.resolve_name(start, key)
  if pos != NIL {
    self.remember_top(unit, name, start, obj, pos)
  }
  if op == OP_TOP {
    if obj.is_undefined() {
      if (c & TOP_OPTIONAL) == 0U {
        let t = self.key_text(key)
        raise self.reference_error("\{t} is not defined")
      }
      self.stack[u32i(dst)] = val_undefined
      return
    }
    let v = self.get(obj, key)
    if v.is_empty() {
      raise self.reference_error("Cannot access before initialization")
    }
    self.stack[u32i(dst)] = v
    return
  }
  let x = self.stack[u32i(dst)]
  if self.class_of(obj) == CLASS_ENV {
    match self.get_own(obj.ix(), key) {
      Some(d) => {
        if (d.flags & ACCESSOR) == 0U && d.value.is_empty() {
          raise self.reference_error("Cannot access before initialization")
        }
        if (d.flags & WRITABLE) == 0U {
          raise self.type_error("Assignment to constant variable")
        }
        self.define_flags(obj, key, x, d.flags & 7U)
      }
      None => ()
    }
    return
  }
  if obj.is_undefined() && strict {
    raise self.reference_error("\{self.key_text(key)} is not defined")
  }
  self.assign_property(
    if obj.is_undefined() { self.global() } else { obj },
    key,
    x,
    strict,
  )
}
