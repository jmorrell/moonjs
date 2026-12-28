// ArrayBuffer, SharedArrayBuffer, DataView, and TypedArray backing stores and views.
// Ported from .upstream/blood-browser/pkg/engine/js/typed.blood.
//
// Buffer slots: 0=backing store index (negative once detached; raw non-int for shared alias),
//   1=optional maximum byte length (undefined = fixed), 2=shared flag, 3=immutable/waiters/owner.
// View slots: 0=buffer, 1=byte offset, 2=byte length (undefined = length-tracking), 3=element kind.

///|
let typed_names : ReadOnlyArray[String] = [
  "Int8Array", "Uint8Array", "Uint8ClampedArray", "Int16Array", "Uint16Array",
  "Int32Array", "Uint32Array", "BigInt64Array", "BigUint64Array",
  "Float16Array", "Float32Array", "Float64Array",
]

///|
let typed_view_suffixes : ReadOnlyArray[String] = [
  "Int8", "Uint8", "", "Int16", "Uint16", "Int32", "Uint32", "BigInt64",
  "BigUint64", "Float16", "Float32", "Float64",
]

///|
let typed_widths : ReadOnlyArray[UInt64] = [
  1UL, 1UL, 1UL, 2UL, 2UL, 4UL, 4UL, 8UL, 8UL, 2UL, 4UL, 8UL,
]

///|
fn is_big_type(kind : UInt32) -> Bool {
  kind == 7U || kind == 8U
}

///|
fn load_u16_le(b : Array[Byte], at : Int) -> UInt32 {
  b[at].to_uint() | (b[at + 1].to_uint() << 8)
}

///|
fn load_u32_le(b : Array[Byte], at : Int) -> UInt32 {
  b[at].to_uint() |
  (b[at + 1].to_uint() << 8) |
  (b[at + 2].to_uint() << 16) |
  (b[at + 3].to_uint() << 24)
}

///|
fn load_u64_le(b : Array[Byte], at : Int) -> UInt64 {
  load_u32_le(b, at).to_uint64() | (load_u32_le(b, at + 4).to_uint64() << 32)
}

///|
fn store_u32_le(b : Array[Byte], at : Int, v : UInt32) -> Unit {
  b[at] = v.to_byte()
  b[at + 1] = (v >> 8).to_byte()
  b[at + 2] = (v >> 16).to_byte()
  b[at + 3] = (v >> 24).to_byte()
}

///|
fn Runtime::install_typed(self : Runtime) -> Unit {
  let m = self.add_mod({ f: typed_dispatch })
  for i = 0U; i < 2U; i = i + 1U {
    let p = self.proto(P_ARRAY_BUFFER + i)
    let name = if i == 0U { "ArrayBuffer" } else { "SharedArrayBuffer" }
    let ctor = self.new_ctor(m, i, name, 1U, p)
    self.define_global(name, ctor)
    self.set_tag(p, name)
    self.install(ctor, m, [def_getter("@@species", 2U)])
    self.install(p, m, [
      def_getter("byteLength", 4U + 10U * i),
      def_getter("maxByteLength", 5U + 10U * i),
      def_getter(if i == 0U { "resizable" } else { "growable" }, 6U + 10U * i),
      def_method(if i == 0U { "resize" } else { "grow" }, 7U + 10U * i, len=1U),
      def_method("slice", 8U + 10U * i, len=2U),
    ])
    if i == 0U {
      self.install(ctor, m, [def_method("isView", 3U, len=1U)])
      self.install(p, m, [
        def_getter("detached", 9U),
        def_method("transfer", 10U),
        def_method("transferToFixedLength", 11U),
        def_getter("immutable", 12U),
        def_method("sliceToImmutable", 13U, len=2U),
        def_method("transferToImmutable", 19U),
      ])
    }
  }
  let dv = self.proto(P_DATA_VIEW)
  let dv_ctor = self.new_ctor(m, 20U, "DataView", 1U, dv)
  self.define_global("DataView", dv_ctor)
  self.set_tag(dv, "DataView")
  self.install(dv, m, [
    def_getter("buffer", 21U),
    def_getter("byteOffset", 22U),
    def_getter("byteLength", 23U),
  ])
  let common = self.proto(P_TYPED_ARRAY)
  let base = self.new_ctor(m, 70U, "TypedArray", 0U, common)
  self.install(base, m, [
    def_getter("@@species", 2U),
    def_method("from", 71U, len=1U),
    def_method("of", 72U),
  ])
  self.install(common, m, [
    def_getter("buffer", 73U),
    def_getter("byteOffset", 74U),
    def_getter("byteLength", 75U),
    def_getter("length", 76U),
    def_getter("@@toStringTag", 77U),
  ])
  let size_key = self.key("BYTES_PER_ELEMENT")
  for i = 0U; i < 12U; i = i + 1U {
    let idx = u32i(i)
    let name = typed_names[idx]
    let p = self.proto(P_INT8_ARRAY + i)
    self.change_proto(p.ix(), common.ix())
    let f = self.new_ctor(m, 50U + i, name, 3U, p)
    self.change_proto(f.ix(), base.ix())
    self.define_global(name, f)
    if i == 1U {
      self.install_byte_encoding(f, p, m)
    }
    let width = Value::uint(typed_widths[idx])
    self.define_flags(p, size_key, width, 0U)
    self.define_flags(f, size_key, width, 0U)
    if i != 2U {
      let suffix = typed_view_suffixes[idx]
      self.install(dv, m, [
        def_method("get\{suffix}", 24U + i, len=1U),
        def_method("set\{suffix}", 36U + i, len=2U),
      ])
    }
  }
  self.install_typed_methods(common, m)
}

///|
fn typed_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let v = try {
    rt.typed_call(id, { base, argc })
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
fn Runtime::typed_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  if id >= 120U {
    return self.byte_encoding(id, a)
  }
  if id < 20U {
    return self.buffer_call(id, a)
  }
  if id < 50U {
    return self.data_view_call(id, a)
  }
  if id < 62U {
    return self.typed_ctor(id - 50U, a)
  }
  if id == 70U {
    raise self.type_error("Abstract TypedArray constructor")
  }
  if id >= 73U && id <= 77U {
    let v = self.this_val(a)
    if self.class_of(v) != CLASS_TYPED_ARRAY {
      if id == 77U {
        return val_undefined
      }
      raise self.type_error("Not a typed array")
    }
    if id == 73U {
      return self.hidden(v, 0U)
    }
    let kind = self.hidden(v, 3U).ix()
    if id == 77U {
      return self.str(typed_names[u32i(kind)])
    }
    let span = match self.view_span(v) {
      Some(s) => s
      None => return Value::int(0)
    }
    return Value::uint(
      if id == 74U {
        span.off
      } else if id == 75U {
        span.bytes
      } else {
        span.bytes / typed_widths[u32i(kind)]
      },
    )
  }
  self.typed_method(id, a)
}

///|
fn Runtime::detached(self : Runtime, buffer : Value) -> Bool {
  self.hidden(buffer, 0U).as_int() < 0
}

///|
fn Runtime::buffer_size(self : Runtime, buffer : Value) -> UInt64 {
  if self.detached(buffer) {
    return 0UL
  }
  self.buffers[u32i(self.hidden(buffer, 0U).ix())].length().to_uint64()
}

///|
fn Runtime::check_buffer_size(self : Runtime, n : UInt64) -> Unit raise Throw {
  if n > 0x7FFF_FFFFUL || n > self.heap_limit || self.buffer_bytes + n > self.heap_limit {
    raise self.range_error("Invalid buffer length")
  }
  if self.live_bytes + self.debt + n > self.heap_limit {
    if self.no_gc == 0U {
      self.collect()
    }
    if self.live_bytes + n > self.heap_limit ||
      self.live_bytes + self.debt + n > self.heap_limit {
      raise self.range_error("Invalid buffer length")
    }
  }
}

///|
fn Runtime::new_buffer(
  self : Runtime,
  proto : Value,
  size : UInt64,
  max : Value,
  shared : Bool,
) -> Value raise Throw {
  self.check_buffer_size(size)
  if !max.is_undefined() && max.as_num() > 2147483647.0 {
    raise self.range_error("Unsupported maximum buffer length")
  }
  if !max.is_undefined() && size.to_double() > max.as_num() {
    raise self.range_error("Length exceeds maximum")
  }
  if size >= 64UL {
    self.poll_work((size + 63UL) / 64UL)
  }
  let o = self.new_object_with(proto, CLASS_ARRAY_BUFFER, 4U)
  let index : Int = match self.free_buffers.pop() {
    Some(i) => u32i(i)
    None => {
      self.buffers.push([])
      self.buffer_caps.push(0UL)
      self.buffers.length() - 1
    }
  }
  let buf = Array::make(size.to_int(), b'\x00')
  let cap = buf.capacity().to_uint64()
  let billed = if cap > size { cap } else { size }
  self.buffers[index] = buf
  self.buffer_caps[index] = billed
  self.buffer_bytes = self.buffer_bytes + billed
  self.charge(billed)
  self.set_hidden(o, 0U, Value::int(index))
  self.set_hidden(o, 1U, max)
  self.set_hidden(o, 2U, Value::bool(shared))
  self.set_hidden(o, 3U, val_undefined)
  o
}

///|
fn Runtime::detach_buffer(self : Runtime, o : Value) -> Unit {
  if self.detached(o) {
    return
  }
  let i = u32i(self.hidden(o, 0U).ix())
  let bcap = self.buffer_caps[i]
  self.decr_buffer_bytes(bcap)
  self.buffers[i] = []
  self.buffer_caps[i] = 0UL
  self.resizable_view_max_bytes.remove(i2u32(i))
  self.free_buffers.push(i2u32(i))
  self.set_hidden(o, 0U, Value::int(-1))
}

///|
fn Runtime::copy_buffer(
  self : Runtime,
  dst : Value,
  src : Value,
  start : UInt64,
) -> Unit raise Throw {
  self.copy_buffer_prefix(dst, src, start, 0xFFFF_FFFF_FFFF_FFFFUL)
}

///|
fn Runtime::copy_buffer_prefix(
  self : Runtime,
  dst : Value,
  src : Value,
  start : UInt64,
  limit : UInt64,
) -> Unit raise Throw {
  let from = u32i(self.hidden(src, 0U).ix())
  let to = u32i(self.hidden(dst, 0U).ix())
  let src_buf = self.buffers[from]
  let dst_buf = self.buffers[to]
  let src_len = src_buf.length().to_uint64()
  let avail = if start < src_len { src_len - start } else { 0UL }
  let dst_len = dst_buf.length().to_uint64()
  let mut n = if dst_len < avail { dst_len } else { avail }
  if limit < n {
    n = limit
  }
  if n == 0UL {
    return
  }
  let cnt = n.to_int()
  let off = start.to_int()
  let mut j = 0
  while j < cnt {
    let chunk = if cnt - j > 4096 { 4096 } else { cnt - j }
    self.poll_work(((chunk + 7) / 8).to_uint64())
    for k = 0; k < chunk; k = k + 1 {
      dst_buf[j + k] = src_buf[off + j + k]
    }
    j = j + chunk
  }
}

///|
/// Copy `count` elements from one view to another of the same kind as a block.
/// Returns `false` when element-by-element conversion or overlap handling is needed.
fn Runtime::copy_elements(
  self : Runtime,
  dst : Value,
  to : UInt64,
  src : Value,
  from : UInt64,
  count : UInt64,
) -> Bool raise Throw {
  if self.hidden(dst, 3U) != self.hidden(src, 3U) {
    return false
  }
  let a = match self.view_span(src) {
    Some(s) => s
    None => return false
  }
  let b = match self.view_span(dst) {
    Some(s) => s
    None => return false
  }
  let width = typed_widths[u32i(self.hidden(src, 3U).ix())]
  if a.index == b.index ||
    (from + count) * width > a.bytes ||
    (to + count) * width > b.bytes {
    return false
  }
  if count == 0UL {
    return true
  }
  let src_buf = self.buffers[u32i(a.index)]
  let dst_buf = self.buffers[u32i(b.index)]
  let src_off = (a.off + from * width).to_int()
  let dst_off = (b.off + to * width).to_int()
  let n = (count * width).to_int()
  let mut j = 0
  while j < n {
    let chunk = if n - j > 4096 { 4096 } else { n - j }
    self.poll_work(((chunk + 7) / 8).to_uint64())
    for k = 0; k < chunk; k = k + 1 {
      dst_buf[dst_off + j + k] = src_buf[src_off + j + k]
    }
    j = j + chunk
  }
  true
}

///|
/// Fast conversion of `count` numeric elements between non-BigInt TypedArrays
/// backed by distinct buffers.
fn Runtime::convert_elements(
  self : Runtime,
  dst : Value,
  src : Value,
  count : UInt64,
) -> Bool raise Throw {
  let from = self.hidden(src, 3U).ix()
  let to = self.hidden(dst, 3U).ix()
  if is_big_type(from) || is_big_type(to) {
    return false
  }
  let a = match self.view_span(src) {
    Some(s) => s
    None => return false
  }
  let b = match self.view_span(dst) {
    Some(s) => s
    None => return false
  }
  let w = typed_widths[u32i(from)]
  let v = typed_widths[u32i(to)]
  if a.index == b.index || count * w > a.bytes || count * v > b.bytes {
    return false
  }
  let whole = from < 7U && to < 7U && to != 2U
  for i = 0UL; i < count; i = i + 1UL {
    let raw = self.read_bits(a, i * w, w, true)
    let bits = if whole {
      match from {
        0U => ((raw.to_int() << 24) >> 24).to_int64().reinterpret_as_uint64()
        3U => ((raw.to_int() << 16) >> 16).to_int64().reinterpret_as_uint64()
        5U =>
          raw.to_uint().reinterpret_as_int().to_int64().reinterpret_as_uint64()
        _ => raw
      }
    } else {
      number_bits(to, self.decode_element(from, raw).as_num())
    }
    self.write_bits(b, i * v, v, true, bits)
    if ((i + 1UL) & 1023UL) == 0UL {
      self.poll_work(1024UL)
    }
  }
  let rem = count & 1023UL
  if rem > 0UL {
    self.poll_work(rem)
  }
  true
}

///|
fn Runtime::buffer_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let o = self.this_val(a)
  let x = self.arg(a, 0U)
  if id == 2U {
    return o
  }
  if id == 3U {
    let cls = self.class_of(x)
    return Value::bool(cls == CLASS_TYPED_ARRAY || cls == CLASS_DATA_VIEW)
  }
  if id < 2U {
    if self.new_target.is_undefined() {
      raise self.type_error("Buffer requires new")
    }
    let n = self.to_index(x)
    let options = self.arg(a, 1U)
    let limit = if options.is_object() {
      self.get_str(options, "maxByteLength")
    } else {
      val_undefined
    }
    let max = if limit.is_undefined() {
      val_undefined
    } else {
      Value::uint(self.to_index(limit))
    }
    if !max.is_undefined() && n.to_double() > max.as_num() {
      raise self.range_error("Length exceeds maximum")
    }
    let proto = self.proto_from_new_target(P_ARRAY_BUFFER + id)
    return self.new_buffer(proto, n, max, id == 1U)
  }
  let shared = id >= 14U && id < 19U
  if self.class_of(o) != CLASS_ARRAY_BUFFER ||
    self.hidden(o, 2U) != Value::bool(shared) {
    raise self.type_error("Incompatible buffer")
  }
  let len = self.buffer_size(o)
  let max = self.hidden(o, 1U)
  let op = if shared { id - 10U } else { id }
  if op == 12U {
    return Value::bool(self.immutable_buffer(o))
  }
  if op == 4U {
    return Value::uint(len)
  }
  if op == 5U {
    return if max.is_undefined() || self.detached(o) {
      Value::uint(len)
    } else {
      max
    }
  }
  if op == 6U {
    return Value::bool(!max.is_undefined())
  }
  if op == 9U {
    return Value::bool(self.detached(o))
  }
  if op == 7U {
    if max.is_undefined() {
      raise self.type_error("Fixed length buffer")
    }
    let n = self.to_integer(x)
    if self.detached(o) {
      raise self.type_error("Detached buffer")
    }
    let old = self.buffer_size(o)
    if n < 0.0 || n > max.as_num() || (shared && n < old.to_double()) {
      raise self.range_error("Invalid resize")
    }
    let size = n.to_uint64()
    let i = u32i(self.hidden(o, 0U).ix())
    let old_cap = self.buffer_caps[i]
    if size <= old {
      if size == 0UL {
        self.buffers[i] = []
        self.buffer_caps[i] = 0UL
        self.decr_buffer_bytes(old_cap)
      } else if size * 2UL <= old_cap {
        let cnt = size.to_int()
        let src = self.buffers[i]
        let fresh = Array::make(cnt, b'\x00')
        let mut j = 0
        while j < cnt {
          let chunk = if cnt - j > 4096 { 4096 } else { cnt - j }
          self.poll_work(((chunk + 7) / 8).to_uint64())
          for k = 0; k < chunk; k = k + 1 {
            fresh[j + k] = src[j + k]
          }
          j = j + chunk
        }
        let new_cap_raw = fresh.capacity().to_uint64()
        let new_cap = if new_cap_raw > size { new_cap_raw } else { size }
        self.buffers[i] = fresh
        self.buffer_caps[i] = new_cap
        if old_cap > new_cap {
          self.decr_buffer_bytes(old_cap - new_cap)
        } else if new_cap > old_cap {
          let extra = new_cap - old_cap
          self.buffer_bytes = self.buffer_bytes + extra
          self.charge(extra)
        }
      } else {
        // Retain backing capacity (amortized O(1)) and keep `buffer_caps[i]`
        // equal to the true allocated capacity so no memory goes unbilled.
        self.buffers[i].truncate(size.to_int())
      }
    } else {
      match self.resizable_view_max_bytes.get(i2u32(i)) {
        Some(max_b) =>
          if size > max_b {
            raise self.range_error("Array length exceeds sandbox limit")
          }
        None => ()
      }
      let zero_bytes = size - old
      if zero_bytes >= 64UL {
        self.poll_work((zero_bytes + 63UL) / 64UL)
      }
      if size <= old_cap {
        self.buffers[i].resize(size.to_int(), b'\x00')
      } else {
        let add = size - old_cap
        self.check_buffer_size(add)
        let cnt = size.to_int()
        let old_cnt = old.to_int()
        let fresh = Array::make(cnt, b'\x00')
        let src = self.buffers[i]
        let mut j = 0
        while j < old_cnt {
          let chunk = if old_cnt - j > 4096 { 4096 } else { old_cnt - j }
          self.poll_work(((chunk + 7) / 8).to_uint64())
          for k = 0; k < chunk; k = k + 1 {
            fresh[j + k] = src[j + k]
          }
          j = j + chunk
        }
        let new_cap_raw = fresh.capacity().to_uint64()
        let new_cap = if new_cap_raw > size { new_cap_raw } else { size }
        self.buffers[i] = fresh
        self.buffer_caps[i] = new_cap
        let delta = if new_cap > old_cap { new_cap - old_cap } else { 0UL }
        self.buffer_bytes = self.buffer_bytes + delta
        self.charge(delta)
      }
    }
    return val_undefined
  }
  if op == 8U || op == 13U {
    if self.detached(o) {
      raise self.type_error("Detached buffer")
    }
    let start = self.to_position(x, len, 0UL)
    let end = self.to_position(self.arg(a, 1U), len, len)
    let proto = self.proto(
      if shared { P_SHARED_ARRAY_BUFFER } else { P_ARRAY_BUFFER },
    )
    let n = if end > start { end - start } else { 0UL }
    let ctor = if op == 8U { self.view_species(o) } else { val_undefined }
    let result = if ctor.is_undefined() {
      self.new_buffer(proto, n, val_undefined, shared)
    } else {
      self.construct(ctor, [Value::uint(n)])
    }
    if self.class_of(result) != CLASS_ARRAY_BUFFER ||
      self.hidden(result, 2U) != Value::bool(shared) ||
      self.detached(result) ||
      self.immutable_buffer(result) ||
      self.shared_owner(result) == self.shared_owner(o) ||
      self.buffer_size(result) < n {
      raise self.type_error("Invalid buffer species result")
    }
    if self.detached(o) {
      raise self.type_error("Detached buffer")
    }
    if op == 13U && end > self.buffer_size(o) {
      raise self.range_error("Buffer shrank during slice")
    }
    self.copy_buffer_prefix(result, o, start, n)
    if op == 13U {
      self.set_hidden(result, 3U, val_true)
    }
    return result
  }
  let size = if x.is_undefined() { len } else { self.to_index(x) }
  if self.detached(o) {
    raise self.type_error("Detached buffer")
  }
  if self.immutable_buffer(o) || self.typed_wasm_locked(o) {
    raise self.type_error("Buffer cannot be detached")
  }
  let result = self.new_buffer(
    self.proto(P_ARRAY_BUFFER),
    size,
    if op == 10U { max } else { val_undefined },
    false,
  )
  self.copy_buffer(result, o, 0UL)
  if op == 19U {
    self.set_hidden(result, 3U, val_true)
  }
  self.detach_buffer(o)
  result
}

///|
priv struct ByteSpan {
  index : UInt32
  off : UInt64
  bytes : UInt64
}

///|
fn Runtime::view_span(self : Runtime, v : Value) -> ByteSpan? {
  let buffer = self.hidden(v, 0U)
  if self.detached(buffer) {
    return None
  }
  let size = self.buffer_size(buffer)
  let off = self.hidden(v, 1U).as_num().to_uint64()
  let length = self.hidden(v, 2U)
  if off > size {
    return None
  }
  let mut bytes = if length.is_undefined() {
    size - off
  } else {
    length.as_num().to_uint64()
  }
  if bytes > size - off {
    return None
  }
  if self.class_of(v) == CLASS_TYPED_ARRAY {
    let w = typed_widths[u32i(self.hidden(v, 3U).ix())]
    bytes = bytes - bytes % w
  }
  Some({ index: self.hidden(buffer, 0U).ix(), off, bytes })
}

///|
fn Runtime::record_resizable_view_cap(
  self : Runtime,
  bidx : UInt32,
  off : UInt64,
  width : UInt64,
) -> Unit {
  if self.bypass_array_cap {
    return
  }
  let max_elems = if self.limits.max_array_len <= 0 {
    0UL
  } else {
    self.limits.max_array_len.to_uint64()
  }
  // Exact max buffer byte size for which `(size - off) / width <= max_elems`:
  // any `size <= off + max_elems * width + (width - 1)` has floor((size - off) / width) <= max_elems.
  let span = if width > 0UL && max_elems <= (0xFFFF_FFFF_FFFF_FFFFUL - width) / width {
    max_elems * width + (width - 1UL)
  } else {
    0xFFFF_FFFF_FFFF_FFFFUL
  }
  let max_bytes = if off <= 0xFFFF_FFFF_FFFF_FFFFUL - span {
    off + span
  } else {
    0xFFFF_FFFF_FFFF_FFFFUL
  }
  match self.resizable_view_max_bytes.get(bidx) {
    Some(prev) =>
      if max_bytes < prev {
        self.resizable_view_max_bytes.set(bidx, max_bytes)
      }
    None => self.resizable_view_max_bytes.set(bidx, max_bytes)
  }
}

///|
fn Runtime::new_view(
  self : Runtime,
  proto : Value,
  buffer : Value,
  off : UInt64,
  bytes : Value,
  kind : UInt32,
  data : Bool,
) -> Value raise Throw {
  if self.detached(buffer) {
    raise self.type_error("Detached buffer")
  }
  let size = self.buffer_size(buffer)
  if off > size || (!bytes.is_undefined() && bytes.as_num().to_uint64() > size - off) {
    raise self.range_error("Invalid view length")
  }
  if !data {
    let width = typed_widths[u32i(kind)]
    let eff_bytes = if bytes.is_undefined() {
      size - off
    } else {
      bytes.as_num().to_uint64()
    }
    self.check_array_len(eff_bytes / width)
    if bytes.is_undefined() && !self.hidden(buffer, 1U).is_undefined() {
      let bidx = self.hidden(self.shared_owner(buffer), 0U).ix()
      self.record_resizable_view_cap(bidx, off, width)
    }
  }
  let v = self.new_object_with(
    proto,
    if data { CLASS_DATA_VIEW } else { CLASS_TYPED_ARRAY },
    4U,
  )
  self.set_hidden(v, 0U, buffer)
  self.set_hidden(v, 1U, Value::uint(off))
  self.set_hidden(v, 2U, bytes)
  self.set_hidden(v, 3U, Value::raw(kind.to_uint64()))
  v
}

///|
fn Runtime::view_from_buffer(
  self : Runtime,
  proto : Value,
  buffer : Value,
  a : Args,
  kind : UInt32,
  data : Bool,
) -> Value raise Throw {
  let width = typed_widths[u32i(kind)]
  let off = self.to_index(self.arg(a, 1U))
  if off % width != 0UL {
    raise self.range_error("Unaligned offset")
  }
  let initial_size = self.buffer_size(buffer)
  if data {
    if self.detached(buffer) {
      raise self.type_error("Detached buffer")
    }
    if off > initial_size {
      raise self.range_error("Invalid byte offset")
    }
  }
  let n = self.arg(a, 2U)
  let elem_len = if n.is_undefined() { 0UL } else { self.to_index(n) }
  if self.detached(buffer) {
    raise self.type_error("Detached buffer")
  }
  let size = self.buffer_size(buffer)
  if off > size {
    raise self.range_error("Invalid byte offset")
  }
  if !n.is_undefined() && elem_len > (size - off) / width {
    raise self.range_error("Invalid view length")
  }
  let mut bytes = if n.is_undefined() {
    val_undefined
  } else {
    Value::uint(elem_len * width)
  }
  if n.is_undefined() && self.hidden(buffer, 1U).is_undefined() {
    if (size - off) % width != 0UL {
      raise self.range_error("Unaligned length")
    }
    bytes = Value::uint(size - off)
  }
  if data && !bytes.is_undefined() && bytes.as_num().to_uint64() > initial_size - off {
    raise self.range_error("Invalid byte length")
  }
  let p = if data { self.proto_from_new_target(P_DATA_VIEW) } else { proto }
  self.new_view(p, buffer, off, bytes, kind, data)
}

///|
fn Runtime::read_bits(
  self : Runtime,
  span : ByteSpan,
  pos : UInt64,
  width : UInt64,
  le : Bool,
) -> UInt64 {
  let b = self.buffers[u32i(span.index)]
  let at = (span.off + pos).to_int()
  if le {
    match width {
      1UL => return b[at].to_uint64()
      2UL => return load_u16_le(b, at).to_uint64()
      4UL => return load_u32_le(b, at).to_uint64()
      8UL => return load_u64_le(b, at)
      _ => ()
    }
  }
  let mut raw = 0UL
  let w = width.to_int()
  for i = 0; i < w; i = i + 1 {
    let shift = if le { i } else { w - 1 - i }
    raw = raw | (b[at + i].to_uint64() << (8 * shift))
  }
  raw
}

///|
fn Runtime::write_bits(
  self : Runtime,
  span : ByteSpan,
  pos : UInt64,
  width : UInt64,
  le : Bool,
  raw : UInt64,
) -> Unit {
  let b = self.buffers[u32i(span.index)]
  let at = (span.off + pos).to_int()
  if le && width == 4UL {
    store_u32_le(b, at, raw.to_uint())
    return
  }
  let w = width.to_int()
  for i = 0; i < w; i = i + 1 {
    let shift = if le { i } else { w - 1 - i }
    b[at + i] = (raw >> (8 * shift)).to_byte()
  }
}

///|
fn Runtime::typed_numeric_bytes(self : Runtime, s : Value) -> Array[Byte] {
  let c = self.chars(s)
  if c.len >= 64U {
    self.debit_work(c.len.to_uint64() / 8UL)
  }
  let b : Array[Byte] = Array(capacity=u32i(c.len))
  for i = 0U; i < c.len; i = i + 1U {
    let u = self.unit(c, i)
    b.push(
      if u <= 255U {
        u.to_byte()
      } else if @num.is_space(u) {
        b' '
      } else {
        b'\xFF'
      },
    )
  }
  b
}

///|
fn Runtime::typed_to_big(self : Runtime, v : Value) -> Value raise Throw {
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
    let b = self.typed_numeric_bytes(x)
    match self.parse_big_text(b) {
      Some(n) => return self.store_big(n)
      None => raise self.syntax_error("Invalid BigInt")
    }
  }
  raise self.type_error("Cannot convert to BigInt")
}

///|
fn Runtime::encode_element(
  self : Runtime,
  kind : UInt32,
  value : Value,
) -> UInt64 raise Throw {
  if is_big_type(kind) {
    let v = self.typed_to_big(value)
    let limbs = self.bigint_digits(v)
    if limbs.is_empty() {
      return 0UL
    }
    return if self.bigint_negative(v) { 0UL - limbs[0] } else { limbs[0] }
  }
  number_bits(kind, self.to_number(value))
}

///|
fn number_bits(kind : UInt32, n : Double) -> UInt64 {
  match kind {
    2U => @num.to_uint8_clamp(n).to_uint64()
    9U => @num.to_f16_bits(n).to_uint64()
    10U => Float::from_double(n).reinterpret_as_uint().to_uint64()
    11U => n.reinterpret_as_uint64()
    _ => @num.to_uint32(n).to_uint64()
  }
}

///|
fn Runtime::decode_element(self : Runtime, kind : UInt32, raw : UInt64) -> Value {
  match kind {
    0U => Value::int((raw.to_int() << 24) >> 24)
    1U | 2U | 4U | 6U => Value::uint(raw)
    3U => Value::int((raw.to_int() << 16) >> 16)
    5U => Value::int(raw.to_uint().reinterpret_as_int())
    7U | 8U => {
      if raw == 0UL {
        return self.new_bigint(false, [])
      }
      let neg = kind == 7U && raw.reinterpret_as_int64() < 0L
      self.new_bigint(neg, [if neg { 0UL - raw } else { raw }])
    }
    9U => Value::num(@num.from_f16_bits(raw.to_uint16()))
    10U => Value::num(Float::reinterpret_from_uint(raw.to_uint()).to_double())
    _ => Value::num(raw.reinterpret_as_double())
  }
}

///|
fn Runtime::data_view_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let x = self.arg(a, 0U)
  if id == 20U {
    if self.new_target.is_undefined() || self.class_of(x) != CLASS_ARRAY_BUFFER {
      raise self.type_error("Expected a buffer")
    }
    return self.view_from_buffer(val_undefined, x, a, 0U, true)
  }
  let v = self.this_val(a)
  if self.class_of(v) != CLASS_DATA_VIEW {
    raise self.type_error("Not a DataView")
  }
  if id == 21U {
    return self.hidden(v, 0U)
  }
  if id >= 36U && self.immutable_view(v) {
    raise self.type_error("Immutable buffer")
  }
  if id <= 23U && self.view_span(v) is None {
    return Value::int(0)
  }
  let pos = if id < 24U { 0UL } else { self.to_index(x) }
  let is_set = id >= 36U
  let kind = if id < 24U { 0U } else if is_set { id - 36U } else { id - 24U }
  let raw = if is_set { self.encode_element(kind, self.arg(a, 1U)) } else { 0UL }
  let le = self.truthy(self.arg(a, if is_set { 2U } else { 1U }))
  let span = match self.view_span(v) {
    Some(s) => s
    None => raise self.type_error("Invalid view")
  }
  if id == 22U {
    return Value::uint(span.off)
  }
  if id == 23U {
    return Value::uint(span.bytes)
  }
  let width = typed_widths[u32i(kind)]
  if pos + width > span.bytes {
    raise self.range_error("Outside DataView")
  }
  if is_set {
    self.write_bits(span, pos, width, le, raw)
    return val_undefined
  }
  self.decode_element(kind, self.read_bits(span, pos, width, le))
}

///|
fn Runtime::typed_length(self : Runtime, o : Value) -> UInt64 {
  match self.view_span(o) {
    Some(span) => span.bytes / typed_widths[u32i(self.hidden(o, 3U).ix())]
    None => 0UL
  }
}

///|
fn Runtime::typed_read(self : Runtime, o : Value, i : UInt64) -> Value {
  let span = match self.view_span(o) {
    Some(s) => s
    None => return val_undefined
  }
  let kind = self.hidden(o, 3U).ix()
  let width = typed_widths[u32i(kind)]
  if i >= span.bytes / width {
    return val_undefined
  }
  self.decode_element(kind, self.read_bits(span, i * width, width, true))
}

///|
fn Runtime::typed_write(
  self : Runtime,
  o : Value,
  i : UInt64,
  v : Value,
) -> Unit raise Throw {
  let kind = self.hidden(o, 3U).ix()
  if self.immutable_view(o) {
    raise self.type_error("Immutable buffer")
  }
  let raw = self.encode_element(kind, v)
  let span = match self.view_span(o) {
    Some(s) => s
    None => return
  }
  let width = typed_widths[u32i(kind)]
  if i < span.bytes / width {
    self.write_bits(span, i * width, width, true, raw)
  }
}

///|
/// None is an ordinary property. A canonical numeric name outside the
/// index range must not fall through to a prototype, even "-0" and "NaN".
fn Runtime::typed_index(self : Runtime, key : Key) -> UInt64? {
  if key.is_index() {
    return Some(key.ix().to_uint64())
  }
  if !key.is_string() {
    return None
  }
  let s : Value = { bits: key.bits }
  if self.str_len(s) > 25U {
    return None
  }
  let text = self.to_mbt_string(s)
  if text == "-0" {
    return Some(0xFFFF_FFFF_FFFF_FFFFUL)
  }
  let bytes = self.to_utf8_bytes(s)
  if text == @num.to_text(@num.from_text(Bytes::from_array(bytes))) {
    return Some(0xFFFF_FFFF_FFFF_FFFFUL)
  }
  None
}

///|
fn Runtime::typed_define(
  self : Runtime,
  o : Value,
  i : UInt64,
  d : Desc,
) -> Bool raise Throw {
  if i >= self.typed_length(o) || d.is_accessor() {
    return false
  }
  if self.immutable_view(o) {
    if (d.flags & (CONFIGURABLE | WRITABLE)) != 0U ||
      ((d.flags & HAS_ENUMERABLE) != 0U && (d.flags & ENUMERABLE) == 0U) {
      return false
    }
    let current = self.typed_read(o, i)
    return (d.flags & HAS_VALUE) == 0U || self.same_value(current, d.value)
  }
  if ((d.flags & HAS_CONFIGURABLE) != 0U && (d.flags & CONFIGURABLE) == 0U) ||
    ((d.flags & HAS_ENUMERABLE) != 0U && (d.flags & ENUMERABLE) == 0U) ||
    ((d.flags & HAS_WRITABLE) != 0U && (d.flags & WRITABLE) == 0U) {
    return false
  }
  if (d.flags & HAS_VALUE) != 0U {
    self.typed_write(o, i, d.value)
  }
  true
}

///|
fn Runtime::typed_alloc(
  self : Runtime,
  proto : Value,
  kind : UInt32,
  length : UInt64,
) -> Value raise Throw {
  if length > 0x7FFF_FFFFUL {
    raise self.range_error("Invalid typed array length")
  }
  self.check_array_len(length)
  let bytes = length * typed_widths[u32i(kind)]
  let buffer = self.new_buffer(
    self.proto(P_ARRAY_BUFFER),
    bytes,
    val_undefined,
    false,
  )
  self.new_view(proto, buffer, 0UL, Value::uint(bytes), kind, false)
}

///|
fn Runtime::typed_ctor(
  self : Runtime,
  kind : UInt32,
  a : Args,
) -> Value raise Throw {
  if self.new_target.is_undefined() {
    raise self.type_error("Typed arrays require new")
  }
  let x = self.arg(a, 0U)
  let length = if x.is_object() { 0UL } else { self.to_index(x) }
  let proto = self.proto_from_new_target(P_INT8_ARRAY + kind)
  if self.class_of(x) == CLASS_ARRAY_BUFFER {
    return self.view_from_buffer(proto, x, a, kind, false)
  }
  if !x.is_object() {
    return self.typed_alloc(proto, kind, length)
  }
  let typed = self.class_of(x) == CLASS_TYPED_ARRAY
  if typed &&
    (
      self.view_span(x) is None ||
      is_big_type(kind) != is_big_type(self.hidden(x, 3U).ix())
    ) {
    raise self.type_error("Invalid typed array source")
  }
  let method_fn = if typed {
    val_undefined
  } else {
    self.get_method(x, sym_at_iterator)
  }
  let values = self.typed_iter_values(x, method_fn)
  let n = if typed {
    self.typed_length(x)
  } else if method_fn.is_undefined() {
    self.length_of(x)
  } else {
    values.length().to_uint64()
  }
  let v = self.typed_alloc(proto, kind, n)
  if typed && (self.copy_elements(v, 0UL, x, 0UL, n) || self.convert_elements(v, x, n)) {
    return v
  }
  for i = 0UL; i < n; i = i + 1UL {
    let item = if typed {
      self.typed_read(x, i)
    } else if method_fn.is_undefined() {
      self.get(x, Key::index(i.to_uint()))
    } else {
      values[i.to_int()]
    }
    self.typed_write(v, i, item)
    if i % 4096UL == 0UL {
      self.poll()
    }
  }
  v
}

///|
fn Runtime::typed_iter_values(
  self : Runtime,
  x : Value,
  method_fn : Value,
) -> Array[Value] raise Throw {
  let values : Array[Value] = []
  if method_fn.is_undefined() {
    return values
  }
  let o = self.call(method_fn, x, [])
  if !o.is_object() {
    raise self.type_error("Expected iterator")
  }
  let it : Iter = { object: o, next: self.get(o, sym_next) }
  while true {
    match self.step(it) {
      None => break
      Some(v) => {
        let next_len = values.length().to_uint64() + 1UL
        self.check_array_len(next_len)
        if values.length().to_uint64() >= self.heap_limit / 16UL {
          raise self.range_error("Too many iterator results")
        }
        values.push(v)
      }
    }
  }
  values
}

///|
fn Runtime::has_buffer_slot3(self : Runtime, b : Value) -> Bool {
  b.is_object() && self.shapes[u32i(self.shape_of(b.ix()))].hidden >= b'\x04'
}

///|
/// Ordinary buffers use slot 3 for the immutable bit. Shared stores
/// reserve that slot for a waiter queue or a reference to their owner.
fn Runtime::immutable_buffer(self : Runtime, b : Value) -> Bool {
  self.has_buffer_slot3(b) && self.hidden(b, 3U) == val_true
}

///|
fn Runtime::typed_wasm_locked(self : Runtime, b : Value) -> Bool {
  self.has_buffer_slot3(b) &&
  self.hidden(b, 2U) != val_true &&
  self.hidden(b, 3U) == val_false
}

///|
fn Runtime::immutable_view(self : Runtime, o : Value) -> Bool {
  self.immutable_buffer(self.hidden(o, 0U))
}

///|
fn Runtime::view_species(self : Runtime, v : Value) -> Value raise Throw {
  let ctor = self.get(v, sym_constructor)
  if ctor.is_undefined() {
    return val_undefined
  }
  if !ctor.is_object() {
    raise self.type_error("Expected a constructor object")
  }
  let species = self.get(ctor, sym_at_species)
  if species.is_nullish() {
    return val_undefined
  }
  if !self.is_constructor(species) {
    raise self.type_error("Invalid species constructor")
  }
  species
}

///|
pub fn Runtime::detach_array_buffer(
  self : Runtime,
  buffer : Value,
) -> Unit raise Throw {
  if self.class_of(buffer) != CLASS_ARRAY_BUFFER ||
    self.hidden(buffer, 2U) == val_true ||
    self.immutable_buffer(buffer) ||
    self.typed_wasm_locked(buffer) {
    raise self.type_error("Expected a detachable ArrayBuffer")
  }
  self.detach_buffer(buffer)
}
