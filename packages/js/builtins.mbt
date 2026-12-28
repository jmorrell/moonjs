// Core ECMAScript fundamentals: Object, Function, Boolean, Error.prototype.toString, eval.
// Ported from .upstream/blood-browser/pkg/engine/js/builtins.blood.

///|
fn Runtime::install_fundamentals(self : Runtime) -> Unit {
  let m = self.add_mod({ f: builtin_dispatch })
  let obj = self.proto(P_OBJECT)
  let ctor = self.new_ctor(m, 0U, "Object", 1U, obj)
  self.define_global("Object", ctor)
  self.install(obj, m, [
    def_method("valueOf", 1U),
    def_method("toString", 2U),
    def_method("hasOwnProperty", 3U, len=1U),
    def_method("propertyIsEnumerable", 4U, len=1U),
    def_method("isPrototypeOf", 5U, len=1U),
    def_method("toLocaleString", 6U),
    def_getter("__proto__", 7U),
    def_setter("__proto__", 8U),
  ])
  let value_of = try {
    self.get(obj, sym_value_of)
  } catch {
    _ => val_undefined
  }
  self.set_intrinsic(F_OBJECT_VALUE_OF, value_of)
  self.install(ctor, m, [
    def_method("is", 10U, len=2U),
    def_method("hasOwn", 11U, len=2U),
    def_method("getPrototypeOf", 12U, len=1U),
    def_method("setPrototypeOf", 13U, len=2U),
    def_method("create", 14U, len=2U),
    def_method("defineProperty", 15U, len=3U),
    def_method("defineProperties", 16U, len=2U),
    def_method("getOwnPropertyDescriptor", 17U, len=2U),
    def_method("getOwnPropertyDescriptors", 18U, len=1U),
    def_method("assign", 19U, len=2U),
    def_method("keys", 20U, len=1U),
    def_method("values", 21U, len=1U),
    def_method("entries", 22U, len=1U),
    def_method("getOwnPropertyNames", 23U, len=1U),
    def_method("getOwnPropertySymbols", 24U, len=1U),
    def_method("fromEntries", 25U, len=1U),
    def_method("preventExtensions", 26U, len=1U),
    def_method("seal", 27U, len=1U),
    def_method("freeze", 28U, len=1U),
    def_method("isExtensible", 29U, len=1U),
    def_method("isSealed", 30U, len=1U),
    def_method("isFrozen", 31U, len=1U),
  ])
  let fp = self.proto(P_FUNCTION)
  let function = self.new_ctor(m, 32U, "Function", 1U, fp)
  self.define_global("Function", function)
  self.install(fp, m, [
    def_method("call", 33U, len=1U, safe=true),
    def_method("apply", 34U, len=2U, safe=true),
    def_method("bind", 35U, len=1U),
    def_method("toString", 36U),
    def_method("@@hasInstance", 37U, len=1U, flags=0U),
  ])
  let call_fn = try {
    self.get_str(fp, "call")
  } catch {
    _ => val_undefined
  }
  let apply_fn = try {
    self.get(fp, sym_apply)
  } catch {
    _ => val_undefined
  }
  self.set_intrinsic(F_FUNCTION_CALL, call_fn)
  self.set_intrinsic(F_FUNCTION_APPLY, apply_fn)
  let poison = self.new_native(m, 38U, "", 0U)
  self.unlazy(poison.ix())
  self.define_flags(poison, sym_length, Value::int(0), 0U)
  self.define_flags(poison, sym_name, empty_string, 0U)
  self.stop_extending(poison.ix())
  self.set_intrinsic(F_THROW_TYPE_ERROR, poison)
  let _ = self.ordinary_define(
    fp.ix(),
    sym_caller,
    Desc::accessor(poison, poison, CONFIGURABLE),
  )
  let _ = self.ordinary_define(
    fp.ix(),
    sym_arguments,
    Desc::accessor(poison, poison, CONFIGURABLE),
  )
  let bp = self.new_object_with(obj, CLASS_BOOLEAN, 1U)
  self.set_hidden(bp, 0U, val_false)
  self.set_intrinsic(P_BOOLEAN, bp)
  let boolean = self.new_ctor(m, 40U, "Boolean", 1U, bp)
  self.define_global("Boolean", boolean)
  self.install(bp, m, [
    def_method("valueOf", 41U),
    def_method("toString", 42U),
  ])
  self.install(self.proto(P_ERROR), m, [def_method("toString", 43U)])
  let eval_fn = self.new_native(m, 44U, "eval", 1U)
  self.set_intrinsic(F_EVAL, eval_fn)
  self.define_global("eval", eval_fn)
}

///|
fn builtin_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let result = try {
    rt.builtin(id, { base, argc })
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = result
  true
}

///|
fn Runtime::builtin(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let this = self.this_val(a)
  let x = self.arg(a, 0U)
  let y = self.arg(a, 1U)
  if id >= 32U {
    return self.function_builtin(id, a, this, x, y)
  }
  if id >= 26U {
    return self.integrity(id, x)
  }
  if id == 0U {
    if self.new_target.is_object() && self.new_target != self.callee(a) {
      let p = self.proto_from_new_target(P_OBJECT)
      return self.new_object_with(p, CLASS_OBJECT, 0U)
    }
    if x.is_nullish() {
      return self.new_object()
    }
    return self.to_object(x)
  }
  if id == 2U {
    return self.object_string(this)
  }
  if id == 10U {
    return Value::bool(self.same_value(x, y))
  }
  if id == 14U {
    if !x.is_object() && !x.is_null() {
      raise self.type_error("Invalid prototype")
    }
    let o = self.new_object_with(x, CLASS_OBJECT, 0U)
    if !y.is_undefined() {
      self.define_properties(o, y)
    }
    return o
  }
  if id == 25U {
    let entries = self.iterate(x)
    let result = self.new_object()
    while true {
      match self.step(entries) {
        None => break
        Some(pair) => {
          try {
            if !pair.is_object() {
              raise self.type_error("Expected entry object")
            }
            let name = self.get(pair, Key::index(0U))
            let value = self.get(pair, Key::index(1U))
            let key = self.to_key(name)
            self.define_prop(result, key, value)
          } catch {
            Throw(v) => {
              let _ = try {
                self.close_iter(entries)
              } catch {
                _ => ()
              }
              raise Throw(v)
            }
          }
        }
      }
    }
    return result
  }
  if id == 5U && !x.is_object() {
    return val_false
  }
  if id == 3U || id == 4U {
    let k = self.to_key(x)
    let o = self.to_object(this)
    match self.get_own(o.ix(), k) {
      None => return val_false
      Some(d) => return Value::bool(id == 3U || (d.flags & ENUMERABLE) != 0U)
    }
  }
  if (id == 15U || id == 16U) && !x.is_object() {
    raise self.type_error("Expected object")
  }
  let o = self.to_object(if id < 10U { this } else { x })
  match id {
    1U => o
    5U => {
      let mut p = x
      let mut hops = 0
      while p.is_object() {
        hops = hops + 1
        if hops > 4096 {
          raise self.range_error("Prototype chain limit exceeded")
        }
        if hops >= 8 && (hops & 7) == 0 {
          self.poll_work(8UL)
        }
        p = self.proto_of(p.ix())
        if p == o {
          return val_true
        }
      }
      val_false
    }
    6U => self.invoke(this, sym_to_string, [])
    7U | 12U => self.proto_of(o.ix())
    8U | 13U => {
      let proto = if id == 8U { x } else { y }
      if !proto.is_null() && !proto.is_object() {
        if id == 8U {
          return val_undefined
        }
        raise self.type_error("Invalid prototype")
      }
      let obj = if id == 8U { this } else { x }
      if obj.is_object() && !self.set_proto_of(obj.ix(), proto) {
        raise self.type_error("Cannot change prototype")
      }
      if id == 8U { val_undefined } else { x }
    }
    11U | 17U => {
      let key = self.to_key(y)
      let d = self.get_own(o.ix(), key)
      if id == 11U {
        return Value::bool(d is Some(_))
      }
      match d {
        Some(desc) => self.from_descriptor(desc)
        None => val_undefined
      }
    }
    15U => {
      let key = self.to_key(y)
      let arg = self.arg(a, 2U)
      let d = self.to_descriptor(arg)
      if !self.define_own(o.ix(), key, d) {
        raise self.type_error("Cannot redefine property")
      }
      o
    }
    16U => {
      self.define_properties(o, y)
      o
    }
    19U => {
      for i = 1U; i < a.argc; i = i + 1U {
        let v = self.arg(a, i)
        if v.is_nullish() {
          continue
        }
        let source = self.to_object(v)
        let keys = self.own_keys(source.ix())
        for j = 0; j < keys.length(); j = j + 1 {
          let k = keys[j]
          match self.get_own(source.ix(), k) {
            Some(d) =>
              if (d.flags & ENUMERABLE) != 0U {
                let item = self.get(source, k)
                self.set(o, k, item)
              }
            None => ()
          }
        }
      }
      o
    }
    _ => self.object_list(o, id)
  }
}

///|
fn Runtime::object_string(self : Runtime, this : Value) -> Value raise Throw {
  if this.is_null() {
    return self.str("[object Null]")
  }
  if this.is_undefined() {
    return self.str("[object Undefined]")
  }
  let o = self.to_object(this)
  let array = self.is_array(o)
  let tag = self.get(o, sym_at_to_string_tag)
  if tag.is_string() {
    let start = self.str("[object ")
    let left = self.concat(start, tag)
    return self.concat(left, self.str_unit(93U))
  }
  let name = if array {
    "Array"
  } else if self.is_callable(o) {
    "Function"
  } else {
    let cls = self.class_of(o)
    if cls == CLASS_STRING {
      "String"
    } else if cls == CLASS_BOOLEAN {
      "Boolean"
    } else if cls == CLASS_NUMBER {
      "Number"
    } else if cls == CLASS_ARGUMENTS || cls == CLASS_PLAIN_ARGUMENTS {
      "Arguments"
    } else if cls == CLASS_REGEXP {
      "RegExp"
    } else if cls == CLASS_DATE {
      "Date"
    } else if cls == CLASS_ERROR {
      "Error"
    } else {
      "Object"
    }
  }
  self.str("[object \{name}]")
}

///|
fn Runtime::object_list(
  self : Runtime,
  o : Value,
  id : UInt32,
) -> Value raise Throw {
  let keys = self.own_keys(o.ix())
  let klen = keys.length().to_uint64()
  if klen >= 16UL {
    self.poll_work(1UL + klen / 4UL)
  }
  if id == 18U {
    self.check_heap_admission(klen * 96UL)
  }
  let result = if id == 18U { self.new_object() } else { self.new_array([]) }
  for i = 0; i < keys.length(); i = i + 1 {
    if i > 0 && (i & 63) == 0 {
      self.poll_work(64UL)
    }
    let k = keys[i]
    if id != 18U && k.is_symbol() != (id == 24U) {
      continue
    }
    let name = self.key_value(k)
    if id == 23U || id == 24U {
      self.array_push_checked(result, name)
      continue
    }
    match self.get_own(o.ix(), k) {
      None => continue
      Some(d) =>
        if id == 18U {
          let v = self.from_descriptor(d)
          self.define_prop(result, k, v)
        } else if (d.flags & ENUMERABLE) != 0U {
          let mut v = if id == 20U { name } else { self.get(o, k) }
          if id == 22U {
            self.check_array_len(2UL)
            v = self.new_array([name, v])
          }
          self.array_push_checked(result, v)
        }
    }
  }
  let rem = klen & 63UL
  if rem >= 16UL {
    self.poll_work(rem)
  }
  result
}

///|
fn Runtime::from_descriptor(self : Runtime, d : Desc) -> Value {
  let o = self.new_object()
  if (d.flags & HAS_VALUE) != 0U {
    self.define_prop(o, sym_value, d.value)
  }
  if (d.flags & HAS_WRITABLE) != 0U {
    self.define_prop(o, sym_writable, Value::bool((d.flags & WRITABLE) != 0U))
  }
  if (d.flags & HAS_GET) != 0U {
    self.define_prop(o, sym_get, d.get)
  }
  if (d.flags & HAS_SET) != 0U {
    self.define_prop(o, sym_set, d.set)
  }
  if (d.flags & HAS_ENUMERABLE) != 0U {
    self.define_prop(o, sym_enumerable, Value::bool((d.flags & ENUMERABLE) != 0U))
  }
  if (d.flags & HAS_CONFIGURABLE) != 0U {
    self.define_prop(
      o,
      sym_configurable,
      Value::bool((d.flags & CONFIGURABLE) != 0U),
    )
  }
  o
}

///|
fn Runtime::to_descriptor(self : Runtime, o : Value) -> Desc raise Throw {
  if !o.is_object() {
    raise self.type_error("Property description must be an object")
  }
  let d : Desc = {
    value: val_undefined,
    get: val_undefined,
    set: val_undefined,
    flags: 0U,
  }
  let check_keys : ReadOnlyArray[Key] = [
    sym_enumerable, sym_configurable, sym_value, sym_writable, sym_get, sym_set,
  ]
  for i = 0; i < check_keys.length(); i = i + 1 {
    let k = check_keys[i]
    if !self.has(o, k) {
      continue
    }
    let v = self.get(o, k)
    if k == sym_value {
      d.flags = d.flags | HAS_VALUE
      d.value = v
    } else if k == sym_get || k == sym_set {
      if !v.is_undefined() && !self.is_callable(v) {
        raise self.type_error("Invalid getter or setter")
      }
      if k == sym_get {
        d.flags = d.flags | HAS_GET
        d.get = v
      } else {
        d.flags = d.flags | HAS_SET
        d.set = v
      }
    } else {
      let flag = if k == sym_writable {
        WRITABLE
      } else if k == sym_enumerable {
        ENUMERABLE
      } else {
        CONFIGURABLE
      }
      let has_flag = if flag == WRITABLE {
        HAS_WRITABLE
      } else if flag == ENUMERABLE {
        HAS_ENUMERABLE
      } else {
        HAS_CONFIGURABLE
      }
      d.flags = d.flags | has_flag
      if self.truthy(v) {
        d.flags = d.flags | flag
      }
    }
  }
  if d.is_data() && d.is_accessor() {
    raise self.type_error("Mixed descriptor")
  }
  d
}

///|
fn Runtime::define_properties(
  self : Runtime,
  o : Value,
  properties : Value,
) -> Unit raise Throw {
  let props = self.to_object(properties)
  let entries : Array[(Key, Desc)] = []
  let keys = self.own_keys(props.ix())
  for i = 0; i < keys.length(); i = i + 1 {
    let k = keys[i]
    match self.get_own(props.ix(), k) {
      Some(d) =>
        if (d.flags & ENUMERABLE) != 0U {
          let v = self.get(props, k)
          entries.push((k, self.to_descriptor(v)))
        }
      None => ()
    }
  }
  for i = 0; i < entries.length(); i = i + 1 {
    let (k, desc) = entries[i]
    if !self.define_own(o.ix(), k, desc) {
      raise self.type_error("Cannot define property")
    }
  }
}

///|
fn Runtime::integrity(
  self : Runtime,
  id : UInt32,
  o : Value,
) -> Value raise Throw {
  let query = id >= 29U
  if !o.is_object() {
    return if query { Value::bool(id != 29U) } else { o }
  }
  if query {
    let extensible = self.is_extensible(o.ix())
    if id == 29U {
      return Value::bool(extensible)
    }
    if extensible {
      return val_false
    }
  } else {
    if !self.prevent_extensions(o.ix()) {
      raise self.type_error("Cannot prevent extensions")
    }
    if id == 26U {
      return o
    }
  }
  let freeze = id == 28U || id == 31U
  let keys = self.own_keys(o.ix())
  for i = 0; i < keys.length(); i = i + 1 {
    let key = keys[i]
    match self.get_own(o.ix(), key) {
      None => continue
      Some(d) => {
        let lock = freeze && !d.is_accessor()
        if query {
          if (d.flags & CONFIGURABLE) != 0U ||
            (lock && (d.flags & WRITABLE) != 0U) {
            return val_false
          }
        } else {
          let flags = HAS_CONFIGURABLE | (if lock { HAS_WRITABLE } else { 0U })
          let desc : Desc = {
            flags,
            value: val_undefined,
            get: val_undefined,
            set: val_undefined,
          }
          if !self.define_own(o.ix(), key, desc) {
            raise self.type_error("Cannot lock property")
          }
        }
      }
    }
  }
  if query { val_true } else { o }
}

///|
fn Runtime::function_builtin(
  self : Runtime,
  id : UInt32,
  a : Args,
  this : Value,
  x : Value,
  y : Value,
) -> Value raise Throw {
  if id >= 33U && id <= 36U && !self.is_callable(this) {
    raise self.type_error("Not callable")
  }
  match id {
    32U => self.dynamic_function(P_FUNCTION, a)
    33U => {
      let start = u32i(a.base) + (if a.argc > 0U { 1 } else { 0 })
      let end = u32i(a.base + a.argc)
      let args : Array[Value] = Array(capacity=end - start)
      for i = start; i < end; i = i + 1 {
        args.push(self.stack[i])
      }
      self.call_open(this, x, args)
    }
    34U => {
      if y.is_nullish() {
        return self.call_open(this, x, [])
      }
      if !y.is_object() {
        raise self.type_error("Invalid arguments list")
      }
      self.no_gc = self.no_gc + 1U
      let args = {
        errdefer {
          self.no_gc = self.no_gc - 1U
        }
        self.elements(y)
      }
      self.no_gc = self.no_gc - 1U
      self.call_open(this, x, args)
    }
    35U => {
      let p = self.proto_of(this.ix())
      let bound = self.new_object_with(p, CLASS_BOUND, 3U)
      let args = self.new_array([])
      for i = 1U; i < a.argc; i = i + 1U {
        self.array_push(args, self.arg(a, i))
      }
      self.set_hidden(bound, 0U, this)
      self.set_hidden(bound, 1U, x)
      self.set_hidden(bound, 2U, args)
      let len = if self.get_own(this.ix(), sym_length) is Some(_) {
        self.get(this, sym_length)
      } else {
        val_undefined
      }
      let n = if len.is_number() {
        @num.to_integer(len.as_num()) - self.array_len(args.ix()).to_double()
      } else {
        0.0
      }
      self.define_flags(
        bound,
        sym_length,
        Value::num(if n > 0.0 { n } else { 0.0 }),
        CONFIGURABLE,
      )
      let name = self.get(this, sym_name)
      let prefix = self.str("bound ")
      let full = if name.is_string() {
        self.concat(prefix, name)
      } else {
        prefix
      }
      self.define_flags(bound, sym_name, full, CONFIGURABLE)
      bound
    }
    36U => {
      if self.class_of(this) == CLASS_FUNCTION {
        let info = self.funcs[u32i(self.hidden(this, 0U).ix())]
        return self.class_source(info)
      }
      match self.default_class(this) {
        Some((u_ix, c_ix)) => {
          let u = self.units[u32i(u_ix)]
          let c = u.tree.classes[u32i(c_ix)]
          if u.precompiled is Some(_) {
            let cname = if c.name == NIL {
              ""
            } else {
              self.to_mbt_string(self.unit_name(u_ix, c.name))
            }
            return self.native_code_string(cname)
          }
          return self.str_wtf8(u.tree.source[u32i(c.from):u32i(c.to)])
        }
        None => ()
      }
      let name = if self.class_of(this) == CLASS_NATIVE {
        self.to_mbt_string(self.hidden(this, 1U))
      } else {
        ""
      }
      self.native_code_string(name)
    }
    37U => self.ordinary_instance(this, x)
    38U => raise self.type_error("Restricted function property")
    40U => {
      let value = Value::bool(self.truthy(x))
      if self.new_target.is_undefined() {
        return value
      }
      let proto = self.proto_from_new_target(P_BOOLEAN)
      let o = self.new_object_with(proto, CLASS_BOOLEAN, 1U)
      self.set_hidden(o, 0U, value)
      o
    }
    41U | 42U => {
      let v = if self.class_of(this) == CLASS_BOOLEAN {
        self.hidden(this, 0U)
      } else {
        this
      }
      if !v.is_bool() {
        raise self.type_error("Not a Boolean")
      }
      if id == 41U { v } else { self.to_string(v) }
    }
    43U => {
      if !this.is_object() {
        raise self.type_error("Invalid Error receiver")
      }
      let name = self.get(this, sym_name)
      let left = if name.is_undefined() {
        self.str("Error")
      } else {
        self.to_string(name)
      }
      let message = self.get(this, sym_message)
      let right = if message.is_undefined() {
        empty_string
      } else {
        self.to_string(message)
      }
      if self.str_len(left) == 0U {
        return right
      }
      if self.str_len(right) == 0U {
        return left
      }
      let sep = self.str(": ")
      let prefix = self.concat(left, sep)
      self.concat(prefix, right)
    }
    _ => {
      if !x.is_string() {
        return x
      }
      let s = self.to_wtf8(x)
      let env = self.realms[u32i(self.realm)].lexical
      self.evaluate_string(
        s,
        env,
        self.global(),
        @parse.Options::new(strip_types=self.strip_types),
        None,
      )
    }
  }
}
