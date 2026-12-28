// Number constructor, prototype methods, static helpers, and global numeric functions.
// Ported from .upstream/blood-browser/pkg/engine/js/num_native.blood.

///|
/// Install Number, global isNaN/isFinite/parseInt/parseFloat, BigInt, Symbol,
/// Math, Date, and JSON intrinsics into the current realm.
fn Runtime::install_jsnum(self : Runtime) -> Unit {
  let m = self.add_mod({ f: numeric_dispatch })
  let p = self.new_object_with(self.proto(P_OBJECT), CLASS_NUMBER, 1U)
  self.set_hidden(p, 0U, Value::int(0))
  self.set_intrinsic(P_NUMBER, p)
  let ctor = self.new_ctor(m, 0U, "Number", 1U, p)
  self.define_global("Number", ctor)
  self.install(p, m, [
    def_method("valueOf", 1U),
    def_method("toString", 2U, len=1U),
    def_method("toFixed", 3U, len=1U),
    def_method("toPrecision", 4U, len=1U),
    def_method("toExponential", 5U, len=1U),
    def_method("toLocaleString", 6U),
  ])
  self.install(ctor, m, [
    def_method("isNaN", 7U, len=1U),
    def_method("isFinite", 8U, len=1U),
    def_method("isInteger", 9U, len=1U),
    def_method("isSafeInteger", 10U, len=1U),
  ])
  self.install(self.global(), m, [
    def_method("isNaN", 11U, len=1U),
    def_method("isFinite", 12U, len=1U),
  ])
  for i = 0U; i < 2U; i = i + 1U {
    let name = if i == 0U { "parseInt" } else { "parseFloat" }
    let f = self.new_native(m, 13U + i, name, 2U - i)
    let k = self.key(name)
    self.define_flags(ctor, k, f, HIDDEN)
    self.define_global(name, f)
  }
  let names : ReadOnlyArray[String] = [
    "EPSILON", "MAX_SAFE_INTEGER", "MIN_SAFE_INTEGER", "MAX_VALUE", "MIN_VALUE",
    "NaN", "POSITIVE_INFINITY", "NEGATIVE_INFINITY",
  ]
  let vals : ReadOnlyArray[Double] = [
    2.220446049250313e-16, 9007199254740991.0, -9007199254740991.0, 1.7976931348623157e308,
    5.0e-324, @num.nan, @num.inf, @num.neg_inf,
  ]
  for i = 0; i < names.length(); i = i + 1 {
    let k = self.key(names[i])
    self.define_flags(ctor, k, Value::num(vals[i]), 0U)
  }
  self.install_big_symbol(m)
  self.install_math()
  self.install_date()
  self.install_json()
}

///|
fn numeric_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let v = try {
    rt.numeric_call(id, { base, argc })
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
fn Runtime::radix_arg(self : Runtime, v : Value) -> UInt32 raise Throw {
  if v.is_undefined() {
    return 10U
  }
  let n = self.to_integer(v)
  if n < 2.0 || n > 36.0 {
    raise self.range_error("Radix must be between 2 and 36")
  }
  n.to_uint()
}

///|
/// Preserve single-byte text. A non-Latin-1 unit either counts as space
/// or ends a numeric prefix and invalidates a whole-string conversion.
fn Runtime::numeric_bytes(self : Runtime, s : Value) -> Bytes {
  let c = self.chars(s)
  let len = u32i(c.len)
  if len >= 32 {
    self.debit_work((len / 8).to_uint64())
  }
  let off = u32i(c.off)
  if !c.wide {
    return Bytes::from_array(self.latin[off:off + len])
  }
  Bytes::makei(len, fn(i) {
    let u = self.wide[off + i].to_uint()
    if u <= 255U {
      u.to_byte()
    } else if @num.is_space(u) {
      b' '
    } else {
      b'\xFF'
    }
  })
}

///|
fn Runtime::numeric_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  if id >= 20U {
    return self.big_symbol_call(id, a)
  }
  let arg = self.arg(a, 0U)
  if id == 0U {
    let v = if a.argc == 0U { Value::int(0) } else { self.to_numeric(arg) }
    let n = if v.is_bigint() {
      Value::num(@num.big_to_f64(self.runtime_big(v)))
    } else {
      v
    }
    if self.new_target.is_undefined() {
      return n
    }
    let proto = self.proto_from_new_target(P_NUMBER)
    let o = self.new_object_with(proto, CLASS_NUMBER, 1U)
    self.set_hidden(o, 0U, n)
    return o
  }
  if id >= 13U {
    let s = self.to_string(arg)
    let radix = if id == 13U { self.to_int32(self.arg(a, 1U)) } else { 0 }
    let slen = self.str_len(s).to_uint64()
    if slen >= 32UL {
      self.poll_work(slen / 8UL)
    }
    let b = self.numeric_bytes(s)
    return Value::num(
      if id == 13U {
        @num.parse_int(b, radix)
      } else {
        @num.parse_float(b)
      },
    )
  }
  if id >= 7U {
    if id <= 10U && !arg.is_number() {
      return val_false
    }
    let x = self.to_number(arg)
    return Value::bool(
      match id {
        7U | 11U => x.is_nan()
        8U | 12U => x.is_finite()
        9U => x.is_finite() && x.trunc() == x
        _ => x.abs() <= 9007199254740991.0 && x.trunc() == x
      },
    )
  }
  let receiver = self.this_val(a)
  let v = if self.class_of(receiver) == CLASS_NUMBER {
    self.hidden(receiver, 0U)
  } else {
    receiver
  }
  if !v.is_number() {
    raise self.type_error("Number method requires a number")
  }
  if id == 1U {
    return v
  }
  let x = v.as_num()
  if id == 2U {
    let r = self.radix_arg(arg)
    if r == 10U {
      return self.number_to_string(v)
    }
    return self.str(@num.to_radix(x, r))
  }
  if id == 6U || (id == 4U && arg.is_undefined()) {
    return self.number_to_string(v)
  }
  let n = self.to_integer(arg)
  if id != 3U && !x.is_finite() {
    return self.number_to_string(v)
  }
  if n < 0.0 || n > 100.0 || (id == 4U && n == 0.0) {
    raise self.range_error("Invalid digit count")
  }
  let text = match id {
    3U => @num.to_fixed(x, n.to_uint64())
    4U => @num.to_precision(x, n.to_uint64())
    _ =>
      @num.to_exponential(
        x,
        if arg.is_undefined() { None } else { Some(n.to_uint64()) },
      )
  }
  self.str(text)
}
