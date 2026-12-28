// Math intrinsic object: constants, ES2026 functions, deterministic xorshift64* PRNG,
// and Math.sumPrecise.
// Ported from .upstream/blood-browser/pkg/engine/js/math.blood.

///|
fn Runtime::install_math(self : Runtime) -> Unit {
  let m = self.add_mod({ f: math_dispatch })
  let obj = self.new_object()
  self.set_tag(obj, "Math")
  self.define_global("Math", obj)
  let names : ReadOnlyArray[String] = [
    "E", "LN10", "LN2", "LOG10E", "LOG2E", "PI", "SQRT1_2", "SQRT2",
  ]
  let vals : ReadOnlyArray[Double] = [
    2.718281828459045, 2.302585092994046, 0.6931471805599453, 0.4342944819032518,
    1.4426950408889634, 3.141592653589793, 0.7071067811865476, 1.4142135623730951,
  ]
  for i = 0; i < names.length(); i = i + 1 {
    let k = self.key(names[i])
    self.define_flags(obj, k, Value::num(vals[i]), 0U)
  }
  self.install(obj, m, [
    def_method("abs", 0U, len=1U),
    def_method("acos", 1U, len=1U),
    def_method("acosh", 2U, len=1U),
    def_method("asin", 3U, len=1U),
    def_method("asinh", 4U, len=1U),
    def_method("atan", 5U, len=1U),
    def_method("atanh", 6U, len=1U),
    def_method("cbrt", 7U, len=1U),
    def_method("ceil", 8U, len=1U),
    def_method("clz32", 9U, len=1U),
    def_method("cos", 10U, len=1U),
    def_method("cosh", 11U, len=1U),
    def_method("exp", 12U, len=1U),
    def_method("expm1", 13U, len=1U),
    def_method("f16round", 14U, len=1U),
    def_method("floor", 15U, len=1U),
    def_method("fround", 16U, len=1U),
    def_method("log", 17U, len=1U),
    def_method("log1p", 18U, len=1U),
    def_method("log2", 19U, len=1U),
    def_method("log10", 20U, len=1U),
    def_method("round", 21U, len=1U),
    def_method("sign", 22U, len=1U),
    def_method("sin", 23U, len=1U),
    def_method("sinh", 24U, len=1U),
    def_method("sqrt", 25U, len=1U),
    def_method("tan", 26U, len=1U),
    def_method("tanh", 27U, len=1U),
    def_method("trunc", 28U, len=1U),
    def_method("atan2", 29U, len=2U),
    def_method("imul", 30U, len=2U),
    def_method("pow", 31U, len=2U),
    def_method("hypot", 32U, len=2U),
    def_method("max", 33U, len=2U),
    def_method("min", 34U, len=2U),
    def_method("random", 35U, len=0U),
    def_method("sumPrecise", 36U, len=1U),
  ])
}

///|
fn math_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let n = try {
    rt.math_call(id, { base, argc })
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = Value::num(n)
  true
}

///|
fn Runtime::math_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Double raise Throw {
  if id == 36U {
    return self.precise_sum(self.arg(a, 0U))
  }
  if id == 35U {
    // Deterministic capability-clean xorshift64* PRNG (portable across wasm-gc & native).
    let mut x = self.random
    if x == 0UL {
      x = 0x9E37_79B9_7F4A_7C15UL
    }
    x = x ^ (x >> 12)
    x = x ^ (x << 25)
    x = x ^ (x >> 27)
    self.random = x
    let out = x * 0x2545_F491_4F6C_DD1DUL
    return (out >> 11).to_double() / 9007199254740992.0
  }
  if id == 32U {
    if a.argc >= 64U {
      self.poll_work(a.argc.to_uint64() / 8UL)
    }
    let values : Array[Double] = Array(capacity=u32i(a.argc))
    for i = 0U; i < a.argc; i = i + 1U {
      if i > 0U && (i & 1023U) == 0U {
        self.poll()
      }
      values.push(self.to_number(self.arg(a, i)))
    }
    return @num.hypot(values)
  }
  if id == 33U || id == 34U {
    if a.argc >= 64U {
      self.poll_work(a.argc.to_uint64() / 8UL)
    }
    let is_max = id == 33U
    let mut v = if is_max { @num.neg_inf } else { @num.inf }
    for i = 0U; i < a.argc; i = i + 1U {
      if i > 0U && (i & 1023U) == 0U {
        self.poll()
      }
      let n = self.to_number(self.arg(a, i))
      if n.is_nan() ||
        (if is_max { n > v } else { n < v }) ||
        (n == 0.0 && v == 0.0 && (n.reinterpret_as_uint64() == 0UL) == is_max) {
        v = n
      }
    }
    return v
  }
  let x = self.to_number(self.arg(a, 0U))
  match id {
    0U => x.abs()
    1U => @num.acos(x)
    2U => @num.acosh(x)
    3U => @num.asin(x)
    4U => @num.asinh(x)
    5U => @num.atan(x)
    6U => @num.atanh(x)
    7U => @num.cbrt(x)
    8U => x.ceil()
    9U => @num.to_uint32(x).clz().to_double()
    10U => @num.cos(x)
    11U => @num.cosh(x)
    12U => @num.exp(x)
    13U => @num.expm1(x)
    14U => @num.f16round(x)
    15U => x.floor()
    16U => @num.fround(x)
    17U => @num.log(x)
    18U => @num.log1p(x)
    19U => @num.log2(x)
    20U => @num.log10(x)
    21U => @num.round(x)
    22U => @num.sign(x)
    23U => @num.sin(x)
    24U => @num.sinh(x)
    25U => x.sqrt()
    26U => @num.tan(x)
    27U => @num.tanh(x)
    28U => x.trunc()
    29U => @num.atan2(x, self.to_number(self.arg(a, 1U)))
    30U =>
      (@num.to_uint32(x) * self.to_uint32(self.arg(a, 1U)))
      .reinterpret_as_int()
      .to_double()
    _ => @num.pow(x, self.to_number(self.arg(a, 1U)))
  }
}

///|
fn Runtime::precise_sum(self : Runtime, items : Value) -> Double raise Throw {
  let sum = @num.ExactSum::new()
  let it = self.iterate(items)
  let mut count = 0U
  while true {
    match self.step(it) {
      None => break
      Some(v) => {
        if !v.is_number() {
          self.close_after_throw(it)
          raise self.type_error("Expected a number")
        }
        sum.add(v.as_num())
        count = count + 1U
        if (count & 1023U) == 0U {
          self.poll()
        }
      }
    }
  }
  sum.value()
}
