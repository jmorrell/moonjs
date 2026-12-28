// Hidden-class shapes, shared property tables, transitions, and prototype watching.
// Ported from .upstream/blood-browser/pkg/engine/js/shape.blood.

///|
const WRITABLE : UInt32 = 1U

///|
const ENUMERABLE : UInt32 = 2U

///|
const CONFIGURABLE : UInt32 = 4U

///|
const ACCESSOR : UInt32 = 8U

///|
const PLAIN : UInt32 = 7U

///|
const HIDDEN : UInt32 = 5U

///|
const SF_DICT : Byte = b'\x01'

///|
const SF_NO_EXTEND : Byte = b'\x02'

///|
const SF_INDEXES : Byte = b'\x04'

///|
const SF_CACHED : Byte = b'\x08'

///|
const SF_CACHED_MISS : Byte = b'\x10'

///|
const MAX_FAST : UInt32 = 512U

///|
priv struct Shape {
  mut proto : UInt32
  mut table : UInt32
  mut count : UInt32
  class : Byte
  mut flags : Byte
  words : UInt16
  hidden : Byte
  inline_slots : Byte
  mut marked : Bool
}

///|
priv struct Prop {
  mut key : UInt64
  slot : UInt32
  mut flags : UInt32
}

///|
priv struct PropTable {
  mut props : Array[Prop]
  mut index : Array[UInt32]
  mut live : UInt32
  mut marked : Bool
}

///|
priv struct Transition {
  from : UInt32
  to : UInt32
  key : UInt64
  flags : UInt32
}

///|
fn key_hash(k : UInt64) -> UInt64 {
  ((k ^ (k >> 41)) * 0x9E37_79B9_7F4A_7C15UL) >> 32
}

///|
fn Runtime::find_prop(self : Runtime, shape : UInt32, key : Key) -> UInt32 {
  let s = self.shapes[u32i(shape)]
  let count = u32i(s.count)
  if count == 0 {
    return NIL
  }
  let props = self.tables[u32i(s.table)].props
  let kb = key.bits
  if count <= 8 {
    if props[0].key == kb {
      return 0U
    }
    if count == 1 {
      return NIL
    }
    if props[1].key == kb {
      return 1U
    }
    if count == 2 {
      return NIL
    }
    if props[2].key == kb {
      return 2U
    }
    if count == 3 {
      return NIL
    }
    if props[3].key == kb {
      return 3U
    }
    for i = 4; i < count; i = i + 1 {
      if props[i].key == kb {
        return i2u32(i)
      }
    }
    return NIL
  }
  let index = self.tables[u32i(s.table)].index
  let mask = index.length() - 1
  let mut i = key_hash(kb).to_int() & mask
  let count_u = s.count
  while true {
    let e = index[i]
    if e == 0U {
      return NIL
    }
    if e <= count_u && props[u32i(e - 1U)].key == kb {
      return e - 1U
    }
    i = (i + 1) & mask
  }
  NIL
}

///|
fn Runtime::prop_at(self : Runtime, shape : UInt32, pos : UInt32) -> Prop {
  self.tables[u32i(self.shapes[u32i(shape)].table)].props[u32i(pos)]
}

///|
fn index_prop(t : PropTable, key : UInt64, pos : UInt32) -> Unit {
  let mask = t.index.length() - 1
  let mut i = key_hash(key).to_int() & mask
  while t.index[i] != 0U {
    i = (i + 1) & mask
  }
  t.index[i] = pos + 1U
}

///|
fn push_prop(t : PropTable, p : Prop) -> Unit {
  t.props.push(p)
  t.live = t.live + 1U
  let n = t.props.length()
  if n <= 8 {
    return
  }
  if n * 2 > t.index.length() {
    let sz = if t.index.length() * 2 > 32 { t.index.length() * 2 } else { 32 }
    t.index = Array::make(sz, 0U)
    for i = 0; i < n; i = i + 1 {
      if t.props[i].key != 0UL {
        index_prop(t, t.props[i].key, i2u32(i))
      }
    }
  } else {
    index_prop(t, p.key, i2u32(n - 1))
  }
}

///|
fn Runtime::add_shape(self : Runtime, s : Shape) -> UInt32 {
  self.shapes.push(s)
  self.charge_metadata(32UL)
  i2u32(self.shapes.length() - 1)
}

///|
fn Runtime::root_shape(
  self : Runtime,
  proto : UInt32,
  cls : Byte,
  hidden : UInt32,
  inline_slots : UInt32,
) -> UInt32 {
  let capped = if inline_slots < 120U { inline_slots } else { 120U }
  let words = (2U + hidden + capped + 1U) & 0xFFFEU
  let id = (words << 16) | (hidden << 8) | cls.to_uint()
  let known = self.find_transition(proto | 0x8000_0000U, 0UL, id)
  if known != 0U {
    return known
  }
  if proto != 0U {
    self.became_proto(proto)
  }
  let s = self.add_shape({
    proto,
    table: 0U,
    count: 0U,
    class: cls,
    flags: b'\x00',
    words: words.to_uint16(),
    hidden: hidden.to_byte(),
    inline_slots: (words - 2U - hidden).to_byte(),
    marked: false,
  })
  self.add_transition({
    from: proto | 0x8000_0000U,
    to: s,
    key: 0UL,
    flags: id,
  })
  s
}

///|
fn transition_hash(from : UInt32, key : UInt64, flags : UInt32) -> UInt64 {
  (
    (from.to_uint64() * 0x9E37_79B9_7F4A_7C15UL) ^
    (key * 0xC2B2_AE3D_27D4_EB4FUL) ^
    (flags.to_uint64() * 0x1656_67B1_9E37_79F9UL)
  ) >> 29
}

///|
fn Runtime::find_transition(
  self : Runtime,
  from : UInt32,
  key : UInt64,
  flags : UInt32,
) -> UInt32 {
  let mask = self.transitions.length() - 1
  let mut i = transition_hash(from, key, flags).to_int() & mask
  while true {
    let t = self.transitions[i]
    if t.to == 0U {
      return 0U
    }
    if t.from == from && t.key == key && t.flags == flags {
      return t.to
    }
    i = (i + 1) & mask
  }
  0U
}

///|
fn put_transition(table : Array[Transition], t : Transition) -> Unit {
  let mask = table.length() - 1
  let mut i = transition_hash(t.from, t.key, t.flags).to_int() & mask
  while table[i].to != 0U {
    i = (i + 1) & mask
  }
  table[i] = t
}

///|
fn Runtime::add_transition(self : Runtime, t : Transition) -> Unit {
  self.transition_count = self.transition_count + 1UL
  if self.transition_count * 2UL > self.transitions.length().to_uint64() {
    let old_len = self.transitions.length()
    let size = old_len * 2
    let old = self.transitions
    self.transitions = Array::make(size, {
      from: 0U,
      to: 0U,
      key: 0UL,
      flags: 0U,
    })
    for i = 0; i < old.length(); i = i + 1 {
      if old[i].to != 0U {
        put_transition(self.transitions, old[i])
      }
    }
    self.charge_metadata((size - old_len).to_uint64() * 24UL)
    if old_len >= 256 {
      self.debit_work(old_len.to_uint64() / 16UL)
    }
  }
  put_transition(self.transitions, t)
}

///|
fn Runtime::shape_with(
  self : Runtime,
  shape : UInt32,
  key : Key,
  flags : UInt32,
) -> UInt32 {
  let known = self.find_transition(shape, key.bits, flags)
  if known != 0U {
    return known
  }
  let s = self.shapes[u32i(shape)]
  if s.count >= MAX_FAST {
    return 0U
  }
  let p : Prop = { key: key.bits, slot: s.count, flags }
  let mut table = s.table
  if table == 0U ||
    self.tables[u32i(table)].props.length() != u32i(s.count) {
    table = self.copy_table(s.table, s.count)
  }
  push_prop(self.tables[u32i(table)], p)
  let to = self.add_shape({
    proto: s.proto,
    table,
    count: s.count + 1U,
    class: s.class,
    flags: s.flags,
    words: s.words,
    hidden: s.hidden,
    inline_slots: s.inline_slots,
    marked: false,
  })
  self.add_transition({ from: shape, to, key: key.bits, flags })
  to
}

///|
fn Runtime::copy_table(
  self : Runtime,
  from : UInt32,
  count : UInt32,
) -> UInt32 {
  let n = u32i(count)
  let t : PropTable = {
    props: Array(capacity=n + 4),
    index: [],
    live: 0U,
    marked: false,
  }
  let src = self.tables[u32i(from)].props
  for i = 0; i < n; i = i + 1 {
    let p = src[i]
    push_prop(t, { key: p.key, slot: p.slot, flags: p.flags })
  }
  self.tables.push(t)
  self.charge_metadata(count.to_uint64() * 16UL + 80UL)
  i2u32(self.tables.length() - 1)
}

///|
fn Runtime::shape_of(self : Runtime, o : UInt32) -> UInt32 {
  self.heap[u32i(o)].to_uint()
}

///|
fn Runtime::set_shape(self : Runtime, o : UInt32, shape : UInt32) -> Unit {
  let idx = u32i(o)
  self.heap[idx] = (self.heap[idx] & 0xFFFF_FFFF_0000_0000UL) |
    shape.to_uint64()
}

///|
fn Runtime::shape_changes(self : Runtime, o : UInt32) -> Unit {
  let idx = u32i(o)
  if (self.heap[idx] & HF_WATCHED) != 0UL {
    self.heap[idx] = self.heap[idx] & HF_WATCHED.lnot()
    self.epoch = self.epoch + 1U
  }
}

///|
fn Runtime::make_dict(self : Runtime, o : UInt32) -> Unit {
  let old = self.shape_of(o)
  let s = self.shapes[u32i(old)]
  if (s.flags & SF_DICT) != b'\x00' {
    return
  }
  let table = self.copy_table(s.table, s.count)
  let to = self.add_shape({
    proto: s.proto,
    table,
    count: s.count,
    class: s.class,
    flags: s.flags | SF_DICT,
    words: s.words,
    hidden: s.hidden,
    inline_slots: s.inline_slots,
    marked: false,
  })
  self.set_shape(o, to)
}

///|
fn Runtime::renew_dict(self : Runtime, o : UInt32) -> Unit {
  let old = self.shape_of(o)
  let s = self.shapes[u32i(old)]
  let clear_mask = (SF_CACHED | SF_CACHED_MISS).to_int().lnot().to_byte()
  let to = self.add_shape({
    proto: s.proto,
    table: s.table,
    count: s.count,
    class: s.class,
    flags: s.flags & clear_mask,
    words: s.words,
    hidden: s.hidden,
    inline_slots: s.inline_slots,
    marked: false,
  })
  self.shapes[u32i(old)].table = 0U
  self.shapes[u32i(old)].count = 0U
  self.shapes[u32i(old)].proto = 0U
  self.set_shape(o, to)
}

///|
fn Runtime::slot_at(
  self : Runtime,
  o : UInt32,
  shape : UInt32,
  slot : UInt32,
) -> UInt32 {
  let s = self.shapes[u32i(shape)]
  let n = s.inline_slots.to_uint()
  if slot < n {
    o + 2U + s.hidden.to_uint() + slot
  } else {
    (self.heap[u32i(o + 1U)] >> 32).to_uint() + 1U + slot - n
  }
}

///|
fn Runtime::slot_room(
  self : Runtime,
  o : UInt32,
  shape : UInt32,
  slot : UInt32,
) -> Unit {
  let n = self.shapes[u32i(shape)].inline_slots.to_uint()
  if slot < n {
    return
  }
  let list = (self.heap[u32i(o + 1U)] >> 32).to_uint()
  let need = slot - n + 1U
  let cur_cap = self.list_cap(list)
  if need > cur_cap {
    let doubled = cur_cap * 2U
    let a = if need > doubled { need } else { doubled }
    let target = if a > 3U { a } else { 3U }
    let to = self.grow_list(list, target)
    self.heap[u32i(o + 1U)] = self.heap[u32i(o + 1U)].to_uint().to_uint64() |
      (to.to_uint64() << 32)
  }
}

///|
fn Runtime::add_prop(
  self : Runtime,
  o : UInt32,
  key : Key,
  flags : UInt32,
  v : Value,
) -> Unit {
  self.shape_changes(o)
  let mut shape = self.shape_of(o)
  if (self.shapes[u32i(shape)].flags & SF_DICT) == b'\x00' {
    let to = if key.is_index() {
      0U
    } else {
      self.shape_with(shape, key, flags)
    }
    if to != 0U {
      let slot = self.shapes[u32i(to)].count - 1U
      self.slot_room(o, to, slot)
      self.set_shape(o, to)
      let at = self.slot_at(o, to, slot)
      self.set_val(at, v)
      return
    }
    self.make_dict(o)
  } else if (self.shapes[u32i(shape)].flags & SF_CACHED_MISS) != b'\x00' {
    self.renew_dict(o)
  }
  shape = self.shape_of(o)
  if key.is_index() {
    self.shapes[u32i(shape)].flags = self.shapes[u32i(shape)].flags | SF_INDEXES
    if (self.heap[u32i(o)] & HF_PROTO) != 0UL {
      self.index_protos = true
    }
  }
  let mut t = self.shapes[u32i(shape)].table
  let tlen = self.tables[u32i(t)].props.length()
  if tlen > 32 && self.tables[u32i(t)].live.to_uint64() * 2UL < tlen.to_uint64() {
    self.squeeze_dict(o)
  }
  shape = self.shape_of(o)
  t = self.shapes[u32i(shape)].table
  let slot = i2u32(self.tables[u32i(t)].props.length())
  push_prop(self.tables[u32i(t)], { key: key.bits, slot, flags })
  self.shapes[u32i(shape)].count = slot + 1U
  self.charge_metadata(24UL)
  self.slot_room(o, shape, slot)
  let at = self.slot_at(o, shape, slot)
  self.set_val(at, v)
}

///|
fn Runtime::squeeze_dict(self : Runtime, o : UInt32) -> Unit {
  self.renew_dict(o)
  let shape = self.shape_of(o)
  let t = self.shapes[u32i(shape)].table
  let ti = u32i(t)
  let old = self.tables[ti].props
  let old_len = old.length()
  self.tables[ti].props = []
  self.tables[ti].index = []
  self.tables[ti].live = 0U
  for i = 0; i < old_len; i = i + 1 {
    let p = old[i]
    if p.key == 0UL {
      continue
    }
    let slot = i2u32(self.tables[ti].props.length())
    let from = self.slot_at(o, shape, p.slot)
    let to = self.slot_at(o, shape, slot)
    self.set_val(to, self.val(from))
    push_prop(self.tables[ti], { key: p.key, slot, flags: p.flags })
  }
  let new_len = self.tables[ti].props.length()
  self.shapes[u32i(shape)].count = i2u32(new_len)
  if old_len > new_len {
    let freed = (old_len - new_len).to_uint64() * 24UL
    self.metadata_bytes = if freed >= self.metadata_bytes {
      0UL
    } else {
      self.metadata_bytes - freed
    }
  }
  if old_len >= 64 {
    self.debit_work(old_len.to_uint64() / 8UL)
  }
}

///|
fn Runtime::remove_prop(self : Runtime, o : UInt32, pos : UInt32) -> Unit {
  self.shape_changes(o)
  self.make_dict(o)
  if (self.shapes[u32i(self.shape_of(o))].flags & SF_CACHED) != b'\x00' {
    self.renew_dict(o)
  }
  let shape = self.shape_of(o)
  let t = self.shapes[u32i(shape)].table
  let ti = u32i(t)
  let pi = u32i(pos)
  let at = self.slot_at(o, shape, self.tables[ti].props[pi].slot)
  self.set_val(at, val_undefined)
  self.tables[ti].props[pi].key = 0UL
  self.tables[ti].live = self.tables[ti].live - 1U
}

///|
fn Runtime::set_prop_flags(
  self : Runtime,
  o : UInt32,
  pos : UInt32,
  flags : UInt32,
) -> Unit {
  let shape = self.shape_of(o)
  let old = self.prop_at(shape, pos)
  if old.flags == flags {
    return
  }
  self.shape_changes(o)
  if (self.shapes[u32i(shape)].flags & SF_DICT) != b'\x00' {
    if (self.shapes[u32i(shape)].flags & SF_CACHED) != b'\x00' {
      self.renew_dict(o)
    }
    let t = self.shapes[u32i(self.shape_of(o))].table
    self.tables[u32i(t)].props[u32i(pos)].flags = flags
    return
  }
  let id = flags | 0x100U
  let mut to = self.find_transition(shape, old.key, id)
  if to == 0U {
    let s = self.shapes[u32i(shape)]
    let table = self.copy_table(s.table, s.count)
    self.tables[u32i(table)].props[u32i(pos)].flags = flags
    to = self.add_shape({
      proto: s.proto,
      table,
      count: s.count,
      class: s.class,
      flags: s.flags,
      words: s.words,
      hidden: s.hidden,
      inline_slots: s.inline_slots,
      marked: false,
    })
    self.add_transition({ from: shape, to, key: old.key, flags: id })
  }
  self.set_shape(o, to)
}

///|
fn Runtime::stop_extending(self : Runtime, o : UInt32) -> Unit {
  let shape = self.shape_of(o)
  if (self.shapes[u32i(shape)].flags & SF_NO_EXTEND) != b'\x00' {
    return
  }
  self.heap[u32i(o)] = self.heap[u32i(o)] | HF_NO_EXTEND
  self.shape_changes(o)
  if (self.shapes[u32i(shape)].flags & SF_DICT) != b'\x00' {
    self.renew_dict(o)
    let cur = self.shape_of(o)
    self.shapes[u32i(cur)].flags = self.shapes[u32i(cur)].flags | SF_NO_EXTEND
    return
  }
  let mut to = self.find_transition(shape, 0UL, 0x200U)
  if to == 0U {
    let s = self.shapes[u32i(shape)]
    let table = self.copy_table(s.table, s.count)
    to = self.add_shape({
      proto: s.proto,
      table,
      count: s.count,
      class: s.class,
      flags: s.flags | SF_NO_EXTEND,
      words: s.words,
      hidden: s.hidden,
      inline_slots: s.inline_slots,
      marked: false,
    })
    self.add_transition({ from: shape, to, key: 0UL, flags: 0x200U })
  }
  self.set_shape(o, to)
}

///|
fn Runtime::change_proto(self : Runtime, o : UInt32, proto : UInt32) -> Unit {
  self.shape_changes(o)
  let s = self.shapes[u32i(self.shape_of(o))]
  if s.proto == proto {
    return
  }
  if proto != 0U {
    self.became_proto(proto)
  }
  if (s.flags & SF_DICT) != b'\x00' {
    self.renew_dict(o)
    self.shapes[u32i(self.shape_of(o))].proto = proto
    return
  }
  if s.count > 64U || (s.flags & SF_NO_EXTEND) != b'\x00' {
    self.make_dict(o)
    self.shapes[u32i(self.shape_of(o))].proto = proto
    return
  }
  let mut to = self.root_shape(
    proto,
    s.class,
    s.hidden.to_uint(),
    s.inline_slots.to_uint(),
  )
  let props = self.tables[u32i(s.table)].props
  let count = u32i(s.count)
  for i = 0; i < count; i = i + 1 {
    let p = props[i]
    to = self.shape_with(to, { bits: p.key }, p.flags)
  }
  self.set_shape(o, to)
}

///|
fn Runtime::became_proto(self : Runtime, o : UInt32) -> Unit {
  self.heap[u32i(o)] = self.heap[u32i(o)] | HF_PROTO
  if !self.index_protos && self.has_indexes(o) {
    self.index_protos = true
  }
}

///|
fn Runtime::inherits_elements(self : Runtime, o : UInt32) -> Bool {
  self.index_protos && self.chain_has_indexes(o)
}

///|
fn Runtime::chain_has_indexes(self : Runtime, o : UInt32) -> Bool {
  let mut at = self.shapes[u32i(self.shape_of(o))].proto
  while at != 0U {
    if self.has_indexes(at) {
      return true
    }
    at = self.shapes[u32i(self.shape_of(at))].proto
  }
  false
}

///|
fn Runtime::has_indexes(self : Runtime, o : UInt32) -> Bool {
  let c = self.kind_of(o)
  if c == CLASS_PROXY ||
    c == CLASS_TYPED_ARRAY ||
    c == CLASS_HOST_EXOTIC ||
    c == CLASS_HOST_ALL ||
    c == CLASS_ARGUMENTS ||
    c == CLASS_MODULE {
    return true
  }
  if c == CLASS_STRING {
    return self.str_len(self.val(o + 2U)) > 0U
  }
  if (self.shapes[u32i(self.shape_of(o))].flags & SF_INDEXES) != b'\x00' {
    return true
  }
  let list = self.heap[u32i(o + 1U)].to_uint()
  let cap = self.list_cap(list)
  for i = 0U; i < cap; i = i + 1U {
    if !self.list_get(list, i).is_empty() {
      if i >= 64U {
        self.debit_work(i.to_uint64() / 16UL)
      }
      return true
    }
  }
  if cap >= 64U {
    self.debit_work(cap.to_uint64() / 16UL)
  }
  false
}
