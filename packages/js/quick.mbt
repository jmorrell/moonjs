// Small built-in functions of numbers, strings and arrays that a call can answer
// on the spot, without a frame for a native. An answer of val_empty means that
// something isn't as usual, and the function itself runs.
// Note: Q_HAS_INSTANCE, Q_TYPED_LENGTH, and Runtime::quick_number are already
// defined in fast.mbt.
// Ported from .upstream/blood-browser/pkg/engine/js/quick.blood.

///|
const Q_CHAR_CODE_AT : Byte = b'\x01'

///|
const Q_CHAR_AT : Byte = b'\x02'

///|
const Q_IMUL : Byte = b'\x03'

///|
const Q_SQRT : Byte = b'\x04'

///|
const Q_FLOOR : Byte = b'\x05'

///|
const Q_CEIL : Byte = b'\x06'

///|
const Q_ABS : Byte = b'\x07'

///|
const Q_MIN : Byte = b'\x08'

///|
const Q_MAX : Byte = b'\x09'

///|
const Q_PUSH : Byte = b'\x0A'

///|
const Q_IS_ARRAY : Byte = b'\x0B'

///|
const Q_HAS_OWN : Byte = b'\x0C'

///|
const Q_FROM_CHAR_CODE : Byte = b'\x0D'

///|
/// `Function.prototype.call`: its window is the target's, one place further.
const Q_CALL : Byte = b'\x0E'

///|
/// `rt.quick` has a place for the first 64 functions of the first 32 modules.
const QUICK_SIZE : Int = 2048

///|
/// Note which natives these are, once the first realm has them. Realms share
/// the numbers.
fn Runtime::find_quick(self : Runtime) -> Unit {
  self.quick = Array::make(QUICK_SIZE, b'\x00')
  let math = try {
    self.get(self.global(), self.key("Math"))
  } catch {
    _ => val_undefined
  }
  let text = self.proto(P_STRING)
  let ctor = try {
    self.get(text, sym_constructor)
  } catch {
    _ => val_undefined
  }
  let list : ReadOnlyArray[(Value, String, Byte)] = [
    (text, "charCodeAt", Q_CHAR_CODE_AT),
    (text, "charAt", Q_CHAR_AT),
    (math, "imul", Q_IMUL),
    (math, "sqrt", Q_SQRT),
    (math, "floor", Q_FLOOR),
    (math, "ceil", Q_CEIL),
    (math, "abs", Q_ABS),
    (math, "min", Q_MIN),
    (math, "max", Q_MAX),
    (self.proto(P_ARRAY), "push", Q_PUSH),
    (self.proto(F_ARRAY), "isArray", Q_IS_ARRAY),
    (self.proto(P_OBJECT), "hasOwnProperty", Q_HAS_OWN),
    (ctor, "fromCharCode", Q_FROM_CHAR_CODE),
  ]
  for i = 0; i < list.length(); i = i + 1 {
    let (holder, name, q) = list[i]
    let f = try {
      self.get(holder, self.key(name))
    } catch {
      _ => val_undefined
    }
    self.note_quick(f, q)
  }
  self.note_quick(self.proto(F_FUNCTION_CALL), Q_CALL)
  let test_instance = try {
    self.get(self.proto(P_FUNCTION), sym_at_has_instance)
  } catch {
    _ => val_undefined
  }
  self.note_quick(test_instance, Q_HAS_INSTANCE)
  let bytes = try {
    self.get(self.global(), self.key("Uint8Array"))
  } catch {
    _ => val_undefined
  }
  let typed = if bytes.is_object() {
    try {
      let p = self.proto_of(bytes.ix())
      if p.is_object() {
        self.get(p, sym_prototype)
      } else {
        val_null
      }
    } catch {
      _ => val_null
    }
  } else {
    val_null
  }
  if typed.is_object() {
    let own = try {
      self.get_own(typed.ix(), sym_length)
    } catch {
      _ => None
    }
    match own {
      Some(d) => self.note_quick(d.get, Q_TYPED_LENGTH)
      None => ()
    }
  }
}

///|
fn Runtime::note_quick(self : Runtime, f : Value, q : Byte) -> Unit {
  if self.class_of(f) != CLASS_NATIVE {
    return
  }
  let raw = self.heap[u32i(f.ix() + 2U)]
  let m = (raw & 4095UL).to_int()
  let id = ((raw >> 12) & 65535UL).to_int()
  if m < 32 && id < 64 && self.quick.length() > ((m << 6) | id) {
    self.quick[(m << 6) | id] = q
  }
}

///|
/// Function `q` with its window at `at`: itself, `this` and `argc` arguments.
/// No script can run in here, and nothing is collected.
fn Runtime::quick_native(
  self : Runtime,
  q : Byte,
  at : UInt32,
  argc : UInt32,
) -> Value {
  if q == Q_CALL {
    if argc == 0U {
      return val_empty
    }
    let f = self.stack[u32i(at + 1U)]
    if self.class_of(f) != CLASS_NATIVE {
      return val_empty
    }
    let inner = self.quick_number(f)
    return if inner == b'\x00' || inner == Q_CALL {
      val_empty
    } else {
      self.quick_native(inner, at + 1U, argc - 1U)
    }
  }
  let this = self.stack[u32i(at + 1U)]
  let x = if argc > 0U { self.stack[u32i(at + 2U)] } else { val_undefined }
  match q {
    Q_CHAR_CODE_AT | Q_CHAR_AT => {
      if !this.is_string() || !(x.is_int() || argc == 0U) {
        return val_empty
      }
      let i = if argc == 0U { 0U } else { x.as_int().reinterpret_as_uint() }
      if i >= self.str_len(this) {
        return if q == Q_CHAR_AT { empty_string } else { val_nan }
      }
      let c = self.chars(this)
      let u = self.unit(c, i)
      if q == Q_CHAR_AT {
        self.str_unit(u)
      } else {
        Value::int(u.reinterpret_as_int())
      }
    }
    Q_IMUL => {
      let y = if argc > 1U { self.stack[u32i(at + 3U)] } else { val_undefined }
      if !x.is_number() || !y.is_number() {
        return val_empty
      }
      let l = if x.is_int() { x.as_int() } else { @num.to_int32(x.as_num()) }
      let r = if y.is_int() { y.as_int() } else { @num.to_int32(y.as_num()) }
      Value::int(
        (l.reinterpret_as_uint() * r.reinterpret_as_uint()).reinterpret_as_int(),
      )
    }
    Q_FLOOR | Q_CEIL =>
      if x.is_int() {
        x
      } else if x.is_number() {
        Value::num(
          if q == Q_FLOOR { x.as_num().floor() } else { x.as_num().ceil() },
        )
      } else {
        val_empty
      }
    Q_SQRT => if x.is_number() { Value::num(x.as_num().sqrt()) } else { val_empty }
    Q_ABS => if x.is_number() { Value::num(x.as_num().abs()) } else { val_empty }
    Q_MIN | Q_MAX => {
      if argc != 2U {
        return val_empty
      }
      let y = self.stack[u32i(at + 3U)]
      if !x.is_number() || !y.is_number() {
        return val_empty
      }
      let l = x.as_num()
      let r = y.as_num()
      // NaN and zeros of either sign are left to the full rules.
      if l < r {
        if q == Q_MIN { x } else { y }
      } else if r < l {
        if q == Q_MIN { y } else { x }
      } else if x.is_int() && y.is_int() {
        x
      } else {
        val_empty
      }
    }
    Q_PUSH => {
      if argc != 1U || self.class_of(this) != CLASS_ARRAY {
        return val_empty
      }
      let n = self.array_len(this.ix())
      if n >= 0x7FFF_FFFFU ||
        !self.set_index_fast(this, Value::int(n.reinterpret_as_int()), x) {
        return val_empty
      }
      Value::int(n.reinterpret_as_int() + 1)
    }
    Q_IS_ARRAY => {
      let cls = self.class_of(x)
      if cls == CLASS_PROXY { val_empty } else { Value::bool(cls == CLASS_ARRAY) }
    }
    Q_HAS_OWN => {
      if !this.is_object() ||
        !x.is_string() ||
        (self.heap[u32i(x.ix())] & HF_ATOM) == 0UL {
        return val_empty
      }
      let cls = self.kind_of(this.ix())
      if cls != CLASS_OBJECT && cls != CLASS_FUNCTION {
        return val_empty
      }
      let k : Key = { bits: x.bits }
      if (self.heap[u32i(this.ix())] & HF_LAZY) != 0UL && is_lazy_key(k) {
        return val_empty
      }
      Value::bool(self.find_prop(self.shape_of(this.ix()), k) != NIL)
    }
    Q_FROM_CHAR_CODE =>
      if argc == 1U && x.is_int() {
        self.str_unit(x.as_int().reinterpret_as_uint() & 0xFFFFU)
      } else {
        val_empty
      }
    _ => val_empty
  }
}
