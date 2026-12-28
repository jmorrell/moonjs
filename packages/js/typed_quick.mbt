// Fast indexed reads and writes for fixed-window numeric TypedArrays.
// Ported from .upstream/blood-browser/pkg/engine/js/typed_quick.blood.

///|
/// By element kind, log2 of the element's byte width.
let typed_shifts : ReadOnlyArray[Int] = [0, 0, 0, 1, 1, 2, 2, 3, 3, 1, 2, 3]

///|
/// `o[i]` for a TypedArray cell at `o`, or `val_empty` when general rules are needed.
fn Runtime::typed_get_quick(self : Runtime, o : UInt32, i : UInt32) -> Value {
  let buffer = self.val(o + 2U)
  let place = self.hidden(buffer, 0U)
  let off = self.val(o + 3U)
  let size = self.val(o + 4U)
  if !off.is_int() || !size.is_int() || !place.is_int() || place.as_int() < 0 {
    return val_empty
  }
  let b = self.buffers[u32i(place.ix())]
  let from = off.ix().to_uint64()
  let bytes = size.ix().to_uint64()
  if from + bytes > b.length().to_uint64() {
    return val_empty
  }
  let kind = self.val(o + 5U).ix()
  let mut at = i.to_uint64() << typed_shifts[u32i(kind)]
  if at >= bytes {
    return val_undefined
  }
  at = at + from
  let pos = at.to_int()
  match kind {
    1U | 2U => Value::int(b[pos].to_int())
    0U => Value::int((b[pos].to_int() << 24) >> 24)
    3U => Value::int((load_u16_le(b, pos).reinterpret_as_int() << 16) >> 16)
    4U => Value::int(load_u16_le(b, pos).reinterpret_as_int())
    5U => Value::int(load_u32_le(b, pos).reinterpret_as_int())
    6U => Value::uint(load_u32_le(b, pos).to_uint64())
    10U =>
      Value::num(Float::reinterpret_from_uint(load_u32_le(b, pos)).to_double())
    11U => Value::num(load_u64_le(b, pos).reinterpret_as_double())
    _ => val_empty
  }
}

///|
/// Stores a numeric value into a fixed-window numeric TypedArray; returns `false`
/// when general rules are needed.
fn Runtime::typed_set_quick(
  self : Runtime,
  o : UInt32,
  i : UInt32,
  v : Value,
) -> Bool {
  if !v.is_number() {
    return false
  }
  let buffer = self.val(o + 2U)
  let place = self.hidden(buffer, 0U)
  let off = self.val(o + 3U)
  let size = self.val(o + 4U)
  if !off.is_int() ||
    !size.is_int() ||
    !place.is_int() ||
    place.as_int() < 0 ||
    self.immutable_buffer(buffer) {
    return false
  }
  let kind = self.val(o + 5U).ix()
  if kind >= 7U && kind <= 9U {
    return false
  }
  let b = self.buffers[u32i(place.ix())]
  let from = off.ix().to_uint64()
  let bytes = size.ix().to_uint64()
  if from + bytes > b.length().to_uint64() {
    return false
  }
  let mut at = i.to_uint64() << typed_shifts[u32i(kind)]
  if at >= bytes {
    return true
  }
  at = at + from
  let pos = at.to_int()
  match kind {
    2U =>
      b[pos] = if v.is_int() {
        let n = v.as_int()
        if n < 0 {
          b'\x00'
        } else if n > 255 {
          b'\xFF'
        } else {
          n.to_byte()
        }
      } else {
        @num.to_uint8_clamp(v.as_num())
      }
    10U =>
      store_u32_le(b, pos, Float::from_double(v.as_num()).reinterpret_as_uint())
    11U => {
      let raw = v.as_num().reinterpret_as_uint64()
      store_u32_le(b, pos, raw.to_uint())
      store_u32_le(b, pos + 4, (raw >> 32).to_uint())
    }
    _ => {
      let raw = if v.is_int() { v.ix() } else { @num.to_uint32(v.as_num()) }
      if kind <= 1U {
        b[pos] = raw.to_byte()
      } else if kind <= 4U {
        b[pos] = raw.to_byte()
        b[pos + 1] = (raw >> 8).to_byte()
      } else {
        store_u32_le(b, pos, raw)
      }
    }
  }
  true
}
