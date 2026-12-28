// BigInt and Symbol constructors, prototypes, static methods, and global symbol registry.
// Ported from .upstream/blood-browser/pkg/engine/js/bigint_native.blood.
// Note: Runtime::runtime_big and Runtime::store_big live in convert.mbt.

///|
fn Runtime::install_big_symbol(self : Runtime, m : UInt32) -> Unit {
  let p = self.proto(P_BIGINT)
  let f = self.new_ctor(m, 20U, "BigInt", 1U, p)
  self.define_global("BigInt", f)
  self.set_tag(p, "BigInt")
  self.install(f, m, [
    def_method("asIntN", 21U, len=2U),
    def_method("asUintN", 22U, len=2U),
  ])
  self.install(p, m, [
    def_method("valueOf", 23U),
    def_method("toString", 24U),
    def_method("toLocaleString", 25U),
  ])
  let sp = self.proto(P_SYMBOL)
  let sf = self.new_ctor(m, 30U, "Symbol", 0U, sp)
  self.set_tag(sp, "Symbol")
  self.define_global("Symbol", sf)
  self.install(sf, m, [
    def_method("for", 31U, len=1U),
    def_method("keyFor", 32U, len=1U),
  ])
  self.install(sp, m, [
    def_method("valueOf", 33U),
    def_method("toString", 34U),
    def_getter("description", 35U),
    def_method("@@toPrimitive", 36U, len=1U, flags=CONFIGURABLE),
  ])
  for i = 0; i < sym_symbols.length(); i = i + 1 {
    let key = self.key(sym_symbols[i])
    self.define_flags(
      sf,
      key,
      Value::symbol(SYM_FIRST_SYMBOL + i2u32(i) * 2U),
      0U,
    )
  }
}

///|
fn Runtime::to_big(
  self : Runtime,
  v : Value,
  allow_number : Bool,
) -> Value raise Throw {
  let x = self.to_primitive(v, Number)
  if x.is_bigint() {
    return x
  }
  if x.is_bool() {
    return if x == val_true {
      self.new_bigint(false, [1UL])
    } else {
      self.new_bigint(false, [])
    }
  }
  if x.is_string() {
    let b = self.numeric_bytes(x)
    match self.parse_big_text(b.to_array()) {
      Some(n) => return self.store_big(n)
      None => raise self.syntax_error("Invalid BigInt")
    }
  }
  if x.is_number() && allow_number {
    match @num.big_from_f64(x.as_num()) {
      Some(n) => return self.store_big(n)
      None => raise self.range_error("BigInt requires an integer")
    }
  }
  raise self.type_error("Cannot convert to BigInt")
}

///|
fn Runtime::describe_symbol(self : Runtime, v : Value) -> Value raise Throw {
  let d = self.val(v.ix() + 1U)
  let left = self.str("Symbol(")
  let right = self.str(")")
  let s = if d.is_undefined() { left } else { self.concat(left, d) }
  self.concat(s, right)
}

///|
fn Runtime::big_symbol_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let arg = self.arg(a, 0U)
  let receiver = self.this_val(a)
  // Both have [[Construct]] (e.g. as Reflect.construct's newTarget)
  // but their own constructor algorithms reject a defined newTarget.
  if (id == 20U || id == 30U) && !self.new_target.is_undefined() {
    raise self.type_error("Cannot construct this primitive")
  }
  if id == 20U {
    return self.to_big(arg, true)
  }
  if id == 21U || id == 22U {
    let bits = self.to_index(arg)
    let v = self.to_big(self.arg(a, 1U), false)
    let limbs = self.heap[u32i(v.ix())].to_uint().to_uint64()
    let eff_bits = if bits > 16_777_216UL { 16_777_216UL } else { bits }
    let bit_limbs = eff_bits / 64UL
    let work = if limbs > bit_limbs { limbs } else { bit_limbs }
    if work >= 16UL {
      self.poll_work(work)
    }
    let n = self.runtime_big(v)
    let result = if id == 21U {
      @num.big_as_int_n(bits, n)
    } else {
      @num.big_as_uint_n(bits, n)
    }
    match result {
      Some(x) => return self.store_big(x)
      None => raise self.range_error("BigInt too large")
    }
  }
  if id < 30U {
    let v = if self.class_of(receiver) == CLASS_BIGINT {
      self.hidden(receiver, 0U)
    } else {
      receiver
    }
    if !v.is_bigint() {
      raise self.type_error("BigInt method requires a BigInt")
    }
    if id == 23U {
      return v
    }
    let r = if id == 24U { self.radix_arg(arg) } else { 10U }
    return self.bigint_to_string(v, r)
  }
  if id == 30U {
    let s = if arg.is_undefined() {
      val_undefined
    } else {
      self.to_string(arg)
    }
    return self.new_symbol(s)
  }
  if id == 31U {
    let name = self.to_string(arg)
    return self.registered_symbol(name)
  }
  if id == 32U {
    if !arg.is_symbol() {
      raise self.type_error("Not a Symbol")
    }
    return if self.symbol_set.contains(arg.bits) {
      self.val(arg.ix() + 1U)
    } else {
      val_undefined
    }
  }
  let v = if self.class_of(receiver) == CLASS_SYMBOL {
    self.hidden(receiver, 0U)
  } else {
    receiver
  }
  if !v.is_symbol() {
    raise self.type_error("Symbol method requires a Symbol")
  }
  if id == 34U {
    return self.describe_symbol(v)
  }
  if id == 35U {
    return self.val(v.ix() + 1U)
  }
  v
}

///|
/// Internal Symbol.for. A same-agent frame bridge enters the target
/// registry without invoking an author replacement of Symbol.for.
fn Runtime::registered_symbol(self : Runtime, name : Value) -> Value {
  let h = self.str_hash(name)
  match self.symbol_buckets.get(h) {
    Some(bucket) => {
      for i = 0; i < bucket.length(); i = i + 1 {
        let v = bucket[i]
        let d = self.val(v.ix() + 1U)
        if self.str_eq(name, d) {
          return v
        }
      }
      if bucket.length() > 4 {
        self.debit_work(bucket.length().to_uint64())
      }
      let v = self.new_symbol(name)
      bucket.push(v)
      self.symbol_registry.push(v)
      self.symbol_set.insert(v.bits)
      v
    }
    None => {
      let v = self.new_symbol(name)
      self.symbol_buckets.set(h, [v])
      self.symbol_registry.push(v)
      self.symbol_set.insert(v.bits)
      v
    }
  }
}
