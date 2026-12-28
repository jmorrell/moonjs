// Derived class `super()` lexical `this` binding across arrows and direct `eval`.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_super.blood.

///|
let super_no_key : Key = { bits: 0UL }

///|
/// An arrow containing super() writes the enclosing constructor's
/// lexical this. Use its activation, not just the nearest constructor
/// frame: a closure may escape, or re-enter the same constructor.
fn Runtime::shared_this_slot(self : Runtime, frame : Frame) -> UInt32 {
  let k = self.shared_this_key(frame)
  if k == super_no_key {
    return 0U
  }
  let mut env = self.stack[u32i(frame.base + 1U)]
  while self.class_of(env) == CLASS_ENV {
    let shape = self.shape_of(env.ix())
    let pos = self.find_prop(shape, k)
    if pos != NIL {
      return self.slot_at(env.ix(), shape, self.prop_at(shape, pos).slot)
    }
    env = self.hidden(env, 0U)
  }
  0U
}

///|
/// The name of the captured `this`, if there is one that `super()` here is to set.
fn Runtime::shared_this_key(self : Runtime, frame : Frame) -> Key {
  let info = self.funcs[u32i(frame.func)]
  let tree = self.units[u32i(info.unit)].tree
  let mut index = info.index
  while index != NIL &&
    tree.funcs[u32i(index)].kind == @parse.FuncKind::Arrow {
    index = tree.funcs[u32i(index)].parent
  }
  // Code of a direct `eval` in the constructor, or in an arrow function there. `eval` captures all.
  let evaluated = index == 0U &&
    tree.in_function &&
    tree.outer_kind == @parse.FuncKind::DerivedConstructor
  if evaluated {
    return self.key("this")
  }
  if index == NIL ||
    tree.funcs[u32i(index)].kind != @parse.FuncKind::DerivedConstructor {
    return super_no_key
  }
  let name = self.funcs[u32i(self.units[u32i(info.unit)].first + index)].this_name
  if name == NIL {
    super_no_key
  } else {
    self.unit_key(info.unit, name)
  }
}

///|
fn Runtime::bind_super_this(
  self : Runtime,
  frame : Frame,
  v : Value,
) -> Unit raise Throw {
  let at = self.shared_this_slot(frame)
  let info = self.funcs[u32i(frame.func)]
  let arrow = self.units[u32i(info.unit)].tree.funcs[u32i(info.index)].kind ==
    @parse.FuncKind::Arrow
  let current = if at == 0U {
    self.stack[u32i(frame.base + 2U)]
  } else {
    self.val(at)
  }
  if !current.is_empty() {
    raise self.reference_error("Duplicate super call")
  }
  // The following write_ref initializes the captured slot before fields run.
  if !arrow {
    self.stack[u32i(frame.base + 2U)] = v
  }
}
