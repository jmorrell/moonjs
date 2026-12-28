// ShadowRealm objects share the agent heap, not global bindings. Only
// primitives and fresh callable wrappers cross the realm boundary.
// Ported from .upstream/blood-browser/pkg/engine/js/shadowrealm.blood.

///|
const SHADOW_PROTO : UInt32 = 89U

///|
const SHADOW_STATE : UInt32 = 320U

///|
fn Runtime::install_shadow(self : Runtime) -> Unit {
  let m = self.add_mod({ f: shadow_dispatch })
  let p = self.new_object()
  self.set_intrinsic(SHADOW_PROTO, p)
  self.set_tag(p, "ShadowRealm")
  let f = self.new_ctor(m, 0U, "ShadowRealm", 0U, p)
  self.define_global("ShadowRealm", f)
  self.install(p, m, [
    def_method("evaluate", 1U, len=1U),
    def_method("importValue", 2U, len=2U),
  ])
}

///|
fn shadow_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let a : Args = { base, argc }
  let m = (rt.hidden(rt.callee(a), 0U).bits & 4095UL).to_uint()
  let v = try {
    rt.shadow_call(m, id, a)
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
fn Runtime::shadow_wrap(
  self : Runtime,
  m : UInt32,
  x : Value,
) -> Value raise Throw {
  if !x.is_object() {
    return x
  }
  if !self.is_callable(x) {
    raise self.type_error("Cannot pass a non-callable object across realms")
  }
  // Reading metadata can invoke getters or proxy traps. Their exceptions
  // must not leak the foreign exception object either.
  try {
    let realm = self.target_realm(x)
    let len = if self.get_own(x.ix(), sym_length) is Some(_) {
      self.get(x, sym_length)
    } else {
      val_undefined
    }
    let length = if len.is_number() && len.as_num() > 0.0 {
      Value::num(len.as_num().trunc())
    } else {
      Value::int(0)
    }
    let name = self.get(x, sym_name)
    let w = self.new_native_with(m, 3U, "", 0U, [
      x,
      Value::raw(realm.to_uint64()),
    ])
    self.unlazy(w.ix())
    self.define_flags(w, sym_length, length, CONFIGURABLE)
    self.define_flags(
      w,
      sym_name,
      if name.is_string() { name } else { empty_string },
      CONFIGURABLE,
    )
    w
  } catch {
    Throw(_) => raise self.type_error("Cannot wrap foreign function")
  }
}

///|
fn Runtime::shadow_apply(
  self : Runtime,
  m : UInt32,
  a : Args,
) -> Value raise Throw {
  let w = self.callee(a)
  let target = self.hidden(w, 2U)
  let saved = self.realm
  self.realm = self.hidden(w, 3U).ix()
  let res = {
    errdefer {
      self.realm = saved
    }
    let args : Array[Value] = Array(capacity=u32i(a.argc))
    for i = 0U; i < a.argc; i = i + 1U {
      args.push(self.shadow_wrap(m, self.arg(a, i)))
    }
    let receiver = self.shadow_wrap(m, self.this_val(a))
    self.call(target, receiver, args)
  }
  self.realm = saved
  res
}

///|
fn Runtime::shadow_call(
  self : Runtime,
  m : UInt32,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let x = self.arg(a, 0U)
  if id == 0U {
    if self.new_target.is_undefined() {
      raise self.type_error("ShadowRealm requires new")
    }
    let p = self.proto_from_new_target(SHADOW_PROTO)
    let realm = self.new_realm()
    return self.new_state_object(p, SHADOW_STATE, [
      Value::raw(realm.to_uint64()),
    ])
  }
  if id == 3U {
    let result = try {
      self.shadow_apply(m, a)
    } catch {
      Throw(_) => raise self.type_error("Foreign function threw")
    }
    return self.shadow_wrap(m, result)
  }
  if id == 4U {
    let name = self.hidden(self.callee(a), 2U)
    let key = self.key_of(name)
    if !x.is_object() || !self.has(x, key) {
      raise self.type_error("Missing export")
    }
    let result = try {
      self.get(x, key)
    } catch {
      Throw(e) => {
        if self.terminated {
          raise Throw(e)
        }
        raise self.type_error("Cannot read export")
      }
    }
    return self.shadow_wrap(m, result)
  }
  if id == 5U {
    raise self.type_error("Import failed")
  }
  let o = self.this_val(a)
  if !self.is_state(o, SHADOW_STATE) {
    raise self.type_error("Expected a ShadowRealm")
  }
  let realm = self.hidden(o, 1U).ix()
  let saved = self.realm
  if id == 1U {
    if !x.is_string() {
      raise self.type_error("Expected a source string")
    }
    let source = self.to_wtf8(x)
    let tree = self.parse_source(
      source,
      @parse.Goal::Eval,
      @parse.Options::new(strip_types=self.strip_types),
      "<ShadowRealm>",
    )
    self.realm = realm
    let result : Result[Value, Throw] = try {
      Ok(
        self.evaluate_tree(
          tree,
          self.realms[u32i(realm)].lexical,
          self.global(),
        ),
      )
    } catch {
      e => Err(e)
    }
    self.realm = saved
    match result {
      Ok(value) => return self.shadow_wrap(m, value)
      Err(e) => {
        if self.terminated {
          raise e
        }
        raise self.type_error("ShadowRealm evaluation failed")
      }
    }
  }
  let specifier = self.to_string(x)
  let name = self.arg(a, 1U)
  if !name.is_string() {
    raise self.type_error("Expected an export name")
  }
  if self.frames.is_empty() {
    raise self.type_error("No import referrer")
  }
  let unit = self.funcs[u32i(self.frames[self.frames.length() - 1].func)].unit
  self.realm = realm
  let promise = {
    errdefer {
      self.realm = saved
    }
    self.dynamic_import(unit, specifier, val_undefined, 0U)
  }
  self.realm = saved
  let on_value = self.new_native_with(m, 4U, "", 1U, [name])
  let on_error = self.new_native(m, 5U, "", 1U)
  self.then(promise, on_value, on_error)
}
