// ECMAScript Type Conversion and Testing/Comparison Operations.
// Ported from .upstream/blood-browser/pkg/engine/js/convert.blood.

///|
#derive(Eq)
priv enum Hint {
  Default
  Number
  String
}

///|
fn Runtime::truthy(self : Runtime, v : Value) -> Bool {
  if v.is_int() {
    return v.as_int() != 0
  }
  if v.bits < SPECIAL_BITS {
    return v.as_num() != 0.0 && v.bits != val_nan.bits
  }
  if v.bits < OBJECT_BITS {
    return v.bits == val_true.bits
  }
  if v.is_object() {
    return self.kind_of(v.ix()) != CLASS_HOST_ALL
  }
  if v.is_string() || v.is_bigint() {
    return self.heap[u32i(v.ix())].to_uint() != 0U
  }
  true
}

///|
fn Runtime::to_primitive(
  self : Runtime,
  v : Value,
  hint : Hint,
) -> Value raise Throw {
  if !v.is_object() {
    return v
  }
  let f = self.get_method(v, sym_at_to_primitive)
  if !f.is_undefined() {
    let name = match hint {
      Default => sym_default
      Number => sym_number
      String => sym_string
    }
    let r = self.call(f, v, [{ bits: name.bits }])
    if r.is_object() {
      raise self.type_error("Cannot convert object to primitive value")
    }
    return r
  }
  self.ordinary_to_primitive(v, hint)
}

///|
fn Runtime::ordinary_to_primitive(
  self : Runtime,
  v : Value,
  hint : Hint,
) -> Value raise Throw {
  let (first, second) = if hint == String {
    (sym_to_string, sym_value_of)
  } else {
    (sym_value_of, sym_to_string)
  }
  let f = self.get(v, first)
  if self.is_callable(f) {
    let r = self.call(f, v, [])
    if !r.is_object() {
      return r
    }
  }
  let g = self.get(v, second)
  if self.is_callable(g) {
    let r = self.call(g, v, [])
    if !r.is_object() {
      return r
    }
  }
  raise self.type_error("Cannot convert object to primitive value")
}

///|
fn Runtime::to_number(self : Runtime, v : Value) -> Double raise Throw {
  if v.is_number() {
    return v.as_num()
  }
  self.to_number_slow(v)
}

///|
fn Runtime::to_number_slow(self : Runtime, v : Value) -> Double raise Throw {
  if v.is_undefined() {
    return @num.nan
  }
  if v.is_null() || v.bits == val_false.bits {
    return 0.0
  }
  if v.bits == val_true.bits {
    return 1.0
  }
  if v.is_string() {
    let slen = self.str_len(v).to_uint64()
    if slen >= 32UL {
      self.poll_work(slen / 8UL)
    }
    return self.string_to_number(v)
  }
  if v.is_symbol() {
    raise self.type_error("Cannot convert a Symbol value to a number")
  }
  if v.is_bigint() {
    raise self.type_error("Cannot convert a BigInt value to a number")
  }
  if !v.is_object() {
    raise self.type_error("Cannot convert internal value to a number")
  }
  let p = self.to_primitive(v, Number)
  if p.is_object() || p.is_empty() || p.is_cell() {
    return @num.nan
  }
  self.to_number(p)
}

///|
fn Runtime::string_to_number(self : Runtime, v : Value) -> Double {
  let c = self.chars(v)
  if c.len >= 32U {
    self.debit_work(c.len.to_uint64() / 8UL)
  }
  if !c.wide {
    let off = u32i(c.off)
    let len = u32i(c.len)
    let buf = FixedArray::make(len, b'\x00')
    for i = 0; i < len; i = i + 1 {
      buf[i] = self.latin[off + i]
    }
    return @num.from_text(Bytes::from_array(buf))
  }
  let mut from = 0U
  let mut to = c.len
  while from < to && @num.is_space(self.unit(c, from)) {
    from = from + 1U
  }
  while to > from && @num.is_space(self.unit(c, to - 1U)) {
    to = to - 1U
  }
  let b : Array[Byte] = Array(capacity=u32i(to - from))
  for i = from; i < to; i = i + 1U {
    let u = self.unit(c, i)
    if u > 127U {
      return @num.nan
    }
    b.push(u.to_byte())
  }
  @num.from_text(Bytes::from_array(b))
}

///|
fn Runtime::to_numeric(self : Runtime, v : Value) -> Value raise Throw {
  if v.is_number() {
    return v
  }
  let p = self.to_primitive(v, Number)
  if p.is_bigint() {
    return p
  }
  Value::num(self.to_number(p))
}

///|
fn Runtime::to_integer(self : Runtime, v : Value) -> Double raise Throw {
  if v.is_int() {
    return v.as_num()
  }
  @num.to_integer(self.to_number(v))
}

///|
fn Runtime::to_int32(self : Runtime, v : Value) -> Int raise Throw {
  if v.is_int() {
    return v.as_int()
  }
  @num.to_int32(self.to_number(v))
}

///|
fn Runtime::to_uint32(self : Runtime, v : Value) -> UInt32 raise Throw {
  if v.is_int() {
    return v.as_int().reinterpret_as_uint()
  }
  @num.to_uint32(self.to_number(v))
}

///|
fn Runtime::to_length(self : Runtime, v : Value) -> UInt64 raise Throw {
  if v.is_int() {
    let i = v.as_int()
    return if i < 0 { 0UL } else { i.to_uint64() }
  }
  @num.to_length(self.to_number(v))
}

///|
fn Runtime::to_index(self : Runtime, v : Value) -> UInt64 raise Throw {
  if v.is_undefined() {
    return 0UL
  }
  let n = self.to_integer(v)
  if n < 0.0 || n > 9007199254740991.0 {
    raise self.range_error("Invalid index")
  }
  n.to_uint64()
}

///|
fn Runtime::to_position(
  self : Runtime,
  v : Value,
  len : UInt64,
  missing : UInt64,
) -> UInt64 raise Throw {
  if v.is_undefined() {
    return missing
  }
  @num.relative_index(self.to_integer(v), len)
}

///|
fn Runtime::length_of(self : Runtime, o : Value) -> UInt64 raise Throw {
  if o.is_object() && self.kind_of(o.ix()) == CLASS_ARRAY {
    return self.array_len(o.ix()).to_uint64()
  }
  self.to_length(self.get(o, sym_length))
}

///|
fn Runtime::key_at(self : Runtime, i : UInt64) -> Key {
  if i < 0xFFFF_FFFFUL {
    return Key::index(i.to_uint())
  }
  let s = self.str_uint(i)
  self.key_of(s)
}

///|
fn Runtime::to_string(self : Runtime, v : Value) -> Value raise Throw {
  if v.is_string() {
    return v
  }
  self.to_string_slow(v)
}

///|
fn Runtime::to_string_slow(self : Runtime, v : Value) -> Value raise Throw {
  if v.is_number() {
    return self.number_to_string(v)
  }
  if v.is_undefined() {
    return { bits: sym_undefined.bits }
  }
  if v.is_null() {
    return { bits: sym_null.bits }
  }
  if v.is_bool() {
    return {
      bits: if v.bits == val_true.bits {
        sym_true.bits
      } else {
        sym_false.bits
      },
    }
  }
  if v.is_symbol() {
    raise self.type_error("Cannot convert a Symbol value to a string")
  }
  if v.is_bigint() {
    return self.bigint_to_string(v, 10U)
  }
  if !v.is_object() {
    raise self.type_error("Cannot convert internal value to a string")
  }
  let p = self.to_primitive(v, String)
  if p.is_object() || p.is_empty() || p.is_cell() {
    raise self.type_error("Cannot convert object to primitive value")
  }
  self.to_string(p)
}

///|
fn Runtime::number_to_string(self : Runtime, v : Value) -> Value {
  if v.is_int() {
    let i = v.as_int()
    if i >= 0 {
      return self.str_uint(i.to_uint64())
    }
    let b : Array[Byte] = Array::make(12, b'\x00')
    let mut at = 12
    let mut n = 0L - i.to_int64()
    while n > 0L {
      at = at - 1
      b[at] = (48L + n % 10L).to_byte()
      n = n / 10L
    }
    at = at - 1
    b[at] = b'-'
    return self.str_latin1(b[at:12])
  }
  let t = @num.to_text(v.as_num())
  self.str(t)
}

///|
fn Runtime::to_text(self : Runtime, v : Value) -> String raise Throw {
  if v.is_int() {
    return v.as_int().to_string()
  }
  let s = if v.is_string() { v } else { self.to_string(v) }
  self.to_mbt_string(s)
}

///|
fn Runtime::to_key(self : Runtime, v : Value) -> Key raise Throw {
  if v.is_int() && v.as_int() >= 0 {
    return { bits: v.bits }
  }
  if v.is_string() {
    return self.key_of(v)
  }
  self.to_key_slow(v)
}

///|
fn Runtime::to_key_slow(self : Runtime, v : Value) -> Key raise Throw {
  if v.is_symbol() {
    return { bits: v.bits }
  }
  if v.is_double() {
    let n = v.as_num()
    let i = n.to_uint()
    if i.to_double() == n && i != 0xFFFF_FFFFU {
      return Key::index(i)
    }
  }
  if v.is_object() {
    let p = self.to_primitive(v, String)
    if p.is_object() {
      raise self.type_error("Cannot convert object to primitive value")
    }
    return self.to_key(p)
  }
  let s = self.to_string(v)
  self.key_of(s)
}

///|
fn Runtime::to_object(self : Runtime, v : Value) -> Value raise Throw {
  if v.is_object() {
    return v
  }
  if v.is_nullish() {
    raise self.type_error("Cannot convert undefined or null to object")
  }
  let cls = if v.is_string() {
    CLASS_STRING
  } else if v.is_number() {
    CLASS_NUMBER
  } else if v.is_bool() {
    CLASS_BOOLEAN
  } else if v.is_symbol() {
    CLASS_SYMBOL
  } else if v.is_bigint() {
    CLASS_BIGINT
  } else {
    raise self.type_error("Cannot convert internal value to object")
  }
  let o = self.new_object_with(self.proto_of_primitive(v), cls, 1U)
  self.set_hidden(o, 0U, v)
  o
}

///|
fn Runtime::same_value(self : Runtime, a : Value, b : Value) -> Bool {
  if a.is_number() && b.is_number() {
    return Value::num(a.as_num()).bits == Value::num(b.as_num()).bits
  }
  self.strict_eq(a, b)
}

///|
fn Runtime::same_value_zero(self : Runtime, a : Value, b : Value) -> Bool {
  if a.is_number() && b.is_number() {
    return a.as_num() == b.as_num() ||
      (a.bits == val_nan.bits && b.bits == val_nan.bits)
  }
  self.strict_eq(a, b)
}

///|
fn Runtime::strict_eq(self : Runtime, a : Value, b : Value) -> Bool {
  if a.bits == b.bits {
    return a.bits != val_nan.bits
  }
  if a.is_number() && b.is_number() {
    return a.as_num() == b.as_num()
  }
  if a.is_string() && b.is_string() {
    return self.str_eq(a, b)
  }
  if a.is_bigint() && b.is_bigint() {
    return self.bigint_eq(a, b)
  }
  false
}

///|
fn Runtime::bigint_eq(self : Runtime, a : Value, b : Value) -> Bool {
  if self.bigint_negative(a) != self.bigint_negative(b) {
    return false
  }
  let da = self.bigint_digits(a)
  let db = self.bigint_digits(b)
  da == db
}

///|
fn Runtime::loose_eq(self : Runtime, a : Value, b : Value) -> Bool raise Throw {
  let mut x = a
  let mut y = b
  while true {
    if x.is_object() && y.is_object() {
      return x.bits == y.bits
    }
    if x.is_nullish() || y.is_nullish() {
      return (x.is_nullish() || self.class_of(x) == CLASS_HOST_ALL) &&
        (y.is_nullish() || self.class_of(y) == CLASS_HOST_ALL)
    }
    if x.tag() == y.tag() || (x.is_number() && y.is_number()) {
      return self.strict_eq(x, y)
    }
    if x.is_object() {
      x = self.to_primitive(x, Default)
    } else if y.is_object() {
      y = self.to_primitive(y, Default)
    } else if x.is_bool() {
      x = Value::int(if x.bits == val_true.bits { 1 } else { 0 })
    } else if y.is_bool() {
      y = Value::int(if y.bits == val_true.bits { 1 } else { 0 })
    } else if x.is_symbol() || y.is_symbol() {
      return false
    } else if x.is_bigint() || y.is_bigint() {
      return self.bigint_loose_eq(x, y)
    } else {
      return self.to_number(x) == self.to_number(y)
    }
  }
  false
}

///|
fn Runtime::type_of(self : Runtime, v : Value) -> Value {
  let k = if v.is_number() {
    sym_number
  } else if v.is_string() {
    sym_string
  } else if v.is_undefined() {
    sym_undefined
  } else if v.is_null() {
    sym_object
  } else if v.is_bool() {
    sym_boolean
  } else if v.is_symbol() {
    sym_symbol
  } else if v.is_bigint() {
    sym_bigint
  } else if self.class_of(v) == CLASS_HOST_ALL {
    sym_undefined
  } else if self.is_callable(v) {
    sym_function
  } else {
    sym_object
  }
  { bits: k.bits }
}

///|
fn Runtime::is_array(self : Runtime, v : Value) -> Bool raise Throw {
  let mut o = v
  while self.class_of(o) == CLASS_PROXY {
    if self.hidden(o, 0U).is_null() {
      raise self.type_error(
        "Cannot perform 'IsArray' on a proxy that has been revoked",
      )
    }
    o = self.hidden(o, 0U)
  }
  self.class_of(o) == CLASS_ARRAY
}

///|
fn Runtime::runtime_big(self : Runtime, v : Value) -> @bigint.BigInt {
  @num.big_from_limbs(self.bigint_negative(v), self.bigint_digits(v))
}

///|
fn Runtime::store_big(self : Runtime, n : @bigint.BigInt) -> Value {
  let (neg, limbs) = @num.big_to_limbs(n)
  self.new_bigint(neg, limbs)
}

///|
fn min_digits_per_limb(radix : UInt32) -> UInt64 {
  let r = radix.to_uint64()
  let mut p = 1UL
  let mut d = 0UL
  let limit = 0xFFFF_FFFF_FFFF_FFFFUL / r
  while p <= limit {
    p = p * r
    d = d + 1UL
  }
  d
}

///|
fn Runtime::bigint_to_string(
  self : Runtime,
  v : Value,
  radix : UInt32,
) -> Value raise Throw {
  let n_limbs = self.heap[u32i(v.ix())].to_uint().to_uint64()
  if n_limbs > 1UL {
    let min_digits = (n_limbs - 1UL) * min_digits_per_limb(radix)
    self.check_string_len(min_digits, false)
  }
  let is_pow2 = (radix & (radix - 1U)) == 0U
  if n_limbs >= 4UL {
    let work = if is_pow2 {
      n_limbs
    } else {
      n_limbs + (n_limbs * n_limbs) / 2UL
    }
    self.poll_work(work)
  }
  let n = self.runtime_big(v)
  let text = @num.big_to_text(n, radix)
  self.check_string_len(text.length().to_uint64(), false)
  self.str(text)
}

///|
fn Runtime::bigint_loose_eq(
  self : Runtime,
  x : Value,
  y : Value,
) -> Bool raise Throw {
  let a = self.runtime_big(if x.is_bigint() { x } else { y })
  let b = if x.is_bigint() { y } else { x }
  if b.is_number() {
    return @num.big_eq_f64(a, b.as_num())
  }
  if !b.is_string() {
    return false
  }
  let s = self.to_utf8_bytes(b)
  match self.parse_big_text(s) {
    Some(n) => a.compare(n) == 0
    None => false
  }
}
