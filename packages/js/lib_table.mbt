// Insertion-ordered hash table backing Map and Set collections.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_table.blood.
//
// Map and Set share a GC list. The first n words are linear-probed bucket
// offsets into an insertion log of n/2 triples (key, value, serial).
// Deleted entries keep their serial but release both values immediately.
// Object slots: 0=list, 1=bucket count, 2=log length, 3=live count, 4=next serial.

///|
fn collection_key(x : Value) -> Value {
  if !x.is_double() {
    return x
  }
  if x.as_num() == 0.0 {
    return Value::int(0)
  }
  Value::num(x.as_num())
}

///|
fn lib_mix(x : UInt32) -> UInt32 {
  let mut v = (x ^ (x >> 16)) * 0x7FEB_352DU
  v = (v ^ (v >> 15)) * 0x846C_A68BU
  v ^ (v >> 16)
}

///|
fn Runtime::collection_hash(self : Runtime, k : Value) -> UInt32 {
  if k.is_int() {
    return lib_mix(k.ix())
  }
  if k.is_string() {
    return lib_mix(self.str_hash(k))
  }
  if k.is_bigint() {
    let mut h = 1U
    let digits = self.bigint_digits(k)
    for i = 0; i < digits.length(); i = i + 1 {
      let d = digits[i]
      h = lib_mix(h ^ d.to_uint() ^ (d >> 32).to_uint())
    }
    return h
  }
  lib_mix(k.ix() ^ (k.bits >> 32).to_uint())
}

///|
fn Runtime::ordered_new(self : Runtime, proto : Value, cls : Byte) -> Value {
  let o = self.new_object_with(proto, cls, 5U)
  for i = 0U; i < 5U; i = i + 1U {
    self.set_hidden(o, i, Value::raw(0UL))
  }
  o
}

///|
fn Runtime::ordered_size(self : Runtime, o : Value) -> UInt32 {
  self.hidden(o, 3U).ix()
}

///|
/// Keys are normalized on entry to the native. Zero means absent.
fn Runtime::ordered_find(self : Runtime, o : Value, k : Value) -> UInt32 {
  let n = self.hidden(o, 1U).ix()
  if n == 0U {
    return 0U
  }
  let list = self.hidden(o, 0U).ix()
  let mut h = self.collection_hash(k) & (n - 1U)
  while true {
    let p = self.list_get(list, h).ix()
    if p == 0U {
      return 0U
    }
    let x = self.val(list + p)
    if x.bits == k.bits ||
      (k.is_string() && x.is_string() && self.str_eq(x, k)) ||
      (k.is_bigint() && x.is_bigint() && self.bigint_eq(x, k)) {
      return list + p
    }
    h = (h + 1U) & (n - 1U)
  }
  0U
}

///|
fn Runtime::ordered_append(
  self : Runtime,
  list : UInt32,
  n : UInt32,
  len : UInt32,
  k : Value,
  v : Value,
  serial : Value,
) -> Unit {
  let mut h = self.collection_hash(k) & (n - 1U)
  while self.list_get(list, h).ix() != 0U {
    h = (h + 1U) & (n - 1U)
  }
  let p = n + 1U + 3U * len
  self.list_set(list, h, Value::raw(p.to_uint64()))
  self.set_val(list + p, k)
  self.set_val(list + p + 1U, v)
  self.set_val(list + p + 2U, serial)
}

///|
fn Runtime::ordered_grow(self : Runtime, o : Value) -> Unit raise Throw {
  let old = self.hidden(o, 0U).ix()
  let cap = self.hidden(o, 1U).ix()
  let live = self.ordered_size(o)
  self.check_array_len(live.to_uint64() + 1UL)
  let next_cap = if live > cap / 4U { cap * 2U } else { cap }
  let n = if next_cap > 8U { next_cap } else { 8U }
  if n > 16777216U || n.to_uint64() * 20UL > self.heap_limit {
    raise self.range_error("Collection too large")
  }
  let old_len = self.hidden(o, 2U).ix()
  let work = (n.to_uint64() + old_len.to_uint64()) / 8UL
  if work > 0UL {
    self.poll_work(work)
  }
  let list = self.new_list(n + n / 2U * 3U)
  for i = 0U; i < n; i = i + 1U {
    self.list_set(list, i, Value::raw(0UL))
  }
  let mut len = 0U
  for i = 0U; i < old_len; i = i + 1U {
    let p = old + cap + 1U + i * 3U
    let key = self.val(p)
    if !key.is_empty() {
      self.ordered_append(list, n, len, key, self.val(p + 1U), self.val(p + 2U))
      len = len + 1U
    }
  }
  if old != 0U {
    self.retire(old, old + 1U + self.list_cap(old))
  }
  self.set_hidden(o, 0U, Value::cell(list))
  self.set_hidden(o, 1U, Value::raw(n.to_uint64()))
  self.set_hidden(o, 2U, Value::raw(len.to_uint64()))
}

///|
/// Insert a key/value pair when the caller already verified the key is absent.
fn Runtime::ordered_insert(
  self : Runtime,
  o : Value,
  k : Value,
  v : Value,
) -> Unit raise Throw {
  self.check_array_len(self.ordered_size(o).to_uint64() + 1UL)
  if self.hidden(o, 2U).ix() == self.hidden(o, 1U).ix() / 2U {
    self.ordered_grow(o)
  }
  let len = self.hidden(o, 2U).ix()
  let serial = self.hidden(o, 4U)
  if serial.bits == 0xFFFF_FFFF_FFFFUL {
    raise self.range_error("Too many collection mutations")
  }
  self.ordered_append(
    self.hidden(o, 0U).ix(),
    self.hidden(o, 1U).ix(),
    len,
    k,
    v,
    serial,
  )
  self.set_hidden(o, 2U, Value::raw(len.to_uint64() + 1UL))
  self.set_hidden(o, 3U, Value::raw(self.hidden(o, 3U).bits + 1UL))
  self.set_hidden(o, 4U, Value::raw(serial.bits + 1UL))
}

///|
fn Runtime::ordered_remove(self : Runtime, o : Value, p : UInt32) -> Unit {
  self.set_val(p, val_empty)
  self.set_val(p + 1U, val_empty)
  self.set_hidden(o, 3U, Value::raw(self.hidden(o, 3U).bits - 1UL))
}

///|
/// Iterators carry a log offset hint and a lower bound on the serial.
/// After compaction (including clear), recover the offset by binary search.
priv struct OrderedCursor {
  mut index : UInt32
  mut serial : UInt64
}

///|
fn OrderedCursor::new() -> OrderedCursor {
  { index: 0U, serial: 0UL }
}

///|
fn Runtime::ordered_next(
  self : Runtime,
  o : Value,
  c : OrderedCursor,
) -> UInt32 {
  let data = self.hidden(o, 0U).ix() + self.hidden(o, 1U).ix() + 1U
  let size = self.hidden(o, 2U).ix()
  if c.index > size ||
    (c.index > 0U && self.heap[u32i(data + c.index * 3U - 1U)] >= c.serial) {
    let mut hi = size
    c.index = 0U
    while hi > c.index {
      let mid = (hi + c.index) / 2U
      if self.heap[u32i(data + mid * 3U + 2U)] < c.serial {
        c.index = mid + 1U
      } else {
        hi = mid
      }
    }
  }
  let mut skipped = 0UL
  while c.index < size {
    let p = data + c.index * 3U
    c.index = c.index + 1U
    if !self.val(p).is_empty() {
      if skipped >= 64UL {
        self.debit_work(skipped / 8UL)
      }
      c.serial = self.heap[u32i(p + 2U)] + 1UL
      return p
    }
    skipped = skipped + 1UL
  }
  if skipped >= 64UL {
    self.debit_work(skipped / 8UL)
  }
  0U
}
