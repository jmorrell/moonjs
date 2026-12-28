// Arrays whose elements all lie in their list, handled as a block of memory:
// what `shift`, `splice`, `indexOf`, `join` and the like do on nearly every array.
// A hole is val_empty in the list, and moving it is what the standard's delete at
// the new place comes to, as long as no prototype has indexes.
// Ported from .upstream/blood-browser/pkg/engine/js/array_dense.blood.

///|
/// Whether `v` is an ordinary array whose elements `0..length` can be read and
/// written straight from its list, except for holes.
fn Runtime::is_dense(self : Runtime, v : Value) -> Bool {
  v.is_object() &&
  self.kind_of(v.ix()) == CLASS_ARRAY &&
  (self.shapes[u32i(self.shape_of(v.ix()))].flags & SF_INDEXES) == b'\x00' &&
  self.array_len(v.ix()) <= self.list_cap(self.elems(v.ix()))
}

///|
/// Copy `count` words within `heap` from `src` to `dst`, handling overlap safely.
fn heap_copy_within(
  heap : Array[UInt64],
  dst : Int,
  src : Int,
  count : Int,
) -> Unit {
  if count <= 0 || dst == src {
    return
  }
  if dst > src && dst < src + count {
    let mut i = count
    while i > 0 {
      i = i - 1
      heap[dst + i] = heap[src + i]
    }
  } else {
    for i = 0; i < count; i = i + 1 {
      heap[dst + i] = heap[src + i]
    }
  }
}

///|
/// The list of `o` when its elements `0..n` may be read, moved, removed and added
/// freely, or 0. Nothing that runs a script may come between this and the use of
/// the list.
fn Runtime::free_list(self : Runtime, o : Value, n : UInt64) -> UInt32 {
  if self.class_of(o) != CLASS_ARRAY ||
    self.inherits_elements(o.ix()) ||
    n == 0UL ||
    n > 0x3FFF_FFFFUL {
    return 0U
  }
  let at = o.ix()
  if (
      self.heap[u32i(at)] &
      (
        HF_FROZEN_ELEMS |
        HF_SEALED_ELEMS |
        HF_NO_EXTEND |
        HF_FIXED_LENGTH |
        HF_PROTO
      )
    ) !=
    0UL {
    return 0U
  }
  if (
      self.shapes[u32i(self.shape_of(at))].flags & (SF_INDEXES | SF_NO_EXTEND)
    ) !=
    b'\x00' {
    return 0U
  }
  let list = self.elems(at)
  if self.array_len(at).to_uint64() != n || n > self.list_cap(list).to_uint64() {
    return 0U
  }
  list
}

///|
/// Put `add` places instead of the `remove` elements from `lo` on. The caller
/// fills them. Returns false when the general rules are needed; nothing has
/// changed then.
fn Runtime::open_gap(
  self : Runtime,
  o : Value,
  n : UInt64,
  lo : UInt64,
  remove : UInt64,
  add : UInt64,
) -> Bool {
  let mut list = self.free_list(o, n)
  let len = n - remove + add
  if list == 0U || len > 0x3FFF_FFFFUL {
    return false
  }
  let cap = self.list_cap(list).to_uint64()
  if len > cap {
    let doubled = cap * 2UL
    let mut target = if len > doubled { len } else { doubled }
    if target > 0x3FFF_FFFFUL {
      target = 0x3FFF_FFFFUL
    }
    list = self.grow_list(list, target.to_uint())
    self.set_elems(o.ix(), list)
  }
  let first = u32i(list) + 1
  if remove != add {
    heap_copy_within(
      self.heap,
      first + (lo + add).to_int(),
      first + (lo + remove).to_int(),
      (n - lo - remove).to_int(),
    )
  }
  for i = len; i < n; i = i + 1UL {
    self.heap[first + i.to_int()] = val_empty.bits
  }
  self.set_array_len(o.ix(), len.to_uint())
  true
}

///|
/// Element `i` of `o`, straight from the list if it's there.
fn Runtime::element(self : Runtime, o : Value, i : UInt64) -> Value raise Throw {
  if self.class_of(o) == CLASS_ARRAY {
    let list = self.elems(o.ix())
    if i < self.list_cap(list).to_uint64() {
      let v = self.list_get(list, i.to_uint())
      if !v.is_empty() {
        return v
      }
    }
  }
  let k = self.key_at(i)
  self.get(o, k)
}

///|
/// `indexOf` (11), `includes` (12) and `lastIndexOf` (13) within `lo..hi`, or
/// `val_empty`.
fn Runtime::find_dense(
  self : Runtime,
  o : Value,
  n : UInt64,
  id : UInt32,
  x : Value,
  lo : UInt64,
  hi : UInt64,
) -> Value raise Throw {
  let list = self.free_list(o, n)
  if list == 0U || hi > n {
    return val_empty
  }
  let text = x.is_string()
  let number = x.is_number()
  for j = lo; j < hi; j = j + 1UL {
    if ((j - lo) & 1023UL) == 0UL {
      let rem = hi - j
      self.poll_work(if rem < 1024UL { rem } else { 1024UL })
    }
    let i = if id == 13U { lo + (hi - 1UL - j) } else { j }
    let v = self.list_get(list, i.to_uint())
    // The same bits are the same value, except that NaN isn't equal to itself for the two older ones.
    let hit = if v.bits == x.bits {
      !number || id == 12U || x.as_num() == x.as_num()
    } else if number {
      v.is_number() && v.as_num() == x.as_num()
    } else if text {
      v.is_string() && self.str_eq(v, x)
    } else if x.is_undefined() {
      id == 12U && v.is_empty()
    } else if x.is_bigint() {
      self.strict_eq(v, x)
    } else {
      false
    }
    if hit {
      return if id == 12U { val_true } else { Value::uint(i) }
    }
  }
  if id == 12U { val_false } else { Value::int(-1) }
}
