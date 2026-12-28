// Resumable Live VM Snapshot Codec (`MJSN` v1) for `SandboxSession`.
//
// Format highlights:
// - Intrinsic-baseline diffing: never serializes ~2,000 immutable built-in realm
//   intrinsics or frozen session namespaces; encodes only compact baseline indices
//   plus minimal patches for any core baseline object mutated by guest code.
// - Full live JS graph serialization: arbitrary cycles, closures over shared mutable
//   lexical environments (`CLASS_ENV`), suspended `async`/generator frames (relocating
//   G_PC, handler PCs, and tagged finally-completion PCs via logical instruction indices),
//   `try`/`catch`/`finally` handlers, Promises & `Promise.all` reactions, Maps/Sets/
//   WeakMaps/WeakSets (re-hashed on restore), WeakRefs, RegExps, Dates, Errors, BigInts,
//   Symbols (`Symbol.for` + private names), ArrayBuffers/TypedArrays/DataViews, Proxies,
//   ES classes + `#private` slots, compiled `MSBC` v1 script units, pending host calls,
//   logs, unhandled rejections, and deterministic clock/PRNG state.
// - Strict single-pass validation + IEEE CRC32 checksum + continuous `SandboxLimits`
//   heap/array/string/promise enforcement + optional host `expected_namespaces` pinning.

///|
const SNAP_MAGIC_0 : Byte = b'M'

///|
const SNAP_MAGIC_1 : Byte = b'J'

///|
const SNAP_MAGIC_2 : Byte = b'S'

///|
const SNAP_MAGIC_3 : Byte = b'N'

///|
const SNAP_VERSION : Byte = b'\x01'

///|
const SNAP_FLAG_HAS_ASYNC_RESULT : Int = 1

///|
const SNAP_FLAG_COMPLETED : Int = 2

///|
const SNAP_FLAG_FAILED : Int = 4

///|
const SNAP_FLAG_READY : Int = 8

///|
const SNAP_FLAG_WEB_GLOBALS : Int = 16

///|
const SNAP_FLAG_CRYPTO_STATE : Int = 32

///|
const SNAP_FLAG_STRIP_TYPES : Int = 64

///|
const RAW_PC_TAG : UInt64 = 0x8000_0000_0000UL

///|
// Value wire tags
const VTAG_UNDEF : Byte = b'\x00'

///|
const VTAG_NULL : Byte = b'\x01'

///|
const VTAG_FALSE : Byte = b'\x02'

///|
const VTAG_TRUE : Byte = b'\x03'

///|
const VTAG_EMPTY : Byte = b'\x04'

///|
const VTAG_INT : Byte = b'\x05'

///|
const VTAG_DOUBLE : Byte = b'\x06'

///|
const VTAG_RAW48 : Byte = b'\x07'

///|
const VTAG_BASE_OBJ : Byte = b'\x08'

///|
const VTAG_BASE_STR : Byte = b'\x09'

///|
const VTAG_BASE_SYM : Byte = b'\x0A'

///|
const VTAG_BASE_CELL : Byte = b'\x0B'

///|
const VTAG_USER_NODE : Byte = b'\x0C'

///|
const VTAG_POOL_STR : Byte = b'\x0D'

///|
const VTAG_POOL_ATOM : Byte = b'\x0E'

///|
const VTAG_PC : Byte = b'\x0F'

///|
// Key wire tags
const KTAG_INDEX : Byte = b'\x00'

///|
const KTAG_BASE_STR : Byte = b'\x01'

///|
const KTAG_POOL_STR : Byte = b'\x02'

///|
const KTAG_BASE_SYM : Byte = b'\x03'

///|
const KTAG_USER_SYM : Byte = b'\x04'

///|
// User heap node kinds
const NODE_SYMBOL : Byte = b'\x01'

///|
const NODE_BIGINT : Byte = b'\x02'

///|
const NODE_ACCESSOR : Byte = b'\x03'

///|
const NODE_LIST : Byte = b'\x04'

///|
const NODE_OBJECT : Byte = b'\x05'

///|
const NODE_ENV : Byte = b'\x06'

///|
const NODE_MAP_SET : Byte = b'\x07'

///|
const NODE_WEAK_MAP : Byte = b'\x08'

///|
const NODE_ARRAY_BUFFER : Byte = b'\x09'

///|
const NODE_GENERATOR : Byte = b'\x0A'

///|
// Object header flag bits encoded in snapshot
const OFLAG_NO_EXTEND : Int = 1

///|
const OFLAG_FROZEN_ELEMS : Int = 2

///|
const OFLAG_SEALED_ELEMS : Int = 4

///|
const OFLAG_FIXED_LENGTH : Int = 8

///|
const OFLAG_LAZY : Int = 16

///|
// Baseline patch bitmask
const PMASK_PROTO : Int = 1

///|
const PMASK_FLAGS : Int = 2

///|
const PMASK_HIDDEN : Int = 4

///|
const PMASK_ELEMS : Int = 8

///|
const PMASK_DELETES : Int = 16

///|
const PMASK_SETS : Int = 32

///|
const PMASK_UNLAZY : Int = 64

///|
const MAX_SNAPSHOT_UNITS : Int = 1024

///|
const MAX_UNHANDLED_MSG_LEN : Int = 4096

///|
fn snap_err(msg : String) -> JsError {
  JsError(message="Invalid MJSN snapshot: \{msg}", terminated=false)
}

///|
let crc32_nibbles : ReadOnlyArray[UInt32] = [
  0x0000_0000U, 0x1DB7_1064U, 0x3B6E_20C8U, 0x26D9_30ACU, 0x76DC_4190U, 0x6B6B_51F4U,
  0x4DB2_6158U, 0x5005_713CU, 0xEDB8_8320U, 0xF00F_9344U, 0xD6D6_A3E8U, 0xCB61_B38CU,
  0x9B64_C2B0U, 0x86D3_D2D4U, 0xA00A_E278U, 0xBDBDF21CU,
]

///|
fn snap_crc32_step(crc : UInt32, b : UInt32) -> UInt32 {
  let c1 = crc32_nibbles[u32i((crc ^ b) & 15U)] ^ (crc >> 4)
  crc32_nibbles[u32i((c1 ^ (b >> 4)) & 15U)] ^ (c1 >> 4)
}

///|
fn snap_crc32(data : BytesView) -> UInt32 {
  let mut crc = 0xFFFF_FFFFU
  for i = 0; i < data.length(); i = i + 1 {
    crc = snap_crc32_step(crc, data[i].to_uint())
  }
  crc ^ 0xFFFF_FFFFU
}

///|
fn write_u32_le(out : Array[Byte], v : UInt32) -> Unit {
  out.push(v.to_byte())
  out.push((v >> 8).to_byte())
  out.push((v >> 16).to_byte())
  out.push((v >> 24).to_byte())
}

///|
fn write_u64_le(out : Array[Byte], v : UInt64) -> Unit {
  write_u32_le(out, v.to_uint())
  write_u32_le(out, (v >> 32).to_uint())
}

///|
fn write_f64_le(out : Array[Byte], d : Double) -> Unit {
  write_u64_le(out, Value::double(d).bits)
}

///|
fn snap_read_u32_le(r : BcReader) -> UInt32 raise JsError {
  if r.remaining() < 4 {
    raise snap_err("truncated uint32")
  }
  let p = r.pos
  r.pos = p + 4
  r.data[p].to_uint() |
  (r.data[p + 1].to_uint() << 8) |
  (r.data[p + 2].to_uint() << 16) |
  (r.data[p + 3].to_uint() << 24)
}

///|
fn snap_read_u64_le(r : BcReader) -> UInt64 raise JsError {
  let lo = snap_read_u32_le(r).to_uint64()
  let hi = snap_read_u32_le(r).to_uint64()
  lo | (hi << 32)
}

///|
fn snap_read_uleb64(r : BcReader) -> UInt64 raise JsError {
  let mut result : UInt64 = 0UL
  let mut shift = 0
  for i = 0; i < 10; i = i + 1 {
    let byte = r.read_u8().to_uint64()
    let low = byte & 0x7FUL
    if i == 9 && low > 1UL {
      raise snap_err("u64 varint overflow")
    }
    result = result | (low << shift)
    if (byte & 0x80UL) == 0UL {
      return result
    }
    shift = shift + 7
  }
  raise snap_err("unterminated u64 varint")
}

///|
fn encode_obj_flags(h : UInt64) -> Byte {
  let mut f = 0
  if (h & HF_NO_EXTEND) != 0UL {
    f = f | OFLAG_NO_EXTEND
  }
  if (h & HF_FROZEN_ELEMS) != 0UL {
    f = f | OFLAG_FROZEN_ELEMS
  }
  if (h & HF_SEALED_ELEMS) != 0UL {
    f = f | OFLAG_SEALED_ELEMS
  }
  if (h & HF_FIXED_LENGTH) != 0UL {
    f = f | OFLAG_FIXED_LENGTH
  }
  if (h & HF_LAZY) != 0UL {
    f = f | OFLAG_LAZY
  }
  f.to_byte()
}

///|
fn apply_obj_flags(rt : Runtime, o : UInt32, flags_b : Byte) -> Unit {
  let f = flags_b.to_int()
  if (f & OFLAG_NO_EXTEND) != 0 {
    rt.stop_extending(o)
  }
  let idx = u32i(o)
  let mut mask = 0UL
  if (f & OFLAG_FROZEN_ELEMS) != 0 {
    mask = mask | HF_FROZEN_ELEMS
  }
  if (f & OFLAG_SEALED_ELEMS) != 0 {
    mask = mask | HF_SEALED_ELEMS
  }
  if (f & OFLAG_FIXED_LENGTH) != 0 {
    mask = mask | HF_FIXED_LENGTH
  }
  if (f & OFLAG_LAZY) != 0 {
    mask = mask | HF_LAZY
  }
  rt.heap[idx] = rt.heap[idx] | mask
}

// ============================================================================
// Cached Read-Only Core Baseline (zero allocation per snapshot!)
// ============================================================================

///|
priv struct CoreBaseline {
  rt : Runtime
  addrs : Array[UInt32]
  kinds : Array[Byte]
}

///|
let core_baseline_es_ref : Ref[CoreBaseline?] = { val: None }

///|
let core_baseline_web_ref : Ref[CoreBaseline?] = { val: None }

///|
fn get_core_baseline(web_globals : Bool) -> CoreBaseline {
  let slot = if web_globals { core_baseline_web_ref } else { core_baseline_es_ref }
  match slot.val {
    Some(cb) => cb
    None => {
      let rt = Runtime::new(web_globals~)
      let core_end = rt.bump
      let addrs : Array[UInt32] = []
      let kinds : Array[Byte] = []
      let mut at = 2U
      while at < core_end {
        let h = rt.heap[u32i(at)]
        let kind = (h >> 32).to_byte()
        addrs.push(at)
        kinds.push(kind)
        at = at + cell_words(h)
      }
      let cb : CoreBaseline = { rt, addrs, kinds }
      slot.val = Some(cb)
      cb
    }
  }
}

///|
fn build_session_addr_to_base(
  rt : Runtime,
  core_end : UInt32,
  session_end : UInt32,
  core_base : CoreBaseline,
) -> Map[UInt32, Int] {
  let addr_to_idx : Map[UInt32, Int] = Map([])
  for i = 0; i < core_base.addrs.length(); i = i + 1 {
    addr_to_idx.set(core_base.addrs[i], i)
  }
  let mut idx = core_base.addrs.length()
  let mut at = core_end
  while at < session_end {
    let h = rt.heap[u32i(at)]
    addr_to_idx.set(at, idx)
    idx = idx + 1
    at = at + cell_words(h)
  }
  addr_to_idx
}

///|
fn build_session_base_arrays(
  rt : Runtime,
  core_end : UInt32,
  session_end : UInt32,
  core_base : CoreBaseline,
) -> (Array[UInt32], Array[Byte]) {
  let addrs : Array[UInt32] = Array(capacity=core_base.addrs.length() + 64)
  let kinds : Array[Byte] = Array(capacity=core_base.kinds.length() + 64)
  for i = 0; i < core_base.addrs.length(); i = i + 1 {
    addrs.push(core_base.addrs[i])
    kinds.push(core_base.kinds[i])
  }
  let mut at = core_end
  while at < session_end {
    let h = rt.heap[u32i(at)]
    addrs.push(at)
    kinds.push((h >> 32).to_byte())
    at = at + cell_words(h)
  }
  (addrs, kinds)
}

// ============================================================================
// Instruction Index <-> Code Word Offset Helpers
// ============================================================================

///|
fn Runtime::pc_to_insn(
  self : Runtime,
  func_id : UInt32,
  target_pc : UInt32,
) -> UInt32 raise JsError {
  if func_id >= i2u32(self.funcs.length()) {
    raise snap_err("generator function out of range")
  }
  let info = self.funcs[u32i(func_id)]
  if info.start == NIL {
    raise snap_err("suspended generator function not compiled")
  }
  if target_pc < info.start || target_pc >= i2u32(self.code.length()) {
    raise snap_err("generator PC out of range")
  }
  let mut w = info.start
  let mut ins = 0U
  while w < target_pc {
    if w >= i2u32(self.code.length()) {
      raise snap_err("generator PC misaligned")
    }
    let w0 = self.code[u32i(w)]
    w = w + (if (w0 & 128U) == 0U { 1U } else { 4U })
    ins = ins + 1U
  }
  if w != target_pc {
    raise snap_err("generator PC not on instruction boundary")
  }
  ins
}

///|
fn Runtime::func_insn_offsets(
  self : Runtime,
  func_id : UInt32,
) -> Array[UInt32] raise JsError {
  if func_id >= i2u32(self.funcs.length()) {
    raise snap_err("function index out of range")
  }
  if self.funcs[u32i(func_id)].start == NIL {
    try {
      self.compile(func_id)
    } catch {
      Throw(v) => raise snap_err(self.format_uncaught(v))
    }
  }
  let info = self.funcs[u32i(func_id)]
  let u = self.units[u32i(info.unit)]
  let ins_count = match u.precompiled {
    Some(pre) => pre.funcs[u32i(info.index)].ins_count
    None => raise snap_err("missing precompiled function metadata")
  }
  let offs : Array[UInt32] = Array(capacity=ins_count)
  let mut w = info.start
  for _i = 0; _i < ins_count; _i = _i + 1 {
    if w >= i2u32(self.code.length()) {
      raise snap_err("compiled bytecode truncated")
    }
    offs.push(w)
    let w0 = self.code[u32i(w)]
    w = w + (if (w0 & 128U) == 0U { 1U } else { 4U })
  }
  offs
}

// ============================================================================
// Serializer (`SandboxSession::to_bytes`)
// ============================================================================

///|
priv struct SnapPatch {
  base_idx : Int
  mut mask : Int
  mut new_proto : Value
  new_flags : Byte
  hidden_diffs : Array[(UInt32, Value)]
  elems : Array[(UInt32, Value)]
  deletes : Array[Key]
  sets : Array[(Key, UInt32, Value)]
}

///|
priv struct SnapEncoder {
  rt : Runtime
  session_end : UInt32
  addr_to_base : Map[UInt32, Int]
  str_bytes : Array[Array[Byte]]
  str_map : Map[Bytes, UInt32]
  visited : Map[UInt32, Int]
  node_addrs : Array[UInt32]
  node_kinds : Array[Byte]
  private_entries : Array[(Value, Value)]
}

///|
fn SnapEncoder::intern_wtf8(self : SnapEncoder, raw : Array[Byte]) -> UInt32 {
  let key = Bytes::from_array(raw)
  match self.str_map.get(key) {
    Some(id) => id
    None => {
      let id = i2u32(self.str_bytes.length())
      self.str_bytes.push(raw)
      self.str_map.set(key, id)
      id
    }
  }
}

///|
fn SnapEncoder::intern_str(self : SnapEncoder, s : String) -> UInt32 {
  self.intern_wtf8(string_to_wtf8_bytes(s))
}

///|
fn SnapEncoder::intern_val_str(self : SnapEncoder, v : Value) -> UInt32 {
  self.intern_wtf8(self.rt.to_wtf8(v))
}

///|
fn SnapEncoder::register_cell(self : SnapEncoder, addr : UInt32) -> Int? {
  if addr < self.session_end {
    return None
  }
  match self.visited.get(addr) {
    Some(id) => Some(id)
    None => {
      let kind = self.rt.kind_of(addr)
      if kind == KIND_STRING {
        return None
      }
      let id = self.node_addrs.length()
      self.visited.set(addr, id)
      self.node_addrs.push(addr)
      self.node_kinds.push(kind)
      Some(id)
    }
  }
}

///|
fn SnapEncoder::enqueue_val(self : SnapEncoder, v : Value) -> Unit {
  if v.bits >= OBJECT_BITS {
    let addr = v.ix()
    if v.is_string() {
      if addr >= self.session_end {
        let _ = self.intern_val_str(v)
      }
    } else {
      let _ = self.register_cell(addr)
    }
  }
}

///|
fn SnapEncoder::enqueue_key(self : SnapEncoder, k : Key) -> Unit {
  if k.is_string() {
    if k.ix() >= self.session_end {
      let _ = self.intern_val_str({ bits: k.bits })
    }
  } else if k.is_symbol() {
    let _ = self.register_cell(k.ix())
  }
}

///|
fn SnapEncoder::enqueue_own_props_and_elems(
  self : SnapEncoder,
  o : UInt32,
  include_elems : Bool,
) -> Unit {
  let shape = self.rt.shape_of(o)
  let s = self.rt.shapes[u32i(shape)]
  if s.proto != 0U {
    let _ = self.register_cell(s.proto)
  }
  if include_elems {
    let list = self.rt.elems(o)
    if list != 0U {
      let cap = self.rt.list_cap(list)
      for i = 0U; i < cap; i = i + 1U {
        let ev = self.rt.list_get(list, i)
        if !ev.is_empty() {
          self.enqueue_val(ev)
        }
      }
    }
  }
  let props = self.rt.tables[u32i(s.table)].props
  let cnt = u32i(s.count)
  for i = 0; i < cnt; i = i + 1 {
    let p = props[i]
    if p.key == 0UL {
      continue
    }
    self.enqueue_key({ bits: p.key })
    let v = self.rt.val(self.rt.slot_at(o, shape, p.slot))
    self.enqueue_val(v)
  }
  if !self.rt.private_slots.is_empty() {
    match self.rt.private_slots.get(o) {
      Some(rec) => {
        self.private_entries.push((Value::object(o), rec))
        self.enqueue_val(rec)
      }
      None => ()
    }
  }
}

///|
fn SnapEncoder::trace_user_graph(self : SnapEncoder) -> Unit raise JsError {
  let mut cursor = 0
  while cursor < self.node_addrs.length() {
    let addr = self.node_addrs[cursor]
    let kind = self.node_kinds[cursor]
    cursor = cursor + 1
    if kind == KIND_SYMBOL {
      self.enqueue_val(self.rt.val(addr + 1U))
    } else if kind == KIND_BIGINT {
      ()
    } else if kind == KIND_ACCESSOR {
      self.enqueue_val(self.rt.val(addr + 1U))
      self.enqueue_val(self.rt.val(addr + 2U))
    } else if kind == KIND_LIST {
      let cap = self.rt.list_cap(addr)
      for i = 0U; i < cap; i = i + 1U {
        self.enqueue_val(self.rt.list_get(addr, i))
      }
    } else if kind == CLASS_MAP || kind == CLASS_SET {
      let o = Value::object(addr)
      let c = OrderedCursor::new()
      while true {
        let p = self.rt.ordered_next(o, c)
        if p == 0U {
          break
        }
        self.enqueue_val(self.rt.val(p))
        if kind == CLASS_MAP {
          self.enqueue_val(self.rt.val(p + 1U))
        }
      }
      self.enqueue_own_props_and_elems(addr, false)
    } else if kind == CLASS_WEAK_MAP {
      let o = Value::object(addr)
      let table = self.rt.hidden(o, 0U).ix()
      if table != 0U {
        let cap = self.rt.list_cap(table)
        let mut i = 0U
        while i + 1U < cap {
          let k = self.rt.list_get(table, i)
          if k.is_object() || k.is_symbol() {
            self.enqueue_val(k)
            self.enqueue_val(self.rt.list_get(table, i + 1U))
          }
          i = i + 2U
        }
      }
      self.enqueue_own_props_and_elems(addr, false)
    } else if kind == CLASS_ARRAY_BUFFER {
      let o = Value::object(addr)
      self.enqueue_val(self.rt.hidden(o, 1U))
      self.enqueue_val(self.rt.hidden(o, 3U))
      self.enqueue_own_props_and_elems(addr, false)
    } else if kind == CLASS_GENERATOR {
      let o = Value::object(addr)
      let shape = self.rt.shape_of(addr)
      let hcount = self.rt.shapes[u32i(shape)].hidden.to_uint()
      self.enqueue_val(self.rt.hidden(o, G_ASYNC))
      self.enqueue_val(self.rt.hidden(o, G_PROMISE))
      self.enqueue_val(self.rt.hidden(o, G_HEAD))
      self.enqueue_val(self.rt.hidden(o, G_TAIL))
      if hcount >= 11U {
        self.enqueue_val(self.rt.hidden(o, G_RETURNING))
      }
      let gstate = self.rt.hidden(o, G_STATE).ix()
      if gstate == G_RUNNING {
        raise snap_err("cannot snapshot a currently executing generator")
      }
      let data = self.rt.hidden(o, G_DATA)
      if gstate != G_DONE && data.is_cell() {
        let list = data.ix()
        let saved = self.rt.hidden(o, G_COUNT).bits
        let live = (saved >> 16).to_uint()
        let hcnt = (saved & 65535UL).to_uint()
        for i = 0U; i < live; i = i + 1U {
          self.enqueue_val(self.rt.list_get(list, i))
        }
        for i = 0U; i < hcnt; i = i + 1U {
          self.enqueue_val(self.rt.list_get(list, live + i * 3U + 2U))
        }
      }
      self.enqueue_own_props_and_elems(addr, false)
    } else if kind == CLASS_ENV {
      let o = Value::object(addr)
      self.enqueue_val(self.rt.hidden(o, 0U))
      self.enqueue_val(self.rt.hidden(o, 1U))
      self.enqueue_own_props_and_elems(addr, false)
    } else if kind >= CLASS_OBJECT {
      let shape = self.rt.shape_of(addr)
      let hcount = self.rt.shapes[u32i(shape)].hidden.to_uint()
      for h = 0U; h < hcount; h = h + 1U {
        if kind == CLASS_REGEXP && h == 2U {
          continue
        }
        self.enqueue_val(self.rt.val(addr + 2U + h))
      }
      self.enqueue_own_props_and_elems(addr, true)
    } else {
      raise snap_err("unsupported heap cell kind")
    }
  }
}

///|
fn SnapEncoder::write_val(
  self : SnapEncoder,
  out : Array[Byte],
  v : Value,
) -> Unit raise JsError {
  if v.bits == val_undefined.bits {
    out.push(VTAG_UNDEF)
  } else if v.bits == val_null.bits {
    out.push(VTAG_NULL)
  } else if v.bits == val_false.bits {
    out.push(VTAG_FALSE)
  } else if v.bits == val_true.bits {
    out.push(VTAG_TRUE)
  } else if v.bits == val_empty.bits {
    out.push(VTAG_EMPTY)
  } else if v.is_int() {
    out.push(VTAG_INT)
    write_uleb(out, zigzag_encode(v.as_int()))
  } else if v.bits < INT_BITS {
    if v.bits <= 0xFFFF_FFFF_FFFFUL {
      out.push(VTAG_RAW48)
      write_uleb64(out, v.bits)
    } else {
      out.push(VTAG_DOUBLE)
      write_f64_le(out, v.as_num())
    }
  } else {
    let addr = v.ix()
    if v.is_string() {
      if addr < self.session_end {
        match self.addr_to_base.get(addr) {
          Some(bi) => {
            out.push(VTAG_BASE_STR)
            write_uleb(out, i2u32(bi))
            return
          }
          None => ()
        }
      }
      let sid = self.intern_val_str(v)
      let is_atom = (self.rt.heap[u32i(addr)] & HF_ATOM) != 0UL
      out.push(if is_atom { VTAG_POOL_ATOM } else { VTAG_POOL_STR })
      write_uleb(out, sid)
    } else if addr < self.session_end {
      match self.addr_to_base.get(addr) {
        Some(bi) => {
          let tag = if v.is_object() {
            VTAG_BASE_OBJ
          } else if v.is_symbol() {
            VTAG_BASE_SYM
          } else if v.is_cell() {
            VTAG_BASE_CELL
          } else {
            raise snap_err("unexpected baseline value tag")
          }
          out.push(tag)
          write_uleb(out, i2u32(bi))
        }
        None => raise snap_err("unmapped baseline cell reference")
      }
    } else {
      match self.visited.get(addr) {
        Some(nid) => {
          out.push(VTAG_USER_NODE)
          write_uleb(out, i2u32(nid))
        }
        None => raise snap_err("unregistered user cell reference")
      }
    }
  }
}

///|
fn SnapEncoder::write_key(
  self : SnapEncoder,
  out : Array[Byte],
  k : Key,
) -> Unit raise JsError {
  if k.is_index() {
    out.push(KTAG_INDEX)
    write_uleb(out, k.ix())
  } else if k.is_string() {
    let addr = k.ix()
    if addr < self.session_end {
      match self.addr_to_base.get(addr) {
        Some(bi) => {
          out.push(KTAG_BASE_STR)
          write_uleb(out, i2u32(bi))
          return
        }
        None => ()
      }
    }
    let sid = self.intern_val_str({ bits: k.bits })
    out.push(KTAG_POOL_STR)
    write_uleb(out, sid)
  } else if k.is_symbol() {
    let addr = k.ix()
    if addr < self.session_end {
      match self.addr_to_base.get(addr) {
        Some(bi) => {
          out.push(KTAG_BASE_SYM)
          write_uleb(out, i2u32(bi))
          return
        }
        None => raise snap_err("unmapped baseline symbol key")
      }
    }
    match self.visited.get(addr) {
      Some(nid) => {
        out.push(KTAG_USER_SYM)
        write_uleb(out, i2u32(nid))
      }
      None => raise snap_err("unregistered user symbol key")
    }
  } else {
    raise snap_err("invalid property key")
  }
}

///|
fn SnapEncoder::write_props(
  self : SnapEncoder,
  out : Array[Byte],
  o : UInt32,
) -> Unit raise JsError {
  let shape = self.rt.shape_of(o)
  let s = self.rt.shapes[u32i(shape)]
  let props = self.rt.tables[u32i(s.table)].props
  let cnt = u32i(s.count)
  let live : Array[(Key, UInt32, Value)] = []
  for i = 0; i < cnt; i = i + 1 {
    let p = props[i]
    if p.key == 0UL {
      continue
    }
    let v = self.rt.val(self.rt.slot_at(o, shape, p.slot))
    live.push(({ bits: p.key }, p.flags & 15U, v))
  }
  write_uleb(out, i2u32(live.length()))
  for item in live {
    self.write_key(out, item.0)
    out.push(item.1.to_byte())
    self.write_val(out, item.2)
  }
}

///|
fn SnapEncoder::write_elems(
  self : SnapEncoder,
  out : Array[Byte],
  o : UInt32,
) -> Unit raise JsError {
  let list = self.rt.elems(o)
  if list == 0U {
    write_uleb(out, 0U)
    return
  }
  let cap = self.rt.list_cap(list)
  let items : Array[(UInt32, Value)] = []
  for i = 0U; i < cap; i = i + 1U {
    let ev = self.rt.list_get(list, i)
    if !ev.is_empty() {
      items.push((i, ev))
    }
  }
  write_uleb(out, i2u32(items.length()))
  for item in items {
    write_uleb(out, item.0)
    self.write_val(out, item.1)
  }
}

///|
fn SnapEncoder::encode_nodes(self : SnapEncoder) -> Array[Byte] raise JsError {
  let out : Array[Byte] = Array(capacity=512)
  write_uleb(out, i2u32(self.node_addrs.length()))
  for i = 0; i < self.node_addrs.length(); i = i + 1 {
    let addr = self.node_addrs[i]
    let kind = self.node_kinds[i]
    let h = self.rt.heap[u32i(addr)]
    if kind == KIND_SYMBOL {
      out.push(NODE_SYMBOL)
      let mut sf = 0
      if (h & HF_PRIVATE) != 0UL {
        sf = sf | 1
      }
      if self.rt.symbol_set.contains(Value::symbol(addr).bits) {
        sf = sf | 2
      }
      out.push(sf.to_byte())
      self.write_val(out, self.rt.val(addr + 1U))
    } else if kind == KIND_BIGINT {
      out.push(NODE_BIGINT)
      let v = Value::bigint(addr)
      out.push(if self.rt.bigint_negative(v) { b'\x01' } else { b'\x00' })
      let digits = self.rt.bigint_digits(v)
      write_uleb(out, i2u32(digits.length()))
      for d in digits {
        write_u64_le(out, d)
      }
    } else if kind == KIND_ACCESSOR {
      out.push(NODE_ACCESSOR)
      self.write_val(out, self.rt.val(addr + 1U))
      self.write_val(out, self.rt.val(addr + 2U))
    } else if kind == KIND_LIST {
      out.push(NODE_LIST)
      let cap = self.rt.list_cap(addr)
      write_uleb(out, cap)
      for k = 0U; k < cap; k = k + 1U {
        self.write_val(out, self.rt.list_get(addr, k))
      }
    } else if kind == CLASS_ENV {
      out.push(NODE_ENV)
      out.push(encode_obj_flags(h))
      let o = Value::object(addr)
      self.write_val(out, self.rt.hidden(o, 0U))
      self.write_val(out, self.rt.hidden(o, 1U))
      self.write_val(out, self.rt.hidden(o, 2U))
      let shape = self.rt.shape_of(addr)
      let s = self.rt.shapes[u32i(shape)]
      let props = self.rt.tables[u32i(s.table)].props
      let cnt = u32i(s.count)
      let live : Array[(Key, UInt32, UInt32, Value)] = []
      for k = 0; k < cnt; k = k + 1 {
        let p = props[k]
        if p.key == 0UL {
          continue
        }
        let v = self.rt.val(self.rt.slot_at(addr, shape, p.slot))
        live.push(({ bits: p.key }, p.slot, p.flags & 15U, v))
      }
      write_uleb(out, i2u32(live.length()))
      for item in live {
        self.write_key(out, item.0)
        write_uleb(out, item.1)
        out.push(item.2.to_byte())
        self.write_val(out, item.3)
      }
    } else if kind == CLASS_MAP || kind == CLASS_SET {
      out.push(NODE_MAP_SET)
      let is_set = kind == CLASS_SET
      out.push(if is_set { b'\x01' } else { b'\x00' })
      out.push(encode_obj_flags(h))
      let shape = self.rt.shape_of(addr)
      let p_ix = self.rt.shapes[u32i(shape)].proto
      self.write_val(
        out,
        if p_ix == 0U { val_null } else { Value::object(p_ix) },
      )
      let o = Value::object(addr)
      write_uleb64(out, self.rt.hidden(o, 4U).bits)
      let entries : Array[(Value, Value, UInt64)] = []
      let c = OrderedCursor::new()
      while true {
        let ptr = self.rt.ordered_next(o, c)
        if ptr == 0U {
          break
        }
        let k = self.rt.val(ptr)
        let v = if is_set { k } else { self.rt.val(ptr + 1U) }
        let ser = self.rt.heap[u32i(ptr + 2U)]
        entries.push((k, v, ser))
      }
      write_uleb(out, i2u32(entries.length()))
      for e in entries {
        self.write_val(out, e.0)
        if !is_set {
          self.write_val(out, e.1)
        }
        write_uleb64(out, e.2)
      }
      self.write_props(out, addr)
    } else if kind == CLASS_WEAK_MAP {
      out.push(NODE_WEAK_MAP)
      let o = Value::object(addr)
      let is_set = self.rt.hidden(o, 2U) == val_true
      out.push(if is_set { b'\x01' } else { b'\x00' })
      out.push(encode_obj_flags(h))
      let shape = self.rt.shape_of(addr)
      let p_ix = self.rt.shapes[u32i(shape)].proto
      self.write_val(
        out,
        if p_ix == 0U { val_null } else { Value::object(p_ix) },
      )
      let entries : Array[(Value, Value)] = []
      let table = self.rt.hidden(o, 0U).ix()
      if table != 0U {
        let cap = self.rt.list_cap(table)
        let mut k = 0U
        while k + 1U < cap {
          let key = self.rt.list_get(table, k)
          if key.is_object() || key.is_symbol() {
            entries.push((key, self.rt.list_get(table, k + 1U)))
          }
          k = k + 2U
        }
      }
      write_uleb(out, i2u32(entries.length()))
      for e in entries {
        self.write_val(out, e.0)
        if !is_set {
          self.write_val(out, e.1)
        }
      }
      self.write_props(out, addr)
    } else if kind == CLASS_ARRAY_BUFFER {
      out.push(NODE_ARRAY_BUFFER)
      let o = Value::object(addr)
      let s0 = self.rt.hidden(o, 0U)
      let is_shared = self.rt.hidden(o, 2U) == val_true
      let ab_mode : Byte = if s0.is_int() {
        if s0.as_int() < 0 { b'\x01' } else { b'\x00' }
      } else {
        b'\x02'
      }
      out.push(ab_mode)
      out.push(encode_obj_flags(h))
      let shape = self.rt.shape_of(addr)
      let p_ix = self.rt.shapes[u32i(shape)].proto
      self.write_val(
        out,
        if p_ix == 0U { val_null } else { Value::object(p_ix) },
      )
      self.write_val(out, self.rt.hidden(o, 1U))
      out.push(if is_shared { b'\x01' } else { b'\x00' })
      self.write_val(out, self.rt.hidden(o, 3U))
      if ab_mode == b'\x00' {
        let buf = self.rt.buffers[s0.as_int()]
        write_uleb(out, i2u32(buf.length()))
        for b in buf {
          out.push(b)
        }
      }
      self.write_props(out, addr)
    } else if kind == CLASS_GENERATOR {
      out.push(NODE_GENERATOR)
      let shape = self.rt.shape_of(addr)
      let s = self.rt.shapes[u32i(shape)]
      let hcount = s.hidden.to_uint()
      out.push(hcount.to_byte())
      out.push(encode_obj_flags(h))
      self.write_val(
        out,
        if s.proto == 0U { val_null } else { Value::object(s.proto) },
      )
      let o = Value::object(addr)
      let gstate = self.rt.hidden(o, G_STATE).ix()
      out.push(gstate.to_byte())
      self.write_val(out, self.rt.hidden(o, G_ASYNC))
      self.write_val(out, self.rt.hidden(o, G_PROMISE))
      self.write_val(out, self.rt.hidden(o, G_HEAD))
      self.write_val(out, self.rt.hidden(o, G_TAIL))
      if hcount >= 11U {
        self.write_val(out, self.rt.hidden(o, G_RETURNING))
      }
      let data = self.rt.hidden(o, G_DATA)
      if gstate != G_DONE && data.is_cell() {
        out.push(b'\x01')
        let list = data.ix()
        let saved = self.rt.hidden(o, G_COUNT).bits
        let live = (saved >> 16).to_uint()
        let hcnt = (saved & 65535UL).to_uint()
        if live < 5U {
          raise snap_err("corrupt generator frame register count")
        }
        let fn_val = self.rt.list_get(list, 3U)
        if self.rt.class_of(fn_val) != CLASS_FUNCTION {
          raise snap_err("corrupt generator frame function")
        }
        let func_id = self.rt.hidden(fn_val, 0U).ix()
        let pc_insn = self.rt.pc_to_insn(func_id, self.rt.hidden(o, G_PC).ix())
        write_uleb(out, func_id)
        write_uleb(out, pc_insn)
        write_uleb(out, self.rt.hidden(o, G_INPUT).ix())
        write_uleb(out, self.rt.hidden(o, G_MODE).ix())
        write_uleb(out, live)
        for r = 0U; r < live; r = r + 1U {
          let rv = self.rt.list_get(list, r)
          if (rv.bits >> 32) == 0x8000UL &&
            r >= 5U &&
            self.rt.list_get(list, r - 1U).is_null() {
            out.push(VTAG_PC)
            write_uleb(out, self.rt.pc_to_insn(func_id, rv.ix()))
          } else {
            self.write_val(out, rv)
          }
        }
        write_uleb(out, hcnt)
        for hi = 0U; hi < hcnt; hi = hi + 1U {
          let at = live + hi * 3U
          let h_pc = self.rt.list_get(list, at).ix()
          let h_pc_insn = self.rt.pc_to_insn(func_id, h_pc)
          let h_rel = self.rt.list_get(list, at + 1U).ix()
          let h_env = self.rt.list_get(list, at + 2U)
          write_uleb(out, h_pc_insn)
          write_uleb(out, h_rel)
          self.write_val(out, h_env)
        }
      } else {
        out.push(b'\x00')
      }
      self.write_props(out, addr)
    } else {
      out.push(NODE_OBJECT)
      out.push(kind)
      out.push(encode_obj_flags(h))
      let shape = self.rt.shape_of(addr)
      let s = self.rt.shapes[u32i(shape)]
      self.write_val(
        out,
        if s.proto == 0U { val_null } else { Value::object(s.proto) },
      )
      let hcount = s.hidden.to_uint()
      write_uleb(out, hcount)
      for hi = 0U; hi < hcount; hi = hi + 1U {
        if kind == CLASS_REGEXP && hi == 2U {
          self.write_val(out, val_undefined)
        } else {
          self.write_val(out, self.rt.val(addr + 2U + hi))
        }
      }
      self.write_elems(out, addr)
      self.write_props(out, addr)
    }
  }
  out
}

///|
fn collect_session_global_keys(
  rt : Runtime,
  state : SessionState,
) -> Map[UInt64, Bool] {
  let out : Map[UInt64, Bool] = Map([])
  for ns_entry in state.namespaces {
    let (ns_name, methods) = ns_entry
    if ns_name.is_empty() {
      for m in methods {
        out.set(rt.key(m.0).bits, true)
      }
    } else {
      out.set(rt.key(ns_name).bits, true)
    }
  }
  out
}

///|
fn is_unlazy_only_native(rt : Runtime, base_rt : Runtime, o : UInt32) -> Bool {
  if rt.kind_of(o) != CLASS_NATIVE {
    return false
  }
  let base_h = base_rt.heap[u32i(o)]
  let cur_h = rt.heap[u32i(o)]
  if (base_h & HF_LAZY) == 0UL || (cur_h & HF_LAZY) != 0UL {
    return false
  }
  if (encode_obj_flags(cur_h).to_int() | OFLAG_LAZY) !=
    encode_obj_flags(base_h).to_int() {
    return false
  }
  let cur_s = rt.shapes[u32i(rt.shape_of(o))]
  let base_s = base_rt.shapes[u32i(base_rt.shape_of(o))]
  if cur_s.proto != base_s.proto || cur_s.count != 2U {
    return false
  }
  let raw = rt.val(o + 2U).bits
  if raw != base_rt.val(o + 2U).bits || rt.val(o + 3U) != base_rt.val(o + 3U) {
    return false
  }
  let expect_len = Value::int(((raw >> 28) & 0xFFUL).to_int())
  let expect_name = rt.val(o + 3U)
  let props = rt.tables[u32i(cur_s.table)].props
  let p0 = props[0]
  let p1 = props[1]
  p0.key == sym_length.bits &&
  (p0.flags & 15U) == CONFIGURABLE &&
  rt.val(rt.slot_at(o, rt.shape_of(o), p0.slot)) == expect_len &&
  p1.key == sym_name.bits &&
  (p1.flags & 15U) == CONFIGURABLE &&
  rt.val(rt.slot_at(o, rt.shape_of(o), p1.slot)) == expect_name
}

///|
fn diff_baseline_objects(
  rt : Runtime,
  state : SessionState,
  core_base : CoreBaseline,
) -> Array[SnapPatch] {
  let patches : Array[SnapPatch] = []
  let base_rt = core_base.rt
  let global_addr = rt.global().ix()
  let session_gkeys = collect_session_global_keys(rt, state)
  for bi = 0; bi < core_base.addrs.length(); bi = bi + 1 {
    let o = core_base.addrs[bi]
    let kind = core_base.kinds[bi]
    if kind < CLASS_OBJECT {
      continue
    }
    let cur_h = rt.heap[u32i(o)]
    let base_h = base_rt.heap[u32i(o)]
    let cur_shape = rt.shape_of(o)
    let base_shape = base_rt.shape_of(o)
    let cur_s = rt.shapes[u32i(cur_shape)]
    let base_s = base_rt.shapes[u32i(base_shape)]
    let cur_f = encode_obj_flags(cur_h)
    let base_f = encode_obj_flags(base_h)
    let is_global = o == global_addr

    if !is_global &&
      cur_shape == base_shape &&
      cur_f == base_f &&
      rt.elems(o) == base_rt.elems(o) {
      let mut same = true
      let hcnt = cur_s.hidden.to_uint()
      for hi = 0U; hi < hcnt; hi = hi + 1U {
        if rt.val(o + 2U + hi) != base_rt.val(o + 2U + hi) {
          same = false
          break
        }
      }
      if same {
        let props = rt.tables[u32i(cur_s.table)].props
        let cnt = u32i(cur_s.count)
        for pi = 0; pi < cnt; pi = pi + 1 {
          let p = props[pi]
          if p.key != 0UL &&
            rt.val(rt.slot_at(o, cur_shape, p.slot)) !=
            base_rt.val(base_rt.slot_at(o, base_shape, p.slot)) {
            same = false
            break
          }
        }
      }
      if same && rt.elems(o) != 0U {
        let el = rt.elems(o)
        let cap = rt.list_cap(el)
        for ei = 0U; ei < cap; ei = ei + 1U {
          if rt.list_get(el, ei) != base_rt.list_get(el, ei) {
            same = false
            break
          }
        }
      }
      if same {
        continue
      }
    }

    if !is_global && is_unlazy_only_native(rt, base_rt, o) {
      continue
    }

    let patch : SnapPatch = {
      base_idx: bi,
      mask: 0,
      new_proto: val_null,
      new_flags: cur_f,
      hidden_diffs: [],
      elems: [],
      deletes: [],
      sets: [],
    }
    if cur_s.proto != base_s.proto {
      patch.mask = patch.mask | PMASK_PROTO
      patch.new_proto = if cur_s.proto == 0U {
        val_null
      } else {
        Value::object(cur_s.proto)
      }
    }
    let cleared_lazy = (base_f.to_int() & OFLAG_LAZY) != 0 &&
      (cur_f.to_int() & OFLAG_LAZY) == 0
    if cleared_lazy {
      patch.mask = patch.mask | PMASK_UNLAZY
    }
    if (cur_f.to_int() & OFLAG_LAZY.lnot()) !=
      (base_f.to_int() & OFLAG_LAZY.lnot()) {
      patch.mask = patch.mask | PMASK_FLAGS
    }
    let hcnt = cur_s.hidden.to_uint()
    for hi = 0U; hi < hcnt; hi = hi + 1U {
      let cv = rt.val(o + 2U + hi)
      let bv = base_rt.val(o + 2U + hi)
      if cv != bv {
        patch.hidden_diffs.push((hi, cv))
      }
    }
    if !patch.hidden_diffs.is_empty() {
      patch.mask = patch.mask | PMASK_HIDDEN
    }

    let cur_el = rt.elems(o)
    let base_el = base_rt.elems(o)
    let cur_ecap = if cur_el != 0U { rt.list_cap(cur_el) } else { 0U }
    let base_ecap = if base_el != 0U { base_rt.list_cap(base_el) } else { 0U }
    let max_ecap = if cur_ecap > base_ecap { cur_ecap } else { base_ecap }
    let mut elems_diff = false
    for ei = 0U; ei < max_ecap; ei = ei + 1U {
      let cv = if ei < cur_ecap { rt.list_get(cur_el, ei) } else { val_empty }
      let bv = if ei < base_ecap {
        base_rt.list_get(base_el, ei)
      } else {
        val_empty
      }
      if cv != bv {
        elems_diff = true
        break
      }
    }
    if elems_diff {
      patch.mask = patch.mask | PMASK_ELEMS
      for ei = 0U; ei < cur_ecap; ei = ei + 1U {
        let cv = rt.list_get(cur_el, ei)
        if !cv.is_empty() {
          patch.elems.push((ei, cv))
        }
      }
    }

    // Build effective base property map with ordinal positions to detect delete+re-add moves.
    let base_map : Map[UInt64, (UInt32, Value, Int)] = Map([])
    let mut base_ord = 0
    if cleared_lazy && kind == CLASS_NATIVE {
      let raw = base_rt.val(o + 2U).bits
      base_map.set(
        sym_length.bits,
        (CONFIGURABLE, Value::int(((raw >> 28) & 0xFFUL).to_int()), base_ord),
      )
      base_ord = base_ord + 1
      base_map.set(sym_name.bits, (CONFIGURABLE, base_rt.val(o + 3U), base_ord))
      base_ord = base_ord + 1
    }
    let bprops = base_rt.tables[u32i(base_s.table)].props
    let bcnt = u32i(base_s.count)
    for pi = 0; pi < bcnt; pi = pi + 1 {
      let p = bprops[pi]
      if p.key != 0UL {
        base_map.set(
          p.key,
          (
            p.flags & 15U,
            base_rt.val(base_rt.slot_at(o, base_shape, p.slot)),
            base_ord,
          ),
        )
        base_ord = base_ord + 1
      }
    }

    let cur_seen : Set[UInt64] = Set([])
    let moved_keys : Set[UInt64] = Set([])
    let cprops = rt.tables[u32i(cur_s.table)].props
    let ccnt = u32i(cur_s.count)
    let mut prev_ord = -1
    for pi = 0; pi < ccnt; pi = pi + 1 {
      let p = cprops[pi]
      if p.key == 0UL {
        continue
      }
      cur_seen.insert(p.key)
      let cf = p.flags & 15U
      let cv = rt.val(rt.slot_at(o, cur_shape, p.slot))
      if is_global && session_gkeys.contains(p.key) && cf == ENUMERABLE {
        continue
      }
      match base_map.get(p.key) {
        Some((bf, bv, ord)) =>
          if ord < prev_ord {
            // Key was deleted and re-added after a later baseline key; delete+re-add preserves order.
            moved_keys.insert(p.key)
            patch.deletes.push({ bits: p.key })
            patch.sets.push(({ bits: p.key }, cf, cv))
          } else {
            prev_ord = ord
            if cf != bf || cv != bv {
              patch.sets.push(({ bits: p.key }, cf, cv))
            }
          }
        None => patch.sets.push(({ bits: p.key }, cf, cv))
      }
    }
    base_map.each(fn(kb, _entry) {
      if !cur_seen.contains(kb) && !moved_keys.contains(kb) {
        patch.deletes.push({ bits: kb })
      }
    })
    if !patch.deletes.is_empty() {
      patch.mask = patch.mask | PMASK_DELETES
    }
    if !patch.sets.is_empty() {
      patch.mask = patch.mask | PMASK_SETS
    }
    if patch.mask != 0 {
      patches.push(patch)
    }
  }
  patches
}

///|
/// Serialize this live `SandboxSession` into a compact, versioned,
/// CRC32-checksummed **`MJSN` v1** binary snapshot.
pub fn SandboxSession::to_bytes(self : SandboxSession) -> Bytes raise JsError {
  if self.rt.disposed {
    raise snap_err("cannot snapshot disposed session")
  }
  if self.state.in_turn ||
    !self.rt.frames.is_empty() ||
    !self.rt.handlers.is_empty() {
    raise snap_err("cannot snapshot while a turn or synchronous JS frame is active")
  }
  if self.state.status == Suspended && self.state.pending_calls.is_empty() {
    raise snap_err("cannot snapshot suspended session with no pending host calls")
  }
  if self.rt.realms.length() != 1 {
    raise snap_err("snapshots only support single-realm sessions")
  }
  if self.rt.units.length() > MAX_SNAPSHOT_UNITS {
    raise snap_err("script unit count exceeds snapshot limit")
  }

  let core_base = get_core_baseline(self.rt.web_globals)
  let addr_to_base = build_session_addr_to_base(
    self.rt,
    self.state.core_base_end,
    self.state.session_base_end,
    core_base,
  )
  let enc : SnapEncoder = {
    rt: self.rt,
    session_end: self.state.session_base_end,
    addr_to_base,
    str_bytes: [],
    str_map: Map([]),
    visited: Map([]),
    node_addrs: [],
    node_kinds: [],
    private_entries: [],
  }

  // 1. Pre-intern session metadata strings
  let ns_sids : Array[(UInt32, Array[(UInt32, Int)])] = []
  for ns_entry in self.state.namespaces {
    let ns_sid = enc.intern_str(ns_entry.0)
    let msids : Array[(UInt32, Int)] = []
    for m in ns_entry.1 {
      msids.push((enc.intern_str(m.0), m.1))
    }
    ns_sids.push((ns_sid, msids))
  }
  let log_sids : Array[UInt32] = []
  for s in self.rt.logs {
    log_sids.push(enc.intern_str(s))
  }
  let unh_sids : Array[UInt32] = []
  for s in self.state.unhandled_rejections {
    unh_sids.push(enc.intern_str(s))
  }
  let term_sid = match self.state.status {
    Completed => enc.intern_str(js_value_to_wire_json(self.state.terminal_value))
    Failed => enc.intern_str(self.state.terminal_text)
    _ => 0U
  }
  let pending_sids : Array[(Int, UInt32, UInt32, UInt32, Value)] = []
  for c in self.state.pending_calls {
    match self.rt.host_pending.get(c.promise_id) {
      Some(pv) => {
        pending_sids.push(
          (
            c.promise_id,
            enc.intern_str(c.ns),
            enc.intern_str(c.name),
            enc.intern_str(js_values_to_wire_json(c.args)),
            pv,
          ),
        )
        enc.enqueue_val(pv)
      }
      None => raise snap_err("pending call missing VM promise")
    }
  }

  // 2. Diff baseline objects and enqueue all roots
  let patches = diff_baseline_objects(self.rt, self.state, core_base)
  for patch in patches {
    if (patch.mask & PMASK_PROTO) != 0 {
      enc.enqueue_val(patch.new_proto)
    }
    for hd in patch.hidden_diffs {
      enc.enqueue_val(hd.1)
    }
    for ed in patch.elems {
      enc.enqueue_val(ed.1)
    }
    for dk in patch.deletes {
      enc.enqueue_key(dk)
    }
    for st in patch.sets {
      enc.enqueue_key(st.0)
      enc.enqueue_val(st.2)
    }
  }
  if !self.rt.private_slots.is_empty() {
    self.rt.private_slots.each(fn(obj_addr, rec) {
      if obj_addr < self.state.session_base_end {
        enc.private_entries.push((Value::object(obj_addr), rec))
        enc.enqueue_val(rec)
      }
    })
  }
  enc.enqueue_val(self.rt.async_result)
  for p in self.rt.unhandled {
    enc.enqueue_val(p)
  }
  for ji = self.rt.next_job; ji < self.rt.jobs.length(); ji = ji + 1 {
    let j = self.rt.jobs[ji]
    enc.enqueue_val(j.a)
    enc.enqueue_val(j.b)
    enc.enqueue_val(j.c)
    enc.enqueue_val(j.d)
  }
  for sym in self.rt.symbol_registry {
    enc.enqueue_val(sym)
  }

  // 3. Transitively discover reachable user heap graph
  enc.trace_user_graph()

  // 4. Serialize MSBC v1 script units
  let unit_blobs : Array[Bytes] = Array(capacity=self.rt.units.length())
  for u in self.rt.units {
    let pre = match u.precompiled {
      Some(p) => p
      None => precompile_program(u.tree, u.name)
    }
    let cs : CompiledScript = { precompiled: pre, name: u.name }
    unit_blobs.push(cs.to_bytes())
  }

  // 5. Encode Sections 4, 5, 6 before writing Section 1 string pool
  let nodes_buf = enc.encode_nodes()

  let patches_buf : Array[Byte] = Array(capacity=128)
  write_uleb(patches_buf, i2u32(patches.length()))
  for patch in patches {
    write_uleb(patches_buf, i2u32(patch.base_idx))
    patches_buf.push(patch.mask.to_byte())
    if (patch.mask & PMASK_PROTO) != 0 {
      enc.write_val(patches_buf, patch.new_proto)
    }
    if (patch.mask & PMASK_FLAGS) != 0 {
      patches_buf.push(patch.new_flags)
    }
    if (patch.mask & PMASK_HIDDEN) != 0 {
      write_uleb(patches_buf, i2u32(patch.hidden_diffs.length()))
      for hd in patch.hidden_diffs {
        write_uleb(patches_buf, hd.0)
        enc.write_val(patches_buf, hd.1)
      }
    }
    if (patch.mask & PMASK_ELEMS) != 0 {
      write_uleb(patches_buf, i2u32(patch.elems.length()))
      for ed in patch.elems {
        write_uleb(patches_buf, ed.0)
        enc.write_val(patches_buf, ed.1)
      }
    }
    if (patch.mask & PMASK_DELETES) != 0 {
      write_uleb(patches_buf, i2u32(patch.deletes.length()))
      for dk in patch.deletes {
        enc.write_key(patches_buf, dk)
      }
    }
    if (patch.mask & PMASK_SETS) != 0 {
      write_uleb(patches_buf, i2u32(patch.sets.length()))
      for st in patch.sets {
        enc.write_key(patches_buf, st.0)
        patches_buf.push(st.1.to_byte())
        enc.write_val(patches_buf, st.2)
      }
    }
  }

  let aux_buf : Array[Byte] = Array(capacity=128)
  write_uleb(aux_buf, i2u32(pending_sids.length()))
  for ps in pending_sids {
    write_uleb(aux_buf, i2u32(ps.0))
    write_uleb(aux_buf, ps.1)
    write_uleb(aux_buf, ps.2)
    write_uleb(aux_buf, ps.3)
    enc.write_val(aux_buf, ps.4)
  }
  let has_async = !self.rt.async_result.is_undefined()
  if has_async {
    enc.write_val(aux_buf, self.rt.async_result)
  }
  write_uleb(aux_buf, i2u32(enc.private_entries.length()))
  for pe in enc.private_entries {
    enc.write_val(aux_buf, pe.0)
    enc.write_val(aux_buf, pe.1)
  }
  write_uleb(aux_buf, i2u32(self.rt.unhandled.length()))
  for up in self.rt.unhandled {
    enc.write_val(aux_buf, up)
  }
  let live_jobs = self.rt.jobs.length() - self.rt.next_job
  write_uleb(aux_buf, i2u32(live_jobs))
  for ji = self.rt.next_job; ji < self.rt.jobs.length(); ji = ji + 1 {
    let j = self.rt.jobs[ji]
    aux_buf.push(j.kind)
    enc.write_val(aux_buf, j.a)
    enc.write_val(aux_buf, j.b)
    enc.write_val(aux_buf, j.c)
    enc.write_val(aux_buf, j.d)
    write_uleb(aux_buf, j.realm)
  }
  write_uleb(aux_buf, i2u32(self.rt.symbol_registry.length()))
  for sym in self.rt.symbol_registry {
    enc.write_val(aux_buf, sym)
  }

  // 6. Assemble final payload
  let out : Array[Byte] = Array(
    capacity=64 + nodes_buf.length() + patches_buf.length() + aux_buf.length(),
  )
  out.push(SNAP_MAGIC_0)
  out.push(SNAP_MAGIC_1)
  out.push(SNAP_MAGIC_2)
  out.push(SNAP_MAGIC_3)
  out.push(SNAP_VERSION)
  let mut flags = 0
  if has_async {
    flags = flags | SNAP_FLAG_HAS_ASYNC_RESULT
  }
  if self.rt.web_globals {
    flags = flags | SNAP_FLAG_WEB_GLOBALS
  }
  if self.rt.strip_types {
    flags = flags | SNAP_FLAG_STRIP_TYPES
  }
  flags = flags | SNAP_FLAG_CRYPTO_STATE
  match self.state.status {
    Completed => flags = flags | SNAP_FLAG_COMPLETED
    Failed => flags = flags | SNAP_FLAG_FAILED
    Ready => flags = flags | SNAP_FLAG_READY
    Suspended => ()
  }
  out.push(flags.to_byte())
  out.push(b'\x00')
  out.push(b'\x00')
  out.push(b'\x00')
  out.push(b'\x00')
  out.push(b'\x00')
  out.push(b'\x00')

  // Section 1: Deduplicated WTF-8 String Pool
  write_uleb(out, i2u32(enc.str_bytes.length()))
  let mut total_str_bytes = 0
  for sb in enc.str_bytes {
    total_str_bytes = total_str_bytes + sb.length()
  }
  write_uleb(out, i2u32(total_str_bytes))
  for sb in enc.str_bytes {
    write_uleb(out, i2u32(sb.length()))
  }
  for sb in enc.str_bytes {
    for b in sb {
      out.push(b)
    }
  }

  // Section 2: Session Metadata & Determinism
  write_f64_le(out, self.rt.now_ms_val)
  write_u64_le(out, self.rt.random)
  for i = 0; i < 8; i = i + 1 {
    write_u32_le(out, self.rt.crypto_key[i])
  }
  write_uleb64(out, self.rt.crypto_counter)
  write_uleb(out, i2u32(self.state.next_promise_id))
  write_uleb(out, i2u32(ns_sids.length()))
  for ns in ns_sids {
    write_uleb(out, ns.0)
    write_uleb(out, i2u32(ns.1.length()))
    for m in ns.1 {
      write_uleb(out, m.0)
      write_uleb(out, i2u32(m.1))
    }
  }
  write_uleb(out, i2u32(log_sids.length()))
  for sid in log_sids {
    write_uleb(out, sid)
  }
  write_uleb(out, i2u32(unh_sids.length()))
  for sid in unh_sids {
    write_uleb(out, sid)
  }
  if self.state.status == Completed || self.state.status == Failed {
    write_uleb(out, term_sid)
  }

  // Section 3: Compiled Script Units (MSBC v1)
  write_uleb(out, i2u32(unit_blobs.length()))
  for blob in unit_blobs {
    write_uleb(out, i2u32(blob.length()))
    for i = 0; i < blob.length(); i = i + 1 {
      out.push(blob[i])
    }
  }

  // Sections 4, 5, 6
  for b in nodes_buf {
    out.push(b)
  }
  for b in patches_buf {
    out.push(b)
  }
  for b in aux_buf {
    out.push(b)
  }

  let mut crc = 0xFFFF_FFFFU
  for i = 12; i < out.length(); i = i + 1 {
    crc = snap_crc32_step(crc, out[i].to_uint())
  }
  crc = crc ^ 0xFFFF_FFFFU
  out[8] = crc.to_byte()
  out[9] = (crc >> 8).to_byte()
  out[10] = (crc >> 16).to_byte()
  out[11] = (crc >> 24).to_byte()
  Bytes::from_array(out)
}

// ============================================================================
// Deserializer & Strict Validator (`SandboxSession::from_bytes`)
// ============================================================================

///|
priv enum DecVal {
  Undef
  Null
  False
  True
  Empty
  Int(Int)
  Double(Double)
  Raw48(UInt64)
  BaseObj(Int)
  BaseStr(Int)
  BaseSym(Int)
  BaseCell(Int)
  UserNode(Int)
  PoolStr(Int)
  PoolAtom(Int)
  PcInsn(UInt32)
}

///|
priv enum DecKey {
  Index(UInt32)
  BaseStr(Int)
  PoolStr(Int)
  BaseSym(Int)
  UserSym(Int)
}

///|
priv struct DecProp {
  key : DecKey
  flags : UInt32
  val : DecVal
}

///|
priv struct DecEnvProp {
  key : DecKey
  slot : UInt32
  flags : UInt32
  val : DecVal
}

///|
priv struct DecGenFrame {
  func_id : UInt32
  pc_insn : UInt32
  g_input : UInt32
  g_mode : UInt32
  regs : Array[DecVal]
  handlers : Array[(UInt32, UInt32, DecVal)]
}

///|
priv enum DecNode {
  Sym(Int, DecVal)
  Big(Bool, Array[UInt64])
  Acc(DecVal, DecVal)
  List(Array[DecVal])
  Obj(
    Byte,
    Byte,
    DecVal,
    Array[DecVal],
    Array[(UInt32, DecVal)],
    Array[DecProp],
  )
  Env(Byte, DecVal, DecVal, DecVal, Array[DecEnvProp])
  MapSet(Bool, Byte, DecVal, UInt64, Array[(DecVal, DecVal, UInt64)], Array[DecProp])
  WeakMap(Bool, Byte, DecVal, Array[(DecVal, DecVal)], Array[DecProp])
  ArrayBuf(Byte, Byte, DecVal, DecVal, Bool, DecVal, Array[Byte], Array[DecProp])
  Gen(
    UInt32,
    Byte,
    DecVal,
    UInt32,
    DecVal,
    DecVal,
    DecVal,
    DecVal,
    DecVal,
    DecGenFrame?,
    Array[DecProp],
  )
}

///|
priv struct DecPatch {
  base_idx : Int
  mask : Int
  new_proto : DecVal
  new_flags : Byte
  hidden_diffs : Array[(UInt32, DecVal)]
  elems : Array[(UInt32, DecVal)]
  deletes : Array[DecKey]
  sets : Array[DecProp]
}

///|
priv struct SnapDecoder {
  r : BcReader
  heap_limit : UInt64
  max_str : Int
  max_arr : Int
  mut budget : UInt64
  str_raw : Array[Array[Byte]]
  str_text_cache : Array[String?]
  mut core_base_count : Int
  mut base_addrs : Array[UInt32]
  mut base_kinds : Array[Byte]
  mut node_count : Int
}

///|
fn SnapDecoder::charge(self : SnapDecoder, bytes : UInt64) -> Unit raise JsError {
  self.budget = self.budget + bytes
  if self.budget > self.heap_limit {
    raise snap_err("snapshot exceeds sandbox heap_limit")
  }
}

///|
fn SnapDecoder::read_sid(self : SnapDecoder) -> Int raise JsError {
  let id = self.r.read_uleb().reinterpret_as_int()
  if id < 0 || id >= self.str_raw.length() {
    raise snap_err("string pool index out of range")
  }
  id
}

///|
fn SnapDecoder::str_at(self : SnapDecoder, sid : Int) -> String raise JsError {
  let s = self.internal_str_at(sid)
  if s.length() > self.max_str {
    raise snap_err("string length exceeds max_string_len")
  }
  s
}

///|
/// Decode a snapshot string-pool entry without enforcing guest `max_string_len`
/// (used for internal wire JSON envelopes and log/error metadata, which are
/// already bounded by continuous `dec.charge` against `heap_limit` and whose
/// embedded guest strings are individually checked during wire parsing).
fn SnapDecoder::internal_str_at(self : SnapDecoder, sid : Int) -> String {
  match self.str_text_cache[sid] {
    Some(s) => s
    None => {
      let s = @parse.wtf8_to_string(self.str_raw[sid][:])
      self.str_text_cache[sid] = Some(s)
      s
    }
  }
}

///|
fn SnapDecoder::read_base_idx(
  self : SnapDecoder,
  expected_kind : Int,
) -> Int raise JsError {
  let idx = self.r.read_uleb().reinterpret_as_int()
  if idx < 0 || idx >= self.base_addrs.length() {
    raise snap_err("baseline index out of range")
  }
  let k = self.base_kinds[idx]
  let ok = match expected_kind {
    0 => k >= CLASS_OBJECT
    1 => k == KIND_STRING
    2 => k == KIND_SYMBOL
    _ => k == KIND_LIST || k == KIND_ACCESSOR
  }
  if !ok {
    raise snap_err("baseline cell kind mismatch")
  }
  idx
}

///|
fn SnapDecoder::read_node_idx(self : SnapDecoder) -> Int raise JsError {
  let idx = self.r.read_uleb().reinterpret_as_int()
  if idx < 0 || idx >= self.node_count {
    raise snap_err("user node index out of range")
  }
  idx
}

///|
fn SnapDecoder::read_val(
  self : SnapDecoder,
  allow_pc? : Bool = false,
) -> DecVal raise JsError {
  let tag = self.r.read_u8()
  if tag == VTAG_UNDEF {
    DecVal::Undef
  } else if tag == VTAG_NULL {
    DecVal::Null
  } else if tag == VTAG_FALSE {
    DecVal::False
  } else if tag == VTAG_TRUE {
    DecVal::True
  } else if tag == VTAG_EMPTY {
    DecVal::Empty
  } else if tag == VTAG_INT {
    DecVal::Int(zigzag_decode(self.r.read_uleb()))
  } else if tag == VTAG_DOUBLE {
    DecVal::Double(self.r.read_f64())
  } else if tag == VTAG_RAW48 {
    let raw = snap_read_uleb64(self.r)
    if raw > 0xFFFF_FFFF_FFFFUL {
      raise snap_err("raw48 value exceeds 48 bits")
    }
    DecVal::Raw48(raw)
  } else if tag == VTAG_BASE_OBJ {
    DecVal::BaseObj(self.read_base_idx(0))
  } else if tag == VTAG_BASE_STR {
    DecVal::BaseStr(self.read_base_idx(1))
  } else if tag == VTAG_BASE_SYM {
    DecVal::BaseSym(self.read_base_idx(2))
  } else if tag == VTAG_BASE_CELL {
    DecVal::BaseCell(self.read_base_idx(3))
  } else if tag == VTAG_USER_NODE {
    DecVal::UserNode(self.read_node_idx())
  } else if tag == VTAG_POOL_STR {
    DecVal::PoolStr(self.read_sid())
  } else if tag == VTAG_POOL_ATOM {
    DecVal::PoolAtom(self.read_sid())
  } else if tag == VTAG_PC {
    if !allow_pc {
      raise snap_err("unexpected PC tag outside generator frame")
    }
    DecVal::PcInsn(self.r.read_uleb())
  } else {
    raise snap_err("invalid value tag")
  }
}

///|
fn SnapDecoder::read_key(self : SnapDecoder) -> DecKey raise JsError {
  let tag = self.r.read_u8()
  if tag == KTAG_INDEX {
    let idx = self.r.read_uleb()
    if idx == NIL {
      raise snap_err("invalid array index key")
    }
    DecKey::Index(idx)
  } else if tag == KTAG_BASE_STR {
    DecKey::BaseStr(self.read_base_idx(1))
  } else if tag == KTAG_POOL_STR {
    DecKey::PoolStr(self.read_sid())
  } else if tag == KTAG_BASE_SYM {
    DecKey::BaseSym(self.read_base_idx(2))
  } else if tag == KTAG_USER_SYM {
    DecKey::UserSym(self.read_node_idx())
  } else {
    raise snap_err("invalid key tag")
  }
}

///|
fn SnapDecoder::read_props(self : SnapDecoder) -> Array[DecProp] raise JsError {
  let cnt = self.r.read_count(3)
  self.charge(cnt.to_uint64() * 24UL)
  let out : Array[DecProp] = Array(capacity=cnt)
  for _i = 0; _i < cnt; _i = _i + 1 {
    let key = self.read_key()
    let f = self.r.read_u8().to_uint()
    if f > 15U {
      raise snap_err("invalid property flags")
    }
    let val = self.read_val()
    out.push({ key, flags: f, val })
  }
  out
}

///|
fn SnapDecoder::read_elems(
  self : SnapDecoder,
) -> Array[(UInt32, DecVal)] raise JsError {
  let cnt = self.r.read_count(2)
  if cnt > self.max_arr {
    raise snap_err("element count exceeds max_array_len")
  }
  self.charge(cnt.to_uint64() * 16UL)
  let out : Array[(UInt32, DecVal)] = Array(capacity=cnt)
  for _i = 0; _i < cnt; _i = _i + 1 {
    let idx = self.r.read_uleb()
    if idx.to_uint64() > self.max_arr.to_uint64() {
      raise snap_err("element index exceeds max_array_len")
    }
    let v = self.read_val()
    out.push((idx, v))
  }
  out
}

///|
fn valid_node_object_class(cls : Byte, hcount : UInt32) -> Bool {
  if cls == CLASS_OBJECT || cls == CLASS_PLAIN_ARGUMENTS {
    hcount == 0U
  } else if cls == CLASS_ARRAY ||
    cls == CLASS_ERROR ||
    cls == CLASS_BOOLEAN ||
    cls == CLASS_NUMBER ||
    cls == CLASS_STRING ||
    cls == CLASS_SYMBOL ||
    cls == CLASS_BIGINT ||
    cls == CLASS_DATE {
    hcount == 1U
  } else if cls == CLASS_ARGUMENTS || cls == CLASS_WEAK_REF {
    hcount == 2U
  } else if cls == CLASS_BOUND || cls == CLASS_PROXY {
    hcount == 3U
  } else if cls == CLASS_REGEXP ||
    cls == CLASS_TYPED_ARRAY ||
    cls == CLASS_DATA_VIEW {
    hcount == 4U
  } else if cls == CLASS_FUNCTION {
    hcount == 6U
  } else if cls == CLASS_PROMISE {
    hcount == 7U
  } else if cls == CLASS_NATIVE {
    hcount >= 2U && hcount <= 16U
  } else if cls == CLASS_STATE {
    hcount >= 1U && hcount <= 16U
  } else {
    false
  }
}

///|
fn check_obj_flags_for_class(cls : Byte, oflags : Byte) -> Unit raise JsError {
  let f = oflags.to_int()
  if f > 31 {
    raise snap_err("invalid object flags")
  }
  if (f & OFLAG_LAZY) != 0 && cls != CLASS_NATIVE && cls != CLASS_FUNCTION {
    raise snap_err("HF_LAZY only allowed on function or native cells")
  }
}

///|
fn SnapDecoder::read_nodes(self : SnapDecoder) -> Array[DecNode] raise JsError {
  let count = self.r.read_count(1)
  self.node_count = count
  self.charge(count.to_uint64() * 32UL)
  let nodes : Array[DecNode] = Array(capacity=count)
  for _i = 0; _i < count; _i = _i + 1 {
    let nk = self.r.read_u8()
    if nk == NODE_SYMBOL {
      let sf = self.r.read_u8().to_int()
      if sf > 3 {
        raise snap_err("invalid symbol flags")
      }
      let desc = self.read_val()
      nodes.push(DecNode::Sym(sf, desc))
    } else if nk == NODE_BIGINT {
      let neg_b = self.r.read_u8()
      if neg_b != b'\x00' && neg_b != b'\x01' {
        raise snap_err("invalid bigint sign")
      }
      let lc = self.r.read_count(8)
      if lc > 131_072 {
        raise snap_err("bigint limb count too large")
      }
      self.charge(lc.to_uint64() * 8UL)
      let limbs : Array[UInt64] = Array(capacity=lc)
      for _k = 0; _k < lc; _k = _k + 1 {
        limbs.push(snap_read_u64_le(self.r))
      }
      nodes.push(DecNode::Big(neg_b == b'\x01', limbs))
    } else if nk == NODE_ACCESSOR {
      let g = self.read_val()
      let s = self.read_val()
      nodes.push(DecNode::Acc(g, s))
    } else if nk == NODE_LIST {
      let len = self.r.read_count(1)
      if len > 0x10_0000 {
        raise snap_err("internal list length exceeds limit")
      }
      self.charge(len.to_uint64() * 8UL)
      let items : Array[DecVal] = Array(capacity=len)
      for _k = 0; _k < len; _k = _k + 1 {
        items.push(self.read_val())
      }
      nodes.push(DecNode::List(items))
    } else if nk == NODE_OBJECT {
      let cls = self.r.read_u8()
      let oflags = self.r.read_u8()
      check_obj_flags_for_class(cls, oflags)
      let proto = self.read_val()
      let hcount = self.r.read_uleb()
      if !valid_node_object_class(cls, hcount) {
        raise snap_err("invalid object class or hidden slot count")
      }
      let hidden : Array[DecVal] = Array(capacity=u32i(hcount))
      for _k = 0U; _k < hcount; _k = _k + 1U {
        hidden.push(self.read_val())
      }
      let elems = self.read_elems()
      let props = self.read_props()
      nodes.push(DecNode::Obj(cls, oflags, proto, hidden, elems, props))
    } else if nk == NODE_ENV {
      let oflags = self.r.read_u8()
      check_obj_flags_for_class(CLASS_ENV, oflags)
      let h0 = self.read_val()
      let h1 = self.read_val()
      let h2 = self.read_val()
      let pcnt = self.r.read_count(4)
      if i2u32(pcnt) > BC_MAX_ENV_SLOTS {
        raise snap_err("env slot count exceeds limit")
      }
      self.charge(pcnt.to_uint64() * 24UL)
      let props : Array[DecEnvProp] = Array(capacity=pcnt)
      let mut max_slot = 0U
      for _k = 0; _k < pcnt; _k = _k + 1 {
        let key = self.read_key()
        let slot = self.r.read_uleb()
        if slot >= BC_MAX_ENV_SLOTS {
          raise snap_err("env slot index out of range")
        }
        if slot > max_slot {
          max_slot = slot
        }
        let f = self.r.read_u8().to_uint()
        if f > 15U {
          raise snap_err("invalid env property flags")
        }
        let val = self.read_val()
        props.push({ key, slot, flags: f, val })
      }
      if !props.is_empty() {
        self.charge((max_slot.to_uint64() + 1UL) * 8UL)
      }
      nodes.push(DecNode::Env(oflags, h0, h1, h2, props))
    } else if nk == NODE_MAP_SET {
      let is_set_b = self.r.read_u8()
      if is_set_b != b'\x00' && is_set_b != b'\x01' {
        raise snap_err("invalid map/set flag")
      }
      let is_set = is_set_b == b'\x01'
      let oflags = self.r.read_u8()
      check_obj_flags_for_class(
        if is_set { CLASS_SET } else { CLASS_MAP },
        oflags,
      )
      let proto = self.read_val()
      let next_ser = snap_read_uleb64(self.r)
      if next_ser > 0xFFFF_FFFF_FFFFUL {
        raise snap_err("collection serial out of range")
      }
      let ecnt = self.r.read_count(if is_set { 2 } else { 3 })
      if ecnt > self.max_arr {
        raise snap_err("collection size exceeds max_array_len")
      }
      self.charge(ecnt.to_uint64() * 32UL)
      let entries : Array[(DecVal, DecVal, UInt64)] = Array(capacity=ecnt)
      for _k = 0; _k < ecnt; _k = _k + 1 {
        let kv = self.read_val()
        let vv = if is_set { kv } else { self.read_val() }
        let ser = snap_read_uleb64(self.r)
        if ser > 0xFFFF_FFFF_FFFFUL {
          raise snap_err("entry serial out of range")
        }
        entries.push((kv, vv, ser))
      }
      let props = self.read_props()
      nodes.push(DecNode::MapSet(is_set, oflags, proto, next_ser, entries, props))
    } else if nk == NODE_WEAK_MAP {
      let is_set_b = self.r.read_u8()
      if is_set_b != b'\x00' && is_set_b != b'\x01' {
        raise snap_err("invalid weak collection flag")
      }
      let is_set = is_set_b == b'\x01'
      let oflags = self.r.read_u8()
      check_obj_flags_for_class(CLASS_WEAK_MAP, oflags)
      let proto = self.read_val()
      let ecnt = self.r.read_count(if is_set { 1 } else { 2 })
      if ecnt > self.max_arr {
        raise snap_err("weak collection size exceeds max_array_len")
      }
      self.charge(ecnt.to_uint64() * 24UL)
      let entries : Array[(DecVal, DecVal)] = Array(capacity=ecnt)
      for _k = 0; _k < ecnt; _k = _k + 1 {
        let kv = self.read_val()
        let vv = if is_set { DecVal::True } else { self.read_val() }
        entries.push((kv, vv))
      }
      let props = self.read_props()
      nodes.push(DecNode::WeakMap(is_set, oflags, proto, entries, props))
    } else if nk == NODE_ARRAY_BUFFER {
      let ab_mode = self.r.read_u8()
      if ab_mode > b'\x02' {
        raise snap_err("invalid ArrayBuffer mode")
      }
      let oflags = self.r.read_u8()
      check_obj_flags_for_class(CLASS_ARRAY_BUFFER, oflags)
      let proto = self.read_val()
      let max_len = self.read_val()
      let shared_b = self.r.read_u8()
      if shared_b != b'\x00' && shared_b != b'\x01' {
        raise snap_err("invalid ArrayBuffer shared flag")
      }
      let extra = self.read_val()
      let bytes : Array[Byte] = if ab_mode == b'\x00' {
        let blen = self.r.read_count(1)
        if blen.to_uint64() > self.heap_limit {
          raise snap_err("ArrayBuffer length exceeds heap_limit")
        }
        self.charge(blen.to_uint64())
        let arr = Array::make(blen, b'\x00')
        let p = self.r.pos
        for k = 0; k < blen; k = k + 1 {
          arr[k] = self.r.data[p + k]
        }
        self.r.pos = p + blen
        arr
      } else {
        []
      }
      let props = self.read_props()
      nodes.push(
        DecNode::ArrayBuf(
          ab_mode,
          oflags,
          proto,
          max_len,
          shared_b == b'\x01',
          extra,
          bytes,
          props,
        ),
      )
    } else if nk == NODE_GENERATOR {
      let hcount = self.r.read_u8().to_uint()
      if hcount != 10U && hcount != 11U {
        raise snap_err("invalid generator hidden count")
      }
      let oflags = self.r.read_u8()
      check_obj_flags_for_class(CLASS_GENERATOR, oflags)
      let proto = self.read_val()
      let gstate = self.r.read_u8().to_uint()
      if gstate != G_START &&
        gstate != G_YIELD &&
        gstate != G_DELEGATE &&
        gstate != G_DONE &&
        gstate != G_AWAIT {
        raise snap_err("invalid generator state")
      }
      let gasync = self.read_val()
      match gasync {
        DecVal::Undef =>
          if hcount != 10U {
            raise snap_err("async function frame must have 10 hidden slots")
          }
        DecVal::False | DecVal::True =>
          if hcount != 11U {
            raise snap_err("generator object must have 11 hidden slots")
          }
        _ => raise snap_err("invalid generator async tag")
      }
      let gpromise = self.read_val()
      let ghead = self.read_val()
      let gtail = self.read_val()
      let gret = if hcount >= 11U { self.read_val() } else { DecVal::Undef }
      let has_frame_b = self.r.read_u8()
      if has_frame_b != b'\x00' && has_frame_b != b'\x01' {
        raise snap_err("invalid generator frame flag")
      }
      let frame : DecGenFrame? = if has_frame_b == b'\x01' {
        if gstate == G_DONE {
          raise snap_err("done generator must not carry frame")
        }
        let func_id = self.r.read_uleb()
        let pc_insn = self.r.read_uleb()
        let g_input = self.r.read_uleb()
        let g_mode = self.r.read_uleb()
        let live = self.r.read_count(1)
        if live < 5 || i2u32(live) > BC_MAX_REGS {
          raise snap_err("invalid generator live register count")
        }
        self.charge(live.to_uint64() * 8UL)
        let regs : Array[DecVal] = Array(capacity=live)
        for _k = 0; _k < live; _k = _k + 1 {
          regs.push(self.read_val(allow_pc=true))
        }
        let hcnt = self.r.read_count(3)
        if hcnt > 1024 {
          raise snap_err("too many generator exception handlers")
        }
        self.charge(hcnt.to_uint64() * 24UL)
        let handlers : Array[(UInt32, UInt32, DecVal)] = Array(capacity=hcnt)
        for _k = 0; _k < hcnt; _k = _k + 1 {
          let h_pc = self.r.read_uleb()
          let h_rel = self.r.read_uleb()
          let h_env = self.read_val()
          handlers.push((h_pc, h_rel, h_env))
        }
        Some({ func_id, pc_insn, g_input, g_mode, regs, handlers })
      } else {
        if gstate != G_DONE {
          raise snap_err("suspended generator missing frame")
        }
        None
      }
      let props = self.read_props()
      nodes.push(
        DecNode::Gen(
          hcount,
          oflags,
          proto,
          gstate,
          gasync,
          gpromise,
          ghead,
          gtail,
          gret,
          frame,
          props,
        ),
      )
    } else {
      raise snap_err("unknown user node kind")
    }
  }
  nodes
}

///|
fn SnapDecoder::read_patches(self : SnapDecoder) -> Array[DecPatch] raise JsError {
  let cnt = self.r.read_count(2)
  self.charge(cnt.to_uint64() * 32UL)
  let out : Array[DecPatch] = Array(capacity=cnt)
  for _i = 0; _i < cnt; _i = _i + 1 {
    let base_idx = self.read_base_idx(0)
    if base_idx >= self.core_base_count {
      raise snap_err("baseline patch cannot target frozen session globals")
    }
    let kind = self.base_kinds[base_idx]
    let mask = self.r.read_u8().to_int()
    if mask > 127 {
      raise snap_err("invalid baseline patch mask")
    }
    if (mask & PMASK_UNLAZY) != 0 && kind != CLASS_NATIVE && kind != CLASS_STATE {
      raise snap_err("PMASK_UNLAZY only allowed on CLASS_NATIVE or Temporal")
    }
    let new_proto = if (mask & PMASK_PROTO) != 0 {
      self.read_val()
    } else {
      DecVal::Null
    }
    let new_flags = if (mask & PMASK_FLAGS) != 0 {
      let fb = self.r.read_u8()
      check_obj_flags_for_class(kind, fb)
      fb
    } else {
      b'\x00'
    }
    let hidden_diffs : Array[(UInt32, DecVal)] = []
    if (mask & PMASK_HIDDEN) != 0 {
      let hc = self.r.read_count(2)
      for _k = 0; _k < hc; _k = _k + 1 {
        let hi = self.r.read_uleb()
        let hv = self.read_val()
        hidden_diffs.push((hi, hv))
      }
    }
    let elems = if (mask & PMASK_ELEMS) != 0 {
      self.read_elems()
    } else {
      []
    }
    let deletes : Array[DecKey] = []
    if (mask & PMASK_DELETES) != 0 {
      let dc = self.r.read_count(2)
      for _k = 0; _k < dc; _k = _k + 1 {
        deletes.push(self.read_key())
      }
    }
    let sets = if (mask & PMASK_SETS) != 0 {
      self.read_props()
    } else {
      []
    }
    out.push({
      base_idx,
      mask,
      new_proto,
      new_flags,
      hidden_diffs,
      elems,
      deletes,
      sets,
    })
  }
  out
}

///|
priv struct RestoreCtx {
  rt : Runtime
  state : SessionState
  str_raw : Array[Array[Byte]]
  str_vals : Array[Value?]
  atom_keys : Array[Key?]
  base_addrs : Array[UInt32]
  node_vals : Array[Value]
  func_offs_cache : Map[UInt32, Array[UInt32]]
}

///|
fn RestoreCtx::check_budget(
  self : RestoreCtx,
  extra_bytes : UInt64,
) -> Unit raise JsError {
  if extra_bytes > self.rt.heap_limit ||
    self.rt.live_bytes + self.rt.debt + extra_bytes > self.rt.heap_limit {
    raise snap_err("restored VM state exceeds sandbox heap_limit")
  }
}

///|
fn RestoreCtx::pool_str(self : RestoreCtx, sid : Int) -> Value raise JsError {
  match self.str_vals[sid] {
    Some(v) => v
    None => {
      let raw = self.str_raw[sid]
      self.check_budget(raw.length().to_uint64() * 2UL + 16UL)
      let v = self.rt.str_wtf8(raw[:])
      if self.rt.str_len(v).to_uint64() > self.rt.max_allowed_string_len() {
        raise snap_err("string length exceeds max_string_len")
      }
      self.str_vals[sid] = Some(v)
      v
    }
  }
}

///|
fn RestoreCtx::pool_atom_key(self : RestoreCtx, sid : Int) -> Key raise JsError {
  match self.atom_keys[sid] {
    Some(k) => k
    None => {
      let v = self.pool_str(sid)
      let k = self.rt.key_of(v)
      self.atom_keys[sid] = Some(k)
      k
    }
  }
}

///|
fn RestoreCtx::resolve_val(self : RestoreCtx, dv : DecVal) -> Value raise JsError {
  match dv {
    Undef => val_undefined
    Null => val_null
    False => val_false
    True => val_true
    Empty => val_empty
    Int(i) => Value::int(i)
    Double(d) => Value::double(d)
    Raw48(raw) => Value::raw(raw)
    BaseObj(bi) => Value::object(self.base_addrs[bi])
    BaseStr(bi) => Value::string(self.base_addrs[bi])
    BaseSym(bi) => Value::symbol(self.base_addrs[bi])
    BaseCell(bi) => Value::cell(self.base_addrs[bi])
    UserNode(nid) => self.node_vals[nid]
    PoolStr(sid) => self.pool_str(sid)
    PoolAtom(sid) => {
      let k = self.pool_atom_key(sid)
      if k.is_string() {
        { bits: k.bits }
      } else {
        self.pool_str(sid)
      }
    }
    PcInsn(_) => raise snap_err("unexpected PC value outside generator frame")
  }
}

///|
fn RestoreCtx::resolve_key(self : RestoreCtx, dk : DecKey) -> Key raise JsError {
  match dk {
    Index(i) => Key::index(i)
    BaseStr(bi) => { bits: Value::string(self.base_addrs[bi]).bits }
    PoolStr(sid) => self.pool_atom_key(sid)
    BaseSym(bi) => { bits: Value::symbol(self.base_addrs[bi]).bits }
    UserSym(nid) => {
      let v = self.node_vals[nid]
      if !v.is_symbol() {
        raise snap_err("symbol key points to non-symbol node")
      }
      { bits: v.bits }
    }
  }
}

///|
fn RestoreCtx::resolve_proto(
  self : RestoreCtx,
  dv : DecVal,
) -> UInt32 raise JsError {
  let v = self.resolve_val(dv)
  if v.is_null() {
    0U
  } else if v.is_object() {
    let cls = self.rt.class_of(v)
    if cls == CLASS_ENV || self.rt.is_state(v, STATE_CAPABILITY) {
      raise snap_err("internal VM object cannot be a prototype")
    }
    v.ix()
  } else {
    raise snap_err("prototype must be null or object")
  }
}

///|
fn RestoreCtx::check_guest_value(
  self : RestoreCtx,
  v : Value,
  allow_empty : Bool,
) -> Unit raise JsError {
  if v.is_cell() {
    raise snap_err("internal raw cell cannot appear in guest-visible slot")
  }
  if v.is_empty() && !allow_empty {
    raise snap_err("internal empty sentinel cannot appear in guest-visible slot")
  }
  if v.is_object() {
    let cls = self.rt.class_of(v)
    if cls == CLASS_ENV || self.rt.is_state(v, STATE_CAPABILITY) {
      raise snap_err("internal VM object cannot appear in guest-visible slot")
    }
    if cls == CLASS_GENERATOR && self.rt.hidden(v, G_ASYNC).is_undefined() {
      raise snap_err("internal async frame cannot appear in guest-visible slot")
    }
  }
}

///|
fn RestoreCtx::validate_prop_value(
  self : RestoreCtx,
  flags : UInt32,
  v : Value,
  allow_empty? : Bool = false,
) -> Unit raise JsError {
  if (flags & ACCESSOR) != 0U {
    if !v.is_cell() || self.rt.kind_of(v.ix()) != KIND_ACCESSOR {
      raise snap_err("accessor property must reference KIND_ACCESSOR cell")
    }
  } else {
    self.check_guest_value(v, allow_empty)
  }
}

///|
fn RestoreCtx::restore_props(
  self : RestoreCtx,
  o : UInt32,
  props : Array[DecProp],
) -> Unit raise JsError {
  for p in props {
    let k = self.resolve_key(p.key)
    let v = self.resolve_val(p.val)
    self.validate_prop_value(p.flags, v)
    self.check_budget(64UL)
    self.rt.add_prop(o, k, p.flags, v)
  }
}

///|
fn RestoreCtx::restore_elems(
  self : RestoreCtx,
  o : UInt32,
  elems : Array[(UInt32, DecVal)],
  elem_flags : UInt32,
) -> Unit raise JsError {
  if elems.is_empty() {
    return
  }
  let mut max_dense = 0U
  let mut dense_cnt = 0
  for e in elems {
    if e.0 == NIL {
      raise snap_err("invalid element index 0xFFFFFFFF")
    }
    if e.0 < 0x0010_0000U {
      if dense_cnt == 0 || e.0 > max_dense {
        max_dense = e.0
      }
      dense_cnt = dense_cnt + 1
    }
  }
  // Allocate a dense backing list only when reasonably dense and within live heap budget;
  // otherwise keep sparse high indices as dictionary properties to prevent tiny-payload OOM.
  let use_dense = dense_cnt > 0 &&
    (max_dense < 4096U || dense_cnt.to_uint64() * 4UL >= max_dense.to_uint64())
  let mut list = 0U
  if use_dense {
    let list_need = max_dense + 1U
    self.check_budget((list_need.to_uint64() + 1UL) * 8UL)
    list = self.rt.new_list(list_need)
    self.rt.set_elems(o, list)
  }
  for e in elems {
    let v = self.resolve_val(e.1)
    self.check_guest_value(v, false)
    if use_dense && e.0 < 0x0010_0000U {
      self.rt.list_set(list, e.0, v)
    } else {
      self.check_budget(64UL)
      self.rt.add_prop(o, Key::index(e.0), elem_flags, v)
    }
  }
  if (self.rt.heap[u32i(o)] & HF_PROTO) != 0UL {
    self.rt.index_protos = true
  }
}

///|
fn RestoreCtx::get_func_offs(
  self : RestoreCtx,
  func_id : UInt32,
) -> Array[UInt32] raise JsError {
  match self.func_offs_cache.get(func_id) {
    Some(offs) => offs
    None => {
      let offs = self.rt.func_insn_offsets(func_id)
      self.check_budget(0UL)
      self.func_offs_cache.set(func_id, offs)
      offs
    }
  }
}

///|
fn RestoreCtx::validate_promise(
  self : RestoreCtx,
  o : Value,
) -> Unit raise JsError {
  let rt = self.rt
  let pstate = rt.hidden(o, 0U).bits
  if pstate > 2UL {
    raise snap_err("invalid Promise state")
  }
  if pstate != 0UL {
    self.check_guest_value(rt.hidden(o, 1U), false)
  }
  let head = rt.hidden(o, 2U)
  let tail = rt.hidden(o, 3U)
  let rcnt_val = rt.hidden(o, 6U).bits
  let lim = rt.limits.max_pending_promises
  if pstate == 0UL {
    if rt.pending_promises >= lim {
      raise snap_err("restored pending promises exceed max_pending_promises")
    }
    rt.pending_promises = rt.pending_promises + 1
    let mut cur = head
    let mut last = val_undefined
    let mut count = 0
    let seen : Set[UInt32] = Set([])
    while !cur.is_undefined() && !cur.is_empty() {
      if !cur.is_cell() || rt.kind_of(cur.ix()) != KIND_LIST {
        raise snap_err("invalid Promise reaction list cell")
      }
      let cix = cur.ix()
      if seen.contains(cix) {
        raise snap_err("cycle in Promise reaction list")
      }
      seen.insert(cix)
      if rt.list_cap(cix) < 4U {
        raise snap_err("truncated Promise reaction node")
      }
      let child = rt.list_get(cix, 0U)
      if rt.class_of(child) != CLASS_PROMISE &&
        !rt.is_state(child, STATE_CAPABILITY) &&
        !(
          rt.class_of(child) == CLASS_GENERATOR &&
          rt.hidden(child, G_STATE).ix() != G_DONE
        ) {
        raise snap_err("invalid Promise reaction child target")
      }
      self.check_guest_value(rt.list_get(cix, 1U), false)
      self.check_guest_value(rt.list_get(cix, 2U), false)
      count = count + 1
      if rt.pending_reactions + count > lim {
        raise snap_err("restored promise reactions exceed max_pending_promises")
      }
      last = cur
      cur = rt.list_get(cix, 3U)
    }
    if last != tail || count.to_uint64() != rcnt_val {
      raise snap_err("inconsistent Promise reaction list metadata")
    }
    rt.pending_reactions = rt.pending_reactions + count
  } else if !head.is_undefined() || !tail.is_undefined() || rcnt_val != 0UL {
    raise snap_err("settled Promise must not carry pending reactions")
  }
}

///|
fn RestoreCtx::validate_native(
  self : RestoreCtx,
  o : Value,
  hcount : UInt32,
) -> Unit raise JsError {
  let rt = self.rt
  let raw_v = rt.hidden(o, 0U)
  if raw_v.bits > 0xFFFF_FFFF_FFFFUL {
    raise snap_err("invalid CLASS_NATIVE descriptor")
  }
  let raw = raw_v.bits
  let mod_id = (raw & 0xFFFUL).to_uint()
  let fn_id = ((raw >> 12) & 0xFFFFUL).to_uint()
  let nflags = ((raw >> 36) & 0xFUL).to_uint()
  let realm = ((raw >> 40) & 0xFFUL).to_uint()
  if mod_id >= i2u32(rt.mods.length()) || realm != 0U {
    raise snap_err("invalid CLASS_NATIVE module or realm")
  }
  // Never allow user-allocated natives to forge NATIVE_SAFE (disables GC barrier).
  if (nflags & NATIVE_SAFE) != 0U {
    raise snap_err("forged NATIVE_SAFE flag on user native function")
  }
  let name_v = rt.hidden(o, 1U)
  if !name_v.is_string() && !name_v.is_undefined() {
    raise snap_err("invalid CLASS_NATIVE name slot")
  }
  if mod_id == rt.modules.dispatcher {
    raise snap_err("module dispatcher native not allowed in snapshot")
  }
  if mod_id == rt.promise_mod {
    if fn_id == 1U || fn_id == 2U {
      if hcount < 3U {
        raise snap_err("invalid promise resolver native state")
      }
      let g = rt.hidden(o, 2U)
      if !g.is_cell() || rt.kind_of(g.ix()) != KIND_LIST || rt.list_cap(g.ix()) < 1U {
        raise snap_err("invalid promise resolver gate cell")
      }
      let target = rt.list_get(g.ix(), 0U)
      if !target.is_empty() && rt.class_of(target) != CLASS_PROMISE {
        raise snap_err("promise resolver gate must reference Promise")
      }
    } else if fn_id == 15U {
      if hcount < 3U || !rt.is_state(rt.hidden(o, 2U), STATE_CAPABILITY) {
        raise snap_err("invalid promise capability executor state")
      }
    } else if fn_id == 16U || fn_id == 17U {
      if hcount < 4U {
        raise snap_err("invalid promise finally state")
      }
    } else if fn_id == 18U || fn_id == 19U {
      if hcount < 3U {
        raise snap_err("invalid promise finally continuation state")
      }
    } else if fn_id == 20U || fn_id == 21U {
      if hcount < 4U {
        raise snap_err("invalid promise combinator state")
      }
      let g = rt.hidden(o, 2U)
      if !g.is_cell() || rt.kind_of(g.ix()) != KIND_LIST || rt.list_cap(g.ix()) < 1U {
        raise snap_err("invalid promise combinator gate cell")
      }
      let rec = rt.list_get(g.ix(), 0U)
      if !rec.is_empty() {
        if !rec.is_cell() ||
          rt.kind_of(rec.ix()) != KIND_LIST ||
          rt.list_cap(rec.ix()) < 4U {
          raise snap_err("invalid promise combinator shared record")
        }
        let s0 = rt.list_get(rec.ix(), 0U)
        let s1 = rt.list_get(rec.ix(), 1U)
        let mode = rt.list_get(rec.ix(), 3U).bits
        if !rt.is_state(s0, STATE_CAPABILITY) ||
          !s1.is_object() ||
          (mode != 7UL && mode != 9UL && mode != 10UL) {
          raise snap_err("corrupt promise combinator shared slots")
        }
      }
    } else {
      raise snap_err("unexpected promise native fn_id in user node")
    }
  } else if mod_id == rt.class_mod {
    if fn_id == 0U {
      if hcount < 7U {
        raise snap_err("invalid default class constructor state")
      }
      let uid = rt.hidden(o, 5U).bits.to_uint()
      let cid = rt.hidden(o, 6U).bits.to_uint()
      if uid >= i2u32(rt.units.length()) ||
        cid >= i2u32(rt.units[u32i(uid)].tree.classes.length()) ||
        rt.class_of(rt.hidden(o, 3U)) != CLASS_ARRAY ||
        rt.class_of(rt.hidden(o, 4U)) != CLASS_ARRAY {
        raise snap_err("default class constructor state invalid")
      }
    } else if fn_id == 1U || fn_id == 2U {
      if hcount < 3U || !rt.hidden(o, 2U).is_symbol() {
        raise snap_err("invalid class auto-accessor state")
      }
    } else {
      raise snap_err("unexpected class native fn_id in user node")
    }
  } else if mod_id == self.state.session_mod {
    if fn_id >= i2u32(self.state.methods.length()) {
      raise snap_err("session native method id out of range")
    }
  }
}

///|
fn RestoreCtx::validate_state_object(
  self : RestoreCtx,
  o : Value,
  hcount : UInt32,
) -> Unit raise JsError {
  let rt = self.rt
  let sk_v = rt.hidden(o, 0U)
  if sk_v.bits > 0xFFFF_FFFF_FFFFUL {
    raise snap_err("invalid CLASS_STATE kind")
  }
  let sk = sk_v.bits.to_uint()
  if sk == STATE_CAPABILITY {
    if hcount < 4U {
      raise snap_err("STATE_CAPABILITY requires 4 hidden slots")
    }
    let r1 = rt.hidden(o, 2U)
    let r2 = rt.hidden(o, 3U)
    if (!r1.is_undefined() && !rt.is_callable(r1)) ||
      (!r2.is_undefined() && !rt.is_callable(r2)) {
      raise snap_err("STATE_CAPABILITY handlers must be callable or undefined")
    }
  } else if sk == STATE_ARRAY_ITERATOR {
    if hcount < 4U {
      raise snap_err("array iterator state missing slots")
    }
    let target = rt.hidden(o, 1U)
    if !target.is_undefined() && !target.is_object() {
      raise snap_err("invalid array iterator target")
    }
    if !rt.hidden(o, 2U).is_number() {
      raise snap_err("invalid array iterator index")
    }
  } else if sk == STATE_STRING_ITERATOR {
    if hcount < 3U {
      raise snap_err("string iterator state missing slots")
    }
    let target = rt.hidden(o, 1U)
    if !target.is_undefined() && !target.is_string() {
      raise snap_err("invalid string iterator target")
    }
    if !rt.hidden(o, 2U).is_number() {
      raise snap_err("invalid string iterator index")
    }
  } else if sk == STATE_REGEXP_ITERATOR {
    if hcount < 6U {
      raise snap_err("regexp iterator state missing slots")
    }
    if !rt.hidden(o, 1U).is_object() || !rt.hidden(o, 2U).is_string() {
      raise snap_err("invalid regexp iterator slots")
    }
  } else if sk == STATE_MAP_ITERATOR || sk == STATE_SET_ITERATOR {
    if hcount < 5U {
      raise snap_err("collection iterator state missing slots")
    }
    let target = rt.hidden(o, 1U)
    let expected = if sk == STATE_SET_ITERATOR { CLASS_SET } else { CLASS_MAP }
    if !target.is_undefined() && rt.class_of(target) != expected {
      raise snap_err("invalid collection iterator target")
    }
  } else if sk >= STATE_URL && sk <= STATE_BLOB {
    if !rt.web_globals {
      raise snap_err("web global state not allowed when webGlobals is false")
    }
    if sk == STATE_URL {
      if hcount != 11U {
        raise snap_err("URL state requires exactly 11 hidden slots")
      }
      for hi = 1U; hi <= 8U; hi = hi + 1U {
        if !rt.hidden(o, hi).is_string() {
          raise snap_err("URL component slot must be string")
        }
      }
      if !rt.hidden(o, 9U).is_bool() {
        raise snap_err("URL opaque flag must be bool")
      }
      let sp = rt.hidden(o, 10U)
      if !sp.is_undefined() {
        if !rt.is_state(sp, STATE_URL_SEARCH_PARAMS) ||
          rt.hidden(sp, 2U) != o {
          raise snap_err("URL searchParams slot ownership mismatch")
        }
      }
    } else if sk == STATE_URL_SEARCH_PARAMS {
      if hcount != 3U {
        raise snap_err("URLSearchParams state requires exactly 3 hidden slots")
      }
      self.validate_string_pair_array(rt.hidden(o, 1U), "URLSearchParams")
      let owner = rt.hidden(o, 2U)
      if !owner.is_undefined() {
        if !rt.is_state(owner, STATE_URL) || rt.hidden(owner, 10U) != o {
          raise snap_err("URLSearchParams owner URL mismatch")
        }
      }
    } else if sk == STATE_URL_SP_ITERATOR {
      if hcount != 4U {
        raise snap_err("URLSearchParams iterator requires exactly 4 hidden slots")
      }
      let target = rt.hidden(o, 1U)
      if !target.is_undefined() && !rt.is_state(target, STATE_URL_SEARCH_PARAMS) {
        raise snap_err("URLSearchParams iterator target invalid")
      }
      if !rt.hidden(o, 2U).is_int() || rt.hidden(o, 2U).as_int() < 0 {
        raise snap_err("URLSearchParams iterator index invalid")
      }
      let mode = rt.hidden(o, 3U)
      if !mode.is_int() || mode.as_int() < 0 || mode.as_int() > 2 {
        raise snap_err("URLSearchParams iterator mode invalid")
      }
    } else if sk == STATE_TEXT_ENCODER {
      if hcount != 1U {
        raise snap_err("TextEncoder state requires exactly 1 hidden slot")
      }
    } else if sk == STATE_TEXT_DECODER {
      if hcount != 5U {
        raise snap_err("TextDecoder state requires exactly 5 hidden slots")
      }
      if !rt.hidden(o, 1U).is_bool() ||
        !rt.hidden(o, 2U).is_bool() ||
        !rt.hidden(o, 3U).is_bool() {
        raise snap_err("TextDecoder flags must be bool")
      }
      let pend = rt.hidden(o, 4U)
      if !pend.is_int() {
        raise snap_err("TextDecoder pending UTF-8 state must be int")
      }
      let pcnt = (pend.as_int() >> 24) & 0xFF
      if pcnt < 0 || pcnt > 3 {
        raise snap_err("TextDecoder pending UTF-8 byte count out of range")
      }
    } else if sk == STATE_ABORT_CONTROLLER {
      if hcount != 2U || !rt.is_state(rt.hidden(o, 1U), STATE_ABORT_SIGNAL) {
        raise snap_err("AbortController signal slot invalid")
      }
    } else if sk == STATE_ABORT_SIGNAL {
      if hcount != 7U {
        raise snap_err("AbortSignal state requires exactly 7 hidden slots")
      }
      self.validate_event_listeners(rt.hidden(o, 1U))
      if !rt.hidden(o, 2U).is_bool() {
        raise snap_err("AbortSignal aborted flag must be bool")
      }
      self.check_guest_value(rt.hidden(o, 3U), false)
      let onabort = rt.hidden(o, 4U)
      if !onabort.is_null() && !rt.is_callable(onabort) {
        raise snap_err("AbortSignal onabort must be null or callable")
      }
      let darr = rt.hidden(o, 5U)
      if rt.class_of(darr) != CLASS_ARRAY {
        raise snap_err("AbortSignal dependent list must be Array")
      }
      let dlen = rt.array_len(darr.ix())
      for di = 0U; di < dlen; di = di + 1U {
        let dep = try {
          rt.get(darr, Key::index(di))
        } catch {
          _ => raise snap_err("AbortSignal dependent unreadable")
        }
        if !rt.is_state(dep, STATE_ABORT_SIGNAL) {
          raise snap_err("AbortSignal dependent must be AbortSignal")
        }
      }
      let carr = rt.hidden(o, 6U)
      if rt.class_of(carr) != CLASS_ARRAY {
        raise snap_err("AbortSignal cleanup_targets must be Array")
      }
      let clen = rt.array_len(carr.ix())
      for ci = 0U; ci < clen; ci = ci + 1U {
        let tgt = try {
          rt.get(carr, Key::index(ci))
        } catch {
          _ => raise snap_err("AbortSignal cleanup target unreadable")
        }
        if !rt.is_web_event_target(tgt) {
          raise snap_err("AbortSignal cleanup target must be EventTarget")
        }
      }
    } else if sk == STATE_EVENT {
      if hcount != 7U {
        raise snap_err("Event state requires exactly 7 hidden slots")
      }
      self.validate_event_slots(o)
    } else if sk == STATE_CUSTOM_EVENT {
      if hcount != 8U {
        raise snap_err("CustomEvent state requires exactly 8 hidden slots")
      }
      self.validate_event_slots(o)
      self.check_guest_value(rt.hidden(o, 7U), false)
    } else if sk == STATE_EVENT_TARGET {
      if hcount != 2U {
        raise snap_err("EventTarget state requires exactly 2 hidden slots")
      }
      self.validate_event_listeners(rt.hidden(o, 1U))
    } else if sk == STATE_HEADERS {
      if hcount != 2U {
        raise snap_err("Headers state requires exactly 2 hidden slots")
      }
      self.validate_string_pair_array(rt.hidden(o, 1U), "Headers")
    } else if sk == STATE_HEADERS_ITERATOR {
      if hcount != 4U {
        raise snap_err("Headers iterator requires exactly 4 hidden slots")
      }
      let target = rt.hidden(o, 1U)
      if !target.is_undefined() {
        self.validate_string_pair_array(target, "Headers iterator")
      }
      if !rt.hidden(o, 2U).is_int() || rt.hidden(o, 2U).as_int() < 0 {
        raise snap_err("Headers iterator index invalid")
      }
      let mode = rt.hidden(o, 3U)
      if !mode.is_int() || mode.as_int() < 0 || mode.as_int() > 2 {
        raise snap_err("Headers iterator mode invalid")
      }
    } else {
      // STATE_BLOB
      if hcount != 3U {
        raise snap_err("Blob state requires exactly 3 hidden slots")
      }
      let buf = rt.hidden(o, 1U)
      if rt.class_of(buf) != CLASS_ARRAY_BUFFER ||
        rt.hidden(buf, 2U) == val_true {
        raise snap_err("Blob backing buffer must be non-shared ArrayBuffer")
      }
      let bidx_v = rt.hidden(buf, 0U)
      if !bidx_v.is_int() ||
        bidx_v.as_int() < 0 ||
        bidx_v.as_int() >= rt.buffers.length() {
        raise snap_err("Blob backing buffer is detached or invalid")
      }
      if !rt.hidden(o, 2U).is_string() {
        raise snap_err("Blob type must be string")
      }
    }
  }
}

///|
fn RestoreCtx::validate_event_listeners(
  self : RestoreCtx,
  larr : Value,
) -> Unit raise JsError {
  let rt = self.rt
  if rt.class_of(larr) != CLASS_ARRAY {
    raise snap_err("EventTarget listener list must be Array")
  }
  let llen = rt.array_len(larr.ix())
  if (llen & 3U) != 0U {
    raise snap_err("EventTarget listener list length must be a multiple of 4")
  }
  let mut li = 0U
  while li + 3U < llen {
    let ty = try {
      rt.get(larr, Key::index(li))
    } catch {
      _ => raise snap_err("EventTarget listener type unreadable")
    }
    let cb = try {
      rt.get(larr, Key::index(li + 1U))
    } catch {
      _ => raise snap_err("EventTarget listener callback unreadable")
    }
    let fl = try {
      rt.get(larr, Key::index(li + 2U))
    } catch {
      _ => raise snap_err("EventTarget listener flags unreadable")
    }
    let sig = try {
      rt.get(larr, Key::index(li + 3U))
    } catch {
      _ => raise snap_err("EventTarget listener signal unreadable")
    }
    if !ty.is_string() ||
      (!rt.is_callable(cb) && !cb.is_object()) ||
      !fl.is_int() ||
      fl.as_int() < 0 ||
      fl.as_int() > 7 ||
      (!sig.is_null() && !rt.is_state(sig, STATE_ABORT_SIGNAL)) {
      raise snap_err("EventTarget listener tuple invalid")
    }
    li = li + 4U
  }
}

///|
fn RestoreCtx::validate_string_pair_array(
  self : RestoreCtx,
  arr : Value,
  label : String,
) -> Unit raise JsError {
  let rt = self.rt
  if rt.class_of(arr) != CLASS_ARRAY {
    raise snap_err("\{label} entries must be Array")
  }
  let alen = rt.array_len(arr.ix())
  if (alen & 1U) != 0U {
    raise snap_err("\{label} entries length must be even")
  }
  for ei = 0U; ei < alen; ei = ei + 1U {
    let ev = try {
      rt.get(arr, Key::index(ei))
    } catch {
      _ => raise snap_err("\{label} entry unreadable")
    }
    if !ev.is_string() {
      raise snap_err("\{label} entries must be strings")
    }
  }
}

///|
fn RestoreCtx::validate_event_slots(
  self : RestoreCtx,
  o : Value,
) -> Unit raise JsError {
  let rt = self.rt
  if !rt.hidden(o, 1U).is_string() {
    raise snap_err("Event type must be string")
  }
  let fl = rt.hidden(o, 2U)
  if !fl.is_int() || fl.as_int() < 0 || fl.as_int() > 255 {
    raise snap_err("Event flags invalid")
  }
  let tgt = rt.hidden(o, 3U)
  if !tgt.is_null() && !tgt.is_object() {
    raise snap_err("Event target must be null or object")
  }
  let ctgt = rt.hidden(o, 4U)
  if !ctgt.is_null() && !ctgt.is_object() {
    raise snap_err("Event currentTarget must be null or object")
  }
  if !rt.hidden(o, 5U).is_number() {
    raise snap_err("Event timeStamp must be number")
  }
  let phase = rt.hidden(o, 6U)
  if !phase.is_int() || phase.as_int() < 0 || phase.as_int() > 3 {
    raise snap_err("Event eventPhase invalid")
  }
}
fn check_no_cycles(
  addrs : Array[UInt32],
  next_of : (UInt32) -> UInt32 raise JsError,
  err_msg : String,
) -> Unit raise JsError {
  let color : Map[UInt32, Int] = Map([])
  for start in addrs {
    match color.get(start) {
      Some(2) => continue
      _ => ()
    }
    let chain : Array[UInt32] = []
    let mut cur = start
    while cur != 0U {
      match color.get(cur) {
        Some(1) => raise snap_err(err_msg)
        Some(2) => break
        _ => ()
      }
      color.set(cur, 1)
      chain.push(cur)
      cur = next_of(cur)
    }
    for c in chain {
      color.set(c, 2)
    }
  }
}

///|
/// Restore a `SandboxSession` from an **`MJSN` v1** binary snapshot into a fresh
/// `Runtime` with the supplied `SandboxLimits` and optional `expected_namespaces`
/// pinning. Validates magic, version, CRC32 checksum, all structural/type/index/
/// cycle invariants, and continuous `heap_limit` bounds.
pub fn SandboxSession::from_bytes(
  data : Bytes,
  limits? : SandboxLimits = SandboxLimits::default(),
  expected_namespaces? : Map[String, Array[(String, Int)]]? = None,
  bridge? : &JsHostBridge = NoopHostBridge::new(),
  expected_web_globals? : Bool? = None,
  now_ms? : Double? = None,
  seed? : UInt64? = None,
  crypto_key? : Bytes? = None,
  expected_strip_types? : Bool? = None,
) -> SandboxSession raise JsError {
  // 1. Validate 12-byte header & IEEE CRC32 checksum
  if data.length() < 12 {
    raise snap_err("truncated header")
  }
  if data[0] != SNAP_MAGIC_0 ||
    data[1] != SNAP_MAGIC_1 ||
    data[2] != SNAP_MAGIC_2 ||
    data[3] != SNAP_MAGIC_3 {
    raise snap_err("bad magic header")
  }
  if data[4] != SNAP_VERSION {
    raise snap_err("unsupported snapshot version")
  }
  let flags = data[5].to_int()
  if (flags & 0x80) != 0 || data[6] != b'\x00' || data[7] != b'\x00' {
    raise snap_err("invalid header flags or reserved bytes")
  }
  let has_crypto_state = (flags & SNAP_FLAG_CRYPTO_STATE) != 0
  let snap_web_globals = (flags & SNAP_FLAG_WEB_GLOBALS) != 0
  let snap_strip_types = (flags & SNAP_FLAG_STRIP_TYPES) != 0
  match expected_web_globals {
    Some(exp) =>
      if exp != snap_web_globals {
        raise snap_err("snapshot webGlobals mode does not match host configuration")
      }
    None => ()
  }
  match expected_strip_types {
    Some(exp) =>
      if exp != snap_strip_types {
        raise snap_err("snapshot stripTypes mode does not match host configuration")
      }
    None => ()
  }
  let is_completed = (flags & SNAP_FLAG_COMPLETED) != 0
  let is_failed = (flags & SNAP_FLAG_FAILED) != 0
  let is_ready = (flags & SNAP_FLAG_READY) != 0
  let mode_bits = (if is_completed { 1 } else { 0 }) +
    (if is_failed { 1 } else { 0 }) +
    (if is_ready { 1 } else { 0 })
  if mode_bits > 1 {
    raise snap_err("conflicting session status flags")
  }
  let has_async_result = (flags & SNAP_FLAG_HAS_ASYNC_RESULT) != 0
  let expected_crc = data[8].to_uint() |
    (data[9].to_uint() << 8) |
    (data[10].to_uint() << 16) |
    (data[11].to_uint() << 24)
  if snap_crc32(data[12:]) != expected_crc {
    raise snap_err("CRC32 checksum mismatch")
  }

  let heap_limit = if limits.heap_limit <= 0 {
    65536UL
  } else {
    limits.heap_limit.to_uint64()
  }
  let max_str = if limits.max_string_len <= 0 {
    0
  } else {
    limits.max_string_len
  }
  let max_arr = if limits.max_array_len <= 0 {
    0
  } else {
    limits.max_array_len
  }

  let dec : SnapDecoder = {
    r: { data, pos: 12 },
    heap_limit,
    max_str,
    max_arr,
    budget: 0UL,
    str_raw: [],
    str_text_cache: [],
    core_base_count: 0,
    base_addrs: [],
    base_kinds: [],
    node_count: 0,
  }

  // 2. Section 1 — Deduplicated String Pool (decoded on demand)
  let str_count = dec.r.read_count(1)
  let total_str_bytes = dec.r.read_count(1)
  dec.charge(str_count.to_uint64() * 16UL + total_str_bytes.to_uint64())
  let slens : Array[Int] = Array(capacity=str_count)
  let mut off = 0
  for _i = 0; _i < str_count; _i = _i + 1 {
    let sl = dec.r.read_uleb().reinterpret_as_int()
    if sl < 0 || sl > total_str_bytes - off {
      raise snap_err("string pool entry length out of bounds")
    }
    slens.push(sl)
    off = off + sl
  }
  if off != total_str_bytes || dec.r.remaining() < total_str_bytes {
    raise snap_err("truncated string pool bytes")
  }
  for sl in slens {
    let raw = Array::make(sl, b'\x00')
    let p = dec.r.pos
    for k = 0; k < sl; k = k + 1 {
      raw[k] = dec.r.data[p + k]
    }
    dec.r.pos = p + sl
    dec.str_raw.push(raw)
    dec.str_text_cache.push(None)
  }

  // 3. Section 2 — Session Metadata & Determinism
  let clock_ms = dec.r.read_f64()
  if !clock_ms.is_finite() {
    raise snap_err("non-finite determinism clock_ms")
  }
  let prng_state = snap_read_u64_le(dec.r)
  if prng_state == 0UL {
    raise snap_err("invalid zero PRNG state")
  }
  let restored_crypto_key : FixedArray[UInt] = if has_crypto_state {
    let k : FixedArray[UInt] = FixedArray::make(8, 0U)
    for i = 0; i < 8; i = i + 1 {
      k[i] = snap_read_u32_le(dec.r)
    }
    k
  } else {
    derive_crypto_key_from_seed(prng_state)
  }
  let restored_crypto_counter = if has_crypto_state {
    snap_read_uleb64(dec.r)
  } else {
    0UL
  }
  let next_promise_id = dec.r.read_uleb().reinterpret_as_int()
  if next_promise_id < 1 {
    raise snap_err("invalid next_promise_id")
  }
  let ns_count = dec.r.read_count(2)
  if ns_count > 1024 {
    raise snap_err("too many namespaces")
  }
  let ns_map : Map[String, Array[(String, Int)]] = Map([])
  for _i = 0; _i < ns_count; _i = _i + 1 {
    let ns_name = dec.str_at(dec.read_sid())
    dec.charge(ns_name.length().to_uint64() * 2UL)
    let mcnt = dec.r.read_count(2)
    if mcnt > 1024 {
      raise snap_err("too many methods in namespace")
    }
    let ms : Array[(String, Int)] = Array(capacity=mcnt)
    for _k = 0; _k < mcnt; _k = _k + 1 {
      let mname = dec.str_at(dec.read_sid())
      dec.charge(mname.length().to_uint64() * 2UL)
      let arity = dec.r.read_uleb().reinterpret_as_int()
      if arity < 0 || arity > 255 {
        raise snap_err("invalid method arity")
      }
      ms.push((mname, arity))
    }
    ns_map.set(ns_name, ms)
  }
  match expected_namespaces {
    Some(exp_ns) =>
      if normalize_namespaces(ns_map) != normalize_namespaces(exp_ns) {
        raise snap_err("snapshot namespaces do not match host-declared namespaces")
      }
    None => ()
  }
  let log_count = dec.r.read_count(1)
  if log_count > MAX_SESSION_LOGS {
    raise snap_err("log count exceeds limit")
  }
  let logs : Array[String] = Array(capacity=log_count)
  for _i = 0; _i < log_count; _i = _i + 1 {
    let line = dec.internal_str_at(dec.read_sid())
    if line.length() > MAX_LOG_LINE_LEN {
      raise snap_err("log line exceeds maximum length")
    }
    dec.charge(line.length().to_uint64() * 2UL + 16UL)
    logs.push(line)
  }
  let unh_count = dec.r.read_count(1)
  if unh_count > MAX_UNHANDLED_REJECTIONS {
    raise snap_err("unhandled rejections count exceeds limit")
  }
  let unhandled_rejections : Array[String] = Array(capacity=unh_count)
  for _i = 0; _i < unh_count; _i = _i + 1 {
    let msg = dec.internal_str_at(dec.read_sid())
    if msg.length() > MAX_UNHANDLED_MSG_LEN {
      raise snap_err("unhandled rejection message exceeds maximum length")
    }
    dec.charge(msg.length().to_uint64() * 2UL + 16UL)
    unhandled_rejections.push(msg)
  }
  let mut terminal_text = ""
  let mut terminal_value = JsValue::Undefined
  if is_completed {
    let t = dec.internal_str_at(dec.read_sid())
    dec.charge(t.length().to_uint64())
    terminal_value = match parse_wire_json(t, limits) {
      Ok(v) => v
      Err(msg) => raise snap_err("invalid completed value wire JSON: \{msg}")
    }
  } else if is_failed {
    let t = dec.internal_str_at(dec.read_sid())
    dec.charge(t.length().to_uint64())
    terminal_text = t
  }

  // Construct fresh SandboxSession with identical baseline & namespaces
  let session = SandboxSession::new(
    namespaces=ns_map,
    limits~,
    bridge~,
    web_globals=snap_web_globals,
    strip_types=snap_strip_types,
  )
  let rt = session.rt
  rt.init_now_ms(clock_ms)
  rt.random = prng_state
  for i = 0; i < 8; i = i + 1 {
    rt.crypto_key[i] = restored_crypto_key[i]
  }
  rt.crypto_counter = restored_crypto_counter
  match now_ms {
    Some(ms) =>
      if ms.is_finite() {
        rt.set_now_ms(ms)
      } else {
        raise snap_err("non-finite restore now_ms")
      }
    None => ()
  }
  match seed {
    Some(s) => rt.set_random_seed(s)
    None => ()
  }
  match crypto_key {
    Some(k) => {
      let _ = rt.set_crypto_key(k)
    }
    None => ()
  }
  session.state.next_promise_id = next_promise_id
  for l in logs {
    rt.logs.push(l)
  }
  for u in unhandled_rejections {
    session.state.unhandled_rejections.push(u)
  }
  session.state.status = if is_completed {
    Completed
  } else if is_failed {
    Failed
  } else if is_ready {
    Ready
  } else {
    Suspended
  }
  session.state.terminal_value = terminal_value
  session.state.terminal_text = terminal_text

  // Build baseline address & kind arrays for this fresh session
  let core_base = get_core_baseline(snap_web_globals)
  let (base_addrs, base_kinds) = build_session_base_arrays(
    rt,
    session.state.core_base_end,
    session.state.session_base_end,
    core_base,
  )
  dec.core_base_count = core_base.addrs.length()
  dec.base_addrs = base_addrs
  dec.base_kinds = base_kinds

  // 4. Section 3 — Compiled Script Units (MSBC v1)
  let unit_count = dec.r.read_count(2)
  if unit_count > MAX_SNAPSHOT_UNITS {
    raise snap_err("too many script units")
  }
  for _i = 0; _i < unit_count; _i = _i + 1 {
    let blen = dec.r.read_count(1)
    dec.charge(blen.to_uint64() * 2UL)
    let p = dec.r.pos
    let slice = Bytes::from_array(
      FixedArray::makei(blen, fn(k) { dec.r.data[p + k] }),
    )
    dec.r.pos = p + blen
    let cs = CompiledScript::from_bytes(slice)
    let _ = try {
      rt.link_precompiled(cs.precompiled, cs.name)
    } catch {
      Throw(v) => raise snap_err(rt.format_uncaught(v))
    }
  }

  // 5. Decode Sections 4, 5, 6 before mutating VM heap
  let nodes = dec.read_nodes()
  let patches = dec.read_patches()

  // Build collision-free nested lookup for pending call verification
  let declared_methods : Map[String, Set[String]] = Map([])
  for m in session.state.methods {
    match declared_methods.get(m.ns) {
      Some(s) => s.insert(m.name)
      None => declared_methods.set(m.ns, Set([m.name]))
    }
  }

  let pending_cnt = dec.r.read_count(5)
  if pending_cnt > limits.max_pending_promises {
    raise snap_err("pending calls exceed max_pending_promises")
  }
  let pending_dec : Array[(Int, String, String, Array[JsValue], DecVal)] = Array(
    capacity=pending_cnt,
  )
  let seen_pids : Set[Int] = Set([])
  for _i = 0; _i < pending_cnt; _i = _i + 1 {
    let pid = dec.r.read_uleb().reinterpret_as_int()
    if pid < 1 || pid >= next_promise_id || seen_pids.contains(pid) {
      raise snap_err("invalid or duplicate pending promise_id")
    }
    seen_pids.insert(pid)
    let ns = dec.str_at(dec.read_sid())
    let nm = dec.str_at(dec.read_sid())
    let is_declared = match declared_methods.get(ns) {
      Some(s) => s.contains(nm)
      None => false
    }
    if !is_declared {
      raise snap_err("pending call references undeclared host method")
    }
    let aj_sid = dec.read_sid()
    let aj = dec.internal_str_at(aj_sid)
    dec.charge(
      (ns.length() + nm.length()).to_uint64() * 2UL +
      aj.length().to_uint64() +
      32UL,
    )
    let args = match parse_wire_args_json(aj, limits) {
      Ok(items) => items
      Err(msg) => raise snap_err("pending call args wire JSON invalid: \{msg}")
    }
    let pv = dec.read_val()
    pending_dec.push((pid, ns, nm, args, pv))
  }
  let async_res_dec : DecVal? = if has_async_result {
    Some(dec.read_val())
  } else {
    None
  }
  let priv_cnt = dec.r.read_count(2)
  let priv_dec : Array[(DecVal, DecVal)] = Array(capacity=priv_cnt)
  for _i = 0; _i < priv_cnt; _i = _i + 1 {
    priv_dec.push((dec.read_val(), dec.read_val()))
  }
  let unh_prom_cnt = dec.r.read_count(1)
  if unh_prom_cnt > limits.max_pending_promises && unh_prom_cnt > 1024 {
    raise snap_err("too many unhandled promise roots")
  }
  let unh_prom_dec : Array[DecVal] = Array(capacity=unh_prom_cnt)
  for _i = 0; _i < unh_prom_cnt; _i = _i + 1 {
    unh_prom_dec.push(dec.read_val())
  }
  let job_cnt = dec.r.read_count(6)
  if job_cnt > limits.max_pending_promises {
    raise snap_err("queued jobs exceed max_pending_promises")
  }
  let jobs_dec : Array[(Byte, DecVal, DecVal, DecVal, DecVal, UInt32)] = Array(
    capacity=job_cnt,
  )
  for _i = 0; _i < job_cnt; _i = _i + 1 {
    let jk = dec.r.read_u8()
    if jk != JOB_THEN && jk != JOB_ASSIMILATE && jk != JOB_CALL {
      raise snap_err("invalid microtask job kind")
    }
    let ja = dec.read_val()
    let jb = dec.read_val()
    let jc = dec.read_val()
    let jd = dec.read_val()
    let jrealm = dec.r.read_uleb()
    if jrealm != 0U {
      raise snap_err("invalid job realm")
    }
    jobs_dec.push((jk, ja, jb, jc, jd, jrealm))
  }
  let sym_reg_cnt = dec.r.read_count(1)
  let sym_reg_dec : Array[DecVal] = Array(capacity=sym_reg_cnt)
  for _i = 0; _i < sym_reg_cnt; _i = _i + 1 {
    sym_reg_dec.push(dec.read_val())
  }

  if dec.r.pos != data.length() {
    raise snap_err("trailing bytes after snapshot payload")
  }

  // 6. Two-pass heap reconstruction with GC paused and continuous heap_limit checks
  rt.no_gc = rt.no_gc + 1U
  errdefer {
    rt.no_gc = rt.no_gc - 1U
  }

  let ctx : RestoreCtx = {
    rt,
    state: session.state,
    str_raw: dec.str_raw,
    str_vals: Array::make(dec.str_raw.length(), None),
    atom_keys: Array::make(dec.str_raw.length(), None),
    base_addrs,
    node_vals: Array::make(nodes.length(), val_undefined),
    func_offs_cache: Map([]),
  }

  // Pass 1a: Symbols, BigInts, Accessors, Lists
  for i = 0; i < nodes.length(); i = i + 1 {
    match nodes[i] {
      DecNode::Sym(sf, desc_dv) => {
        ctx.check_budget(16UL)
        let desc = match desc_dv {
          DecVal::Undef => val_undefined
          DecVal::PoolStr(sid) | DecVal::PoolAtom(sid) => ctx.pool_str(sid)
          DecVal::BaseStr(bi) => Value::string(base_addrs[bi])
          _ => raise snap_err("symbol description must be undefined or string")
        }
        let sym = if (sf & 2) != 0 {
          if !desc.is_string() {
            raise snap_err("registered symbol must have string description")
          }
          rt.registered_symbol(desc)
        } else {
          rt.new_symbol(desc)
        }
        if (sf & 1) != 0 {
          rt.heap[u32i(sym.ix())] = rt.heap[u32i(sym.ix())] | HF_PRIVATE
        }
        ctx.node_vals[i] = sym
      }
      DecNode::Big(neg, limbs) => {
        ctx.check_budget((limbs.length().to_uint64() + 2UL) * 8UL)
        ctx.node_vals[i] = rt.new_bigint(neg, limbs[:])
      }
      DecNode::Acc(_, _) => {
        ctx.check_budget(32UL)
        ctx.node_vals[i] = Value::cell(rt.new_accessor(val_undefined, val_undefined))
      }
      DecNode::List(items) => {
        ctx.check_budget((items.length().to_uint64() + 2UL) * 8UL)
        ctx.node_vals[i] = Value::cell(rt.new_list(i2u32(items.length())))
      }
      _ => ()
    }
  }

  // Pass 1b: Object shells
  for i = 0; i < nodes.length(); i = i + 1 {
    match nodes[i] {
      DecNode::Obj(cls, _, _, hidden, _, _) => {
        ctx.check_budget((hidden.length().to_uint64() + 6UL) * 8UL)
        ctx.node_vals[i] = rt.new_object_with(
          val_null,
          cls,
          i2u32(hidden.length()),
        )
      }
      DecNode::Env(_, _, _, _, eprops) => {
        let shape_props : Array[Prop] = Array(capacity=eprops.length())
        let mut max_slot = 0U
        for ep in eprops {
          let k = ctx.resolve_key(ep.key)
          shape_props.push({ key: k.bits, slot: ep.slot, flags: ep.flags })
          if ep.slot > max_slot {
            max_slot = ep.slot
          }
        }
        ctx.check_budget(
          eprops.length().to_uint64() * 32UL + (max_slot.to_uint64() + 6UL) * 8UL,
        )
        let shape = rt.build_env_shape(shape_props)
        let o = rt.new_cell(shape)
        if !eprops.is_empty() {
          rt.slot_room(o, shape, max_slot)
        }
        ctx.node_vals[i] = Value::object(o)
      }
      DecNode::MapSet(is_set, _, _, _, _, _) => {
        ctx.check_budget(64UL)
        ctx.node_vals[i] = rt.ordered_new(
          val_null,
          if is_set { CLASS_SET } else { CLASS_MAP },
        )
      }
      DecNode::WeakMap(is_set, _, _, _, _) => {
        ctx.check_budget(64UL)
        let obj = rt.new_object_with(val_null, CLASS_WEAK_MAP, 3U)
        rt.set_hidden(obj, 1U, Value::raw(0UL))
        rt.set_hidden(obj, 2U, Value::bool(is_set))
        ctx.node_vals[i] = obj
      }
      DecNode::ArrayBuf(ab_mode, _, _, max_dv, shared, _, bytes, _) => {
        let max_v = match max_dv {
          DecVal::Undef => val_undefined
          DecVal::Int(n) => Value::int(n)
          DecVal::Double(d) => Value::double(d)
          _ => raise snap_err("invalid ArrayBuffer maxByteLength")
        }
        if !max_v.is_undefined() {
          let mn = max_v.as_num()
          if !mn.is_finite() ||
            mn < 0.0 ||
            mn != mn.floor() ||
            mn > 2147483647.0 ||
            (ab_mode == b'\x00' && mn < bytes.length().to_double()) {
            raise snap_err("invalid ArrayBuffer maxByteLength")
          }
        }
        if ab_mode == b'\x00' {
          ctx.check_budget(bytes.length().to_uint64() + 64UL)
          let ab = try {
            rt.new_buffer(val_null, bytes.length().to_uint64(), max_v, shared)
          } catch {
            Throw(v) => raise snap_err(rt.format_uncaught(v))
          }
          let bidx = rt.hidden(ab, 0U).as_int()
          for k = 0; k < bytes.length(); k = k + 1 {
            rt.buffers[bidx][k] = bytes[k]
          }
          ctx.node_vals[i] = ab
        } else {
          ctx.check_budget(64UL)
          let ab = rt.new_object_with(val_null, CLASS_ARRAY_BUFFER, 4U)
          rt.set_hidden(ab, 0U, Value::int(-1))
          rt.set_hidden(ab, 1U, max_v)
          rt.set_hidden(ab, 2U, Value::bool(shared))
          ctx.node_vals[i] = ab
        }
      }
      DecNode::Gen(hcount, _, _, _, _, _, _, _, _, _, _) => {
        ctx.check_budget(128UL)
        ctx.node_vals[i] = rt.new_object_with(val_null, CLASS_GENERATOR, hcount)
      }
      _ => ()
    }
  }

  // Pass 2: Populate references, properties, collections, buffers, and generator frames
  let proto_check_addrs : Array[UInt32] = []
  let env_check_addrs : Array[UInt32] = []
  let bound_proxy_addrs : Array[UInt32] = []
  let deferred_promises : Array[Value] = []
  let deferred_natives : Array[(Value, UInt32)] = []
  let deferred_states : Array[(Value, UInt32)] = []
  let deferred_views : Array[Value] = []
  let deferred_gens : Array[(Value, UInt32)] = []
  let deferred_async_gens : Array[Value] = []
  let deferred_args : Array[UInt32] = []
  let deferred_bounds : Array[Value] = []
  for i = 0; i < nodes.length(); i = i + 1 {
    let val = ctx.node_vals[i]
    match nodes[i] {
      DecNode::Sym(_, _) | DecNode::Big(_, _) => ()
      DecNode::Acc(g_dv, s_dv) => {
        let at = val.ix()
        let gv = ctx.resolve_val(g_dv)
        let sv = ctx.resolve_val(s_dv)
        ctx.check_guest_value(gv, false)
        ctx.check_guest_value(sv, false)
        rt.set_val(at + 1U, gv)
        rt.set_val(at + 2U, sv)
      }
      DecNode::List(items) => {
        let at = val.ix()
        for k = 0; k < items.length(); k = k + 1 {
          rt.list_set(at, i2u32(k), ctx.resolve_val(items[k]))
        }
      }
      DecNode::Obj(cls, oflags, proto_dv, hidden, elems, props) => {
        let o = val.ix()
        proto_check_addrs.push(o)
        let p_ix = ctx.resolve_proto(proto_dv)
        if p_ix != 0U {
          rt.change_proto(o, p_ix)
        }
        for hi = 0; hi < hidden.length(); hi = hi + 1 {
          let hv = ctx.resolve_val(hidden[hi])
          rt.set_hidden(val, i2u32(hi), hv)
        }
        if cls == CLASS_ARRAY {
          let len_v = rt.hidden(val, 0U)
          let ln = len_v.as_num()
          if !len_v.is_number() ||
            !ln.is_finite() ||
            ln < 0.0 ||
            ln != ln.floor() ||
            ln > max_arr.to_double() {
            raise snap_err("invalid Array length")
          }
        } else if cls == CLASS_FUNCTION {
          let fid = rt.hidden(val, 0U).bits
          if fid >= rt.funcs.length().to_uint64() {
            raise snap_err("closure function index out of range")
          }
          let env_v = rt.hidden(val, 1U)
          if !env_v.is_nullish() && rt.class_of(env_v) != CLASS_ENV {
            raise snap_err("closure env must be CLASS_ENV")
          }
          let home_v = rt.hidden(val, 2U)
          if !home_v.is_undefined() && !home_v.is_object() {
            raise snap_err("closure home must be undefined or object")
          }
          let fields_v = rt.hidden(val, 3U)
          if !fields_v.is_undefined() && rt.class_of(fields_v) != CLASS_ARRAY {
            raise snap_err("closure fields must be undefined or Array")
          }
          if !rt.hidden(val, 4U).is_string() {
            raise snap_err("closure name must be string")
          }
          let statics_v = rt.hidden(val, 5U)
          if !statics_v.is_undefined() && rt.class_of(statics_v) != CLASS_ARRAY {
            raise snap_err("closure statics must be undefined or Array")
          }
        } else if cls == CLASS_NATIVE {
          deferred_natives.push((val, i2u32(hidden.length())))
        } else if cls == CLASS_STATE {
          deferred_states.push((val, i2u32(hidden.length())))
        } else if cls == CLASS_BOUND {
          bound_proxy_addrs.push(o)
          ctx.check_guest_value(rt.hidden(val, 1U), false)
          deferred_bounds.push(val)
        } else if cls == CLASS_ERROR {
          let st = rt.hidden(val, 0U)
          if !st.is_undefined() && !st.is_string() {
            raise snap_err("Error hidden stack must be undefined or string")
          }
        } else if cls == CLASS_WEAK_REF {
          let tgt = rt.hidden(val, 0U)
          ctx.check_guest_value(tgt, false)
          if !tgt.is_undefined() && !rt.weak_key(tgt) {
            raise snap_err("invalid WeakRef target")
          }
          let cl = rt.hidden(val, 1U)
          if !cl.is_undefined() && rt.class_of(cl) != CLASS_NATIVE {
            raise snap_err("invalid WeakRef cleanup callback")
          }
        } else if cls == CLASS_BOOLEAN {
          let bv = rt.hidden(val, 0U)
          if !bv.is_bool() {
            raise snap_err("boxed Boolean must wrap bool")
          }
        } else if cls == CLASS_NUMBER {
          if !rt.hidden(val, 0U).is_number() {
            raise snap_err("boxed Number must wrap number")
          }
        } else if cls == CLASS_STRING {
          if !rt.hidden(val, 0U).is_string() {
            raise snap_err("boxed String must wrap string")
          }
        } else if cls == CLASS_SYMBOL {
          if !rt.hidden(val, 0U).is_symbol() {
            raise snap_err("boxed Symbol must wrap symbol")
          }
        } else if cls == CLASS_BIGINT {
          if !rt.hidden(val, 0U).is_bigint() {
            raise snap_err("boxed BigInt must wrap bigint")
          }
        } else if cls == CLASS_DATE {
          if !rt.hidden(val, 0U).is_number() {
            raise snap_err("Date must wrap number")
          }
        } else if cls == CLASS_REGEXP {
          if !rt.hidden(val, 0U).is_string() || !rt.hidden(val, 1U).is_string() {
            raise snap_err("RegExp pattern/flags must be strings")
          }
          let realm_ctor = rt.hidden(val, 3U)
          if !realm_ctor.is_undefined() && rt.class_of(realm_ctor) != CLASS_NATIVE {
            raise snap_err("RegExp realm constructor must be undefined or native")
          }
          rt.set_hidden(val, 2U, val_undefined)
        } else if cls == CLASS_ARGUMENTS {
          if rt.class_of(rt.hidden(val, 0U)) != CLASS_ENV {
            raise snap_err("mapped Arguments env must be CLASS_ENV")
          }
          let mlist = rt.hidden(val, 1U)
          if !mlist.is_cell() || rt.kind_of(mlist.ix()) != KIND_LIST {
            raise snap_err("mapped Arguments map must be KIND_LIST")
          }
          deferred_args.push(mlist.ix())
        } else if cls == CLASS_TYPED_ARRAY || cls == CLASS_DATA_VIEW {
          let buf = rt.hidden(val, 0U)
          if rt.class_of(buf) != CLASS_ARRAY_BUFFER {
            raise snap_err("view buffer must be ArrayBuffer")
          }
          let off_v = rt.hidden(val, 1U)
          let len_v = rt.hidden(val, 2U)
          let kind_u = rt.hidden(val, 3U).bits
          let off_n = off_v.as_num()
          let len_ok = if len_v.is_undefined() {
            true
          } else {
            let ln = len_v.as_num()
            len_v.is_number() &&
            ln.is_finite() &&
            ln >= 0.0 &&
            ln == ln.floor() &&
            ln <= 2147483647.0
          }
          if !off_v.is_number() ||
            !off_n.is_finite() ||
            off_n < 0.0 ||
            off_n != off_n.floor() ||
            off_n > 2147483647.0 ||
            !len_ok ||
            (cls == CLASS_TYPED_ARRAY && kind_u >= 12UL) {
            raise snap_err("invalid TypedArray/DataView metadata")
          }
          if cls == CLASS_TYPED_ARRAY {
            let w = typed_widths[u32i(kind_u.to_uint())]
            if off_n.to_uint64() % w != 0UL {
              raise snap_err("unaligned TypedArray byteOffset")
            }
            if !len_v.is_undefined() &&
              len_v.as_num().to_uint64() / w > max_arr.to_uint64() {
              raise snap_err("TypedArray length exceeds max_array_len")
            }
            deferred_views.push(val)
          }
        } else if cls == CLASS_PROMISE {
          deferred_promises.push(val)
        } else if cls == CLASS_PROXY {
          bound_proxy_addrs.push(o)
          let t = rt.hidden(val, 0U)
          let h = rt.hidden(val, 1U)
          if (!t.is_null() && !t.is_object()) || (!h.is_null() && !h.is_object()) {
            raise snap_err("invalid Proxy target/handler")
          }
        }
        let ef = if (oflags.to_int() & OFLAG_FROZEN_ELEMS) != 0 {
          ENUMERABLE
        } else if (oflags.to_int() & OFLAG_SEALED_ELEMS) != 0 {
          WRITABLE | ENUMERABLE
        } else {
          PLAIN
        }
        ctx.restore_elems(o, elems, ef)
        ctx.restore_props(o, props)
        apply_obj_flags(rt, o, oflags)
      }
      DecNode::Env(oflags, h0, h1, h2, eprops) => {
        let o = val.ix()
        env_check_addrs.push(o)
        let outer = ctx.resolve_val(h0)
        if !outer.is_nullish() && rt.class_of(outer) != CLASS_ENV {
          raise snap_err("invalid env outer reference")
        }
        rt.set_hidden(val, 0U, outer)
        let with_obj = ctx.resolve_val(h1)
        if !with_obj.is_nullish() && !with_obj.is_object() {
          raise snap_err("invalid env with-object")
        }
        rt.set_hidden(val, 1U, with_obj)
        let mode = ctx.resolve_val(h2).bits
        if mode > 3UL {
          raise snap_err("invalid env mode")
        }
        rt.set_hidden(val, 2U, Value::raw(mode))
        let shape = rt.shape_of(o)
        for ep in eprops {
          let ev = ctx.resolve_val(ep.val)
          ctx.validate_prop_value(ep.flags, ev, allow_empty=true)
          let at = rt.slot_at(o, shape, ep.slot)
          rt.set_val(at, ev)
        }
        apply_obj_flags(rt, o, oflags)
      }
      DecNode::MapSet(is_set, oflags, proto_dv, next_ser, entries, props) => {
        let o = val.ix()
        proto_check_addrs.push(o)
        let p_ix = ctx.resolve_proto(proto_dv)
        if p_ix != 0U {
          rt.change_proto(o, p_ix)
        }
        for e in entries {
          let kv = collection_key(ctx.resolve_val(e.0))
          let vv = if is_set { kv } else { ctx.resolve_val(e.1) }
          ctx.check_guest_value(kv, false)
          ctx.check_guest_value(vv, false)
          rt.set_hidden(val, 4U, Value::raw(e.2))
          ctx.check_budget(32UL)
          try {
            rt.ordered_insert(val, kv, vv)
          } catch {
            Throw(v) => raise snap_err(rt.format_uncaught(v))
          }
        }
        rt.set_hidden(val, 4U, Value::raw(next_ser))
        ctx.restore_props(o, props)
        apply_obj_flags(rt, o, oflags)
      }
      DecNode::WeakMap(is_set, oflags, proto_dv, entries, props) => {
        let o = val.ix()
        proto_check_addrs.push(o)
        let p_ix = ctx.resolve_proto(proto_dv)
        if p_ix != 0U {
          rt.change_proto(o, p_ix)
        }
        for e in entries {
          let kv = ctx.resolve_val(e.0)
          let vv = if is_set { val_true } else { ctx.resolve_val(e.1) }
          ctx.check_guest_value(kv, false)
          ctx.check_guest_value(vv, false)
          if !rt.weak_key(kv) {
            raise snap_err("invalid WeakMap/WeakSet key")
          }
          let mut table = rt.hidden(val, 0U).ix()
          if rt.hidden(val, 1U).ix() >= rt.list_cap(table) / 4U {
            ctx.check_budget(64UL)
            try {
              rt.weak_grow(val)
            } catch {
              Throw(v) => raise snap_err(rt.format_uncaught(v))
            }
            table = rt.hidden(val, 0U).ix()
          }
          let at = rt.weak_slot(table, kv)
          if rt.val(at).is_empty() {
            rt.set_hidden(val, 1U, Value::raw(rt.hidden(val, 1U).bits + 1UL))
          }
          rt.set_val(at, kv)
          rt.set_val(at + 1U, vv)
        }
        ctx.restore_props(o, props)
        apply_obj_flags(rt, o, oflags)
      }
      DecNode::ArrayBuf(ab_mode, oflags, proto_dv, _, shared, extra_dv, _, props) => {
        let o = val.ix()
        proto_check_addrs.push(o)
        let p_ix = ctx.resolve_proto(proto_dv)
        if p_ix != 0U {
          rt.change_proto(o, p_ix)
        }
        let extra = ctx.resolve_val(extra_dv)
        if ab_mode == b'\x02' {
          if rt.class_of(extra) != CLASS_ARRAY_BUFFER {
            raise snap_err("SharedArrayBuffer alias owner must be ArrayBuffer")
          }
          let s0 = rt.hidden(extra, 0U)
          if !s0.is_int() || s0.as_int() < 0 {
            raise snap_err("SharedArrayBuffer alias owner is detached")
          }
          rt.set_hidden(val, 0U, Value::raw(s0.ix().to_uint64()))
        } else if shared {
          if !extra.is_undefined() && rt.class_of(extra) != CLASS_ARRAY {
            raise snap_err("SharedArrayBuffer waiter slot must be undefined or Array")
          }
        } else if !extra.is_undefined() && !extra.is_bool() {
          raise snap_err("ArrayBuffer extra slot must be undefined or bool")
        }
        rt.set_hidden(val, 3U, extra)
        ctx.restore_props(o, props)
        apply_obj_flags(rt, o, oflags)
      }
      DecNode::Gen(
        hcount,
        oflags,
        proto_dv,
        gstate,
        gasync_dv,
        gprom_dv,
        ghead_dv,
        gtail_dv,
        gret_dv,
        frame_opt,
        props,
      ) => {
        let o = val.ix()
        proto_check_addrs.push(o)
        let p_ix = ctx.resolve_proto(proto_dv)
        if p_ix != 0U {
          rt.change_proto(o, p_ix)
        }
        rt.set_hidden(val, G_STATE, Value::raw(gstate.to_uint64()))
        let gasync_v = ctx.resolve_val(gasync_dv)
        let gprom_v = ctx.resolve_val(gprom_dv)
        let ghead_v = ctx.resolve_val(ghead_dv)
        let gtail_v = ctx.resolve_val(gtail_dv)
        let gret_v = if hcount >= 11U {
          ctx.resolve_val(gret_dv)
        } else {
          val_undefined
        }
        if gasync_v.is_undefined() {
          // Ordinary async function frame (10 hidden slots)
          if !gprom_v.is_undefined() && rt.class_of(gprom_v) != CLASS_PROMISE {
            raise snap_err("async frame promise slot must be Promise")
          }
          if gstate != G_DONE && rt.class_of(gprom_v) != CLASS_PROMISE {
            raise snap_err("active async frame missing Promise")
          }
          if ghead_v.bits != 0UL || gtail_v.bits != 0UL {
            raise snap_err("async frame module slots must be zero")
          }
        } else if gasync_v == val_false {
          // Synchronous generator (11 hidden slots)
          if !gprom_v.is_undefined() ||
            !ghead_v.is_undefined() ||
            !gtail_v.is_undefined() ||
            !gret_v.is_undefined() {
            raise snap_err("sync generator must not have async slots")
          }
        } else {
          // Async generator (11 hidden slots)
          if !gprom_v.is_undefined() {
            raise snap_err("async generator G_PROMISE must be undefined")
          }
          if !gret_v.is_undefined() && !gret_v.is_bool() {
            raise snap_err("async generator G_RETURNING must be bool or undefined")
          }
          deferred_async_gens.push(val)
        }
        rt.set_hidden(val, G_ASYNC, gasync_v)
        rt.set_hidden(val, G_PROMISE, gprom_v)
        rt.set_hidden(val, G_HEAD, ghead_v)
        rt.set_hidden(val, G_TAIL, gtail_v)
        if hcount >= 11U {
          rt.set_hidden(val, G_RETURNING, gret_v)
        }
        match frame_opt {
          Some(fr) => {
            if fr.func_id >= i2u32(rt.funcs.length()) {
              raise snap_err("generator function index out of range")
            }
            let offs = ctx.get_func_offs(fr.func_id)
            if fr.pc_insn >= i2u32(offs.length()) {
              raise snap_err("generator PC instruction index out of range")
            }
            let fn_info = rt.funcs[u32i(fr.func_id)]
            if !generator_kind_matches(gasync_v, fn_info) {
              raise snap_err("generator frame kind mismatch")
            }
            let fn_regs = fn_info.regs
            let live = i2u32(fr.regs.length())
            if live > fn_regs ||
              fr.g_input >= fn_regs ||
              fr.g_mode >= fn_regs ||
              (gstate != G_START && !is_valid_resume_regs(fr.g_input, fr.g_mode, fn_regs)) {
              raise snap_err("generator register indices out of range")
            }
            let env_reg = ctx.resolve_val(fr.regs[1])
            if !env_reg.is_nullish() && rt.class_of(env_reg) != CLASS_ENV {
              raise snap_err("generator frame env register must be CLASS_ENV")
            }
            let fn_val = ctx.resolve_val(fr.regs[3])
            if rt.class_of(fn_val) != CLASS_FUNCTION {
              raise snap_err("generator frame closure mismatch")
            }
            deferred_gens.push((fn_val, fr.func_id))
            let hcnt = i2u32(fr.handlers.length())
            if hcnt > 65535U {
              raise snap_err("generator handler count out of range")
            }
            let total_slots = live + 3U * hcnt
            ctx.check_budget((total_slots.to_uint64() + 2UL) * 8UL)
            let list = rt.new_list(total_slots)
            for r = 0; r < fr.regs.length(); r = r + 1 {
              let rv = match fr.regs[r] {
                DecVal::PcInsn(ins) => {
                  if r < 5 || ins >= i2u32(offs.length()) {
                    raise snap_err("saved completion PC out of range")
                  }
                  Value::raw(offs[u32i(ins)].to_uint64() | RAW_PC_TAG)
                }
                other => {
                  let v = ctx.resolve_val(other)
                  if r < 5 && v.is_cell() {
                    raise snap_err("raw cell not allowed in frame header register")
                  }
                  if v.is_cell() &&
                    (rt.kind_of(v.ix()) != KIND_LIST || rt.list_cap(v.ix()) < 4U) {
                    raise snap_err("invalid raw cell in generator frame register")
                  }
                  v
                }
              }
              rt.list_set(list, i2u32(r), rv)
            }
            for hi = 0; hi < fr.handlers.length(); hi = hi + 1 {
              let (h_pc_ins, h_rel, h_env_dv) = fr.handlers[hi]
              let h_dst = (h_rel >> 1).to_uint64()
              let h_need = if (h_rel & 1U) != 0U { 5UL } else { 1UL }
              if h_pc_ins >= i2u32(offs.length()) ||
                h_dst + h_need > fn_regs.to_uint64() {
                raise snap_err("generator handler PC or register out of range")
              }
              let h_env = ctx.resolve_val(h_env_dv)
              if !h_env.is_nullish() && rt.class_of(h_env) != CLASS_ENV {
                raise snap_err("generator handler env must be CLASS_ENV")
              }
              let at = live + i2u32(hi) * 3U
              rt.list_set(list, at, Value::raw(offs[u32i(h_pc_ins)].to_uint64()))
              rt.list_set(list, at + 1U, Value::raw(h_rel.to_uint64()))
              rt.list_set(list, at + 2U, h_env)
            }
            rt.set_hidden(val, G_DATA, Value::cell(list))
            rt.set_hidden(
              val,
              G_COUNT,
              Value::raw((live.to_uint64() << 16) | hcnt.to_uint64()),
            )
            rt.set_hidden(val, G_PC, Value::raw(offs[u32i(fr.pc_insn)].to_uint64()))
            rt.set_hidden(val, G_INPUT, Value::raw(fr.g_input.to_uint64()))
            rt.set_hidden(val, G_MODE, Value::raw(fr.g_mode.to_uint64()))
          }
          None => rt.set_hidden(val, G_DATA, val_undefined)
        }
        ctx.restore_props(o, props)
        apply_obj_flags(rt, o, oflags)
      }
    }
  }

  // Deferred structural checks that depend on lists/targets populated in Pass 2
  for gf in deferred_gens {
    if rt.hidden(gf.0, 0U).ix() != gf.1 {
      raise snap_err("generator frame closure mismatch")
    }
  }
  for mlist_ix in deferred_args {
    let mcap = rt.list_cap(mlist_ix)
    for mi = 0U; mi < mcap; mi = mi + 1U {
      let mv = rt.list_get(mlist_ix, mi)
      if !mv.is_empty() && !mv.is_string() {
        raise snap_err("mapped Arguments entry must be string or empty")
      }
    }
  }
  for ag in deferred_async_gens {
    let ghead_v = rt.hidden(ag, G_HEAD)
    let gtail_v = rt.hidden(ag, G_TAIL)
    if ghead_v.is_undefined() || ghead_v.is_empty() {
      if !gtail_v.is_undefined() && !gtail_v.is_empty() {
        raise snap_err("async generator queue head/tail mismatch")
      }
    } else {
      let mut cur = ghead_v
      let mut last = val_undefined
      let mut qcnt = 0
      let qseen : Set[UInt32] = Set([])
      while cur.is_cell() {
        let cix = cur.ix()
        if rt.kind_of(cix) != KIND_LIST || rt.list_cap(cix) < 4U {
          raise snap_err("invalid async generator request cell")
        }
        if qseen.contains(cix) {
          raise snap_err("cycle in async generator request queue")
        }
        qseen.insert(cix)
        qcnt = qcnt + 1
        if qcnt > limits.max_pending_promises {
          raise snap_err("async generator queue exceeds max_pending_promises")
        }
        if rt.class_of(rt.list_get(cix, 0U)) != CLASS_PROMISE {
          raise snap_err("async generator request missing Promise")
        }
        let req_mode = rt.list_get(cix, 1U)
        if !req_mode.is_undefined() && !req_mode.is_bool() {
          raise snap_err("invalid async generator request mode")
        }
        ctx.check_guest_value(rt.list_get(cix, 2U), false)
        last = cur
        cur = rt.list_get(cix, 3U)
      }
      if (!cur.is_undefined() && !cur.is_empty()) || last != gtail_v {
        raise snap_err("corrupt async generator request queue tail")
      }
    }
  }
  for st in deferred_states {
    ctx.validate_state_object(st.0, st.1)
  }
  for bv in deferred_bounds {
    if !rt.is_callable(rt.hidden(bv, 0U)) ||
      rt.class_of(rt.hidden(bv, 2U)) != CLASS_ARRAY {
      raise snap_err("invalid CLASS_BOUND slots")
    }
  }
  for p in deferred_promises {
    ctx.validate_promise(p)
  }
  for nv in deferred_natives {
    ctx.validate_native(nv.0, nv.1)
  }
  for tv in deferred_views {
    let length_val = rt.hidden(tv, 2U)
    if length_val.is_undefined() {
      let buf = rt.hidden(tv, 0U)
      if !rt.detached(buf) && !rt.hidden(buf, 1U).is_undefined() {
        let owner = rt.shared_owner(buf)
        let bidx = rt.hidden(owner, 0U).ix()
        let off = rt.hidden(tv, 1U).as_num().to_uint64()
        let tkind = rt.hidden(tv, 3U).ix()
        rt.record_resizable_view_cap(bidx, off, typed_widths[u32i(tkind)])
      }
    }
  }

  // 7. Apply Core Baseline Object Patches (strictly rejecting frozen session global tampering)
  let global_addr = rt.global().ix()
  let rx_statics_addr = rt.proto(REGEXP_STATICS).ix()
  let temporal_addr = rt.proto(TP_PROTO + 8U).ix()
  let session_gkeys = collect_session_global_keys(rt, session.state)
  for patch in patches {
    let o = base_addrs[patch.base_idx]
    let obj_v = Value::object(o)
    let okind = rt.kind_of(o)
    proto_check_addrs.push(o)
    let mut unlazied_temporal = false
    if (patch.mask & PMASK_UNLAZY) != 0 {
      if okind == CLASS_NATIVE {
        rt.unlazy(o)
      } else if o == temporal_addr {
        // Initialize Temporal intrinsic table slots, then clear default props so
        // PMASK_SETS restores exact snapshot constructors/prototypes & ordering.
        rt.unlazy(o)
        for k = 0; k < tp_names.length(); k = k + 1 {
          let pos = rt.find_prop(rt.shape_of(o), rt.key(tp_names[k]))
          if pos != NIL {
            rt.remove_prop(o, pos)
          }
        }
        unlazied_temporal = true
      } else {
        raise snap_err("PMASK_UNLAZY only allowed on CLASS_NATIVE or Temporal")
      }
    }
    if (patch.mask & PMASK_PROTO) != 0 {
      let p_ix = ctx.resolve_proto(patch.new_proto)
      rt.change_proto(o, p_ix)
    }
    if (patch.mask & PMASK_HIDDEN) != 0 {
      let hmax = rt.shapes[u32i(rt.shape_of(o))].hidden.to_uint()
      for hd in patch.hidden_diffs {
        if hd.0 >= hmax {
          raise snap_err("baseline patch hidden index out of range")
        }
        let hv = ctx.resolve_val(hd.1)
        if okind == CLASS_ARRAY && hd.0 == 0U {
          let ln = hv.as_num()
          if !hv.is_number() ||
            !ln.is_finite() ||
            ln < 0.0 ||
            ln != ln.floor() ||
            ln > max_arr.to_double() {
            raise snap_err("invalid patched Array length")
          }
        } else if o == rx_statics_addr {
          if !hv.is_string() {
            raise snap_err("REGEXP_STATICS slot must be string")
          }
        } else {
          raise snap_err("hidden slot patch not allowed on this baseline class")
        }
        rt.set_hidden(obj_v, hd.0, hv)
      }
    }
    if (patch.mask & PMASK_ELEMS) != 0 {
      rt.set_elems(o, 0U)
      ctx.restore_elems(o, patch.elems, PLAIN)
    }
    let is_global = o == global_addr
    let is_env = okind == CLASS_ENV
    if (patch.mask & PMASK_DELETES) != 0 {
      for dk in patch.deletes {
        let k = ctx.resolve_key(dk)
        if is_global && session_gkeys.contains(k.bits) {
          raise snap_err("cannot delete frozen session global")
        }
        let pos = rt.find_prop(rt.shape_of(o), k)
        if pos != NIL {
          rt.remove_prop(o, pos)
        }
      }
    }
    if (patch.mask & PMASK_SETS) != 0 {
      for st in patch.sets {
        let k = ctx.resolve_key(st.key)
        if is_global && session_gkeys.contains(k.bits) {
          raise snap_err("cannot overwrite frozen session global")
        }
        let v = ctx.resolve_val(st.val)
        ctx.validate_prop_value(st.flags, v, allow_empty=is_env)
        let shape = rt.shape_of(o)
        let pos = rt.find_prop(shape, k)
        if pos != NIL {
          rt.set_prop_flags(o, pos, st.flags)
          let cur_shape = rt.shape_of(o)
          let prop = rt.prop_at(cur_shape, pos)
          rt.set_val(rt.slot_at(o, cur_shape, prop.slot), v)
        } else {
          ctx.check_budget(64UL)
          rt.add_prop(o, k, st.flags, v)
        }
      }
    }
    if unlazied_temporal {
      // Re-bind TP_PROTO intrinsic slots to the restored Temporal.*.prototype objects
      // so newly constructed Temporal values after resume share prototypes with pre-pause ones.
      let ns_shape = rt.shape_of(o)
      for k = 0; k < 8; k = k + 1 {
        let pos = rt.find_prop(ns_shape, rt.key(tp_names[k]))
        if pos != NIL {
          let prop = rt.prop_at(ns_shape, pos)
          if (prop.flags & ACCESSOR) == 0U {
            let ctor_v = rt.val(rt.slot_at(o, ns_shape, prop.slot))
            if ctor_v.is_object() {
              let cshape = rt.shape_of(ctor_v.ix())
              let ppos = rt.find_prop(cshape, sym_prototype)
              if ppos != NIL {
                let pprop = rt.prop_at(cshape, ppos)
                if (pprop.flags & ACCESSOR) == 0U {
                  let pv = rt.val(rt.slot_at(ctor_v.ix(), cshape, pprop.slot))
                  if pv.is_object() {
                    rt.set_intrinsic(TP_PROTO + i2u32(k), pv)
                  }
                }
              }
            }
          }
        }
      }
    }
    if (patch.mask & PMASK_FLAGS) != 0 {
      apply_obj_flags(rt, o, patch.new_flags)
    }
  }

  // Re-establish `index_protos` for any user/baseline prototype with dense or indexed props
  for addr in proto_check_addrs {
    if (rt.heap[u32i(addr)] & HF_PROTO) != 0UL &&
      (
        rt.elems(addr) != 0U ||
        (rt.shapes[u32i(rt.shape_of(addr))].flags & SF_INDEXES) != b'\x00'
      ) {
      rt.index_protos = true
      break
    }
  }

  // 8. Wire Pending Calls, async_result, private_slots, unhandled, jobs, symbol_registry
  for pd in pending_dec {
    let pv = ctx.resolve_val(pd.4)
    if rt.class_of(pv) != CLASS_PROMISE {
      raise snap_err("pending call target must be Promise")
    }
    rt.host_pending.set(pd.0, pv)
    session.state.pending_calls.push({
      promise_id: pd.0,
      ns: pd.1,
      name: pd.2,
      args: pd.3,
    })
  }
  match async_res_dec {
    Some(dv) => {
      let av = ctx.resolve_val(dv)
      ctx.check_guest_value(av, false)
      rt.async_result = av
    }
    None => rt.async_result = val_undefined
  }
  for pe in priv_dec {
    let owner = ctx.resolve_val(pe.0)
    let rec = ctx.resolve_val(pe.1)
    if !owner.is_object() || !rec.is_object() {
      raise snap_err("invalid private slot entry")
    }
    rt.private_slots.set(owner.ix(), rec)
  }
  for up_dv in unh_prom_dec {
    let up = ctx.resolve_val(up_dv)
    if rt.class_of(up) != CLASS_PROMISE {
      raise snap_err("unhandled entry must be Promise")
    }
    rt.unhandled.push(up)
  }
  for jd in jobs_dec {
    let ja = ctx.resolve_val(jd.1)
    let jb = ctx.resolve_val(jd.2)
    let jc = ctx.resolve_val(jd.3)
    let jdv = ctx.resolve_val(jd.4)
    if jd.0 == JOB_CALL {
      if !rt.is_callable(ja) {
        raise snap_err("JOB_CALL target must be callable")
      }
    } else if jd.0 == JOB_ASSIMILATE {
      if rt.class_of(ja) != CLASS_PROMISE ||
        !jb.is_object() ||
        !rt.is_callable(jc) {
        raise snap_err("invalid JOB_ASSIMILATE operands")
      }
    } else {
      let valid_a = rt.class_of(ja) == CLASS_PROMISE ||
        rt.is_state(ja, STATE_CAPABILITY) ||
        (
          rt.class_of(ja) == CLASS_GENERATOR &&
          rt.hidden(ja, G_STATE).ix() != G_DONE
        )
      if !valid_a ||
        (!jb.is_undefined() && !rt.is_callable(jb)) ||
        !jdv.is_bool() {
        raise snap_err("invalid JOB_THEN operands")
      }
      ctx.check_guest_value(jc, false)
    }
    rt.jobs.push({
      kind: jd.0,
      a: ja,
      b: jb,
      c: jc,
      d: jdv,
      realm: jd.5,
    })
  }
  for sr_dv in sym_reg_dec {
    let sv = ctx.resolve_val(sr_dv)
    if !sv.is_symbol() {
      raise snap_err("symbol registry entry must be Symbol")
    }
    if !rt.symbol_set.contains(sv.bits) {
      let desc = rt.val(sv.ix() + 1U)
      if !desc.is_string() {
        raise snap_err("registered symbol missing description")
      }
      let h = rt.str_hash(desc)
      match rt.symbol_buckets.get(h) {
        Some(bucket) => bucket.push(sv)
        None => rt.symbol_buckets.set(h, [sv])
      }
      rt.symbol_registry.push(sv)
      rt.symbol_set.insert(sv.bits)
    }
  }

  // 9. Verify prototype, lexical env, and bound/proxy target acyclicity
  check_no_cycles(
    proto_check_addrs,
    fn(cur) { rt.shapes[u32i(rt.shape_of(cur))].proto },
    "prototype chain cycle detected",
  )
  check_no_cycles(
    env_check_addrs,
    (cur) => {
      let outer = rt.hidden(Value::object(cur), 0U)
      if outer.is_nullish() {
        0U
      } else if rt.class_of(outer) == CLASS_ENV {
        outer.ix()
      } else {
        raise snap_err("invalid outer lexical environment")
      }
    },
    "lexical environment cycle detected",
  )
  check_no_cycles(
    bound_proxy_addrs,
    fn(cur) {
      let cls = rt.kind_of(cur)
      if cls == CLASS_BOUND || cls == CLASS_PROXY {
        let tgt = rt.hidden(Value::object(cur), 0U)
        if tgt.is_object() { tgt.ix() } else { 0U }
      } else {
        0U
      }
    },
    "bound/proxy target cycle detected",
  )

  if !is_completed && !is_failed && !is_ready && pending_dec.is_empty() {
    raise snap_err("suspended snapshot must have at least one pending host call")
  }

  rt.no_gc = rt.no_gc - 1U
  if rt.live_bytes + rt.debt > rt.heap_limit {
    rt.collect()
    if rt.live_bytes + rt.debt > rt.heap_limit {
      raise snap_err("restored VM state exceeds sandbox heap_limit")
    }
  }
  rt.reset_budget()
  session
}
