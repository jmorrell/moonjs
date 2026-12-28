// Mapped and unmapped arguments objects and legacy fn.arguments.
// Ported from .upstream/blood-browser/pkg/engine/js/arguments.blood.

///|
fn mapped_arguments(f : @parse.Func) -> Bool {
  f.uses_arguments && f.simple_params && !f.strict
}

///|
fn Runtime::arguments_object(
  self : Runtime,
  frame : Frame,
  env : Value,
) -> Value {
  let info = self.funcs[u32i(frame.func)]
  let u = self.units[u32i(info.unit)]
  let f = u.tree.funcs[u32i(info.index)]
  let mapped = mapped_arguments(f) && self.class_of(env) == CLASS_ENV
  let mut shape = self.root_shape(
    self.proto(P_OBJECT).ix(),
    if mapped { CLASS_ARGUMENTS } else { CLASS_PLAIN_ARGUMENTS },
    if mapped { 2U } else { 0U },
    4U,
  )
  shape = self.shape_with(shape, sym_length, HIDDEN)
  shape = self.shape_with(shape, sym_at_iterator, HIDDEN)
  if mapped {
    shape = self.shape_with(shape, sym_callee, HIDDEN)
  }
  let obj = Value::object(self.new_cell(shape))
  let slots = obj.ix() + 2U + (if mapped { 2U } else { 0U })
  self.heap[u32i(slots)] = Value::uint(frame.argc.to_uint64()).bits
  self.heap[u32i(slots + 1U)] = self.proto(F_ARRAY_VALUES).bits
  if frame.argc != 0U {
    let list = self.new_list(frame.argc)
    self.heap[u32i(obj.ix() + 1U)] = list.to_uint64()
    for i = 0U; i < frame.argc; i = i + 1U {
      self.heap[u32i(list + 1U + i)] = self.stack[u32i(frame.args + i)].bits
    }
  }
  if mapped {
    self.heap[u32i(slots + 2U)] = self.stack[u32i(frame.base + 3U)].bits
    let names = match u.shared_params.get(info.index) {
      Some(ns) => ns
      None => []
    }
    let n = names.length()
    let cap = if i2u32(n) < frame.argc { i2u32(n) } else { frame.argc }
    let map = self.new_list(cap)
    self.set_hidden(obj, 0U, env)
    self.set_hidden(obj, 1U, Value::cell(map))
    let mut i = n
    while i > 0 {
      i = i - 1
      let name = names[i]
      let mut repeated = false
      for j = i + 1; j < n; j = j + 1 {
        if names[j] == name {
          repeated = true
          break
        }
      }
      if repeated || i2u32(i) >= frame.argc {
        continue
      }
      let key = self.unit_name(info.unit, name)
      self.list_set(map, i2u32(i), key)
    }
  } else {
    let poison = self.proto(F_THROW_TYPE_ERROR)
    let _ = self.ordinary_define(
      obj.ix(),
      sym_callee,
      Desc::accessor(poison, poison, 0U),
    )
  }
  obj
}

///|
fn Runtime::sloppy_arguments(self : Runtime, f : Value) -> Value? {
  if self.class_of(f) != CLASS_FUNCTION {
    return None
  }
  let info = self.funcs[u32i(self.hidden(f, 0U).ix())]
  if info.index == 0U ||
    info.strict ||
    self.units[u32i(info.unit)].realm != self.realm {
    return None
  }
  let ast = self.units[u32i(info.unit)].tree.funcs[u32i(info.index)]
  if ast.is_generator || ast.is_async || ast.kind != @parse.FuncKind::Normal {
    return None
  }
  let mut i = self.frames.length()
  while i > 0 {
    i = i - 1
    let frame = self.frames[i]
    if self.stack[u32i(frame.base + 3U)] != f {
      continue
    }
    let obj = self.new_object_with(
      self.proto(P_OBJECT),
      CLASS_PLAIN_ARGUMENTS,
      0U,
    )
    self.define_flags(obj, sym_length, Value::uint(frame.argc.to_uint64()), HIDDEN)
    for j = 0U; j < frame.argc; j = j + 1U {
      self.push_elem(obj.ix(), j, self.stack[u32i(frame.args + j)])
    }
    self.define_flags(obj, sym_at_iterator, self.proto(F_ARRAY_VALUES), HIDDEN)
    if ast.simple_params {
      self.define_flags(obj, sym_callee, f, HIDDEN)
    } else {
      let poison = self.proto(F_THROW_TYPE_ERROR)
      let _ = self.ordinary_define(
        obj.ix(),
        sym_callee,
        Desc::accessor(poison, poison, 0U),
      )
    }
    return Some(obj)
  }
  Some(val_null)
}
