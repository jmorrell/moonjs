// Annex B legacy Object accessors and Function.caller / class source helpers.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_fundamentals.blood.

///|
fn Runtime::install_lib_fundamentals(self : Runtime) -> Unit {
  let m = self.add_mod({ f: legacy_dispatch })
  self.install(self.proto(P_OBJECT), m, [
    def_method("__defineGetter__", 0U, len=2U),
    def_method("__defineSetter__", 1U, len=2U),
    def_method("__lookupGetter__", 2U, len=1U),
    def_method("__lookupSetter__", 3U, len=1U),
  ])
}

///|
fn legacy_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let v = try {
    rt.legacy_access(id, { base, argc })
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
fn Runtime::legacy_access(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let mut o = self.to_object(self.this_val(a))
  let f = self.arg(a, 1U)
  if id < 2U && !self.is_callable(f) {
    raise self.type_error("Expected an accessor function")
  }
  let k = self.to_key(self.arg(a, 0U))
  if id < 2U {
    let d : Desc = {
      get: if id == 0U { f } else { val_undefined },
      set: if id == 1U { f } else { val_undefined },
      value: val_undefined,
      flags: ENUMERABLE |
      CONFIGURABLE |
      HAS_ENUMERABLE |
      HAS_CONFIGURABLE |
      (if id == 0U { HAS_GET } else { HAS_SET }),
    }
    if !self.define_own(o.ix(), k, d) {
      raise self.type_error("Cannot define accessor")
    }
    return val_undefined
  }
  let mut hops = 0
  while o.is_object() {
    hops = hops + 1
    if hops > 4096 {
      raise self.range_error("Prototype chain limit exceeded")
    }
    if hops >= 8 && (hops & 7) == 0 {
      self.poll_work(8UL)
    }
    match self.get_own(o.ix(), k) {
      Some(d) => return if id == 2U { d.get } else { d.set }
      None => o = self.proto_of(o.ix())
    }
  }
  val_undefined
}

///|
fn Runtime::sloppy_caller(self : Runtime, f : Value) -> Value? {
  if self.class_of(f) != CLASS_FUNCTION {
    return None
  }
  let info = self.funcs[u32i(self.hidden(f, 0U).ix())]
  let ast = self.units[u32i(info.unit)].tree.funcs[u32i(info.index)]
  if info.strict ||
    ast.is_generator ||
    ast.is_async ||
    ast.kind != @parse.FuncKind::Normal {
    return None
  }
  let mut i = self.frames.length()
  while i > 1 {
    i = i - 1
    if self.stack[u32i(self.frames[i].base + 3U)] == f {
      let frame = self.frames[i - 1]
      let caller = self.funcs[u32i(frame.func)]
      if caller.index == 0U || caller.strict {
        break
      }
      return Some(self.stack[u32i(frame.base + 3U)])
    }
  }
  Some(val_null)
}

///|
fn Runtime::native_code_string(self : Runtime, name : String) -> Value {
  for i = 0; i < name.length(); i = i + 1 {
    let c = name.code_unit_at(i).to_uint()
    let ok = (c >= 97U && c <= 122U) ||
      (c >= 65U && c <= 90U) ||
      (c >= 48U && c <= 57U) ||
      c == 95U
    if !ok {
      return self.str("function () { [native code] }")
    }
  }
  self.str("function \{name}() { [native code] }")
}

///|
fn Runtime::class_source(self : Runtime, info : Func) -> Value {
  let u = self.units[u32i(info.unit)]
  let ast = u.tree.funcs[u32i(info.index)]
  let mut start = ast.from
  let mut end = ast.to
  if ast.kind == @parse.FuncKind::ClassConstructor ||
    ast.kind == @parse.FuncKind::DerivedConstructor {
    for i = 0; i < u.tree.classes.length(); i = i + 1 {
      let c = u.tree.classes[i]
      if c.ctor == info.index {
        start = c.from
        end = c.to
        break
      }
    }
  }
  if u.precompiled is Some(_) {
    let name = if ast.name == NIL {
      ""
    } else {
      self.to_mbt_string(self.unit_name(info.unit, ast.name))
    }
    return self.native_code_string(name)
  }
  self.str_wtf8(u.tree.source[u32i(start):u32i(end)])
}
