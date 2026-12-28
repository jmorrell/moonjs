// ES6 Proxy and Reflect built-ins and proxy exotic object traps.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_proxy.blood.

///|
/// Third hidden slot of a proxy: 1 can be called, 2 constructs too; this bit
/// marks engine-internal far proxies whose invariants are not checked against
/// an empty target.
const PROXY_FAR : UInt64 = 4UL

///|
/// A trap lookup can revoke the proxy or run GC; snapshot target and handler first.
priv struct ProxyTrap {
  t : Value
  h : Value
  f : Value
  far : Bool
}

///|
fn Runtime::install_proxy(self : Runtime) -> Unit {
  let m = self.add_mod({ f: proxy_dispatch })
  let ctor = self.new_ctor(m, 0U, "Proxy", 2U, val_undefined)
  self.unlazy(ctor.ix())
  self.define_global("Proxy", ctor)
  self.install(ctor, m, [def_method("revocable", 1U, len=2U)])
  let r = self.new_object()
  self.define_global("Reflect", r)
  self.install(r, m, [
    def_method("apply", 3U, len=3U),
    def_method("construct", 4U, len=2U),
    def_method("defineProperty", 5U, len=3U),
    def_method("deleteProperty", 6U, len=2U),
    def_method("get", 7U, len=2U),
    def_method("getOwnPropertyDescriptor", 8U, len=2U),
    def_method("getPrototypeOf", 9U, len=1U),
    def_method("has", 10U, len=2U),
    def_method("isExtensible", 11U, len=1U),
    def_method("ownKeys", 12U, len=1U),
    def_method("preventExtensions", 13U, len=1U),
    def_method("set", 14U, len=3U),
    def_method("setPrototypeOf", 15U, len=2U),
  ])
  self.set_tag(r, "Reflect")
}

///|
fn proxy_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let v = try {
    rt.reflect_call(id, { base, argc })
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
fn Runtime::reflect_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let x = self.arg(a, 0U)
  let y = self.arg(a, 1U)
  let z = self.arg(a, 2U)
  if id == 2U {
    let revoke = self.callee(a)
    if self.shapes[u32i(self.shape_of(revoke.ix()))].hidden.to_uint() < 3U {
      return val_undefined
    }
    let o = self.hidden(revoke, 2U)
    if self.class_of(o) == CLASS_PROXY {
      self.set_hidden(revoke, 2U, val_null)
      self.set_hidden(o, 0U, val_null)
      self.set_hidden(o, 1U, val_null)
    }
    return val_undefined
  }
  if !x.is_object() {
    raise self.type_error("Target must be an object")
  }
  if id <= 1U {
    if id == 0U && self.new_target.is_undefined() {
      raise self.type_error("Proxy requires new")
    }
    if !y.is_object() {
      raise self.type_error("Handler must be an object")
    }
    let p = self.new_object_with(val_null, CLASS_PROXY, 3U)
    self.set_hidden(p, 0U, x)
    self.set_hidden(p, 1U, y)
    let call_bits = if self.is_constructor(x) {
      2UL
    } else if self.is_callable(x) {
      1UL
    } else {
      0UL
    }
    self.set_hidden(p, 2U, Value::raw(call_bits))
    if id == 0U {
      return p
    }
    let o = self.new_object()
    let m = self.hidden(self.callee(a), 0U).ix() & 4095U
    let revoke = self.new_native_with(m, 2U, "", 0U, [p])
    self.define_prop(o, sym_proxy, p)
    self.define_prop(o, sym_revoke, revoke)
    return o
  }
  match id {
    3U => {
      if !self.is_callable(x) || !z.is_object() {
        raise self.type_error("Invalid arguments to Reflect.apply")
      }
      let args = self.elements(z)
      return self.call(x, y, args)
    }
    4U => {
      let target = if a.argc < 3U { x } else { z }
      if !self.is_constructor(x) ||
        !self.is_constructor(target) ||
        !y.is_object() {
        raise self.type_error("Invalid arguments to Reflect.construct")
      }
      let args = self.elements(y)
      return self.apply(x, val_undefined, args, target)
    }
    9U => return self.proto_of(x.ix())
    11U => return Value::bool(self.is_extensible(x.ix()))
    12U => {
      let keys = self.own_keys(x.ix())
      let arr = self.new_array([])
      for i = 0; i < keys.length(); i = i + 1 {
        self.array_push_checked(arr, self.key_value(keys[i]))
      }
      return arr
    }
    13U => return Value::bool(self.prevent_extensions(x.ix()))
    15U => {
      if !y.is_object() && !y.is_null() {
        raise self.type_error("Invalid prototype")
      }
      return Value::bool(self.set_proto_of(x.ix(), y))
    }
    _ => ()
  }
  let k = self.to_key(y)
  match id {
    5U => {
      let d = self.to_descriptor(z)
      Value::bool(self.define_own(x.ix(), k, d))
    }
    6U => Value::bool(self.delete(x, k))
    7U => self.get_prop(x.ix(), k, if a.argc >= 3U { z } else { x })
    8U =>
      match self.get_own(x.ix(), k) {
        Some(d) => self.from_descriptor(d)
        None => val_undefined
      }
    10U => Value::bool(self.has(x, k))
    _ =>
      Value::bool(
        self.set_prop(
          x.ix(),
          k,
          z,
          if a.argc >= 4U { self.arg(a, 3U) } else { x },
        ),
      )
  }
}

///|
fn Runtime::proxy_enter(self : Runtime) -> Unit raise Throw {
  if self.depth >= self.max_depth {
    raise self.range_error("Proxy recursion limit")
  }
  self.depth = self.depth + 1U
  self.no_gc = self.no_gc + 1U
}

///|
fn Runtime::proxy_trap(
  self : Runtime,
  o : UInt32,
  k : Key,
) -> ProxyTrap raise Throw {
  let t = self.val(o + 2U)
  let h = self.val(o + 3U)
  if !t.is_object() {
    raise self.type_error("Cannot perform operation on a revoked proxy")
  }
  let far = (self.val(o + 4U).bits & PROXY_FAR) != 0UL
  { t, h, f: self.get_method(h, k), far }
}

///|
fn Runtime::proxy_invariant(self : Runtime) -> Throw {
  self.type_error("Proxy result violates a target invariant")
}

///|
fn Runtime::proxy_lies(
  self : Runtime,
  trap : String,
  key : Key,
  said : String,
  why : String,
) -> Throw {
  let name = self.key_text(key)
  let prefix = if said.length() == 0 { "" } else { "\{said} " }
  self.type_error("'\{trap}' on proxy: \{prefix}property '\{name}'\{why}")
}

///|
fn Runtime::proxy_call(
  self : Runtime,
  f : Value,
  this : Value,
  args : ArrayView[Value],
  target : Value,
) -> Value raise Throw {
  if !self.is_callable(f) || (target.is_object() && !self.is_constructor(f)) {
    raise self.type_error("Proxy is not callable")
  }
  self.no_gc = self.no_gc + 1U
  let res = {
    errdefer {
      self.no_gc = self.no_gc - 1U
    }
    self.proxy_call_inner(f, this, args, target)
  }
  self.no_gc = self.no_gc - 1U
  res
}

///|
fn Runtime::proxy_call_inner(
  self : Runtime,
  o : Value,
  this : Value,
  args : ArrayView[Value],
  target : Value,
) -> Value raise Throw {
  let p = self.proxy_trap(
    o.ix(),
    if target.is_object() { sym_construct } else { sym_apply },
  )
  if p.f.is_undefined() {
    return self.apply(p.t, this, args, target)
  }
  self.check_array_len(args.length().to_uint64())
  let arr = self.new_array(args)
  if target.is_undefined() {
    return self.call(p.f, p.h, [p.t, this, arr])
  }
  let v = self.call(p.f, p.h, [p.t, arr, target])
  if !v.is_object() {
    raise self.type_error("Proxy construct must return an object")
  }
  v
}

///|
fn[T] Runtime::with_proxy_scope(
  self : Runtime,
  body : () -> T raise Throw,
) -> T raise Throw {
  self.proxy_enter()
  let res = {
    errdefer {
      self.depth = self.depth - 1U
      self.no_gc = self.no_gc - 1U
    }
    body()
  }
  self.depth = self.depth - 1U
  self.no_gc = self.no_gc - 1U
  res
}

///|
fn Runtime::proxy_access(
  self : Runtime,
  o : UInt32,
  key : Key,
  receiver : Value,
  v : Value,
) -> Value raise Throw {
  self.with_proxy_scope(() => self.proxy_access_inner(o, key, receiver, v))
}

///|
fn Runtime::proxy_access_inner(
  self : Runtime,
  o : UInt32,
  key : Key,
  receiver : Value,
  value : Value,
) -> Value raise Throw {
  let get = value.is_empty()
  let p = self.proxy_trap(o, if get { sym_get } else { sym_set })
  if p.f.is_undefined() {
    if get {
      return self.get_prop(p.t.ix(), key, receiver)
    }
    return Value::bool(self.set_prop(p.t.ix(), key, value, receiver))
  }
  let k = self.key_value(key)
  let v = if get {
    self.call(p.f, p.h, [p.t, k, receiver])
  } else {
    self.call(p.f, p.h, [p.t, k, value, receiver])
  }
  if !get && !self.truthy(v) {
    return val_false
  }
  if p.far {
    return if get { v } else { val_true }
  }
  match self.get_own(p.t.ix(), key) {
    Some(d) =>
      if (d.flags & CONFIGURABLE) == 0U {
        if d.is_accessor() {
          if get && d.get.is_undefined() && !v.is_undefined() {
            let got = self.describe(v)
            raise self.proxy_lies(
              "get",
              key,
              "",
              " is a non-configurable accessor property on the proxy target and does not have a getter function, but the trap did not return 'undefined' (got '\{got}')",
            )
          }
          if !get && d.set.is_undefined() {
            raise self.proxy_lies(
              "set",
              key,
              "trap returned truish for",
              " which exists in the proxy target as a non-configurable and non-writable accessor property without a setter",
            )
          }
        } else if (d.flags & WRITABLE) == 0U &&
          !self.same_value(d.value, if get { v } else { value }) {
          if !get {
            raise self.proxy_lies(
              "set",
              key,
              "trap returned truish for",
              " which exists in the proxy target as a non-configurable and non-writable data property with a different value",
            )
          }
          let want = self.describe(d.value)
          let got = self.describe(v)
          raise self.proxy_lies(
            "get",
            key,
            "",
            " is a read-only and non-configurable data property on the proxy target but the proxy did not return its actual value (expected '\{want}' but got '\{got}')",
          )
        }
      }
    None => ()
  }
  if get { v } else { val_true }
}

///|
fn Runtime::proxy_has_delete(
  self : Runtime,
  o : UInt32,
  key : Key,
  del : Bool,
) -> Bool raise Throw {
  self.with_proxy_scope(() => self.proxy_has_delete_inner(o, key, del))
}

///|
fn Runtime::proxy_has_delete_inner(
  self : Runtime,
  o : UInt32,
  k : Key,
  del : Bool,
) -> Bool raise Throw {
  let p = self.proxy_trap(o, if del { sym_delete_property } else { sym_has })
  if p.f.is_undefined() {
    return if del { self.delete(p.t, k) } else { self.has(p.t, k) }
  }
  let v = self.call(p.f, p.h, [p.t, self.key_value(k)])
  let answer = self.truthy(v)
  if p.far {
    return answer
  }
  if answer == del {
    match self.get_own(p.t.ix(), k) {
      Some(d) => {
        let fixed = (d.flags & CONFIGURABLE) == 0U
        if fixed || !self.is_extensible(p.t.ix()) {
          if del {
            raise self.proxy_lies(
              "deleteProperty",
              k,
              "trap returned truish for",
              if fixed {
                " which is non-configurable in the proxy target"
              } else {
                " but the proxy target is non-extensible"
              },
            )
          }
          raise self.proxy_lies(
            "has",
            k,
            "trap returned falsish for",
            if fixed {
              " which exists in the proxy target as non-configurable"
            } else {
              " but the proxy target is not extensible"
            },
          )
        }
      }
      None => ()
    }
  }
  answer
}

///|
fn Runtime::proxy_proto(
  self : Runtime,
  o : UInt32,
  proto : Value,
) -> Value raise Throw {
  self.with_proxy_scope(() => self.proxy_proto_inner(o, proto))
}

///|
fn Runtime::proxy_proto_inner(
  self : Runtime,
  o : UInt32,
  proto : Value,
) -> Value raise Throw {
  let get = proto.is_empty()
  let p = self.proxy_trap(
    o,
    if get { sym_get_prototype_of } else { sym_set_prototype_of },
  )
  if p.f.is_undefined() {
    if get {
      return self.proto_of(p.t.ix())
    }
    return Value::bool(self.set_proto_of(p.t.ix(), proto))
  }
  let result = if get {
    self.call(p.f, p.h, [p.t])
  } else {
    self.call(p.f, p.h, [p.t, proto])
  }
  if get && !result.is_object() && !result.is_null() {
    raise self.proxy_invariant()
  }
  if !get && !self.truthy(result) {
    return val_false
  }
  if p.far {
    return if get { result } else { val_true }
  }
  if !self.is_extensible(p.t.ix()) &&
    self.proto_of(p.t.ix()) != (if get { result } else { proto }) {
    raise self.proxy_invariant()
  }
  if get { result } else { val_true }
}

///|
fn Runtime::proxy_extensible(
  self : Runtime,
  o : UInt32,
  prevent : Bool,
) -> Bool raise Throw {
  self.with_proxy_scope(() => self.proxy_extensible_inner(o, prevent))
}

///|
fn Runtime::proxy_extensible_inner(
  self : Runtime,
  o : UInt32,
  prevent : Bool,
) -> Bool raise Throw {
  let p = self.proxy_trap(
    o,
    if prevent { sym_prevent_extensions } else { sym_is_extensible },
  )
  if p.f.is_undefined() {
    return if prevent {
      self.prevent_extensions(p.t.ix())
    } else {
      self.is_extensible(p.t.ix())
    }
  }
  let v = self.call(p.f, p.h, [p.t])
  let answer = self.truthy(v)
  if p.far || (prevent && !answer) {
    return answer
  }
  if self.is_extensible(p.t.ix()) != (answer && !prevent) {
    raise self.proxy_invariant()
  }
  answer
}

///|
fn Runtime::proxy_own(
  self : Runtime,
  o : UInt32,
  key : Key,
) -> Desc? raise Throw {
  self.with_proxy_scope(() => self.proxy_own_inner(o, key))
}

///|
fn Runtime::proxy_own_inner(
  self : Runtime,
  o : UInt32,
  k : Key,
) -> Desc? raise Throw {
  let p = self.proxy_trap(o, sym_get_own_property_descriptor)
  if p.f.is_undefined() {
    return self.get_own(p.t.ix(), k)
  }
  let v = self.call(p.f, p.h, [p.t, self.key_value(k)])
  if !v.is_object() && !v.is_undefined() {
    raise self.proxy_invariant()
  }
  if p.far {
    if v.is_undefined() {
      return None
    }
    let real = self.to_descriptor(v)
    return Some(
      if real.is_accessor() {
        Desc::accessor(real.get, real.set, real.flags & 6U)
      } else {
        Desc::data(real.value, real.flags & 7U)
      },
    )
  }
  let current = self.get_own(p.t.ix(), k)
  if v.is_undefined() {
    match current {
      Some(d) =>
        if (d.flags & CONFIGURABLE) == 0U || !self.is_extensible(p.t.ix()) {
          raise self.proxy_invariant()
        }
      None => ()
    }
    return None
  }
  let ext = self.is_extensible(p.t.ix())
  let raw = self.to_descriptor(v)
  let d = if raw.is_accessor() {
    Desc::accessor(raw.get, raw.set, raw.flags & 6U)
  } else {
    Desc::data(raw.value, raw.flags & 7U)
  }
  match current {
    Some(cur) => {
      if !self.compatible(cur, d) {
        raise self.proxy_invariant()
      }
      if (d.flags & CONFIGURABLE) == 0U &&
        (
          (cur.flags & CONFIGURABLE) != 0U ||
          (d.is_data() && (d.flags & WRITABLE) == 0U && (cur.flags & WRITABLE) != 0U)
        ) {
        raise self.proxy_invariant()
      }
    }
    None =>
      if !ext || (d.flags & CONFIGURABLE) == 0U {
        raise self.proxy_invariant()
      }
  }
  Some(d)
}

///|
fn Runtime::proxy_define(
  self : Runtime,
  o : UInt32,
  key : Key,
  d : Desc,
) -> Bool raise Throw {
  self.with_proxy_scope(() => self.proxy_define_inner(o, key, d))
}

///|
fn Runtime::proxy_define_inner(
  self : Runtime,
  o : UInt32,
  k : Key,
  d : Desc,
) -> Bool raise Throw {
  let p = self.proxy_trap(o, sym_define_property)
  if p.f.is_undefined() {
    return self.define_own(p.t.ix(), k, d)
  }
  let v = self.call(p.f, p.h, [p.t, self.key_value(k), self.from_descriptor(d)])
  if !self.truthy(v) {
    return false
  }
  if p.far {
    return true
  }
  let current = self.get_own(p.t.ix(), k)
  let ext = self.is_extensible(p.t.ix())
  let lock = (d.flags & (HAS_CONFIGURABLE | CONFIGURABLE)) == HAS_CONFIGURABLE
  match current {
    Some(cur) => {
      if !self.compatible(cur, d) {
        raise self.proxy_lies(
          "defineProperty",
          k,
          "trap returned truish for adding",
          "  that is incompatible with the existing property in the proxy target",
        )
      }
      if lock && (cur.flags & CONFIGURABLE) != 0U {
        raise self.proxy_lies(
          "defineProperty",
          k,
          "trap returned truish for defining non-configurable",
          " which is either non-existent or configurable in the proxy target",
        )
      }
      if (cur.flags & (WRITABLE | CONFIGURABLE)) == WRITABLE &&
        (d.flags & (HAS_WRITABLE | WRITABLE)) == HAS_WRITABLE {
        raise self.proxy_invariant()
      }
    }
    None =>
      if !ext {
        raise self.proxy_lies(
          "defineProperty",
          k,
          "trap returned truish for adding",
          "  to the non-extensible proxy target",
        )
      } else if lock {
        raise self.proxy_lies(
          "defineProperty",
          k,
          "trap returned truish for defining non-configurable",
          " which is either non-existent or configurable in the proxy target",
        )
      }
  }
  true
}

///|
fn Runtime::proxy_keys(self : Runtime, o : UInt32) -> Array[Key] raise Throw {
  self.with_proxy_scope(() => self.proxy_keys_inner(o))
}

///|
fn Runtime::proxy_keys_inner(
  self : Runtime,
  o : UInt32,
) -> Array[Key] raise Throw {
  let p = self.proxy_trap(o, sym_own_keys)
  if p.f.is_undefined() {
    return self.own_keys(p.t.ix())
  }
  let v = self.call(p.f, p.h, [p.t])
  if !v.is_object() {
    raise self.proxy_invariant()
  }
  let n = self.length_of(v)
  if n > self.max_stack.to_uint64() {
    raise self.range_error("Too many proxy keys")
  }
  self.check_array_len(n)
  let out : Array[Key] = []
  let seen : Set[UInt64] = Set([])
  for i = 0UL; i < n; i = i + 1UL {
    if i % 1024UL == 0UL {
      self.poll()
    }
    let x = self.get(v, Key::index(i.to_uint()))
    if !x.is_string() && !x.is_symbol() {
      raise self.proxy_invariant()
    }
    let k = self.to_key(x)
    seen.insert(k.bits)
    out.push(k)
  }
  if out.length() != seen.length() {
    raise self.proxy_invariant()
  }
  if p.far {
    return out
  }
  let ext = self.is_extensible(p.t.ix())
  let target_keys = self.own_keys(p.t.ix())
  let mut invalid = !ext && target_keys.length().to_uint64() != n
  for i = 0; i < target_keys.length(); i = i + 1 {
    let k = target_keys[i]
    let d = self.get_own(p.t.ix(), k)
    let fixed = match d {
      Some(desc) => (desc.flags & CONFIGURABLE) == 0U
      None => false
    }
    if (fixed || !ext) && !seen.contains(k.bits) {
      invalid = true
    }
  }
  if invalid {
    raise self.proxy_invariant()
  }
  out
}

///|
fn Runtime::proxy_visible(self : Runtime, key : Key) -> Bool {
  !key.is_symbol() || (self.heap[u32i(key.ix())] & HF_PRIVATE) == 0UL
}
