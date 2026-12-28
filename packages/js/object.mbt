// Objects: ECMAScript internal methods ([[GetOwnProperty]], [[Get]], [[HasProperty]],
// [[Set]], [[DefineOwnProperty]], [[Delete]], [[OwnPropertyKeys]], prototype & extensibility).
// Ported from .upstream/blood-browser/pkg/engine/js/object.blood.

///|
const CLASS_OBJECT : Byte = b'\x10'

///|
const CLASS_ARRAY : Byte = b'\x11'

///|
const CLASS_FUNCTION : Byte = b'\x12'

///|
const CLASS_NATIVE : Byte = b'\x13'

///|
const CLASS_BOUND : Byte = b'\x14'

///|
const CLASS_ERROR : Byte = b'\x15'

///|
const CLASS_BOOLEAN : Byte = b'\x16'

///|
const CLASS_NUMBER : Byte = b'\x17'

///|
const CLASS_STRING : Byte = b'\x18'

///|
const CLASS_SYMBOL : Byte = b'\x19'

///|
const CLASS_BIGINT : Byte = b'\x1A'

///|
const CLASS_ARGUMENTS : Byte = b'\x1B'

///|
const CLASS_PLAIN_ARGUMENTS : Byte = b'\x1C'

///|
const CLASS_DATE : Byte = b'\x1D'

///|
const CLASS_REGEXP : Byte = b'\x1E'

///|
const CLASS_MAP : Byte = b'\x1F'

///|
const CLASS_SET : Byte = b'\x20'

///|
const CLASS_WEAK_MAP : Byte = b'\x21'

///|
const CLASS_WEAK_REF : Byte = b'\x22'

///|
const CLASS_ARRAY_BUFFER : Byte = b'\x23'

///|
const CLASS_TYPED_ARRAY : Byte = b'\x24'

///|
const CLASS_DATA_VIEW : Byte = b'\x25'

///|
const CLASS_PROMISE : Byte = b'\x26'

///|
const CLASS_PROXY : Byte = b'\x27'

///|
const CLASS_GENERATOR : Byte = b'\x28'

///|
const CLASS_STATE : Byte = b'\x29'

///|
const CLASS_MODULE : Byte = b'\x2A'

///|
const CLASS_HOST_EXOTIC : Byte = b'\x2C'

///|
const CLASS_GLOBAL : Byte = b'\x2D'

///|
const CLASS_HOST_ALL : Byte = b'\x2E'

///|
const CLASS_ENV : Byte = b'\x2F'

///|
const HAS_VALUE : UInt32 = 16U

///|
const HAS_WRITABLE : UInt32 = 32U

///|
const HAS_GET : UInt32 = 64U

///|
const HAS_SET : UInt32 = 128U

///|
const HAS_ENUMERABLE : UInt32 = 256U

///|
const HAS_CONFIGURABLE : UInt32 = 512U

///|
priv struct Desc {
  mut value : Value
  mut get : Value
  mut set : Value
  mut flags : UInt32
}

///|
fn Desc::data(value : Value, flags : UInt32) -> Desc {
  {
    value,
    get: val_undefined,
    set: val_undefined,
    flags: flags | HAS_VALUE | HAS_WRITABLE | HAS_ENUMERABLE | HAS_CONFIGURABLE,
  }
}

///|
fn Desc::accessor(get : Value, set : Value, flags : UInt32) -> Desc {
  {
    value: val_undefined,
    get,
    set,
    flags: flags |
      ACCESSOR |
      HAS_GET |
      HAS_SET |
      HAS_ENUMERABLE |
      HAS_CONFIGURABLE,
  }
}

///|
fn Desc::is_accessor(self : Desc) -> Bool {
  (self.flags & (HAS_GET | HAS_SET)) != 0U
}

///|
fn Desc::is_data(self : Desc) -> Bool {
  (self.flags & (HAS_VALUE | HAS_WRITABLE)) != 0U
}

///|
fn Runtime::elems(self : Runtime, o : UInt32) -> UInt32 {
  self.heap[u32i(o + 1U)].to_uint()
}

///|
fn Runtime::set_elems(self : Runtime, o : UInt32, list : UInt32) -> Unit {
  let idx = u32i(o + 1U)
  self.heap[idx] = (self.heap[idx] & 0xFFFF_FFFF_0000_0000UL) | list.to_uint64()
}

///|
fn Runtime::new_cell(self : Runtime, shape : UInt32) -> UInt32 {
  let s = self.shapes[u32i(shape)]
  let words = s.words.to_uint()
  let cls = s.class
  let o = self.alloc(words)
  let oi = u32i(o)
  self.heap[oi] = head(cls, shape, words)
  self.heap[oi + 1] = 0UL
  let w = u32i(words)
  for i = 2; i < w; i = i + 1 {
    self.heap[oi + i] = val_undefined.bits
  }
  o
}

///|
fn Runtime::array_len(self : Runtime, o : UInt32) -> UInt32 {
  let v = self.val(o + 2U)
  if v.is_int() {
    v.bits.to_uint()
  } else {
    v.as_num().to_uint()
  }
}

///|
fn Runtime::set_array_len(self : Runtime, o : UInt32, n : UInt32) -> Unit {
  self.set_val(o + 2U, Value::uint(n.to_uint64()))
}

///|
fn Runtime::max_allowed_array_len(self : Runtime) -> UInt64 {
  if self.bypass_array_cap {
    return 0xFFFF_FFFF_FFFF_FFFFUL
  }
  if self.limits.max_array_len <= 0 {
    0UL
  } else {
    self.limits.max_array_len.to_uint64()
  }
}

///|
fn Runtime::check_array_len(self : Runtime, n : UInt64) -> Unit raise Throw {
  if n > self.max_allowed_array_len() {
    raise self.range_error("Array length exceeds sandbox limit")
  }
}

///|
fn is_exotic(cls : Byte) -> Bool {
  cls == CLASS_ARRAY ||
  cls == CLASS_STRING ||
  cls == CLASS_ARGUMENTS ||
  cls == CLASS_TYPED_ARRAY ||
  cls == CLASS_PROXY ||
  cls == CLASS_MODULE ||
  cls == CLASS_HOST_EXOTIC ||
  cls == CLASS_HOST_ALL
}

///|
fn Runtime::elem_flags(self : Runtime, o : UInt32) -> UInt32 {
  let h = self.heap[u32i(o)]
  if (h & (HF_FROZEN_ELEMS | HF_SEALED_ELEMS)) == 0UL {
    return PLAIN
  }
  if (h & HF_FROZEN_ELEMS) != 0UL {
    ENUMERABLE
  } else {
    ENUMERABLE | WRITABLE
  }
}

///|
fn Runtime::ordinary_get_own(
  self : Runtime,
  o : UInt32,
  key : Key,
) -> Desc? {
  if key.is_index() {
    let list = self.elems(o)
    if key.ix() < self.list_cap(list) {
      let v = self.list_get(list, key.ix())
      if !v.is_empty() {
        return Some(Desc::data(v, self.elem_flags(o)))
      }
    }
    if (self.shapes[u32i(self.shape_of(o))].flags & SF_INDEXES) == b'\x00' {
      return None
    }
  }
  if (self.heap[u32i(o)] & HF_LAZY) != 0UL {
    self.unlazy(o)
  }
  let shape = self.shape_of(o)
  let pos = self.find_prop(shape, key)
  if pos == NIL {
    return None
  }
  let p = self.prop_at(shape, pos)
  let v = self.val(self.slot_at(o, shape, p.slot))
  if (p.flags & ACCESSOR) != 0U {
    return Some(
      Desc::accessor(
        self.val(v.ix() + 1U),
        self.val(v.ix() + 2U),
        p.flags & 6U,
      ),
    )
  }
  Some(Desc::data(v, p.flags & 7U))
}

///|
fn Runtime::get_own(
  self : Runtime,
  o : UInt32,
  key : Key,
) -> Desc? raise Throw {
  let cls = self.kind_of(o)
  if cls == CLASS_PROXY && self.proxy_visible(key) {
    return self.proxy_own(o, key)
  }
  if cls == CLASS_MODULE {
    return self.module_get(o, key)
  }
  if cls == CLASS_TYPED_ARRAY {
    match self.typed_index(key) {
      Some(i) => {
        let v = self.typed_read(Value::object(o), i)
        if !v.is_undefined() && self.immutable_view(Value::object(o)) {
          return Some(Desc::data(v, ENUMERABLE))
        }
        return if v.is_undefined() { None } else { Some(Desc::data(v, PLAIN)) }
      }
      None => ()
    }
  } else if cls == CLASS_ARRAY {
    if key.bits == sym_length.bits {
      let f = if (self.heap[u32i(o)] & HF_FIXED_LENGTH) != 0UL {
        0U
      } else {
        WRITABLE
      }
      return Some(Desc::data(self.val(o + 2U), f))
    }
  } else if cls == CLASS_STRING {
    let s = self.val(o + 2U)
    if key.bits == sym_length.bits {
      return Some(Desc::data(Value::uint(self.str_len(s).to_uint64()), 0U))
    }
    if key.is_index() && key.ix() < self.str_len(s) {
      let c = self.chars(s)
      return Some(Desc::data(self.str_unit(self.unit(c, key.ix())), ENUMERABLE))
    }
  } else if cls == CLASS_ARGUMENTS {
    let slot = self.arg_slot(o, key)
    if slot != 0U {
      let v = self.val(slot)
      match self.ordinary_get_own(o, key) {
        Some(d) => {
          d.value = v
          return Some(d)
        }
        None => return None
      }
    }
  } else if cls == CLASS_HOST_EXOTIC || cls == CLASS_HOST_ALL {
    if self.exotic(EXOTIC_GET, o, key, val_empty) {
      return Some(self.desc)
    }
  }
  self.ordinary_get_own(o, key)
}

///|
fn Runtime::arg_slot(self : Runtime, o : UInt32, key : Key) -> UInt32 {
  if !key.is_index() {
    return 0U
  }
  let map = self.val(o + 3U).ix()
  if key.ix() >= self.list_cap(map) {
    return 0U
  }
  let v = self.list_get(map, key.ix())
  if !v.is_string() {
    return 0U
  }
  let scope = self.val(o + 2U).ix()
  let shape = self.shape_of(scope)
  let pos = self.find_prop(shape, { bits: v.bits })
  if pos == NIL {
    return 0U
  }
  self.slot_at(scope, shape, self.prop_at(shape, pos).slot)
}

///|
fn is_lazy_key(key : Key) -> Bool {
  key.bits == sym_length.bits ||
  key.bits == sym_name.bits ||
  key.bits == sym_prototype.bits
}

///|
fn Runtime::get_prop(
  self : Runtime,
  o : UInt32,
  key : Key,
  receiver : Value,
) -> Value raise Throw {
  let mut at = o
  let mut hops = 0
  while true {
    hops = hops + 1
    if hops >= 64 && (hops & 63) == 0 {
      self.poll_work(64UL)
    }
    let cls = self.kind_of(at)
    if cls == CLASS_PROXY && self.proxy_visible(key) {
      return self.proxy_access(at, key, receiver, val_empty)
    }
    if cls == CLASS_TYPED_ARRAY {
      match self.typed_index(key) {
        Some(i) => return self.typed_read(Value::object(at), i)
        None => ()
      }
    }
    if is_exotic(cls) {
      match self.get_own(at, key) {
        Some(d) => {
          if (d.flags & ACCESSOR) == 0U {
            return d.value
          }
          if d.get.is_undefined() {
            return val_undefined
          }
          return self.call(d.get, receiver, [])
        }
        None => ()
      }
    } else {
      if key.is_index() {
        let list = self.elems(at)
        if key.ix() < self.list_cap(list) {
          let v = self.list_get(list, key.ix())
          if !v.is_empty() {
            return v
          }
        }
      }
      if (self.heap[u32i(at)] & HF_LAZY) != 0UL &&
        (cls == CLASS_STATE || is_lazy_key(key)) {
        self.unlazy(at)
      }
      let shape = self.shape_of(at)
      let pos = self.find_prop(shape, key)
      if pos != NIL {
        let p = self.prop_at(shape, pos)
        let v = self.val(self.slot_at(at, shape, p.slot))
        if (p.flags & ACCESSOR) == 0U {
          return v
        }
        let g = self.val(v.ix() + 1U)
        if (key == sym_caller || key == sym_arguments) &&
          g == self.proto(F_THROW_TYPE_ERROR) &&
          at == self.proto(P_FUNCTION).ix() {
          if key == sym_caller {
            match self.sloppy_caller(receiver) {
              Some(caller) => return caller
              None => ()
            }
          } else {
            match self.sloppy_arguments(receiver) {
              Some(args) => return args
              None => ()
            }
          }
        }
        if g.is_undefined() {
          return val_undefined
        }
        return self.call(g, receiver, [])
      }
    }
    at = self.shapes[u32i(self.shape_of(at))].proto
    if at == 0U {
      return val_undefined
    }
  }
  val_undefined
}

///|
fn Runtime::has_prop(
  self : Runtime,
  o : UInt32,
  key : Key,
) -> Bool raise Throw {
  let mut at = o
  let mut hops = 0
  while true {
    hops = hops + 1
    if hops >= 64 && (hops & 63) == 0 {
      self.poll_work(64UL)
    }
    let cls = self.kind_of(at)
    if cls == CLASS_MODULE {
      return self.module_has(at, key)
    }
    if cls == CLASS_PROXY && self.proxy_visible(key) {
      return self.proxy_has_delete(at, key, false)
    }
    if cls == CLASS_TYPED_ARRAY {
      match self.typed_index(key) {
        Some(i) => return i < self.typed_length(Value::object(at))
        None => ()
      }
    }
    if !key.is_index() && !is_exotic(cls) && (self.heap[u32i(at)] & HF_LAZY) == 0UL {
      let shape = self.shape_of(at)
      if self.find_prop(shape, key) != NIL {
        return true
      }
      at = self.shapes[u32i(shape)].proto
    } else {
      if self.get_own(at, key) is Some(_) {
        return true
      }
      at = self.shapes[u32i(self.shape_of(at))].proto
    }
    if at == 0U {
      return false
    }
  }
  false
}

///|
fn Runtime::set_prop(
  self : Runtime,
  o : UInt32,
  key : Key,
  v : Value,
  receiver : Value,
) -> Bool raise Throw {
  if receiver == Value::object(o) &&
    self.kind_of(o) == CLASS_HOST_EXOTIC &&
    self.exotic(EXOTIC_SET, o, key, v) {
    return self.ret != val_false
  }
  let mut at = o
  let mut hops = 0
  while true {
    hops = hops + 1
    if hops >= 64 && (hops & 63) == 0 {
      self.poll_work(64UL)
    }
    let cls = self.kind_of(at)
    if cls == CLASS_MODULE {
      return false
    }
    if cls == CLASS_PROXY && self.proxy_visible(key) {
      return self.proxy_access(at, key, receiver, v) == val_true
    }
    if cls == CLASS_TYPED_ARRAY {
      match self.typed_index(key) {
        Some(i) => {
          if self.immutable_view(Value::object(at)) {
            return false
          }
          if receiver == Value::object(at) {
            self.typed_write(receiver, i, v)
            return true
          }
          if i >= self.typed_length(Value::object(at)) {
            return true
          }
        }
        None => ()
      }
    }
    if is_exotic(cls) ||
      (self.heap[u32i(at)] & HF_LAZY) != 0UL ||
      (key.is_index() && at != receiver.ix()) {
      match self.get_own(at, key) {
        Some(d) => return self.set_found(d, key, v, receiver, at)
        None => ()
      }
    } else {
      if key.is_index() {
        let list = self.elems(at)
        if key.ix() < self.list_cap(list) &&
          !self.list_get(list, key.ix()).is_empty() {
          if (self.heap[u32i(at)] & HF_FROZEN_ELEMS) != 0UL {
            return false
          }
          self.list_set(list, key.ix(), v)
          return true
        }
      }
      let shape = self.shape_of(at)
      let pos = self.find_prop(shape, key)
      if pos != NIL {
        let p = self.prop_at(shape, pos)
        let slot = self.slot_at(at, shape, p.slot)
        if (p.flags & ACCESSOR) != 0U {
          let s = self.val(self.val(slot).ix() + 2U)
          if s.is_undefined() {
            return false
          }
          let _ = self.call(s, receiver, [v])
          return true
        }
        if (p.flags & WRITABLE) == 0U {
          return false
        }
        if receiver.is_object() && receiver.ix() == at {
          self.set_val(slot, v)
          return true
        }
        return self.put_on_receiver(key, v, receiver)
      }
    }
    at = self.shapes[u32i(self.shape_of(at))].proto
    if at == 0U {
      return self.put_on_receiver(key, v, receiver)
    }
  }
  false
}

///|
fn Runtime::set_found(
  self : Runtime,
  d : Desc,
  key : Key,
  v : Value,
  receiver : Value,
  at : UInt32,
) -> Bool raise Throw {
  if (d.flags & ACCESSOR) != 0U {
    if d.set.is_undefined() {
      return false
    }
    let _ = self.call(d.set, receiver, [v])
    return true
  }
  if (d.flags & WRITABLE) == 0U {
    return false
  }
  if receiver.is_object() &&
    receiver.ix() == at &&
    self.kind_of(at) != CLASS_HOST_EXOTIC {
    return self.define_own(at, key, {
      value: v,
      get: val_undefined,
      set: val_undefined,
      flags: HAS_VALUE,
    })
  }
  self.put_on_receiver(key, v, receiver)
}

///|
fn Runtime::put_on_receiver(
  self : Runtime,
  key : Key,
  v : Value,
  receiver : Value,
) -> Bool raise Throw {
  if !receiver.is_object() {
    return false
  }
  let r = receiver.ix()
  let cls = self.kind_of(r)
  if !is_exotic(cls) &&
    (self.heap[u32i(r)] & HF_LAZY) == 0UL &&
    !key.is_index() {
    let shape = self.shape_of(r)
    if self.find_prop(shape, key) == NIL {
      if (self.shapes[u32i(shape)].flags & SF_NO_EXTEND) != b'\x00' {
        return false
      }
      self.add_prop(r, key, PLAIN, v)
      return true
    }
  }
  if cls == CLASS_ARRAY &&
    key.is_index() &&
    (self.heap[u32i(r)] & HF_NO_EXTEND) == 0UL {
    if self.ordinary_get_own(r, key) is None {
      return self.array_add(r, key.ix(), v)
    }
  }
  match self.get_own(r, key) {
    Some(d) => {
      if (d.flags & ACCESSOR) != 0U || (d.flags & WRITABLE) == 0U {
        return false
      }
      return self.define_own(r, key, {
        value: v,
        get: val_undefined,
        set: val_undefined,
        flags: HAS_VALUE,
      })
    }
    None => ()
  }
  self.define_own(r, key, Desc::data(v, PLAIN))
}

///|
fn Runtime::array_add(
  self : Runtime,
  o : UInt32,
  i : UInt32,
  v : Value,
) -> Bool raise Throw {
  let len = self.array_len(o)
  if i >= len {
    if (self.heap[u32i(o)] & HF_FIXED_LENGTH) != 0UL {
      return false
    }
    self.check_array_len(i.to_uint64() + 1UL)
    self.set_array_len(o, i + 1U)
  }
  self.add_elem(o, i, v, PLAIN)
  true
}

///|
fn Runtime::push_elem(
  self : Runtime,
  o : UInt32,
  i : UInt32,
  v : Value,
) -> Unit {
  self.add_elem(o, i, v, PLAIN)
}

///|
fn Runtime::add_elem(
  self : Runtime,
  o : UInt32,
  i : UInt32,
  v : Value,
  flags : UInt32,
) -> Unit {
  let list = self.elems(o)
  let cap = self.list_cap(list)
  if flags == PLAIN &&
    i < cap &&
    (self.heap[u32i(o)] & (HF_FROZEN_ELEMS | HF_SEALED_ELEMS)) == 0UL {
    self.list_set(list, i, v)
    if (self.heap[u32i(o)] & HF_PROTO) != 0UL {
      self.index_protos = true
    }
    return
  }
  self.add_elem_slow(o, i, v, flags)
}

///|
fn Runtime::add_elem_slow(
  self : Runtime,
  o : UInt32,
  i : UInt32,
  v : Value,
  flags : UInt32,
) -> Unit {
  let list = self.elems(o)
  let cap = self.list_cap(list)
  if (self.heap[u32i(o)] & HF_PROTO) != 0UL {
    self.index_protos = true
  }
  let dense = flags == PLAIN &&
    (self.heap[u32i(o)] & (HF_FROZEN_ELEMS | HF_SEALED_ELEMS)) == 0UL &&
    (self.shapes[u32i(self.shape_of(o))].flags & SF_INDEXES) == b'\x00'
  let near = if self.kind_of(o) == CLASS_ARRAY {
    cap + 1024U
  } else {
    cap * 2U + 32U
  }
  if dense &&
    i < 0x0800_0000U &&
    (i <= near || (i / 8U < cap && self.filled(list) > i / 8U)) {
    let grown = if i < 4U { 4U } else { cap + cap / 2U + 1U }
    let need = if i + 1U > grown { i + 1U } else { grown }
    let to = self.grow_list(list, need)
    self.set_elems(o, to)
    self.list_set(to, i, v)
    return
  }
  self.add_prop(o, Key::index(i), flags, v)
}

///|
fn Runtime::filled(self : Runtime, list : UInt32) -> UInt32 {
  let mut n = 0U
  let cap = self.list_cap(list)
  for i = 0U; i < cap; i = i + 1U {
    if !self.list_get(list, i).is_empty() {
      n = n + 1U
    }
  }
  n
}

///|
fn Runtime::undense(self : Runtime, o : UInt32) -> Unit {
  let list = self.elems(o)
  let flags = self.elem_flags(o)
  self.set_elems(o, 0U)
  self.heap[u32i(o)] = self.heap[u32i(o)] &
    (HF_FROZEN_ELEMS | HF_SEALED_ELEMS).lnot()
  let cap = self.list_cap(list)
  for i = 0U; i < cap; i = i + 1U {
    let v = self.list_get(list, i)
    if !v.is_empty() {
      self.add_prop(o, Key::index(i), flags, v)
    }
  }
  self.make_dict(o)
  let s = self.shape_of(o)
  self.shapes[u32i(s)].flags = self.shapes[u32i(s)].flags | SF_INDEXES
}

///|
fn Runtime::define_own(
  self : Runtime,
  o : UInt32,
  key : Key,
  d : Desc,
) -> Bool raise Throw {
  let cls = self.kind_of(o)
  if cls == CLASS_PROXY && self.proxy_visible(key) {
    return self.proxy_define(o, key, d)
  }
  if cls == CLASS_MODULE {
    let cur = match self.get_own(o, key) {
      Some(c) => c
      None => return false
    }
    if (d.flags & HAS_WRITABLE) != 0U &&
      ((d.flags ^ cur.flags) & WRITABLE) != 0U {
      return false
    }
    if (d.flags & HAS_VALUE) != 0U && !self.same_value(d.value, cur.value) {
      return false
    }
    return self.compatible(cur, d)
  }
  if cls == CLASS_TYPED_ARRAY {
    match self.typed_index(key) {
      Some(i) => return self.typed_define(Value::object(o), i, d)
      None => ()
    }
  } else if cls == CLASS_ARRAY {
    if key.bits == sym_length.bits {
      return self.define_length(o, d)
    }
    if key.is_index() {
      let len = self.array_len(o)
      if key.ix() >= len {
        if (self.heap[u32i(o)] & HF_FIXED_LENGTH) != 0UL {
          return false
        }
        self.check_array_len(key.ix().to_uint64() + 1UL)
        if !self.ordinary_define(o, key, d) {
          return false
        }
        self.set_array_len(o, key.ix() + 1U)
        return true
      }
    }
  } else if cls == CLASS_STRING {
    match self.get_own(o, key) {
      Some(cur) =>
        if (cur.flags & CONFIGURABLE) == 0U &&
          self.ordinary_get_own(o, key) is None {
          return self.compatible(cur, d)
        }
      None => ()
    }
  } else if cls == CLASS_ARGUMENTS {
    return self.define_argument(o, key, d)
  } else if cls == CLASS_HOST_EXOTIC || cls == CLASS_HOST_ALL {
    self.desc = d
    if self.exotic(EXOTIC_DEFINE, o, key, d.value) {
      return self.ret.bits != val_false.bits
    }
  }
  self.ordinary_define(o, key, d)
}

///|
fn Runtime::compatible(self : Runtime, cur : Desc, d : Desc) -> Bool {
  if (cur.flags & CONFIGURABLE) != 0U {
    return true
  }
  if (d.flags & HAS_CONFIGURABLE) != 0U && (d.flags & CONFIGURABLE) != 0U {
    return false
  }
  if (d.flags & HAS_ENUMERABLE) != 0U &&
    ((d.flags ^ cur.flags) & ENUMERABLE) != 0U {
    return false
  }
  if !d.is_accessor() && !d.is_data() {
    return true
  }
  if d.is_accessor() != ((cur.flags & ACCESSOR) != 0U) {
    return false
  }
  if (cur.flags & ACCESSOR) != 0U {
    if (d.flags & HAS_GET) != 0U && d.get != cur.get {
      return false
    }
    if (d.flags & HAS_SET) != 0U && d.set != cur.set {
      return false
    }
    return true
  }
  if (cur.flags & WRITABLE) != 0U {
    return true
  }
  if (d.flags & HAS_WRITABLE) != 0U && (d.flags & WRITABLE) != 0U {
    return false
  }
  if (d.flags & HAS_VALUE) != 0U && !self.same_value(d.value, cur.value) {
    return false
  }
  true
}

///|
fn Runtime::ordinary_define(
  self : Runtime,
  o : UInt32,
  key : Key,
  d : Desc,
) -> Bool {
  let cur = match self.ordinary_get_own(o, key) {
    Some(c) => c
    None => {
      if (self.heap[u32i(o)] & HF_NO_EXTEND) != 0UL {
        return false
      }
      let flags = d.flags & 7U
      if d.is_accessor() {
        let pair = self.new_accessor(d.get, d.set)
        self.add_prop(o, key, (flags & 6U) | ACCESSOR, Value::cell(pair))
        return true
      }
      if key.is_index() {
        self.add_elem(o, key.ix(), d.value, flags)
      } else {
        self.add_prop(o, key, flags, d.value)
      }
      return true
    }
  }
  if !self.compatible(cur, d) {
    return false
  }
  let mut mask = 0U
  if (d.flags & HAS_ENUMERABLE) != 0U {
    mask = mask | ENUMERABLE
  }
  if (d.flags & HAS_CONFIGURABLE) != 0U {
    mask = mask | CONFIGURABLE
  }
  let mut flags = (cur.flags & 6U & mask.lnot()) | (d.flags & mask)
  let mut value = cur.value
  if d.is_accessor() {
    let get = if (d.flags & HAS_GET) != 0U { d.get } else { cur.get }
    let set = if (d.flags & HAS_SET) != 0U { d.set } else { cur.set }
    value = Value::cell(self.new_accessor(get, set))
    flags = flags | ACCESSOR
  } else if (cur.flags & ACCESSOR) != 0U && !d.is_data() {
    value = Value::cell(self.new_accessor(cur.get, cur.set))
    flags = flags | ACCESSOR
  } else {
    if (d.flags & HAS_VALUE) != 0U {
      value = d.value
    } else if (cur.flags & ACCESSOR) != 0U {
      value = val_undefined
    }
    let w = if (d.flags & HAS_WRITABLE) != 0U {
      d.flags & WRITABLE
    } else {
      cur.flags & WRITABLE
    }
    flags = flags | w
  }
  if key.is_index() {
    let list = self.elems(o)
    if key.ix() < self.list_cap(list) &&
      !self.list_get(list, key.ix()).is_empty() {
      if flags == self.elem_flags(o) {
        self.list_set(list, key.ix(), value)
        return true
      }
      self.undense(o)
    }
  }
  let pos = self.find_prop(self.shape_of(o), key)
  self.set_prop_flags(o, pos, flags)
  let shape = self.shape_of(o)
  let at = self.slot_at(o, shape, self.prop_at(shape, pos).slot)
  self.set_val(at, value)
  true
}

///|
fn Runtime::define_argument(
  self : Runtime,
  o : UInt32,
  key : Key,
  d : Desc,
) -> Bool {
  let slot = self.arg_slot(o, key)
  if slot == 0U {
    return self.ordinary_define(o, key, d)
  }
  let e : Desc = { value: d.value, get: d.get, set: d.set, flags: d.flags }
  if d.is_data() &&
    (d.flags & HAS_VALUE) == 0U &&
    (d.flags & HAS_WRITABLE) != 0U &&
    (d.flags & WRITABLE) == 0U {
    e.value = self.val(slot)
    e.flags = e.flags | HAS_VALUE
  }
  if !self.ordinary_define(o, key, e) {
    return false
  }
  let map = self.val(o + 3U).ix()
  if d.is_accessor() {
    self.list_set(map, key.ix(), val_empty)
  } else {
    if (d.flags & HAS_VALUE) != 0U {
      self.set_val(slot, d.value)
    }
    if (d.flags & HAS_WRITABLE) != 0U && (d.flags & WRITABLE) == 0U {
      self.list_set(map, key.ix(), val_empty)
    }
  }
  true
}

///|
fn Runtime::define_length(
  self : Runtime,
  o : UInt32,
  d : Desc,
) -> Bool raise Throw {
  let old = self.array_len(o)
  let mut n = old
  if (d.flags & HAS_VALUE) != 0U {
    let x = self.to_uint32(d.value)
    let y = self.to_number(d.value)
    if x.to_double() != y {
      raise self.range_error("Invalid array length")
    }
    self.check_array_len(x.to_uint64())
    n = x
  }
  let fixed = (self.heap[u32i(o)] & HF_FIXED_LENGTH) != 0UL
  let cur = Desc::data(
    Value::uint(self.array_len(o).to_uint64()),
    if fixed { 0U } else { WRITABLE },
  )
  let e : Desc = { value: d.value, get: d.get, set: d.set, flags: d.flags }
  if (d.flags & HAS_VALUE) != 0U {
    e.value = Value::uint(n.to_uint64())
  }
  if !self.compatible(cur, e) {
    return false
  }
  let mut ok = true
  if n != self.array_len(o) {
    ok = self.truncate_array(o, n)
  }
  if (d.flags & HAS_WRITABLE) != 0U && (d.flags & WRITABLE) == 0U {
    self.heap[u32i(o)] = self.heap[u32i(o)] | HF_FIXED_LENGTH
  }
  ok
}

///|
fn Runtime::truncate_array(self : Runtime, o : UInt32, n : UInt32) -> Bool {
  let old = self.array_len(o)
  if n < old {
    let list = self.elems(o)
    let cap = self.list_cap(list)
    if (self.heap[u32i(o)] & (HF_FROZEN_ELEMS | HF_SEALED_ELEMS)) != 0UL {
      let mut i = if cap < old { cap } else { old }
      while i > n {
        if !self.list_get(list, i - 1U).is_empty() {
          self.set_array_len(o, i)
          return false
        }
        i = i - 1U
      }
    } else if n < cap {
      if cap > 64U && n < cap / 4U {
        let keep = (n + 1U) | 1U
        self.heap[u32i(list)] = (
            self.heap[u32i(list)] & 0xFFFF_FFFF_0000_0000UL
          ) |
          keep.to_uint64()
        self.retire(list + keep + 1U, list + 1U + cap)
        for i = n; i < keep; i = i + 1U {
          self.list_set(list, i, val_empty)
        }
      } else {
        let lim = if cap < old { cap } else { old }
        for i = n; i < lim; i = i + 1U {
          self.list_set(list, i, val_empty)
        }
      }
    }
    if (self.shapes[u32i(self.shape_of(o))].flags & SF_INDEXES) != b'\x00' {
      let doomed : Array[UInt32] = []
      let shape = self.shape_of(o)
      let cnt = self.shapes[u32i(shape)].count
      for i = 0U; i < cnt; i = i + 1U {
        let k : Key = { bits: self.prop_at(shape, i).key }
        if k.bits != 0UL && k.is_index() && k.ix() >= n {
          doomed.push(k.ix())
        }
      }
      doomed.sort()
      let mut i = doomed.length()
      while i > 0 {
        i = i - 1
        let pos = self.find_prop(self.shape_of(o), Key::index(doomed[i]))
        if (self.prop_at(self.shape_of(o), pos).flags & CONFIGURABLE) == 0U {
          self.set_array_len(o, doomed[i] + 1U)
          return false
        }
        self.remove_prop(o, pos)
      }
    }
  }
  self.set_array_len(o, n)
  true
}

///|
fn Runtime::delete_own(
  self : Runtime,
  o : UInt32,
  key : Key,
) -> Bool raise Throw {
  let cls = self.kind_of(o)
  if cls == CLASS_PROXY && self.proxy_visible(key) {
    return self.proxy_has_delete(o, key, true)
  }
  if cls == CLASS_MODULE {
    return !self.module_has(o, key)
  }
  if cls == CLASS_TYPED_ARRAY {
    match self.typed_index(key) {
      Some(i) => return i >= self.typed_length(Value::object(o))
      None => ()
    }
  } else if cls == CLASS_ARRAY {
    if key.bits == sym_length.bits {
      return false
    }
  } else if cls == CLASS_ERROR {
    if key == sym_stack &&
      !self.proto(F_STACK_SET).is_undefined() &&
      self.get_own(o, key) is None {
      self.set_hidden(Value::object(o), 0U, val_undefined)
    }
  } else if cls == CLASS_STRING {
    match self.get_own(o, key) {
      Some(d) =>
        if (d.flags & CONFIGURABLE) == 0U {
          return false
        }
      None => ()
    }
  } else if cls == CLASS_ARGUMENTS {
    if !self.ordinary_delete(o, key) {
      return false
    }
    if self.arg_slot(o, key) != 0U {
      let map = self.val(o + 3U).ix()
      self.list_set(map, key.ix(), val_empty)
    }
    return true
  } else if cls == CLASS_HOST_EXOTIC || cls == CLASS_HOST_ALL {
    if self.exotic(EXOTIC_DELETE, o, key, val_empty) {
      return self.ret.bits != val_false.bits
    }
  }
  self.ordinary_delete(o, key)
}

///|
fn Runtime::ordinary_delete(self : Runtime, o : UInt32, key : Key) -> Bool {
  if key.is_index() {
    let list = self.elems(o)
    if key.ix() < self.list_cap(list) &&
      !self.list_get(list, key.ix()).is_empty() {
      if (self.heap[u32i(o)] & (HF_FROZEN_ELEMS | HF_SEALED_ELEMS)) != 0UL {
        return false
      }
      self.list_set(list, key.ix(), val_empty)
      return true
    }
  }
  if (self.heap[u32i(o)] & HF_LAZY) != 0UL {
    self.unlazy(o)
  }
  let shape = self.shape_of(o)
  let pos = self.find_prop(shape, key)
  if pos == NIL {
    return true
  }
  if (self.prop_at(shape, pos).flags & CONFIGURABLE) == 0U {
    return false
  }
  self.remove_prop(o, pos)
  true
}

///|
fn Runtime::index_keys(self : Runtime, n : UInt64) -> Array[Key] raise Throw {
  self.check_array_len(n)
  if n > self.heap_limit / 32UL {
    raise self.range_error("Too many keys")
  }
  if n >= 64UL {
    self.poll_work(n / 8UL)
  }
  let cnt = n.to_int()
  let out : Array[Key] = Array(capacity=cnt + 1)
  for i = 0; i < cnt; i = i + 1 {
    if i > 0 && (i & 1023) == 0 {
      self.poll_work(128UL)
    }
    out.push(Key::index(i2u32(i)))
  }
  out
}

///|
fn Runtime::own_keys(self : Runtime, o : UInt32) -> Array[Key] raise Throw {
  let cls = self.kind_of(o)
  if cls == CLASS_PROXY {
    return self.proxy_keys(o)
  }
  let mut out : Array[Key] = []
  if cls == CLASS_MODULE {
    return self.module_keys(o)
  } else if cls == CLASS_TYPED_ARRAY {
    out = self.index_keys(self.typed_length(Value::object(o)))
  } else if cls == CLASS_STRING {
    out = self.index_keys(self.str_len(self.val(o + 2U)).to_uint64())
  } else if cls == CLASS_HOST_EXOTIC || cls == CLASS_HOST_ALL {
    self.keys.clear()
    let _ = self.exotic(EXOTIC_KEYS, o, Key::index(0U), val_empty)
    out = self.keys
    self.keys = []
  }
  if (self.heap[u32i(o)] & HF_LAZY) != 0UL {
    self.unlazy(o)
  }
  let list = self.elems(o)
  let cap = self.list_cap(list)
  for i = 0U; i < cap; i = i + 1U {
    if i > 0U && (i & 1023U) == 0U {
      self.poll_work(128UL)
    }
    if !self.list_get(list, i).is_empty() {
      out.push(Key::index(i))
    }
  }
  let shape = self.shape_of(o)
  let count = self.shapes[u32i(shape)].count
  if (self.shapes[u32i(shape)].flags & SF_INDEXES) != b'\x00' {
    let start = out.length()
    for i = 0U; i < count; i = i + 1U {
      if i > 0U && (i & 1023U) == 0U {
        self.poll_work(128UL)
      }
      let k : Key = { bits: self.prop_at(shape, i).key }
      if k.bits != 0UL && k.is_index() {
        out.push(k)
      }
    }
    if start > 0 || out.length() > 1 {
      out.sort_by(fn(a, b) { a.bits.compare(b.bits) })
    }
  }
  if cls == CLASS_ARRAY || cls == CLASS_STRING {
    out.push(sym_length)
  }
  let mut symbols = false
  for i = 0U; i < count; i = i + 1U {
    if i > 0U && (i & 1023U) == 0U {
      self.poll_work(128UL)
    }
    let k : Key = { bits: self.prop_at(shape, i).key }
    if k.is_string() {
      out.push(k)
    } else if k.is_symbol() {
      symbols = true
    }
  }
  if symbols {
    for i = 0U; i < count; i = i + 1U {
      if i > 0U && (i & 1023U) == 0U {
        self.poll_work(128UL)
      }
      let k : Key = { bits: self.prop_at(shape, i).key }
      if k.is_symbol() && (self.heap[u32i(k.ix())] & HF_PRIVATE) == 0UL {
        out.push(k)
      }
    }
  }
  out
}

///|
fn Runtime::proto_of(self : Runtime, o : UInt32) -> Value raise Throw {
  if self.kind_of(o) == CLASS_PROXY {
    return self.proxy_proto(o, val_empty)
  }
  let p = self.shapes[u32i(self.shape_of(o))].proto
  if p == 0U {
    val_null
  } else {
    Value::object(p)
  }
}

///|
fn Runtime::set_proto_of(
  self : Runtime,
  o : UInt32,
  proto : Value,
) -> Bool raise Throw {
  if self.kind_of(o) == CLASS_PROXY {
    return self.proxy_proto(o, proto) == val_true
  }
  let p = if proto.is_object() { proto.ix() } else { 0U }
  if self.shapes[u32i(self.shape_of(o))].proto == p {
    return true
  }
  if (self.heap[u32i(o)] & HF_NO_EXTEND) != 0UL ||
    self.kind_of(o) == CLASS_MODULE ||
    o == self.proto(P_OBJECT).ix() {
    return false
  }
  let mut q = p
  let mut hops = 0
  while q != 0U {
    hops = hops + 1
    if hops >= 64 && (hops & 63) == 0 {
      self.poll_work(64UL)
    }
    if q == o {
      return false
    }
    if self.kind_of(q) == CLASS_PROXY {
      break
    }
    q = self.shapes[u32i(self.shape_of(q))].proto
  }
  self.change_proto(o, p)
  true
}

///|
fn Runtime::is_extensible(self : Runtime, o : UInt32) -> Bool raise Throw {
  if self.kind_of(o) == CLASS_PROXY {
    return self.proxy_extensible(o, false)
  }
  (self.heap[u32i(o)] & HF_NO_EXTEND) == 0UL
}

///|
fn Runtime::prevent_extensions(self : Runtime, o : UInt32) -> Bool raise Throw {
  if self.kind_of(o) == CLASS_PROXY {
    return self.proxy_extensible(o, true)
  }
  if self.kind_of(o) == CLASS_TYPED_ARRAY {
    let buffer = self.val(o + 2U)
    if !self.hidden(buffer, 1U).is_undefined() &&
      (self.hidden(buffer, 2U) != val_true || self.val(o + 4U).is_undefined()) {
      return false
    }
  }
  if (self.heap[u32i(o)] & HF_LAZY) != 0UL {
    self.unlazy(o)
  }
  self.stop_extending(o)
  true
}

///|
fn Runtime::lock_elems(self : Runtime, o : UInt32, freeze : Bool) -> Unit {
  let flag = if freeze {
    HF_FROZEN_ELEMS | HF_SEALED_ELEMS
  } else {
    HF_SEALED_ELEMS
  }
  self.heap[u32i(o)] = self.heap[u32i(o)] | flag
}
