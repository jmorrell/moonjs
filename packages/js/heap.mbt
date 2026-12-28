// Flat-array 64-bit word heap + mark-and-sweep GC with text compaction.
// Ported from .upstream/blood-browser/pkg/engine/js/heap.blood.

///|
const KIND_FREE : Byte = b'\x00'

///|
const KIND_LIST : Byte = b'\x01'

///|
const KIND_STRING : Byte = b'\x02'

///|
const KIND_SYMBOL : Byte = b'\x03'

///|
const KIND_BIGINT : Byte = b'\x04'

///|
const KIND_SCOPE : Byte = b'\x05'

///|
const KIND_ACCESSOR : Byte = b'\x06'

///|
const KIND_RAW : Byte = b'\x07'

///|
const HF_MARK : UInt64 = 0x8000_0000_0000UL

///|
const HF_WIDE : UInt64 = 0x0100_0000_0000UL

///|
const HF_ROPE : UInt64 = 0x0200_0000_0000UL

///|
const HF_ATOM : UInt64 = 0x0400_0000_0000UL

///|
const HF_PRIVATE : UInt64 = 0x0100_0000_0000UL

///|
const HF_NEG : UInt64 = 0x0100_0000_0000UL

///|
const HF_WATCHED : UInt64 = 0x0100_0000_0000UL

///|
const HF_LAZY : UInt64 = 0x0200_0000_0000UL

///|
const HF_PROTO : UInt64 = 0x0400_0000_0000UL

///|
const HF_FROZEN_ELEMS : UInt64 = 0x0800_0000_0000UL

///|
const HF_SEALED_ELEMS : UInt64 = 0x1000_0000_0000UL

///|
const HF_NO_EXTEND : UInt64 = 0x2000_0000_0000UL

///|
const HF_FIXED_LENGTH : UInt64 = 0x4000_0000_0000UL

///|
const HEAP_REGION : UInt32 = 32768U

///|
const SMALL_LISTS : UInt32 = 33U

///|
const LEFTOVER : UInt64 = 8_388_608UL

///|
fn u32i(x : UInt32) -> Int {
  x.reinterpret_as_int()
}

///|
fn i2u32(x : Int) -> UInt32 {
  x.reinterpret_as_uint()
}

///|
fn head(kind : Byte, low : UInt32, words : UInt32) -> UInt64 {
  low.to_uint64() | (kind.to_uint64() << 32) | (words.to_uint64() << 48)
}

///|
fn Runtime::kind_of(self : Runtime, cell : UInt32) -> Byte {
  (self.heap[u32i(cell)] >> 32).to_byte()
}

///|
fn Runtime::val(self : Runtime, at : UInt32) -> Value {
  { bits: self.heap[u32i(at)] }
}

///|
fn Runtime::set_val(self : Runtime, at : UInt32, v : Value) -> Unit {
  self.heap[u32i(at)] = v.bits
}

///|
fn cell_words(h : UInt64) -> UInt32 {
  let kind = (h >> 32).to_byte()
  if kind == KIND_FREE {
    h.to_uint()
  } else if kind == KIND_LIST || kind == KIND_RAW || kind == KIND_BIGINT {
    (h.to_uint() + 2U) & 0xFFFF_FFFEU
  } else {
    (h >> 48).to_uint()
  }
}

///|
fn Runtime::alloc(self : Runtime, words : UInt32) -> UInt32 {
  let at = self.bump
  if self.bump_end - at >= words {
    self.bump = at + words
    self.charge(words.to_uint64() * 8UL)
    return at
  }
  self.alloc_slow(words)
}

///|
fn Runtime::alloc_slow(self : Runtime, words : UInt32) -> UInt32 {
  let cls = words / 2U
  if cls < SMALL_LISTS {
    let at = self.free_lists[u32i(cls)]
    if at != 0U {
      self.free_lists[u32i(cls)] = self.heap[u32i(at + 1U)].to_uint()
      self.hand_out(at, at + words)
      self.charge(words.to_uint64() * 8UL)
      return at
    }
  }
  let n = self.runs.length()
  let tries = if n < 8 { n } else { 8 }
  for back = 0; back < tries; back = back + 1 {
    let i = n - 1 - back
    let run = self.runs[i]
    let len = (run >> 32).to_uint()
    if len >= words {
      let at = run.to_uint()
      let last = self.runs.length() - 1
      if i != last {
        self.runs[i] = self.runs[last]
      }
      self.runs.truncate(last)
      self.hand_out(at, at + len)
      self.charge(words.to_uint64() * 8UL)
      if words >= 1024U {
        self.retire(at + words, at + len)
        return at
      }
      self.retire(self.bump, self.bump_end)
      self.bump = at + words
      self.bump_end = at + len
      return at
    }
  }
  let end = i2u32(self.heap.length())
  if self.bump_end != end {
    self.retire(self.bump, self.bump_end)
    self.bump = end
  }
  let have = end - self.bump
  let need = words - have
  let grow = if need > HEAP_REGION {
    need
  } else if end < HEAP_REGION {
    if need > 8192U {
      need
    } else {
      8192U
    }
  } else {
    HEAP_REGION
  }
  let new_len = self.heap.length() + u32i(grow)
  self.heap.resize(new_len, 0UL)
  self.bump_end = end + grow
  self.hand_out(end, end + grow)
  self.charge(words.to_uint64() * 8UL)
  let at = self.bump
  self.bump = at + words
  at
}

///|
fn Runtime::hand_out(self : Runtime, from : UInt32, to : UInt32) -> Unit {
  if self.entry.level != 0U {
    self.young.push((from.to_uint64() << 32) | to.to_uint64())
    self.handed = self.handed + (to - from).to_uint64()
  }
}

///|
fn Runtime::charge_metadata(self : Runtime, bytes : UInt64) -> Unit {
  self.metadata_bytes = self.metadata_bytes + bytes
  self.charge(bytes)
}

///|
fn Runtime::charge_syntax(self : Runtime, bytes : UInt64) -> Unit {
  self.metadata_bytes = self.metadata_bytes + bytes
  self.live_bytes = self.live_bytes + bytes
  self.charge(0UL)
}

///|
fn Runtime::charge(self : Runtime, bytes : UInt64) -> Unit {
  self.debt = self.debt + bytes
  if (self.debt > self.gc_at && !self.gc_due) ||
    self.live_bytes + self.debt > self.heap_limit {
    self.want_gc()
  }
}

///|
fn Runtime::retire(self : Runtime, from : UInt32, to : UInt32) -> Unit {
  if to <= from {
    return
  }
  let len = to - from
  self.heap[u32i(from)] = len.to_uint64()
  // Never recycle pinned baseline cells (< baseline_end) so baseline cell
  // indices remain bijective across GC cycles for live VM snapshots.
  if self.baseline_end != 0U && from < self.baseline_end {
    return
  }
  if len / 2U < SMALL_LISTS {
    self.heap[u32i(from + 1U)] = self.free_lists[u32i(len / 2U)].to_uint64()
    self.free_lists[u32i(len / 2U)] = from
  } else {
    self.heap[u32i(from + 1U)] = 0UL
    self.runs.push(from.to_uint64() | (len.to_uint64() << 32))
  }
}

///|
fn Runtime::new_list(self : Runtime, cap : UInt32) -> UInt32 {
  let n = cap | 1U
  let at = self.alloc(n + 1U)
  self.heap[u32i(at)] = n.to_uint64() | (KIND_LIST.to_uint64() << 32)
  let start = u32i(at + 1U)
  let end = start + u32i(n)
  for i = start; i < end; i = i + 1 {
    self.heap[i] = val_empty.bits
  }
  at
}

///|
fn Runtime::list_cap(self : Runtime, list : UInt32) -> UInt32 {
  self.heap[u32i(list)].to_uint()
}

///|
fn Runtime::list_get(self : Runtime, list : UInt32, i : UInt32) -> Value {
  { bits: self.heap[u32i(list + 1U + i)] }
}

///|
fn Runtime::list_set(
  self : Runtime,
  list : UInt32,
  i : UInt32,
  v : Value,
) -> Unit {
  self.heap[u32i(list + 1U + i)] = v.bits
}

///|
fn Runtime::grow_list(self : Runtime, list : UInt32, cap : UInt32) -> UInt32 {
  let old = self.list_cap(list)
  let at = self.new_list(cap)
  let new_cap = self.list_cap(at)
  let n = if old < new_cap { old } else { new_cap }
  if n > 0U {
    let src = u32i(list + 1U)
    let dst = u32i(at + 1U)
    let cnt = u32i(n)
    for k = 0; k < cnt; k = k + 1 {
      self.heap[dst + k] = self.heap[src + k]
    }
  }
  if list != 0U {
    self.retire(list, list + old + 1U)
  }
  at
}

///|
fn Runtime::new_accessor(self : Runtime, get : Value, set : Value) -> UInt32 {
  let at = self.alloc(4U)
  self.heap[u32i(at)] = head(KIND_ACCESSOR, 0U, 4U)
  self.heap[u32i(at + 1U)] = get.bits
  self.heap[u32i(at + 2U)] = set.bits
  self.heap[u32i(at + 3U)] = 0UL
  at
}

///|
fn Runtime::new_bigint(
  self : Runtime,
  negative : Bool,
  digits : ArrayView[UInt64],
) -> Value {
  let n = i2u32(digits.length())
  let at = self.alloc((n + 2U) & 0xFFFF_FFFEU)
  let sign = if negative && n > 0U { HF_NEG } else { 0UL }
  self.heap[u32i(at)] = n.to_uint64() | (KIND_BIGINT.to_uint64() << 32) | sign
  self.heap[u32i(at + (n | 1U))] = 0UL
  for i = 0; i < digits.length(); i = i + 1 {
    self.heap[u32i(at + 1U) + i] = digits[i]
  }
  Value::bigint(at)
}

///|
fn Runtime::bigint_digits(self : Runtime, v : Value) -> Array[UInt64] {
  let at = u32i(v.ix())
  let n = u32i(self.heap[at].to_uint())
  let out : Array[UInt64] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    out.push(self.heap[at + 1 + i])
  }
  out
}

///|
fn Runtime::bigint_negative(self : Runtime, v : Value) -> Bool {
  (self.heap[u32i(v.ix())] & HF_NEG) != 0UL
}

///|
#derive(Eq, Debug)
pub(all) struct Root {
  ix : UInt32
  heap : UInt32
  gen : UInt32
}

///|
pub fn Runtime::root(self : Runtime, v : Value) -> Root {
  if self.free_roots.length() > 0 {
    let last = self.free_roots.length() - 1
    let ix = self.free_roots[last]
    self.free_roots.truncate(last)
    let idx = u32i(ix)
    self.roots[idx] = v
    self.root_alive[idx] = true
    return { ix, heap: self.serial, gen: self.root_gen[idx] }
  }
  self.roots.push(v)
  self.root_alive.push(true)
  self.root_gen.push(1U)
  { ix: i2u32(self.roots.length() - 1), heap: self.serial, gen: 1U }
}

///|
pub fn Runtime::owns(self : Runtime, r : Root) -> Bool {
  let idx = u32i(r.ix)
  r.heap == self.serial &&
  idx < self.roots.length() &&
  self.root_alive[idx] &&
  self.root_gen[idx] == r.gen
}

///|
pub fn Runtime::rooted(self : Runtime, r : Root) -> Value {
  if self.owns(r) {
    self.roots[u32i(r.ix)]
  } else {
    val_undefined
  }
}

///|
pub fn Runtime::unroot(self : Runtime, r : Root) -> Unit {
  if !self.owns(r) {
    return
  }
  let idx = u32i(r.ix)
  self.root_alive[idx] = false
  self.roots[idx] = val_undefined
  let next = self.root_gen[idx] + 1U
  self.root_gen[idx] = if next == 0U { 1U } else { next }
  self.free_roots.push(r.ix)
}

///|
fn Runtime::mark(self : Runtime, v : Value) -> Unit {
  if v.bits >= OBJECT_BITS {
    self.mark_cell(v.ix())
  }
}

///|
fn Runtime::mark_cell(self : Runtime, cell : UInt32) -> Unit {
  let idx = u32i(cell)
  let h = self.heap[idx]
  if (h & HF_MARK) == 0UL {
    self.heap[idx] = h | HF_MARK
    self.marks.push(cell)
  }
}

///|
fn Runtime::mark_words(self : Runtime, from : UInt32, to : UInt32) -> Unit {
  let a = u32i(from)
  let b = u32i(to)
  for i = a; i < b; i = i + 1 {
    let bits = self.heap[i]
    if bits >= OBJECT_BITS {
      self.mark_cell(bits.to_uint())
    }
  }
}

///|
fn Runtime::mark_shape(self : Runtime, shape : UInt32) -> Unit {
  let si = u32i(shape)
  if self.shapes[si].marked {
    return
  }
  self.shapes[si].marked = true
  let s = self.shapes[si]
  if s.proto != 0U {
    self.mark_cell(s.proto)
  }
  let ti = u32i(s.table)
  if !self.tables[ti].marked {
    self.tables[ti].marked = true
    let props = self.tables[ti].props
    for i = 0; i < props.length(); i = i + 1 {
      let k = props[i].key
      if k >= OBJECT_BITS {
        self.mark_cell(k.to_uint())
      }
    }
  }
}

///|
fn Runtime::trace_cell(self : Runtime, at : UInt32) -> Unit {
  let h = self.heap[u32i(at)]
  let kind = (h >> 32).to_byte()
  if !self.private_slots.is_empty() && kind >= CLASS_OBJECT {
    match self.private_slots.get(at) {
      Some(record) => self.mark(record)
      None => ()
    }
  }
  if kind == KIND_LIST {
    self.mark_words(at + 1U, at + 1U + h.to_uint())
  } else if kind == KIND_STRING {
    if (h & HF_ROPE) != 0UL {
      let w = self.heap[u32i(at + 1U)]
      self.mark_cell(w.to_uint())
      self.mark_cell((w >> 32).to_uint())
    }
  } else if kind == KIND_SYMBOL {
    self.mark_words(at + 1U, at + 2U)
  } else if kind == KIND_SCOPE {
    if h.to_uint() != 0U {
      self.mark_cell(h.to_uint())
    }
    self.mark_words(at + 1U, at + (h >> 48).to_uint())
  } else if kind == KIND_ACCESSOR {
    self.mark_words(at + 1U, at + 3U)
  } else if kind == KIND_BIGINT || kind == KIND_RAW || kind == KIND_FREE {
    ()
  } else if kind == CLASS_WEAK_REF || kind == CLASS_WEAK_MAP {
    self.mark_shape(h.to_uint())
    let w = self.heap[u32i(at + 1U)]
    self.mark_cell(w.to_uint())
    self.mark_cell((w >> 32).to_uint())
    self.mark_words(at + 3U, at + (h >> 48).to_uint())
    self.weak.push(at)
  } else {
    self.mark_shape(h.to_uint())
    let w = self.heap[u32i(at + 1U)]
    self.mark_cell(w.to_uint())
    self.mark_cell((w >> 32).to_uint())
    self.mark_words(at + 2U, at + (h >> 48).to_uint())
  }
}

///|
fn Runtime::drain_marks(self : Runtime) -> Unit {
  while self.marks.length() > 0 {
    let n = self.marks.length() - 1
    let at = self.marks[n]
    self.marks.truncate(n)
    self.trace_cell(at)
  }
}

///|
fn Runtime::is_marked(self : Runtime, v : Value) -> Bool {
  v.bits < OBJECT_BITS || (self.heap[u32i(v.ix())] & HF_MARK) != 0UL
}

///|
fn Runtime::mark_ephemerons(self : Runtime) -> Unit {
  // Build a linear key -> pending values adjacency map in a single pass over
  // all live WeakMaps (including any WeakMaps discovered transitively through
  // ephemeron values), propagating marks in O(total entries).
  let pending : Map[UInt32, Array[Value]] = Map([])
  let mut weak_scanned = 0
  while weak_scanned < self.weak.length() || !self.marks.is_empty() {
    while weak_scanned < self.weak.length() {
      let o = self.weak[weak_scanned]
      weak_scanned = weak_scanned + 1
      if self.kind_of(o) != CLASS_WEAK_MAP {
        continue
      }
      let t = self.val(o + 2U)
      if !t.is_cell() {
        continue
      }
      let table = t.ix()
      self.heap[u32i(table)] = self.heap[u32i(table)] | HF_MARK
      let cap = self.list_cap(table)
      let mut i = 0U
      while i + 1U < cap {
        let key = self.list_get(table, i)
        if !key.is_empty() && key.bits >= OBJECT_BITS {
          let v = self.list_get(table, i + 1U)
          if self.is_marked(key) {
            self.mark(v)
          } else if !self.is_marked(v) {
            let kix = key.ix()
            match pending.get(kix) {
              Some(list) => list.push(v)
              None => pending.set(kix, [v])
            }
          }
        }
        i = i + 2U
      }
    }
    while !self.marks.is_empty() {
      let n = self.marks.length() - 1
      let c = self.marks[n]
      self.marks.truncate(n)
      self.trace_cell(c)
      match pending.get(c) {
        Some(vals) => {
          pending.remove(c)
          for j = 0; j < vals.length(); j = j + 1 {
            self.mark(vals[j])
          }
        }
        None => ()
      }
    }
  }
  for k = 0; k < self.weak.length(); k = k + 1 {
    let o = self.weak[k]
    let t = self.val(o + 2U)
    if self.kind_of(o) == CLASS_WEAK_REF {
      if !self.is_marked(t) {
        self.clear_weak_ref(o)
      }
      continue
    }
    if !t.is_cell() {
      continue
    }
    let table = t.ix()
    let cap = self.list_cap(table)
    let mut i = 0U
    while i + 1U < cap {
      let key = self.list_get(table, i)
      if key.bits >= OBJECT_BITS && !self.is_marked(key) {
        self.list_set(table, i, val_null)
        self.list_set(table, i + 1U, val_empty)
      }
      i = i + 2U
    }
  }
}

///|
fn Runtime::flush_fuel(self : Runtime) -> UInt64 {
  let used = if self.fuel_granted > self.fuel {
    (self.fuel_granted - self.fuel).to_uint64()
  } else {
    0UL
  }
  self.fuel_granted = self.fuel
  if used > 0UL {
    self.steps_executed = self.steps_executed + used
    self.steps_remaining = if used >= self.steps_remaining {
      0UL
    } else {
      self.steps_remaining - used
    }
  }
  used
}

///|
fn Runtime::want_gc(self : Runtime) -> Unit {
  let _ = self.flush_fuel()
  self.gc_due = true
  self.fuel = 0
  self.fuel_granted = 0
}

///|
fn Runtime::refuel(self : Runtime) -> Unit {
  if self.gc_stress {
    self.fuel = 0
    return
  }
  let rem = self.steps_remaining
  let chunk = if rem < 4096UL { rem.to_int() } else { 4096 }
  self.fuel = if chunk > 0 { chunk } else { 1 }
  self.fuel_granted = self.fuel
}

///|
fn Runtime::safepoint(self : Runtime) -> Unit {
  if self.no_gc == 0U &&
    (self.full_due || (self.debt >= 4UL * LEFTOVER && self.heap_pressure())) {
    self.entry = Entry::empty()
    self.young.clear()
    self.collection(false, true)
  } else if self.gc_due || self.gc_stress {
    if self.no_gc == 0U {
      self.entry = Entry::empty()
      self.young.clear()
      self.collection(false, true)
    } else if self.no_gc == self.entry.level {
      self.collection(true, true)
    }
  }
}

///|
pub fn Runtime::collect(self : Runtime) -> Unit {
  self.entry = Entry::empty()
  self.young.clear()
  self.collection(false, false)
}

///|
priv struct Entry {
  level : UInt32
  young : Int
  from : UInt32
  to : UInt32
  latin : Int
  wide : Int
  handed : UInt64
}

///|
fn Entry::empty() -> Entry {
  {
    level: 0U,
    young: 0,
    from: 0U,
    to: 0U,
    latin: 0,
    wide: 0,
    handed: 0UL,
  }
}

///|
fn Runtime::enter_gc_scope(self : Runtime) -> Entry {
  let before = self.entry
  if self.no_gc != before.level {
    self.entry = if self.no_gc == 0U {
      Entry::empty()
    } else {
      {
        level: self.no_gc,
        young: self.young.length(),
        from: self.bump,
        to: self.bump_end,
        latin: self.latin.length(),
        wide: self.wide.length(),
        handed: self.handed,
      }
    }
  }
  before
}

///|
fn Runtime::last_chance(self : Runtime, result : Value) -> Unit {
  if self.entry.level == 0U || self.no_gc != self.entry.level {
    return
  }
  let base_seen = if self.sifted_from > self.entry.handed {
    self.sifted_from
  } else {
    self.entry.handed
  }
  let seen = if self.sifted_to > base_seen {
    self.sifted_to - base_seen
  } else {
    0UL
  }
  let delta = if self.handed > self.entry.handed + seen {
    self.handed - self.entry.handed - seen
  } else {
    0UL
  }
  if delta * 8UL < LEFTOVER || delta * 32UL < self.live_bytes {
    return
  }
  let top = self.top
  let _ = self.push(result)
  self.collect_young()
  self.top = top
}

///|
fn Runtime::leave_gc_scope(self : Runtime, before : Entry) -> Unit {
  self.entry = before
  if before.level == 0U {
    self.young.clear()
  }
}

///|
fn Runtime::collect_young(self : Runtime) -> Unit {
  self.collection(true, true)
}

///|
fn Runtime::mark_older(self : Runtime) -> Unit {
  let e = self.entry
  if e.to > e.from {
    self.young.push((e.from.to_uint64() << 32) | e.to.to_uint64())
  }
  let list : Array[UInt64] = Array(capacity=self.young.length() - e.young)
  for i = e.young; i < self.young.length(); i = i + 1 {
    list.push(self.young[i])
  }
  list.sort()
  self.young.truncate(e.young)
  for i = 0; i < list.length(); i = i + 1 {
    let r = list[i]
    let n = self.young.length()
    if n > e.young && (r >> 32) <= (self.young[n - 1] & 0xFFFF_FFFFUL) {
      let last = self.young[n - 1]
      let a = last & 0xFFFF_FFFFUL
      let b = r & 0xFFFF_FFFFUL
      let hi = if a > b { a } else { b }
      self.young[n - 1] = (last & 0xFFFF_FFFF_0000_0000UL) | hi
    } else {
      self.young.push(r)
    }
  }
  let mut k = e.young
  let mut at = 2U
  let end = i2u32(self.heap.length())
  while at < end {
    let h = self.heap[u32i(at)]
    while k < self.young.length() &&
      (self.young[k] & 0xFFFF_FFFFUL).to_uint() <= at {
      k = k + 1
    }
    let old = k >= self.young.length() || (self.young[k] >> 32).to_uint() > at
    let kind = (h >> 32).to_byte()
    if (h & HF_MARK) == 0UL && kind != KIND_FREE && old {
      self.mark_cell(at)
      self.drain_marks()
    }
    at = at + cell_words(h)
  }
}

///|
fn Runtime::heap_pressure(self : Runtime) -> Bool {
  self.live_bytes + self.debt >= self.heap_limit - self.heap_limit / 4UL
}

///|
fn Runtime::collection(
  self : Runtime,
  partial : Bool,
  charge_steps : Bool,
) -> Unit {
  self.retire(self.bump, self.bump_end)
  self.bump = 0U
  self.bump_end = 0U
  self.marks.clear()
  self.weak.clear()
  for i = 0; i < self.shapes.length(); i = i + 1 {
    self.shapes[i].marked = false
  }
  for i = 0; i < self.tables.length(); i = i + 1 {
    self.tables[i].marked = false
  }
  self.mark_roots()
  self.drain_marks()
  if partial {
    self.mark_older()
  }
  self.mark_ephemerons()
  for i = 0; i < self.atoms.length(); i = i + 1 {
    let c = self.atoms[i]
    if c != 0U && c != DEAD_ATOM && (self.heap[u32i(c)] & HF_MARK) == 0UL {
      self.atoms[i] = DEAD_ATOM
    }
  }
  self.sweep()
  self.gc_count = self.gc_count + 1UL
  self.debt = 0UL
  self.gc_due = false
  self.sifted_from = if partial { self.entry.handed } else { 0UL }
  self.sifted_to = self.handed
  self.gc_at = if self.gc_min > self.live_bytes {
    self.gc_min
  } else {
    self.live_bytes
  }
  if !partial && self.full_due && self.live_bytes <= self.heap_limit {
    self.out_of_memory = false
  }
  self.full_due = partial && self.heap_pressure()
  if self.live_bytes > self.heap_limit {
    self.out_of_memory = true
  }
  if charge_steps {
    let gc_work = 64UL +
      (self.heap.length().to_uint64() + self.shapes.length().to_uint64()) / 32UL
    self.debit_work(gc_work)
  }
}

///|
fn Runtime::mark_roots(self : Runtime) -> Unit {
  self.kept.each(fn(bits) { self.mark({ bits, }) })
  self.host_pending.each(fn(_tok, p) { self.mark(p) })
  self.modules.pending_imports.each(fn(_tok, pi) { self.mark(pi.promise) })
  self.modules.source_objects.each(fn(_k, v) { self.mark(v) })
  for i = 0; i < self.modules.entries.length(); i = i + 1 {
    self.mark(self.modules.entries[i].promise)
    self.mark(self.modules.entries[i].async_promise)
  }
  for i = 0; i < self.intrinsics.length(); i = i + 1 {
    self.mark(self.intrinsics[i])
  }
  for i = 0; i < self.realms.length(); i = i + 1 {
    self.mark(self.realms[i].lexical)
  }
  for i = 0; i < self.symbol_registry.length(); i = i + 1 {
    self.mark(self.symbol_registry[i])
  }
  for i = 0; i < self.unhandled.length(); i = i + 1 {
    self.mark(self.unhandled[i])
  }
  self.mark(self.async_result)
  let top = u32i(self.top)
  let lim = if top < self.stack.length() { top } else { self.stack.length() }
  for i = 0; i < lim; i = i + 1 {
    self.mark(self.stack[i])
  }
  for i = lim; i < self.stack.length(); i = i + 1 {
    self.stack[i] = val_undefined
  }
  for i = 0; i < self.roots.length(); i = i + 1 {
    self.mark(self.roots[i])
  }
  for i = 0; i < self.consts.length(); i = i + 1 {
    self.mark(self.consts[i])
  }
  for i = 0; i < self.units.length(); i = i + 1 {
    let names = self.units[i].names
    for j = 0; j < names.length(); j = j + 1 {
      self.mark(names[j])
    }
  }
  for i = 0; i < self.jobs.length(); i = i + 1 {
    let j = self.jobs[i]
    self.mark(j.a)
    self.mark(j.b)
    self.mark(j.c)
    self.mark(j.d)
  }
  for i = 0; i < self.handlers.length(); i = i + 1 {
    self.mark(self.handlers[i].env)
  }
  for i = 0; i < self.frames.length(); i = i + 1 {
    self.mark(self.frames[i].new_target)
  }
  self.mark(self.ret)
  self.mark(self.exc)
  self.mark(self.new_target)
  for i = 1; i < self.shapes.length(); i = i + 1 {
    self.mark_shape(i2u32(i))
  }
  if self.baseline_end > 2U {
    let mut at = 2U
    while at < self.baseline_end {
      let h = self.heap[u32i(at)]
      let n = cell_words(h)
      if (h >> 32).to_byte() != KIND_FREE {
        self.mark_cell(at)
      }
      at = at + n
    }
  }
}

///|
fn Runtime::sweep(self : Runtime) -> Unit {
  for i = 0; i < self.free_lists.length(); i = i + 1 {
    self.free_lists[i] = 0U
  }
  self.runs.clear()
  self.live_chars.clear()
  self.live_wide.clear()
  self.resizable_view_max_bytes.clear()
  let mut at = 2U
  let end = i2u32(self.heap.length())
  let mut run = 0U
  let mut live = 0UL
  while at < end {
    let h = self.heap[u32i(at)]
    let n = cell_words(h)
    if (h & HF_MARK) != 0UL {
      self.heap[u32i(at)] = h & HF_MARK.lnot()
      let kind = (h >> 32).to_byte()
      if kind == KIND_STRING && (h & HF_ROPE) == 0UL {
        let e = (self.heap[u32i(at + 1U)] << 32) | at.to_uint64()
        if (h & HF_WIDE) != 0UL {
          self.live_wide.push(e)
        } else {
          self.live_chars.push(e)
        }
      } else if kind == CLASS_TYPED_ARRAY {
        // Recompute exact live resizable-buffer view caps so collected views
        // do not retain stale limits and offset views compute exact headroom.
        let length_val = self.val(at + 4U)
        if length_val.is_undefined() {
          let buf = self.val(at + 2U)
          if buf.is_object() &&
            !self.detached(buf) &&
            !self.hidden(buf, 1U).is_undefined() {
            let owner = self.shared_owner(buf)
            let bidx = self.hidden(owner, 0U).ix()
            let off = self.val(at + 3U).as_num().to_uint64()
            let tkind = self.val(at + 5U).ix()
            let width = typed_widths[u32i(tkind)]
            self.record_resizable_view_cap(bidx, off, width)
          }
        }
      }
      if run != 0U {
        self.retire(run, at)
        run = 0U
      }
      live = live + n.to_uint64()
    } else {
      let kind = (h >> 32).to_byte()
      if kind >= CLASS_OBJECT && !self.private_slots.is_empty() {
        self.private_slots.remove(at)
      }
      if kind == CLASS_ARRAY_BUFFER {
        self.finalize_buffer(at)
      } else if kind == CLASS_PROMISE {
        if self.val(at + 2U).bits == 0UL {
          if self.pending_promises > 0 {
            self.pending_promises = self.pending_promises - 1
          }
          let rcnt = self.val(at + 8U).bits.to_int()
          if rcnt > 0 {
            self.pending_reactions = if rcnt >= self.pending_reactions {
              0
            } else {
              self.pending_reactions - rcnt
            }
          }
        }
      }
      if run == 0U && at >= self.baseline_end {
        run = at
      }
    }
    at = at + n
  }
  if run != 0U {
    self.retire(run, end)
  }
  self.heap[0] = KIND_LIST.to_uint64() << 32
  let before = self.latin.length().to_uint64() +
    self.wide.length().to_uint64() * 2UL
  if before > 1_048_576UL || before > self.heap_limit / 4UL {
    self.compact_text()
  }
  self.live_bytes = live * 8UL +
    self.latin.length().to_uint64() +
    self.wide.length().to_uint64() * 2UL +
    self.buffer_bytes +
    self.metadata_bytes +
    self.module_bytes +
    self.regexp_cache.weight
}

///|
fn Runtime::decr_buffer_bytes(self : Runtime, n : UInt64) -> Unit {
  if n == 0UL {
    return
  }
  self.buffer_bytes = if n >= self.buffer_bytes {
    0UL
  } else {
    self.buffer_bytes - n
  }
  if n <= self.debt {
    self.debt = self.debt - n
  } else {
    let rem = n - self.debt
    self.debt = 0UL
    self.live_bytes = if rem >= self.live_bytes {
      0UL
    } else {
      self.live_bytes - rem
    }
  }
}

///|
fn Runtime::finalize_buffer(self : Runtime, o : UInt32) -> Unit {
  let v = self.val(o + 2U)
  if v.is_int() && v.as_int() >= 0 {
    let i = v.as_int()
    if i < self.buffers.length() {
      let bcap = self.buffer_caps[i]
      self.decr_buffer_bytes(bcap)
      self.buffers[i] = []
      self.buffer_caps[i] = 0UL
      self.resizable_view_max_bytes.remove(i2u32(i))
      self.free_buffers.push(i2u32(i))
    }
  }
}

///|
fn Runtime::compact_text(self : Runtime) -> Unit {
  self.live_chars.sort()
  let mut to = 0
  let mut from = 0
  let mut end = self.entry.latin
  for i = 0; i < self.live_chars.length(); i = i + 1 {
    let entry = self.live_chars[i]
    let cell = entry.to_uint()
    let off = (entry >> 32).to_int()
    let len = u32i(self.heap[u32i(cell)].to_uint())
    if off >= end {
      if end > from {
        if to != from {
          let count = end - from
          for k = 0; k < count; k = k + 1 {
            self.latin[to + k] = self.latin[from + k]
          }
        }
        to = to + (end - from)
      }
      from = off
      end = off
    }
    if off + len > end {
      end = off + len
    }
    let new_off = (to + (off - from)).to_uint64()
    self.heap[u32i(cell + 1U)] = (
        self.heap[u32i(cell + 1U)] & 0xFFFF_FFFF_0000_0000UL
      ) |
      new_off
  }
  if end > from {
    if to != from {
      let count = end - from
      for k = 0; k < count; k = k + 1 {
        self.latin[to + k] = self.latin[from + k]
      }
    }
    to = to + (end - from)
  }
  self.latin.truncate(to)
  self.live_wide.sort()
  to = 0
  from = 0
  end = self.entry.wide
  for i = 0; i < self.live_wide.length(); i = i + 1 {
    let entry = self.live_wide[i]
    let cell = entry.to_uint()
    let off = (entry >> 32).to_int()
    let len = u32i(self.heap[u32i(cell)].to_uint())
    if off >= end {
      if end > from {
        if to != from {
          let count = end - from
          for k = 0; k < count; k = k + 1 {
            self.wide[to + k] = self.wide[from + k]
          }
        }
        to = to + (end - from)
      }
      from = off
      end = off
    }
    if off + len > end {
      end = off + len
    }
    let new_off = (to + (off - from)).to_uint64()
    self.heap[u32i(cell + 1U)] = (
        self.heap[u32i(cell + 1U)] & 0xFFFF_FFFF_0000_0000UL
      ) |
      new_off
  }
  if end > from {
    if to != from {
      let count = end - from
      for k = 0; k < count; k = k + 1 {
        self.wide[to + k] = self.wide[from + k]
      }
    }
    to = to + (end - from)
  }
  self.wide.truncate(to)
}
