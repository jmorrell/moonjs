// JavaScript values in 64 bits (NaN-boxed).
// Ported from .upstream/blood-browser/pkg/engine/js/value.blood.

///|
/// A double, or a tag in the top 16 bits with a 32-bit payload. Doubles are
/// stored as themselves: every NaN is first canonicalized to
/// 0x7FF8_0000_0000_0000, leaving 0xFFF9..=0xFFFF free for tags.
#derive(Eq, Debug)
pub(all) struct Value {
  bits : UInt64
}

///|
pub const TAG_INT : UInt64 = 0xFFF9UL

///|
pub const TAG_SPECIAL : UInt64 = 0xFFFAUL

///|
pub const TAG_OBJECT : UInt64 = 0xFFFBUL

///|
pub const TAG_STRING : UInt64 = 0xFFFCUL

///|
pub const TAG_SYMBOL : UInt64 = 0xFFFDUL

///|
pub const TAG_BIGINT : UInt64 = 0xFFFEUL

///|
/// Names a heap cell that scripts cannot directly see (scope, accessor, list).
pub const TAG_CELL : UInt64 = 0xFFFFUL

///|
const INT_BITS : UInt64 = 0xFFF9_0000_0000_0000UL

///|
const SPECIAL_BITS : UInt64 = 0xFFFA_0000_0000_0000UL

///|
const OBJECT_BITS : UInt64 = 0xFFFB_0000_0000_0000UL

///|
const STRING_BITS : UInt64 = 0xFFFC_0000_0000_0000UL

///|
const SYMBOL_BITS : UInt64 = 0xFFFD_0000_0000_0000UL

///|
const BIGINT_BITS : UInt64 = 0xFFFE_0000_0000_0000UL

///|
const CELL_BITS : UInt64 = 0xFFFF_0000_0000_0000UL

///|
pub const NIL : UInt32 = 0xFFFF_FFFFU

///|
pub let val_undefined : Value = { bits: 0xFFFA_0000_0000_0000UL }

///|
pub let val_null : Value = { bits: 0xFFFA_0000_0000_0001UL }

///|
pub let val_false : Value = { bits: 0xFFFA_0000_0000_0002UL }

///|
pub let val_true : Value = { bits: 0xFFFA_0000_0000_0003UL }

///|
/// A hole in an array, or an uninitialized `let`. Never visible to scripts.
pub let val_empty : Value = { bits: 0xFFFA_0000_0000_0004UL }

///|
pub let val_nan : Value = { bits: 0x7FF8_0000_0000_0000UL }

///|
/// A thrown JavaScript value on its way to a handler.
pub suberror Throw {
  Throw(Value)
}

///|
/// Arguments of a native call: registers `base..base + argc` of the runtime stack.
#derive(Eq, Debug)
pub(all) struct Args {
  base : UInt32
  argc : UInt32
}

///|
pub fn Value::int(i : Int) -> Value {
  { bits: INT_BITS | i.reinterpret_as_uint().to_uint64() }
}

///|
/// A number, stored as an int32 when exact (so -0 stays a double) with canonical NaN.
pub fn Value::num(f : Double) -> Value {
  let i = f.to_int()
  if i.to_double().reinterpret_as_uint64() == f.reinterpret_as_uint64() {
    return Value::int(i)
  }
  if f != f {
    return val_nan
  }
  { bits: f.reinterpret_as_uint64() }
}

///|
pub fn Value::double(f : Double) -> Value {
  if f != f {
    val_nan
  } else {
    { bits: f.reinterpret_as_uint64() }
  }
}

///|
pub fn Value::uint(n : UInt64) -> Value {
  if n <= 0x7FFF_FFFFUL {
    { bits: INT_BITS | n }
  } else {
    { bits: n.to_double().reinterpret_as_uint64() }
  }
}

///|
pub fn Value::bool(b : Bool) -> Value {
  if b {
    val_true
  } else {
    val_false
  }
}

///|
pub fn Value::object(ix : UInt32) -> Value {
  { bits: OBJECT_BITS | ix.to_uint64() }
}

///|
pub fn Value::string(ix : UInt32) -> Value {
  { bits: STRING_BITS | ix.to_uint64() }
}

///|
pub fn Value::symbol(ix : UInt32) -> Value {
  { bits: SYMBOL_BITS | ix.to_uint64() }
}

///|
pub fn Value::bigint(ix : UInt32) -> Value {
  { bits: BIGINT_BITS | ix.to_uint64() }
}

///|
pub fn Value::cell(ix : UInt32) -> Value {
  { bits: CELL_BITS | ix.to_uint64() }
}

///|
/// 48 bits of raw payload for hidden slots. Ignored by GC.
pub fn Value::raw(x : UInt64) -> Value {
  { bits: x & 0xFFFF_FFFF_FFFFUL }
}

///|
pub fn Value::tag(self : Value) -> UInt64 {
  self.bits >> 48
}

///|
pub fn Value::is_int(self : Value) -> Bool {
  (self.bits >> 48) == TAG_INT
}

///|
pub fn Value::is_double(self : Value) -> Bool {
  self.bits < INT_BITS
}

///|
pub fn Value::is_number(self : Value) -> Bool {
  self.bits < SPECIAL_BITS
}

///|
pub fn Value::is_object(self : Value) -> Bool {
  (self.bits >> 48) == TAG_OBJECT
}

///|
pub fn Value::is_string(self : Value) -> Bool {
  (self.bits >> 48) == TAG_STRING
}

///|
pub fn Value::is_symbol(self : Value) -> Bool {
  (self.bits >> 48) == TAG_SYMBOL
}

///|
pub fn Value::is_bigint(self : Value) -> Bool {
  (self.bits >> 48) == TAG_BIGINT
}

///|
pub fn Value::is_cell(self : Value) -> Bool {
  (self.bits >> 48) == TAG_CELL
}

///|
pub fn Value::is_undefined(self : Value) -> Bool {
  self.bits == val_undefined.bits
}

///|
pub fn Value::is_null(self : Value) -> Bool {
  self.bits == val_null.bits
}

///|
pub fn Value::is_nullish(self : Value) -> Bool {
  (self.bits | 1UL) == val_null.bits
}

///|
pub fn Value::is_bool(self : Value) -> Bool {
  (self.bits | 1UL) == val_true.bits
}

///|
pub fn Value::is_empty(self : Value) -> Bool {
  self.bits == val_empty.bits
}

///|
pub fn Value::as_int(self : Value) -> Int {
  self.bits.to_int()
}

///|
pub fn Value::as_num(self : Value) -> Double {
  if self.is_int() {
    self.bits.to_int().to_double()
  } else {
    self.bits.reinterpret_as_double()
  }
}

///|
pub fn Value::ix(self : Value) -> UInt32 {
  self.bits.to_uint()
}

///|
/// A property key: an array index below 2^32 - 1, an interned string, or a symbol.
/// Equal keys have equal bits.
#derive(Eq, Debug)
pub(all) struct Key {
  bits : UInt64
}

///|
pub fn Key::index(i : UInt32) -> Key {
  { bits: INT_BITS | i.to_uint64() }
}

///|
pub fn Key::is_index(self : Key) -> Bool {
  (self.bits >> 48) == TAG_INT
}

///|
pub fn Key::is_symbol(self : Key) -> Bool {
  (self.bits >> 48) == TAG_SYMBOL
}

///|
pub fn Key::is_string(self : Key) -> Bool {
  (self.bits >> 48) == TAG_STRING
}

///|
pub fn Key::ix(self : Key) -> UInt32 {
  self.bits.to_uint()
}
