// ECMAScript binary and unary operators (numbers, strings, BigInts, instanceof, in).
// Ported from .upstream/blood-browser/pkg/engine/js/operators.blood.

///|
fn Runtime::binary(
  self : Runtime,
  op : UInt32,
  a : Value,
  b : Value,
) -> Value raise Throw {
  if a.is_number() && b.is_number() && op < 20U {
    if a.is_int() && b.is_int() && op < 2U {
      let x = a.as_int().to_int64()
      let y = b.as_int().to_int64()
      let n = if op == 0U { x + y } else { x - y }
      if n.to_int().to_int64() == n {
        return Value::int(n.to_int())
      }
      return Value::double(n.to_double())
    }
    return numeric_op(op, a.as_num(), b.as_num())
  }
  self.binary_slow(op, a, b)
}

///|
fn numeric_op(op : UInt32, x : Double, y : Double) -> Value {
  match op {
    0U => Value::num(x + y)
    1U => Value::num(x - y)
    2U => Value::num(x * y)
    3U => Value::num(x / y)
    4U => Value::num(@num.fmod(x, y))
    5U => Value::num(@num.pow(x, y))
    6U =>
      Value::int(
        (@num.to_uint32(x) << (@num.to_uint32(y) & 31U).reinterpret_as_int()).reinterpret_as_int(),
      )
    7U =>
      Value::int(@num.to_int32(x) >> (@num.to_int32(y) & 31))
    8U =>
      Value::uint(
        (@num.to_uint32(x) >> (@num.to_uint32(y) & 31U).reinterpret_as_int()).to_uint64(),
      )
    9U => Value::int(@num.to_int32(x) & @num.to_int32(y))
    10U => Value::int(@num.to_int32(x) | @num.to_int32(y))
    11U => Value::int(@num.to_int32(x) ^ @num.to_int32(y))
    12U | 14U => Value::bool(x == y)
    13U | 15U => Value::bool(x != y)
    16U => Value::bool(x < y)
    17U => Value::bool(x <= y)
    18U => Value::bool(x > y)
    _ => Value::bool(x >= y)
  }
}

///|
fn Runtime::binary_slow(
  self : Runtime,
  op : UInt32,
  a : Value,
  b : Value,
) -> Value raise Throw {
  if op == 12U || op == 13U {
    return Value::bool(self.loose_eq(a, b) == (op == 12U))
  }
  if op == 14U || op == 15U {
    return Value::bool(self.strict_eq(a, b) == (op == 14U))
  }
  if op == 20U {
    if !b.is_object() {
      raise self.type_error("Right-hand side of in is not an object")
    }
    let k = self.to_key(a)
    return Value::bool(self.has(b, k))
  }
  if op == 21U {
    if !b.is_object() {
      raise self.type_error("Right-hand side of instanceof is not an object")
    }
    let f = self.get_method(b, sym_at_has_instance)
    if self.class_of(f) == CLASS_NATIVE && self.quick_number(f) == Q_HAS_INSTANCE {
      return self.ordinary_instance(b, a)
    }
    if !f.is_undefined() {
      let v = self.call(f, b, [a])
      return Value::bool(self.truthy(v))
    }
    if !self.is_callable(b) {
      raise self.type_error("Not callable")
    }
    return self.ordinary_instance(b, a)
  }
  if op > 0U && op < 12U {
    let left = self.to_numeric(a)
    let right = self.to_numeric(b)
    if left.is_bigint() || right.is_bigint() {
      return self.big_op(op, left, right)
    }
    return numeric_op(op, left.as_num(), right.as_num())
  }
  let hint = if op == 0U { Default } else { Number }
  let x = self.to_primitive(a, hint)
  let y = self.to_primitive(b, hint)
  if op == 0U && (x.is_string() || y.is_string()) {
    let l = self.to_string(x)
    let r = self.to_string(y)
    return self.concat(l, r)
  }
  if op >= 16U && x.is_string() && y.is_string() {
    return order_result(op, self.str_cmp(x, y))
  }
  if x.is_bigint() || y.is_bigint() {
    return self.big_op(op, x, y)
  }
  let lhs = self.to_number(x)
  let rhs = self.to_number(y)
  numeric_op(op, lhs, rhs)
}

///|
fn order_result(op : UInt32, cmp : Int) -> Value {
  Value::bool(
    match op {
      16U => cmp < 0
      17U => cmp <= 0
      18U => cmp > 0
      _ => cmp >= 0
    },
  )
}

///|
fn Runtime::ordinary_instance(
  self : Runtime,
  ctor : Value,
  x : Value,
) -> Value raise Throw {
  if !self.is_callable(ctor) || !x.is_object() {
    return val_false
  }
  if self.class_of(ctor) == CLASS_BOUND {
    let target = self.hidden(ctor, 0U)
    return self.binary_slow(21U, x, target)
  }
  let p = self.get(ctor, sym_prototype)
  if !p.is_object() {
    raise self.type_error("Non-object prototype in instanceof")
  }
  let mut at = x
  let mut hops = 0
  while at.is_object() {
    hops = hops + 1
    if hops > 4096 {
      raise self.range_error("Prototype chain limit exceeded")
    }
    if hops >= 8 && (hops & 7) == 0 {
      self.poll_work(8UL)
    }
    at = self.proto_of(at.ix())
    if at == p {
      return val_true
    }
  }
  val_false
}

///|
fn Runtime::unary(self : Runtime, op : UInt32, x : Value) -> Value raise Throw {
  match op {
    1U => Value::num(self.to_number(x))
    2U => Value::bool(!self.truthy(x))
    4U => self.type_of(x)
    5U => val_undefined
    6U => val_true
    _ => {
      let n = self.to_numeric(x)
      if n.is_bigint() {
        let v = self.runtime_big(n)
        return self.store_big(
          if op == 0U {
            v.neg()
          } else {
            v.neg() - @bigint.BigInt::from_int(1)
          },
        )
      }
      if op == 0U {
        Value::num(-n.as_num())
      } else {
        Value::int(@num.to_int32(n.as_num()).lnot())
      }
    }
  }
}

///|
fn Runtime::big_op(
  self : Runtime,
  op : UInt32,
  x : Value,
  y : Value,
) -> Value raise Throw {
  if !x.is_bigint() || !y.is_bigint() {
    if op < 16U {
      raise self.type_error("Cannot mix BigInt and other types")
    }
    let a = self.runtime_big(if x.is_bigint() { x } else { y })
    let b = if x.is_bigint() { y } else { x }
    let cmp = if b.is_string() {
      let t = self.to_utf8_bytes(b)
      match self.parse_big_text(t) {
        Some(n) => a.compare(n)
        None => return val_false
      }
    } else {
      match @num.big_cmp_f64(a, self.to_number(b)) {
        Some(c) => c
        None => return val_false
      }
    }
    return order_result(if x.is_bigint() { op } else { op ^ 2U }, cmp)
  }
  let la = self.heap[u32i(x.ix())].to_uint().to_uint64()
  let lb = self.heap[u32i(y.ix())].to_uint().to_uint64()
  let max_l = if la > lb { la } else { lb }
  if op == 2U || op == 3U || op == 4U {
    if max_l >= 4UL {
      self.poll_work(max_l + (la * lb) / 2UL)
    }
  } else if max_l >= 16UL {
    self.poll_work(max_l)
  }
  let a = self.runtime_big(x)
  let b = self.runtime_big(y)
  if op >= 16U {
    return order_result(op, a.compare(b))
  }
  if op == 6U || op == 7U {
    // Charge left shifts (and negative right shifts) proportionally to output limbs
    // so `1n << 16000000n` cannot allocate ~2 MB for 1 step.
    let is_left = (op == 6U && b.compare_int(0) > 0) ||
      (op == 7U && b.compare_int(0) < 0)
    if is_left && la > 0UL {
      let shift_bits = if lb == 1UL {
        let s = self.heap[u32i(y.ix()) + 1]
        if s > 16_777_216UL { 16_777_216UL } else { s }
      } else {
        16_777_216UL
      }
      let out_limbs = la + shift_bits / 64UL
      if out_limbs >= 16UL {
        self.poll_work(out_limbs)
      }
    }
  }
  if op == 5U {
    if b.compare_int(0) < 0 {
      raise self.range_error("Negative exponent")
    }
    // Bases 0, 1, and -1 execute in O(1) in `big_pow` — never overcharge them.
    let is_unit_base = la == 0UL ||
      (la == 1UL && (a.compare_int(1) == 0 || a.compare_int(-1) == 0))
    if !is_unit_base && b.compare_int(1) > 0 {
      let is_pow2_base = la == 1UL &&
        (a.compare_int(2) == 0 || a.compare_int(-2) == 0)
      let exp_est = if lb <= 1UL {
        let e = if lb == 1UL { self.heap[u32i(y.ix()) + 1] } else { 0UL }
        if e > 16_777_216UL { 16_777_216UL } else { e }
      } else {
        16_777_216UL
      }
      // Only charge heavy pow work when `big_pow` will actually execute (within big_max_bits);
      // out-of-range exponents fail immediately in O(1) with RangeError.
      let base_bits = a.abs().bit_length().to_uint64()
      let fits = lb <= 1UL &&
        base_bits > 1UL &&
        exp_est <= 16_777_216UL / (base_bits - 1UL)
      if fits {
        let out_limbs = if is_pow2_base {
          exp_est / 64UL + 1UL
        } else {
          let est_bits = base_bits * exp_est
          let capped = if est_bits > 16_777_216UL { 16_777_216UL } else { est_bits }
          capped / 64UL + 1UL
        }
        if out_limbs >= 4UL {
          let work = if is_pow2_base {
            // `big_pow` uses an O(N) bit-shift fast path for ±2.
            out_limbs
          } else {
            out_limbs + (out_limbs * out_limbs) / 4UL
          }
          self.poll_work(work)
        }
      }
    }
  }
  let r : @bigint.BigInt? = match op {
    0U => @num.big_add(a, b)
    1U => @num.big_sub(a, b)
    2U => @num.big_mul(a, b)
    3U => @num.big_div(a, b)
    4U => @num.big_rem(a, b)
    5U => @num.big_pow(a, b)
    6U => @num.big_shl(a, b)
    7U => @num.big_shr(a, b)
    9U => Some(a & b)
    10U => Some(a | b)
    11U => Some(a ^ b)
    _ => raise self.type_error("BigInt has no unsigned shift")
  }
  match r {
    Some(n) => self.store_big(n)
    None => raise self.range_error("Invalid BigInt operation")
  }
}
