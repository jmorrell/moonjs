// Register bytecode compiler, inline cache sites, and structured control-flow lowering.
// Ported from .upstream/blood-browser/pkg/engine/js/bytecode.blood.

///|
const OP_MOV : UInt32 = 0U

///|
const OP_LOAD : UInt32 = 1U

///|
const OP_BIN : UInt32 = 2U

///|
const OP_UN : UInt32 = 24U

///|
const OP_JMP : UInt32 = 25U

///|
const OP_JF : UInt32 = 26U

///|
const OP_JT : UInt32 = 27U

///|
const OP_JNULL : UInt32 = 28U

///|
const OP_JDEF : UInt32 = 29U

///|
const OP_GET : UInt32 = 30U

///|
const OP_PUT : UInt32 = 31U

///|
const OP_INDEX : UInt32 = 32U

///|
const OP_SETINDEX : UInt32 = 33U

///|
const OP_DEL : UInt32 = 34U

///|
const OP_OBJECT : UInt32 = 35U

///|
const OP_ARRAY : UInt32 = 36U

///|
const OP_APPEND : UInt32 = 37U

///|
const OP_SPREAD : UInt32 = 38U

///|
const OP_DEFINE : UInt32 = 39U

///|
const OP_CLOSURE : UInt32 = 40U

///|
const OP_CALL : UInt32 = 41U

///|
const OP_NEW : UInt32 = 42U

///|
const OP_RET : UInt32 = 43U

///|
const OP_RAISE : UInt32 = 44U

///|
const OP_ARG : UInt32 = 45U

///|
const OP_REST : UInt32 = 46U

///|
const OP_SCOPE : UInt32 = 47U

///|
const OP_LEAVE : UInt32 = 48U

///|
const OP_DECLARE : UInt32 = 49U

///|
const OP_READ : UInt32 = 50U

///|
const OP_WRITE : UInt32 = 51U

///|
const OP_CHECK : UInt32 = 52U

///|
const OP_CONST_ERR : UInt32 = 53U

///|
const OP_TRY : UInt32 = 54U

///|
const OP_END_TRY : UInt32 = 55U

///|
const OP_ITER : UInt32 = 56U

///|
const OP_NEXT : UInt32 = 57U

///|
const OP_COPY : UInt32 = 58U

///|
const OP_UNPACK : UInt32 = 59U

///|
const OP_TO_TEXT : UInt32 = 60U

///|
const OP_TO_KEY : UInt32 = 61U

///|
const OP_PROTO : UInt32 = 62U

///|
const OP_DYNAMIC : UInt32 = 63U

///|
const OP_REENV : UInt32 = 64U

///|
const OP_ACCESS : UInt32 = 65U

///|
const OP_AS_NUM : UInt32 = 66U

///|
const OP_UPDATE : UInt32 = 67U

///|
const OP_TO_ARGS : UInt32 = 68U

///|
const OP_CALL_LIST : UInt32 = 69U

///|
const OP_NEW_LIST : UInt32 = 70U

///|
const OP_DEL_NAME : UInt32 = 71U

///|
const OP_CLOSE_ITER : UInt32 = 72U

///|
const OP_METHOD : UInt32 = 73U

///|
const OP_CLEAR : UInt32 = 74U

///|
const OP_FOR_KEYS : UInt32 = 76U

///|
const OP_JEMPTY : UInt32 = 77U

///|
const OP_DIRECT : UInt32 = 78U

///|
const OP_FINALLY : UInt32 = 79U

///|
const OP_RESUME : UInt32 = 80U

///|
const OP_EXIT : UInt32 = 81U

///|
const OP_SUPER_GET : UInt32 = 86U

///|
const OP_SUPER_SET : UInt32 = 87U

///|
const OP_PRIVATE_KEY : UInt32 = 88U

///|
const OP_BRAND : UInt32 = 89U

///|
const OP_HOME : UInt32 = 90U

///|
const OP_RESOLVE : UInt32 = 91U

///|
const OP_READ_AT : UInt32 = 92U

///|
const OP_WRITE_AT : UInt32 = 93U

///|
const OP_WITH_THIS : UInt32 = 94U

///|
const OP_PARAMETERS_DONE : UInt32 = 95U

///|
const OP_START_GEN : UInt32 = 96U

///|
const OP_PAUSE : UInt32 = 97U

///|
const OP_PAUSE_DELEGATE : UInt32 = 98U

///|
const OP_DELEGATE : UInt32 = 99U

///|
const OP_UNWRAP_ITER : UInt32 = 100U

///|
const OP_AWAIT_VALUE : UInt32 = 101U

///|
const OP_REJECT_ASYNC : UInt32 = 102U

///|
const OP_ASYNC_ITER : UInt32 = 103U

///|
const OP_ASYNC_NEXT : UInt32 = 104U

///|
const OP_ASYNC_CLOSE : UInt32 = 105U

///|
const OP_ASYNC_DELEGATE : UInt32 = 106U

///|
const OP_NO_THROW : UInt32 = 107U

///|
const OP_CHECK_RESULT : UInt32 = 108U

///|
const OP_IMPORT_CALL : UInt32 = 109U

///|
const OP_IMPORT_META : UInt32 = 110U

///|
const OP_NAME_VALUE : UInt32 = 111U

///|
const OP_COERCIBLE : UInt32 = 112U

///|
const OP_ENUM_NEXT : UInt32 = 113U

///|
const OP_INVOKE : UInt32 = 114U

///|
const OP_BARE_CALL : UInt32 = 115U

///|
const OP_RECORD : UInt32 = 116U

///|
const OP_LOOP_LT : UInt32 = 117U

///|
const OP_STEP_LOCAL : UInt32 = 118U

///|
const OP_REGEXP_LITERAL : UInt32 = 119U

///|
const OP_ACQUIRE : UInt32 = 120U

///|
const OP_DISPOSE_NEXT : UInt32 = 121U

///|
const OP_SUPPRESS : UInt32 = 122U

///|
const OP_SUPER_BASE : UInt32 = 123U

///|
const OP_INIT_INSTANCE : UInt32 = 124U

///|
const OP_DIRECT_LIST : UInt32 = 125U

///|
const OP_RARE : UInt32 = 126U

///|
const OP_JFCMP : UInt32 = 127U

///|
const OP_CLASS_NEW : UInt32 = 128U

///|
const OP_CLASS_MEMBER : UInt32 = 129U

///|
const OP_CLASS_INIT : UInt32 = 130U

///|
const OP_SUPER_CALL : UInt32 = 131U

///|
const OP_BIG : UInt32 = 132U

///|
const RHS_CONST : UInt32 = 0x4000_0000U

///|
const ACCESS_SLOT : UInt32 = 0x8000_0000U

///|
const DATA_SLOT : UInt32 = 0x4000_0000U

///|
const OWN_ACCESS : UInt32 = 0x8000_0001U

///|
const OVERFLOW_OFFSET : UInt32 = 0x8000_0000U

///|
const OF_STRING : UInt32 = 0xFFFF_FFFEU

///|
priv struct Handler {
  frame : UInt32
  pc : UInt32
  env : Value
  dst : UInt32
  cleanup : Bool
}

///|
priv struct Site {
  mut key : Key
  shapes : FixedArray[UInt32]
  slots : FixedArray[UInt32]
  mut next : Byte
  mut scratch : Byte
  mut parameter : Byte
  mut watched : Byte
  mut inherited : UInt32
  mut holder : UInt32
  mut slot : UInt32
  mut epoch : UInt32
  mut inline_offset : UInt32
}

///|
fn Site::new(key : Key) -> Site {
  {
    key,
    shapes: FixedArray::make(4, 0U),
    slots: FixedArray::make(4, 0U),
    next: b'\x00',
    scratch: b'\x00',
    parameter: b'\x00',
    watched: b'\x00',
    inherited: 0U,
    holder: 0U,
    slot: 0U,
    epoch: 0U,
    inline_offset: 0U,
  }
}

///|
fn Runtime::own_address(self : Runtime, o : UInt32, offset : UInt32) -> UInt32 {
  if (offset & OVERFLOW_OFFSET) == 0U {
    o + offset
  } else {
    (self.heap[u32i(o + 1U)] >> 32).to_uint() +
    (offset & OVERFLOW_OFFSET.lnot())
  }
}

///|
fn Runtime::cached_slot(
  self : Runtime,
  site : UInt32,
  v : Value,
  read : Bool,
) -> UInt32 {
  let st = self.sites[u32i(site)]
  if !v.is_object() {
    return if read &&
      v.is_string() &&
      st.inherited == OF_STRING &&
      st.epoch == self.epoch {
      st.holder
    } else {
      0U
    }
  }
  let shape = self.heap[u32i(v.ix())].to_uint()
  if read && st.key == sym_length && self.kind_of(v.ix()) == CLASS_ARRAY {
    return v.ix() + 2U
  }
  if st.inherited == shape && st.epoch == self.epoch {
    let o = st.holder
    if o != 0U && st.slot >= ACCESS_SLOT {
      return NIL
    }
    if read && o != 0U {
      return o
    }
    if !read && o == 0U && (self.heap[u32i(v.ix())] & (HF_WATCHED | HF_LAZY)) == 0UL {
      self.set_shape(v.ix(), st.slot)
      return v.ix() + 2U + self.shapes[u32i(shape)].count
    }
  }
  for i = 0; i < 4; i = i + 1 {
    if st.shapes[i] == shape {
      let off = st.slots[i]
      if (st.watched.to_int() & (1 << i)) != 0 {
        if read && st.epoch == self.epoch {
          return off
        }
        return 0U
      }
      return self.own_address(v.ix(), off)
    }
  }
  0U
}

///|
fn Runtime::ordinary_names(self : Runtime, cls : Byte, key : Key) -> Bool {
  if cls == CLASS_ARRAY || cls == CLASS_ARGUMENTS {
    return true
  }
  if cls == CLASS_TYPED_ARRAY {
    return self.typed_index(key) is None
  }
  cls != CLASS_STATE && !is_exotic(cls)
}

///|
fn remember_method(site : Site, epoch : UInt32) -> Unit {
  if site.epoch != epoch {
    for i = 0; i < 4; i = i + 1 {
      if (site.watched.to_int() & (1 << i)) != 0 {
        site.shapes[i] = 0U
      }
    }
    site.watched = b'\x00'
    return
  }
  if site.slot != DATA_SLOT || site.holder == 0U {
    return
  }
  let i = site.next.to_int()
  site.shapes[i] = site.inherited
  site.slots[i] = site.holder
  site.watched = (site.watched.to_int() | (1 << i)).to_byte()
  if i == 0 {
    site.inline_offset = 0U
  }
  site.next = ((i + 1) & 3).to_byte()
}

///|
fn Runtime::fill_site(self : Runtime, site : UInt32, o : Value) -> Unit {
  let st = self.sites[u32i(site)]
  let key = st.key
  if key.is_index() {
    return
  }
  if !o.is_object() {
    if o.is_string() && key != sym_length {
      self.cache_string_method(site, key)
    }
    return
  }
  if !self.ordinary_names(self.kind_of(o.ix()), key) {
    return
  }
  let shape = self.shape_of(o.ix())
  let pos = self.find_prop(shape, key)
  if pos == NIL {
    if key != sym_length && key != sym_name && key != sym_prototype {
      self.cache_inherited(site, shape, key)
    }
    return
  }
  let prop = self.prop_at(shape, pos)
  let s = self.shapes[u32i(shape)]
  let inl = s.inline_slots.to_uint()
  let offset = if prop.slot < inl {
    2U + s.hidden.to_uint() + prop.slot
  } else {
    OVERFLOW_OFFSET | (prop.slot - inl + 1U)
  }
  if (prop.flags & ACCESSOR) != 0U {
    if key == sym_caller || key == sym_arguments {
      return
    }
    if st.scratch != b'\x00' {
      remember_method(st, self.epoch)
    }
    st.inherited = shape
    st.holder = offset
    st.slot = OWN_ACCESS
    st.epoch = self.epoch
    if (s.flags & SF_DICT) != b'\x00' {
      self.shapes[u32i(shape)].flags = self.shapes[u32i(shape)].flags | SF_CACHED
    }
    return
  }
  if (prop.flags & WRITABLE) == 0U {
    return
  }
  let i = st.next.to_int()
  st.watched = (st.watched.to_int() & (1 << i).lnot()).to_byte()
  st.shapes[i] = shape
  st.slots[i] = offset
  if i == 0 {
    st.inline_offset = if prop.slot < inl { offset } else { 0U }
  }
  st.next = ((i + 1) & 3).to_byte()
  if (s.flags & SF_DICT) != b'\x00' {
    self.shapes[u32i(shape)].flags = self.shapes[u32i(shape)].flags | SF_CACHED
  }
}

///|
fn Runtime::cache_string_method(
  self : Runtime,
  site : UInt32,
  key : Key,
) -> Unit {
  let st = self.sites[u32i(site)]
  let mut at = self.proto(P_STRING).ix()
  for _i = 0; _i < 2; _i = _i + 1 {
    if at == 0U || (self.heap[u32i(at)] & HF_LAZY) != 0UL {
      return
    }
    let cls = self.kind_of(at)
    if cls != CLASS_STRING && cls != CLASS_OBJECT {
      return
    }
    let s = self.shape_of(at)
    let pos = self.find_prop(s, key)
    self.heap[u32i(at)] = self.heap[u32i(at)] | HF_WATCHED
    if pos != NIL {
      let p = self.prop_at(s, pos)
      if (p.flags & ACCESSOR) != 0U {
        return
      }
      if st.scratch != b'\x00' {
        remember_method(st, self.epoch)
      }
      st.inherited = OF_STRING
      st.holder = self.slot_at(at, s, p.slot)
      st.slot = DATA_SLOT
      st.epoch = self.epoch
      return
    }
    at = self.shapes[u32i(s)].proto
  }
}

///|
fn Runtime::cache_inherited(
  self : Runtime,
  site : UInt32,
  shape : UInt32,
  key : Key,
) -> Unit {
  let st = self.sites[u32i(site)]
  let mut at = self.shapes[u32i(shape)].proto
  if key == sym_caller || key == sym_arguments {
    return
  }
  for _i = 0; _i < 8; _i = _i + 1 {
    if at == 0U {
      if (self.shapes[u32i(shape)].flags & SF_DICT) != b'\x00' {
        self.shapes[u32i(shape)].flags = self.shapes[u32i(shape)].flags |
          SF_CACHED_MISS
      }
      if st.scratch != b'\x00' {
        remember_method(st, self.epoch)
      }
      st.inherited = shape
      st.holder = self.absent
      st.slot = DATA_SLOT
      st.epoch = self.epoch
      return
    }
    let cls = self.kind_of(at)
    if cls == CLASS_STATE || (cls != CLASS_ARRAY && is_exotic(cls)) {
      return
    }
    let s = self.shape_of(at)
    let pos = self.find_prop(s, key)
    self.heap[u32i(at)] = self.heap[u32i(at)] | HF_WATCHED
    if pos != NIL {
      let p = self.prop_at(s, pos)
      if (self.shapes[u32i(shape)].flags & SF_DICT) != b'\x00' {
        self.shapes[u32i(shape)].flags = self.shapes[u32i(shape)].flags |
          SF_CACHED_MISS
      }
      if st.scratch != b'\x00' {
        remember_method(st, self.epoch)
      }
      st.inherited = shape
      st.holder = self.slot_at(at, s, p.slot)
      st.slot = if (p.flags & ACCESSOR) != 0U { ACCESS_SLOT } else { DATA_SLOT }
      st.epoch = self.epoch
      return
    }
    at = self.shapes[u32i(s)].proto
  }
}

///|
priv struct Target {
  level : UInt32
  tries : UInt32
  label : UInt32
  iteration : Bool
  breaks : Array[UInt32]
  continues : Array[UInt32]
}

///|
priv struct Place {
  op : UInt32
  base : UInt32
  key : UInt32
}

///|
priv struct ResourceScope {
  at : UInt32
  outer : UInt32
}

///|
priv struct Builder {
  mut resource : UInt32
  call_positions : Array[(UInt32, UInt32)]
  code : Array[UInt32]
  sites : Array[Site]
  values : Array[Value]
  mut shared_values : UInt32
  templates : Array[(UInt32, UInt32)]
  records : Array[(UInt32, UInt32)]
  env_shapes : Array[(UInt32, UInt32)]
  envs : Array[UInt32]
  mut cleared : Int
  mut outer : UInt32
  locals : Map[UInt32, UInt32]
  mut resumable : Bool
  mut async_gen : Bool
  mut script : Bool
  mut tries : UInt32
  optional : Array[UInt32]
  loops : Array[Target]
  aliases : Array[(UInt32, UInt32)]
  mut next : UInt32
  mut high : UInt32
  mut depth : UInt32
  mut scopes : UInt32
  mut error : String
  first : UInt32
  const_base : UInt32
  site_base : UInt32
  origin : UInt32
}

///|
fn Builder::new(
  first : UInt32,
  origin : UInt32,
  const_base : UInt32,
  site_base : UInt32,
) -> Builder {
  {
    resource: NIL,
    call_positions: [],
    code: [],
    sites: [],
    values: [],
    shared_values: 0U,
    templates: [],
    records: [],
    env_shapes: [],
    envs: [],
    cleared: 0,
    outer: NIL,
    locals: Map([]),
    resumable: false,
    async_gen: false,
    script: false,
    tries: 0U,
    optional: [],
    loops: [],
    aliases: [],
    next: 5U,
    high: 5U,
    depth: 0U,
    scopes: 0U,
    error: "",
    first,
    const_base,
    site_base,
    origin,
  }
}

///|
fn Builder::reg(self : Builder) -> UInt32 {
  let n = self.next
  self.next = n + 1U
  if self.next > self.high {
    self.high = self.next
  }
  n
}

///|
fn Builder::emit(
  self : Builder,
  op : UInt32,
  x : UInt32,
  y : UInt32,
  z : UInt32,
) -> Unit {
  self.emit_raw(op, x, y, if op >= OP_BIN && op < OP_UN { rhs_reg(z) } else { z })
}

///|
fn Builder::emit_raw(
  self : Builder,
  op : UInt32,
  x : UInt32,
  y : UInt32,
  z : UInt32,
) -> Unit {
  if op < 128U && (x | y | z) < 256U {
    self.code.push(op | (x << 8) | (y << 16) | (z << 24))
  } else {
    let head_word = if op >= 128U && op < 256U {
      OP_RARE | 128U | (op << 8)
    } else {
      op | 128U
    }
    self.code.push(head_word)
    self.code.push(x)
    self.code.push(y)
    self.code.push(z)
  }
}

///|
fn Builder::here(self : Builder) -> UInt32 {
  self.origin + i2u32(self.code.length())
}

///|
fn Builder::jump(self : Builder, op : UInt32, x : UInt32) -> UInt32 {
  self.emit(op, x, NIL, 0U)
  i2u32(self.code.length() - 2)
}

///|
fn Builder::patch(self : Builder, at : UInt32) -> Unit {
  self.code[u32i(at)] = self.here()
}

///|
fn Builder::load(self : Builder, r : UInt32, v : Value) -> Unit {
  let n = self.constant(v)
  self.emit(OP_LOAD, r, n & 255U, n >> 8)
}

///|
fn Builder::constant(self : Builder, v : Value) -> UInt32 {
  let n = self.values.length()
  let mut i = n
  let floor_i = u32i(self.shared_values)
  while i > floor_i && n - i < 12 {
    i = i - 1
    if self.values[i].bits == v.bits {
      return self.const_base + i2u32(i)
    }
  }
  self.values.push(v)
  self.const_base + i2u32(n)
}

///|
fn Builder::site(self : Builder, name : Value) -> UInt32 {
  let n = i2u32(self.sites.length())
  self.sites.push(Site::new({ bits: name.bits }))
  n
}

///|
fn Runtime::compile(self : Runtime, number : UInt32) -> Unit raise Throw {
  let info = self.funcs[u32i(number)]
  if info.start != NIL {
    return
  }
  let u = self.units[u32i(info.unit)]
  match u.precompiled {
    Some(pre) => {
      self.compile_precompiled(number, pre)
      return
    }
    None => ()
  }
  let again : @parse.Undo? = if @parse.is_absent(u.tree, info.index) {
    match @parse.reparse(u.tree, info.index) {
      Some(undo) => Some(undo)
      None => raise self.syntax_error("Function text changed")
    }
  } else {
    None
  }
  errdefer {
    match again {
      Some(undo) => @parse.forget(u.tree, undo)
      None => ()
    }
  }
  let b = Builder::new(
    u.first,
    i2u32(self.code.length()),
    i2u32(self.consts.length()),
    i2u32(self.sites.length()),
  )
  compile_body(b, u, info.index)
  if b.error.length() > 0 {
    raise self.syntax_error(b.error)
  }
  for i = 0; i < b.values.length(); i = i + 1 {
    if is_unmade(b.values[i].bits) {
      let sid = b.values[i].bits.to_uint()
      self.check_wtf8_str_len(u.tree.str(sid))
      b.values[i] = self.unit_name(info.unit, sid)
    }
  }
  for i = 0; i < b.sites.length(); i = i + 1 {
    if is_unmade(b.sites[i].key.bits) {
      b.sites[i].key = self.unit_key(info.unit, b.sites[i].key.bits.to_uint())
    }
  }
  for i = 0; i < b.templates.length(); i = i + 1 {
    let (slot_idx, node_idx) = b.templates[i]
    b.values[u32i(slot_idx)] = self.template_object(info.unit, node_idx)
  }
  for i = 0; i < b.records.length(); i = i + 1 {
    let (code_idx, list_idx) = b.records[i]
    b.code[u32i(code_idx)] = self.literal_shape(info.unit, list_idx)
  }
  for i = 0; i < b.env_shapes.length(); i = i + 1 {
    let (code_idx, sid) = b.env_shapes[i]
    b.code[u32i(code_idx)] = self.scope_shape(info.unit, sid)
  }
  let ast = u.tree.funcs[u32i(info.index)]
  self.keep_facts(number, ast)
  match again {
    Some(undo) => @parse.forget(u.tree, undo)
    None => ()
  }
  if ast.simple_params &&
    !ast.is_async &&
    !ast.is_generator &&
    (
      ast.kind == @parse.FuncKind::Normal ||
      ast.kind == @parse.FuncKind::Arrow ||
      ast.kind == @parse.FuncKind::Method
    ) {
    info.leaf = numeric_leaf(b.code, b.values, b.const_base)
    let mut prefix = 0U
    while prefix < 8U &&
      u32i(prefix) < b.code.length() &&
      b.code[u32i(prefix)] == (OP_ARG | ((prefix + 5U) << 8) | (prefix << 16)) {
      prefix = prefix + 1U
    }
    info.prefix = prefix.to_byte()
  }
  info.first_site = b.site_base
  info.start = b.origin
  info.regs = b.high
  self.charge_metadata(
    b.code.length().to_uint64() * 4UL +
    b.sites.length().to_uint64() * 64UL +
    b.values.length().to_uint64() * 8UL +
    b.call_positions.length().to_uint64() * 8UL,
  )
  for i = 0; i < b.code.length(); i = i + 1 {
    self.code.push(b.code[i])
  }
  for i = 0; i < b.call_positions.length(); i = i + 1 {
    self.call_positions.push(b.call_positions[i])
  }
  for i = 0; i < b.sites.length(); i = i + 1 {
    self.sites.push(b.sites[i])
  }
  for i = 0; i < b.values.length(); i = i + 1 {
    self.consts.push(b.values[i])
  }
}

///|
fn Runtime::keep_facts(
  self : Runtime,
  number : UInt32,
  ast : @parse.Func,
) -> Unit {
  let info = self.funcs[u32i(number)]
  let u = self.units[u32i(info.unit)]
  if ast.kind == @parse.FuncKind::FieldInit {
    info.names_value = anonymous_node(u.tree, ast.body)
  }
  if ast.kind == @parse.FuncKind::DerivedConstructor && ast.scope != NIL {
    let binds = u.tree.list(u.tree.scopes[u32i(ast.scope)].bindings)
    for i = 0; i < binds.length(); i = i + 1 {
      let bind = u.tree.bindings[u32i(binds[i])]
      if bind.kind == @parse.BindKind::This && bind.captured {
        info.this_name = bind.name
      }
    }
  }
  if mapped_arguments(ast) {
    let names : Array[UInt32] = []
    let params = u.tree.list(ast.params)
    for i = 0; i < params.length(); i = i + 1 {
      names.push(u.tree.nodes[u32i(params[i])].a)
    }
    u.shared_params.set(info.index, names)
  }
}

///|
fn compile_body(b : Builder, u : ScriptUnit, index : UInt32) -> Unit {
  let f = u.tree.funcs[u32i(index)]
  b.resumable = f.is_async || f.is_generator
  b.async_gen = f.is_async && f.is_generator
  b.script = index == 0U
  if index == 0U {
    if materialized(u, 0U) {
      b.envs.push(0U)
    }
  } else if f.scope != NIL {
    b.outer = u.tree.scopes[u32i(f.scope)].parent
  }
  let reject = if f.is_async && !f.is_generator {
    b.tries = b.tries + 1U
    b.jump(OP_TRY, 0U)
  } else {
    NIL
  }
  let scope = if index == 0U { 0U } else { f.scope }
  let is_mod = index == 0U && u.tree.is_module
  if !is_mod {
    enter_scope(b, u, scope)
  }
  if index != 0U {
    let params = u.tree.list(f.params)
    for i = 0; i < params.length(); i = i + 1 {
      let param = params[i]
      let n = u.tree.nodes[u32i(param)]
      let iu = i2u32(i)
      if n.op == @parse.Op::Ident {
        match b.locals.get(u.tree.refs[u32i(n.b)].binding) {
          Some(dst) => {
            b.emit(OP_ARG, dst, iu, 0U)
            continue
          }
          None => ()
        }
      }
      let r = b.reg()
      b.emit(if n.op == @parse.Op::PatRest { OP_REST } else { OP_ARG }, r, iu, 0U)
      pattern(b, u, param, r, true)
      b.next = r
    }
    if f.has_direct_eval {
      b.emit(OP_PARAMETERS_DONE, 1U, 0U, 0U)
    }
    if f.body_scope != scope {
      enter_scope(b, u, f.body_scope)
    }
  }
  if !is_mod {
    hoist(b, u, if index == 0U { scope } else { f.body_scope })
  }
  if f.is_generator {
    let entry = b.jump(OP_START_GEN, 0U)
    b.code[u32i(entry + 1U)] = b.next
    b.emit(OP_RET, 0U, 0U, 0U)
    b.patch(entry)
  }
  if f.expr_body {
    compile_expr(b, u, f.body, 0U)
  } else {
    compile_statements(b, u, if index == 0U { u.tree.body } else { f.body })
    if index != 0U || is_mod {
      b.load(0U, val_undefined)
    }
  }
  b.emit(OP_RET, 0U, 0U, 0U)
  if reject != NIL {
    b.patch(reject)
    b.emit(OP_REJECT_ASYNC, 0U, 0U, 0U)
    b.emit(OP_RET, 0U, 0U, 0U)
  }
}

///|
fn clear_reg(b : Builder, r : UInt32, how : UInt32) -> Unit {
  let n = b.code.length()
  if b.cleared == n && n > 0 {
    let last = b.code[n - 1]
    let count = (last >> 16) & 255U
    if (last >> 24) == how &&
      ((last >> 8) & 255U) + count == r &&
      count < 255U {
      b.code[n - 1] = last + 0x1_0000U
      return
    }
  }
  if r > 255U {
    b.load(r, if how == 0U { val_undefined } else { val_empty })
    return
  }
  b.emit(OP_CLEAR, r, 1U, how)
  b.cleared = b.code.length()
}

///|
fn enter_scope(b : Builder, u : ScriptUnit, scope : UInt32) -> Unit {
  if scope == NIL {
    return
  }
  let s = u.tree.scopes[u32i(scope)]
  let fixed = addressed(u, scope)
  let binds = u.tree.list(s.bindings)
  if scope != 0U && materialized(u, scope) {
    let marker = if s.kind == @parse.ScopeKind::Function {
      1U
    } else if s.kind == @parse.ScopeKind::FunctionBody {
      2U
    } else if s.kind == @parse.ScopeKind::Catch {
      3U
    } else {
      0U
    }
    if fixed {
      let mut lexical = false
      for i = 0; i < binds.length(); i = i + 1 {
        let bind = u.tree.bindings[u32i(binds[i])]
        if bind.captured {
          let m = binding_mode(s.kind, bind.kind)
          if m == 0U || m == 2U {
            lexical = true
          }
        }
      }
      b.emit(OP_ENV, 1U, NIL, if lexical { marker | 128U } else { marker })
      b.env_shapes.push((i2u32(b.code.length() - 2), scope))
    } else {
      b.emit(OP_SCOPE, 1U, marker, 0U)
    }
    b.scopes = b.scopes + 1U
    b.envs.push(scope)
  }
  let param_by_name : Map[UInt32, UInt32] = Map([])
  if s.kind == @parse.ScopeKind::FunctionBody && s.parent != NIL {
    let pbinds = u.tree.list(u.tree.scopes[u32i(s.parent)].bindings)
    for j = 0; j < pbinds.length(); j = j + 1 {
      let other = pbinds[j]
      let outer = u.tree.bindings[u32i(other)]
      if (
          outer.kind == @parse.BindKind::Param ||
          outer.kind == @parse.BindKind::Arguments
        ) &&
        !param_by_name.contains(outer.name) {
        param_by_name.set(outer.name, other)
      }
    }
  }
  for i = 0; i < binds.length(); i = i + 1 {
    let ix = binds[i]
    let binding = u.tree.bindings[u32i(ix)]
    let kind = binding.kind
    if s.kind == @parse.ScopeKind::Eval &&
      !u.tree.strict &&
      (kind == @parse.BindKind::Var || kind == @parse.BindKind::Function) {
      continue
    }
    let heap = scope == 0U || binding.captured
    if heap && fixed {
      let skip = match kind {
        @parse.BindKind::PrivateName
        | @parse.BindKind::This
        | @parse.BindKind::NewTarget
        | @parse.BindKind::Callee
        | @parse.BindKind::FunctionName
        | @parse.BindKind::Arguments => false
        @parse.BindKind::Var => s.kind != @parse.ScopeKind::FunctionBody
        @parse.BindKind::Param => u.tree.funcs[u32i(s.func)].simple_params
        _ => true
      }
      if skip {
        continue
      }
    }
    if !heap &&
      kind == @parse.BindKind::This &&
      u.tree.funcs[u32i(s.func)].kind != @parse.FuncKind::DerivedConstructor {
      b.locals.set(ix, 2U)
      continue
    }
    let r = b.reg()
    if !heap {
      b.locals.set(ix, r)
      if kind == @parse.BindKind::Param &&
        u.tree.funcs[u32i(s.func)].simple_params {
        continue
      }
    }
    match kind {
      @parse.BindKind::PrivateName => b.emit(OP_PRIVATE_KEY, r, binding.name, 0U)
      @parse.BindKind::This => b.emit(OP_MOV, r, 2U, 0U)
      @parse.BindKind::NewTarget => b.emit(OP_MOV, r, 4U, 0U)
      @parse.BindKind::Callee | @parse.BindKind::FunctionName =>
        b.emit(OP_MOV, r, 3U, 0U)
      @parse.BindKind::Arguments => b.emit(OP_TO_ARGS, r, 0U, 0U)
      @parse.BindKind::Var if s.kind == @parse.ScopeKind::FunctionBody => {
        match param_by_name.get(binding.name) {
          Some(other) =>
            match b.locals.get(other) {
              Some(reg) => b.emit(OP_MOV, r, reg, 0U)
              None => {
                let (levels, slot) = address(b, u, other)
                if levels != NIL {
                  b.emit(OP_SCOPED, r, levels, slot)
                } else {
                  b.emit(OP_READ, r, binding.name, 0U)
                }
              }
            }
          None => b.load(r, val_undefined)
        }
      }
      @parse.BindKind::Var | @parse.BindKind::Function => clear_reg(b, r, 0U)
      @parse.BindKind::Let
      | @parse.BindKind::Const
      | @parse.BindKind::Class if !heap && !binding.tdz => ()
      _ => clear_reg(b, r, 1U)
    }
    if heap {
      if fixed {
        b.emit(OP_SET_SCOPED, r, 1U, binding.slot)
      } else {
        b.emit(OP_DECLARE, r, binding.name, binding_mode(s.kind, kind))
      }
      b.next = r
    }
  }
}

///|
fn hoist(b : Builder, u : ScriptUnit, scope : UInt32) -> Unit {
  if scope == NIL {
    return
  }
  let hoisted = u.tree.list(u.tree.scopes[u32i(scope)].hoisted)
  for i = 0; i < hoisted.length(); i = i + 1 {
    let n = u.tree.nodes[u32i(hoisted[i])]
    let r = b.reg()
    b.emit(OP_CLOSURE, r, b.first + n.a, 0U)
    write_ref(b, u, n.b, r, true)
    b.next = r
  }
}

///|
fn leave_scope(b : Builder, u : ScriptUnit, scope : UInt32) -> Unit {
  if scope != NIL && scope != 0U && u.tree.scopes[u32i(scope)].heap {
    b.emit(OP_LEAVE, 1U, 0U, 0U)
    b.scopes = b.scopes - 1U
    b.envs.truncate(b.envs.length() - 1)
  }
}

///|
fn read_ref(
  b : Builder,
  u : ScriptUnit,
  ref_id : UInt32,
  dst : UInt32,
  optional : Bool,
) -> Unit {
  let r = u.tree.refs[u32i(ref_id)]
  match b.locals.get(r.binding) {
    Some(reg) => {
      if r.tdz {
        b.emit(OP_CHECK, reg, r.name, 0U)
      }
      if reg != dst {
        b.emit(OP_MOV, dst, reg, 0U)
      }
    }
    None => read_name(b, u, r, dst, optional)
  }
}

///|
fn write_ref(
  b : Builder,
  u : ScriptUnit,
  ref_id : UInt32,
  src : UInt32,
  init : Bool,
) -> Unit {
  let r = u.tree.refs[u32i(ref_id)]
  match b.locals.get(r.binding) {
    Some(reg) => {
      if !init && r.tdz {
        b.emit(OP_CHECK, reg, r.name, 0U)
      }
      let bk = u.tree.bindings[u32i(r.binding)].kind
      if !init &&
        (
          bk == @parse.BindKind::Const ||
          bk == @parse.BindKind::Import ||
          bk == @parse.BindKind::FunctionName
        ) {
        b.emit(
          OP_CONST_ERR,
          reg,
          r.name,
          if bk == @parse.BindKind::FunctionName { 1U } else { 0U },
        )
      } else {
        b.emit(OP_MOV, reg, src, 0U)
      }
    }
    None => write_name(b, u, r, src, init)
  }
}

///|
fn compile_place(b : Builder, u : ScriptUnit, id : UInt32) -> Place {
  let n = u.tree.nodes[u32i(id)]
  if n.op == @parse.Op::Ident {
    let r = u.tree.refs[u32i(n.b)]
    if r.dynamic || r.binding == NIL {
      let at = b.reg()
      b.emit(OP_RESOLVE, at, n.a, 0U)
      return { op: OP_READ_AT, base: at, key: n.a }
    }
    return { op: OP_READ, base: 0U, key: n.b }
  }
  if n.op != @parse.Op::Index &&
    n.op != @parse.Op::Member &&
    n.op != @parse.Op::Private {
    b.error = "Unsupported assignment target"
    return { op: 0U, base: 0U, key: 0U }
  }
  let base = b.reg()
  let obj = u.tree.nodes[u32i(n.a)]
  if obj.op == @parse.Op::Super {
    read_ref(b, u, obj.a, base, false)
    let home = b.reg()
    read_ref(b, u, obj.b, home, false)
    let key = b.reg()
    if n.op == @parse.Op::Member {
      b.load(key, u.names[u32i(n.b)])
    } else {
      compile_expr(b, u, n.b, key)
    }
    b.emit(OP_SUPER_BASE, home, 0U, 0U)
    return { op: OP_SUPER_GET, base, key }
  }
  compile_expr(b, u, n.a, base)
  if (n.flags & @parse.F_OPTIONAL) != 0 {
    let j = b.jump(OP_JNULL, base)
    b.optional.push(j)
  }
  if n.op == @parse.Op::Member {
    let key = b.site({ bits: u.keys[u32i(n.b)].bits })
    return { op: OP_GET, base, key }
  }
  let key = b.reg()
  if n.op == @parse.Op::Private {
    read_ref(b, u, n.c, key, false)
  } else {
    compile_expr(b, u, n.b, key)
  }
  { op: OP_INDEX, base, key }
}

///|
fn read_place(b : Builder, u : ScriptUnit, p : Place, dst : UInt32) -> Unit {
  if p.op == OP_READ {
    read_ref(b, u, p.key, dst, false)
  } else {
    b.emit(p.op, dst, p.base, p.key)
  }
}

///|
fn write_place(
  b : Builder,
  u : ScriptUnit,
  p : Place,
  src : UInt32,
  init : Bool,
) -> Unit {
  if p.op == OP_READ {
    write_ref(b, u, p.key, src, init)
  } else {
    b.emit(p.op + 1U, src, p.base, p.key)
  }
}

///|
fn pattern(
  b : Builder,
  u : ScriptUnit,
  id : UInt32,
  value : UInt32,
  init : Bool,
) -> Unit {
  if b.error.length() > 0 {
    return
  }
  let n = u.tree.nodes[u32i(id)]
  let saved = b.next
  match n.op {
    @parse.Op::PatRest => pattern(b, u, n.a, value, init)
    @parse.Op::PatDefault => {
      let j = b.jump(OP_JDEF, value)
      compile_expr(b, u, n.b, value)
      infer_binding_name(b, u, n.a, n.b, value)
      b.patch(j)
      pattern(b, u, n.a, value, init)
    }
    @parse.Op::PatObject => {
      b.emit(OP_COERCIBLE, value, 0U, 0U)
      let used = b.reg()
      b.emit(OP_ARRAY, used, 0U, 0U)
      let items = u.tree.list(n.a)
      for i = 0; i < items.length(); i = i + 1 {
        let item = u.tree.nodes[u32i(items[i])]
        let r = b.reg()
        if item.op == @parse.Op::PatRest {
          b.emit(OP_UNPACK, r, value, used)
          pattern(b, u, item.a, r, init)
        } else {
          let k = b.reg()
          compile_expr(b, u, item.a, k)
          b.emit(OP_TO_KEY, k, k, 0U)
          b.emit(OP_APPEND, used, k, 0U)
          let prop = u.tree.nodes[u32i(item.b)]
          let target = if prop.op == @parse.Op::PatDefault {
            prop.a
          } else {
            item.b
          }
          let top = u.tree.nodes[u32i(target)].op
          if top == @parse.Op::PatArray || top == @parse.Op::PatObject {
            b.emit(OP_INDEX, r, value, k)
            pattern(b, u, item.b, r, init)
          } else {
            let p = compile_place(b, u, target)
            b.emit(OP_INDEX, r, value, k)
            if prop.op == @parse.Op::PatDefault {
              let j = b.jump(OP_JDEF, r)
              compile_expr(b, u, prop.b, r)
              infer_binding_name(b, u, target, prop.b, r)
              b.patch(j)
            }
            write_place(b, u, p, r, init)
          }
        }
        b.next = r
      }
    }
    @parse.Op::PatArray => {
      let it = b.reg()
      b.emit(OP_ITER, it, value, 0U)
      let pending = b.reg()
      let close = iterator_guard(b, pending)
      let items = u.tree.list(n.a)
      for i = 0; i < items.length(); i = i + 1 {
        let x = items[i]
        let r = b.reg()
        if x == NIL {
          b.emit(OP_NEXT, r, it, 3U)
          b.next = r
          continue
        }
        let item = u.tree.nodes[u32i(x)]
        let rest = item.op == @parse.Op::PatRest
        let target = if rest || item.op == @parse.Op::PatDefault {
          item.a
        } else {
          x
        }
        let lhs = u.tree.nodes[u32i(target)]
        if lhs.op == @parse.Op::PatObject || lhs.op == @parse.Op::PatArray {
          b.emit(OP_NEXT, r, it, if rest { 2U } else { 1U })
          pattern(b, u, x, r, init)
        } else {
          let p = compile_place(b, u, target)
          b.emit(OP_NEXT, r, it, if rest { 2U } else { 1U })
          if item.op == @parse.Op::PatDefault {
            let j = b.jump(OP_JDEF, r)
            compile_expr(b, u, item.b, r)
            infer_binding_name(b, u, target, item.b, r)
            b.patch(j)
          }
          write_place(b, u, p, r, init)
        }
        b.next = r
      }
      iterator_cleanup(b, pending, it, close)
    }
    @parse.Op::Call => {
      compile_expr(b, u, id, value)
      b.emit(OP_RAISE, value, 1U, 0U)
    }
    _ => {
      let p = compile_place(b, u, id)
      write_place(b, u, p, value, init)
    }
  }
  b.next = saved
}

///|
fn logic_jump(op : @parse.Op) -> UInt32 {
  if op == @parse.Op::And || op == @parse.Op::AssignAnd {
    OP_JF
  } else if op == @parse.Op::Or || op == @parse.Op::AssignOr {
    OP_JT
  } else {
    OP_JNULL
  }
}

///|
fn skip_logic(b : Builder, op : @parse.Op, dst : UInt32) -> UInt32 {
  let j = b.jump(logic_jump(op), dst)
  if op == @parse.Op::Coalesce || op == @parse.Op::AssignCoalesce {
    let end = b.jump(OP_JMP, 0U)
    b.patch(j)
    return end
  }
  j
}

///|
fn compile_expr(b : Builder, u : ScriptUnit, id : UInt32, dst : UInt32) -> Unit {
  if b.error.length() > 0 {
    return
  }
  if id == NIL {
    b.load(dst, val_undefined)
    return
  }
  if b.depth >= 384U {
    b.error = "Expression nesting limit"
    return
  }
  b.depth = b.depth + 1U
  let saved = b.next
  let n = u.tree.nodes[u32i(id)]
  match n.op {
    @parse.Op::Num => b.load(dst, Value::num(u.tree.nums[u32i(n.a)]))
    @parse.Op::Str => b.load(dst, u.names[u32i(n.a)])
    @parse.Op::Regex => b.emit(OP_REGEXP_LITERAL, dst, n.a, n.b)
    @parse.Op::BigInt => b.emit(OP_BIG, dst, n.a, 0U)
    @parse.Op::True => b.load(dst, val_true)
    @parse.Op::False => b.load(dst, val_false)
    @parse.Op::Null => b.load(dst, val_null)
    @parse.Op::This | @parse.Op::NewTarget =>
      if (n.op == @parse.Op::NewTarget || u.tree.in_function) &&
        n.b != NIL &&
        u.tree.scopes[0].kind == @parse.ScopeKind::Eval &&
        u.tree.refs[u32i(n.b)].binding == NIL {
        read_ref(b, u, n.b, dst, n.op == @parse.Op::NewTarget)
      } else if n.b == NIL || u.tree.refs[u32i(n.b)].binding == NIL {
        b.emit(OP_MOV, dst, if n.op == @parse.Op::This { 2U } else { 4U }, 0U)
      } else {
        read_ref(b, u, n.b, dst, false)
      }
    @parse.Op::Ident => read_ref(b, u, n.b, dst, false)
    @parse.Op::Binary => {
      let outer = left_spine(u, id, false)
      let first = if outer.is_empty() {
        n
      } else {
        u.tree.nodes[u32i(u.tree.nodes[u32i(outer[outer.length() - 1])].a)]
      }
      let lhs = binary_left(b, u, first, dst)
      let rhs = binary_rhs(b, u, first.b)
      b.emit_raw(OP_BIN + (first.flags.to_uint() & 31U), dst, lhs, rhs)
      let mut i = outer.length()
      while i > 0 {
        i = i - 1
        b.next = saved
        let next = u.tree.nodes[u32i(outer[i])]
        let right = binary_rhs(b, u, next.b)
        b.emit_raw(OP_BIN + (next.flags.to_uint() & 31U), dst, dst, right)
      }
    }
    @parse.Op::Unary => {
      let arg = u.tree.nodes[u32i(n.a)]
      let flag = n.flags.to_uint() & 7U
      let folded = constant_value(u, id)
      if !folded.is_empty() {
        b.load(dst, folded)
      } else if flag == 6U &&
        (arg.op == @parse.Op::Member || arg.op == @parse.Op::Index) {
        let obj = b.reg()
        let k = b.reg()
        if u.tree.nodes[u32i(arg.a)].op == @parse.Op::Super {
          read_ref(b, u, u.tree.nodes[u32i(arg.a)].a, obj, false)
          if arg.op == @parse.Op::Index {
            compile_expr(b, u, arg.b, k)
          }
          b.emit(OP_SUPER_BASE, obj, 1U, 0U)
        } else {
          compile_expr(b, u, arg.a, obj)
          if arg.op == @parse.Op::Member {
            b.load(k, u.names[u32i(arg.b)])
          } else {
            compile_expr(b, u, arg.b, k)
          }
          b.emit(OP_DEL, dst, obj, k)
        }
      } else if flag == 6U && arg.op == @parse.Op::Ident {
        if b.locals.contains(u.tree.refs[u32i(arg.b)].binding) {
          b.load(dst, val_false)
        } else {
          b.emit(OP_DEL_NAME, dst, arg.a, 0U)
        }
      } else {
        let mut from = local_read(b, u, arg)
        if from == NIL {
          from = dst
          if flag == 4U && arg.op == @parse.Op::Ident {
            read_ref(b, u, arg.b, dst, true)
          } else {
            compile_expr(b, u, n.a, dst)
          }
        }
        b.emit(OP_UN, dst, from, flag)
      }
    }
    @parse.Op::Cond => {
      let ends : Array[UInt32] = []
      let mut at = n
      while true {
        let other : Array[UInt32] = []
        compile_branch(b, u, at.a, dst, false, other)
        compile_expr(b, u, at.b, dst)
        ends.push(b.jump(OP_JMP, 0U))
        for j = 0; j < other.length(); j = j + 1 {
          b.patch(other[j])
        }
        b.next = saved
        if u.tree.nodes[u32i(at.c)].op != @parse.Op::Cond || b.error.length() > 0 {
          break
        }
        at = u.tree.nodes[u32i(at.c)]
      }
      compile_expr(b, u, at.c, dst)
      for j = 0; j < ends.length(); j = j + 1 {
        b.patch(ends[j])
      }
    }
    @parse.Op::And | @parse.Op::Or | @parse.Op::Coalesce => {
      let outer = left_spine(u, id, true)
      let first = if outer.is_empty() {
        n
      } else {
        u.tree.nodes[u32i(u.tree.nodes[u32i(outer[outer.length() - 1])].a)]
      }
      compile_expr(b, u, first.a, dst)
      let j = skip_logic(b, first.op, dst)
      compile_expr(b, u, first.b, dst)
      b.patch(j)
      let mut i = outer.length()
      while i > 0 {
        i = i - 1
        let next = u.tree.nodes[u32i(outer[i])]
        let k = skip_logic(b, next.op, dst)
        compile_expr(b, u, next.b, dst)
        b.patch(k)
      }
    }
    @parse.Op::Seq => {
      let items = u.tree.list(n.a)
      for i = 0; i < items.length(); i = i + 1 {
        compile_expr(b, u, items[i], dst)
      }
    }
    @parse.Op::Function | @parse.Op::Arrow =>
      b.emit(OP_CLOSURE, dst, b.first + n.a, 0U)
    @parse.Op::Class => compile_class(b, u, n.a, dst, NIL)
    @parse.Op::SuperCall => {
      let sup = u.tree.nodes[u32i(n.b)]
      let f = b.reg()
      read_ref(b, u, sup.b, f, false)
      let target = b.reg()
      read_ref(b, u, sup.c, target, false)
      let args = b.reg()
      b.emit(OP_ARRAY, args, 0U, 0U)
      array_items(b, u, n.a, args)
      b.emit(OP_SUPER_CALL, dst, f, args)
      write_ref(b, u, sup.a, dst, true)
      b.emit(OP_INIT_INSTANCE, dst, f, 0U)
    }
    @parse.Op::PrivateIn => {
      let key = b.reg()
      read_ref(b, u, n.c, key, false)
      compile_expr(b, u, n.b, dst)
      b.emit(OP_BRAND, dst, key, 1U)
    }
    @parse.Op::Member | @parse.Op::Index | @parse.Op::Private => {
      let p = direct_place(b, u, id)
      read_place(b, u, p, dst)
    }
    @parse.Op::Chain => {
      let start = b.optional.length()
      compile_expr(b, u, n.a, dst)
      let done = b.jump(OP_JMP, 0U)
      for i = start; i < b.optional.length(); i = i + 1 {
        b.patch(b.optional[i])
      }
      b.optional.truncate(start)
      b.load(dst, val_undefined)
      b.patch(done)
    }
    @parse.Op::Assign
    | @parse.Op::AssignOp
    | @parse.Op::AssignAnd
    | @parse.Op::AssignOr
    | @parse.Op::AssignCoalesce
    | @parse.Op::Update => compile_assignment(b, u, n, dst)
    @parse.Op::Call | @parse.Op::New | @parse.Op::Tagged =>
      compile_call(b, u, n, dst)
    @parse.Op::Object | @parse.Op::Array | @parse.Op::Template =>
      compile_literal(b, u, n, dst)
    @parse.Op::ImportCall => {
      compile_expr(b, u, n.a, dst)
      let options = b.reg()
      compile_expr(b, u, n.b, options)
      b.emit(
        OP_IMPORT_CALL,
        dst,
        options,
        (n.flags & (@parse.F_SOURCE | @parse.F_DEFER)).to_uint(),
      )
    }
    @parse.Op::ImportMeta => b.emit(OP_IMPORT_META, dst, 0U, 0U)
    @parse.Op::Await => {
      compile_expr(b, u, n.a, dst)
      await_value(b, dst)
    }
    @parse.Op::Yield | @parse.Op::YieldStar => yield_expr(b, u, n, dst)
    @parse.Op::Paren => compile_expr(b, u, n.a, dst)
    _ => b.error = "Unsupported expression"
  }
  match n.op {
    @parse.Op::Call
    | @parse.Op::New
    | @parse.Op::Member
    | @parse.Op::Index
    | @parse.Op::Tagged
    | @parse.Op::Ident
    | @parse.Op::Assign
    | @parse.Op::SuperCall => b.call_positions.push((b.here(), n.pos))
    _ => ()
  }
  b.next = saved
  b.depth = b.depth - 1U
}

///|
fn compile_assignment(
  b : Builder,
  u : ScriptUnit,
  n : @parse.Node,
  dst : UInt32,
) -> Unit {
  let lhs_op = u.tree.nodes[u32i(n.a)].op
  if lhs_op == @parse.Op::Call {
    compile_expr(b, u, n.a, dst)
    b.emit(OP_RAISE, dst, 1U, 0U)
    return
  }
  if lhs_op == @parse.Op::PatObject || lhs_op == @parse.Op::PatArray {
    compile_expr(b, u, n.b, dst)
    pattern(b, u, n.a, dst, false)
    return
  }
  let p = compile_place(b, u, n.a)
  if n.op == @parse.Op::Assign {
    compile_expr(b, u, n.b, dst)
    infer_binding_name(b, u, n.a, n.b, dst)
    write_place(b, u, p, dst, false)
    return
  }
  if p.op == OP_INDEX || p.op == OP_SUPER_GET {
    b.emit(OP_COERCIBLE, p.base, 0U, 0U)
    b.emit(OP_TO_KEY, p.key, p.key, 0U)
  }
  read_place(b, u, p, dst)
  if n.op == @parse.Op::Update {
    b.emit(OP_AS_NUM, dst, dst, 0U)
    let next = if (n.flags & @parse.F_PREFIX) == 0 { b.reg() } else { dst }
    b.emit(
      OP_UPDATE,
      next,
      dst,
      if (n.flags & @parse.F_DEC) == 0 { 0U } else { 1U },
    )
    write_place(b, u, p, next, false)
  } else if n.op == @parse.Op::AssignOp {
    let rhs = binary_rhs(b, u, n.b)
    b.emit_raw(OP_BIN + (n.flags.to_uint() & 31U), dst, dst, rhs)
    write_place(b, u, p, dst, false)
  } else {
    let end = skip_logic(b, n.op, dst)
    compile_expr(b, u, n.b, dst)
    infer_binding_name(b, u, n.a, n.b, dst)
    write_place(b, u, p, dst, false)
    b.patch(end)
  }
}

///|
fn compile_call(
  b : Builder,
  u : ScriptUnit,
  n : @parse.Node,
  dst : UInt32,
) -> Unit {
  let f = b.reg()
  let this = b.reg()
  let callee = u.tree.nodes[u32i(n.a)]
  let mut bare = false
  if callee.op == @parse.Op::Chain &&
    (
      u.tree.nodes[u32i(callee.a)].op == @parse.Op::Member ||
      u.tree.nodes[u32i(callee.a)].op == @parse.Op::Index ||
      u.tree.nodes[u32i(callee.a)].op == @parse.Op::Private
    ) {
    let start = b.optional.length()
    let p = compile_place(b, u, callee.a)
    read_place(b, u, p, f)
    b.emit(OP_MOV, this, p.base, 0U)
    let done = b.jump(OP_JMP, 0U)
    for i = start; i < b.optional.length(); i = i + 1 {
      b.patch(b.optional[i])
    }
    b.optional.truncate(start)
    b.load(f, val_undefined)
    b.load(this, val_undefined)
    b.patch(done)
    b.next = this + 1U
  } else if callee.op == @parse.Op::Member &&
    (callee.flags & @parse.F_OPTIONAL) == 0 &&
    u.tree.nodes[u32i(callee.a)].op != @parse.Op::Super {
    let mut receiver = local_read(b, u, u.tree.nodes[u32i(callee.a)])
    let mut arg = NIL
    let mut fuse = n.op == @parse.Op::Call &&
      (n.flags & @parse.F_OPTIONAL) == 0 &&
      this < 256U
    if fuse {
      let args = u.tree.list(n.b)
      if args.length() == 1 {
        arg = local_read(b, u, u.tree.nodes[u32i(args[0])])
        fuse = arg < 255U
      } else {
        fuse = args.is_empty()
      }
    }
    if !fuse || receiver >= 256U {
      compile_expr(b, u, callee.a, this)
      receiver = this
    }
    let key = b.site({ bits: u.keys[u32i(callee.b)].bits })
    if fuse {
      b.sites[u32i(key)].scratch = f.to_byte()
      if arg != NIL {
        let _ = b.reg()
        b.sites[u32i(key)].parameter = (arg + 1U).to_byte()
      }
      b.emit(OP_INVOKE, dst, receiver, key)
      return
    }
    b.emit(OP_GET, f, this, key)
  } else if callee.op == @parse.Op::Member ||
    callee.op == @parse.Op::Index ||
    callee.op == @parse.Op::Private ||
    (callee.op == @parse.Op::Ident && u.tree.refs[u32i(callee.b)].dynamic) {
    let p = compile_place(b, u, n.a)
    read_place(b, u, p, f)
    b.emit(if p.op == OP_READ_AT { OP_WITH_THIS } else { OP_MOV }, this, p.base, 0U)
    b.next = this + 1U
  } else {
    compile_expr(b, u, n.a, f)
    bare = n.op == @parse.Op::Call && (n.flags & @parse.F_EVAL) == 0
    if !bare {
      b.load(this, val_undefined)
    }
  }
  if (n.flags & @parse.F_OPTIONAL) != 0 {
    let j = b.jump(OP_JNULL, f)
    b.optional.push(j)
  }
  if n.op == @parse.Op::Tagged {
    let template = u.tree.nodes[u32i(n.b)]
    let site = b.reg()
    b.templates.push((i2u32(b.values.length()), n.b))
    b.shared_values = i2u32(b.values.length())
    b.load(site, val_undefined)
    b.shared_values = b.shared_values + 1U
    let targs = u.tree.list(template.c)
    for i = 0; i < targs.length(); i = i + 1 {
      let arg = b.reg()
      compile_expr(b, u, targs[i], arg)
    }
    b.emit(OP_CALL, dst, f, i2u32(targs.length() + 1))
    return
  }
  let arg_list = u.tree.list(n.b)
  let mut spread = false
  for i = 0; i < arg_list.length(); i = i + 1 {
    if u.tree.nodes[u32i(arg_list[i])].op == @parse.Op::Spread {
      spread = true
      break
    }
  }
  if spread {
    if bare {
      b.load(this, val_undefined)
    }
    let list = b.reg()
    b.emit(OP_ARRAY, list, 0U, 0U)
    array_items(b, u, n.b, list)
    let call_op = if n.op == @parse.Op::New {
      OP_NEW_LIST
    } else if (n.flags & @parse.F_EVAL) != 0 {
      OP_DIRECT_LIST
    } else {
      OP_CALL_LIST
    }
    b.emit(call_op, dst, f, list)
  } else {
    for i = 0; i < arg_list.length(); i = i + 1 {
      let arg = b.reg()
      compile_expr(b, u, arg_list[i], arg)
    }
    let call_op = if n.op == @parse.Op::New {
      OP_NEW
    } else if (n.flags & @parse.F_EVAL) != 0 {
      OP_DIRECT
    } else if bare {
      OP_BARE_CALL
    } else {
      OP_CALL
    }
    b.emit(call_op, dst, f, i2u32(arg_list.length()))
  }
}

///|
fn array_items(b : Builder, u : ScriptUnit, items : UInt32, dst : UInt32) -> Unit {
  let r = b.reg()
  let list = u.tree.list(items)
  for i = 0; i < list.length(); i = i + 1 {
    let x = list[i]
    if x == NIL {
      b.load(r, val_empty)
      b.emit(OP_APPEND, dst, r, 0U)
      continue
    }
    let item = u.tree.nodes[u32i(x)]
    let spread = item.op == @parse.Op::Spread
    compile_expr(b, u, if spread { item.a } else { x }, r)
    b.emit(if spread { OP_SPREAD } else { OP_APPEND }, dst, r, 0U)
  }
}

///|
fn compile_literal(
  b : Builder,
  u : ScriptUnit,
  n : @parse.Node,
  dst : UInt32,
) -> Unit {
  if n.op == @parse.Op::Array {
    let ids = u.tree.list(n.a)
    let mut small = ids.length() <= 16 && b.next < 100U
    for i = 0; i < ids.length(); i = i + 1 {
      let x = ids[i]
      if x == NIL || u.tree.nodes[u32i(x)].op == @parse.Op::Spread {
        small = false
        break
      }
    }
    if !small {
      b.emit(OP_ARRAY, dst, 0U, 0U)
      array_items(b, u, n.a, dst)
      return
    }
    let from = b.next
    for i = 0; i < ids.length(); i = i + 1 {
      let r = b.reg()
      compile_expr(b, u, ids[i], r)
    }
    b.emit(OP_ARRAY, dst, i2u32(ids.length()), from)
  } else if n.op == @parse.Op::Object {
    if record_literal(b, u, n.a, dst) {
      return
    }
    b.emit(OP_OBJECT, dst, 0U, 0U)
    let k = b.reg()
    let v = b.reg()
    let props = u.tree.list(n.a)
    for i = 0; i < props.length(); i = i + 1 {
      let p = u.tree.nodes[u32i(props[i])]
      if p.op == @parse.Op::Spread {
        compile_expr(b, u, p.a, v)
        b.emit(OP_COPY, dst, v, 0U)
        continue
      }
      compile_expr(b, u, p.a, k)
      b.emit(OP_TO_KEY, k, k, 0U)
      compile_expr(b, u, p.b, v)
      if (p.flags & (@parse.F_METHOD | @parse.F_GETTER | @parse.F_SETTER)) != 0 {
        b.emit(OP_HOME, v, dst, k)
      } else if anonymous(u, p.b) && (p.flags & @parse.F_PROTO) == 0 {
        b.emit(OP_NAME_VALUE, v, k, 1U)
      }
      let op = if (p.flags & @parse.F_PROTO) != 0 {
        OP_PROTO
      } else if (p.flags & @parse.F_GETTER) != 0 {
        OP_ACCESS
      } else if (p.flags & @parse.F_SETTER) != 0 {
        OP_METHOD
      } else {
        OP_DEFINE
      }
      b.emit(op, dst, k, v)
    }
  } else {
    let r = b.reg()
    let cooked = u.tree.list(n.a)
    let exprs = u.tree.list(n.c)
    b.load(dst, u.names[u32i(cooked[0])])
    for i = 0; i < exprs.length(); i = i + 1 {
      compile_expr(b, u, exprs[i], r)
      b.emit(OP_TO_TEXT, r, r, 0U)
      b.emit(OP_BIN, dst, dst, r)
      b.load(r, u.names[u32i(cooked[i + 1])])
      b.emit(OP_BIN, dst, dst, r)
    }
  }
}

///|
fn looks_like_index(u : ScriptUnit, id : UInt32) -> Bool {
  let t = u.tree.str(id)
  t.length() > 0 && t.length() <= 10 && t[0] >= b'0' && t[0] <= b'9'
}

///|
fn record_literal(b : Builder, u : ScriptUnit, list : UInt32, dst : UInt32) -> Bool {
  let ids = u.tree.list(list)
  if ids.length() == 0 ||
    ids.length() > 32 ||
    (ids.length() > 4 && b.next > 100U) {
    return false
  }
  for i = 0; i < ids.length(); i = i + 1 {
    let p = u.tree.nodes[u32i(ids[i])]
    if p.op != @parse.Op::Prop || (p.flags & @parse.F_SHORTHAND.lnot()) != 0 {
      return false
    }
    let k = u.tree.nodes[u32i(p.a)]
    if k.op != @parse.Op::Str || looks_like_index(u, k.a) {
      return false
    }
    if u.tree.nodes[u32i(p.b)].op == @parse.Op::Class {
      return false
    }
    for j = 0; j < i; j = j + 1 {
      if u.tree.nodes[u32i(u.tree.nodes[u32i(ids[j])].a)].a == k.a {
        return false
      }
    }
  }
  let from = b.next
  for i = 0; i < ids.length(); i = i + 1 {
    let r = b.reg()
    let p = u.tree.nodes[u32i(ids[i])]
    compile_expr(b, u, p.b, r)
    if anonymous(u, p.b) {
      b.emit(OP_NAME_VALUE, r, u.tree.nodes[u32i(p.a)].a, 0U)
    }
  }
  b.emit(OP_RECORD, dst, NIL, from)
  b.records.push((i2u32(b.code.length() - 2), list))
  true
}

///|
fn Runtime::literal_shape_from_keys(
  self : Runtime,
  unit : UInt32,
  key_sids : ArrayView[UInt32],
) -> UInt32 {
  let n = key_sids.length()
  let inl = if n > 4 { i2u32(n) } else { 4U }
  let mut shape = self.root_shape(
    self.proto(P_OBJECT).ix(),
    CLASS_OBJECT,
    0U,
    inl,
  )
  for i = 0; i < n; i = i + 1 {
    let k = self.unit_key(unit, key_sids[i])
    shape = self.shape_with(shape, k, PLAIN)
  }
  shape
}

///|
fn Runtime::literal_shape(
  self : Runtime,
  unit : UInt32,
  list : UInt32,
) -> UInt32 {
  let tree = self.units[u32i(unit)].tree
  let ids = tree.list(list)
  let sids : Array[UInt32] = Array(capacity=ids.length())
  for i = 0; i < ids.length(); i = i + 1 {
    let key = tree.nodes[u32i(ids[i])].a
    sids.push(tree.nodes[u32i(key)].a)
  }
  self.literal_shape_from_keys(unit, sids[:])
}

///|
fn compile_statements(b : Builder, u : ScriptUnit, list : UInt32) -> Unit {
  let mut cleanup : ResourceScope = { at: NIL, outer: NIL }
  let items = u.tree.list(list)
  for i = 0; i < items.length(); i = i + 1 {
    let x = items[i]
    let n = u.tree.nodes[u32i(x)]
    if n.op == @parse.Op::VarDecl && n.flags >= 3 && cleanup.at == NIL {
      cleanup = begin_resources(b)
    }
    compile_stmt(b, u, x)
  }
  end_resources(b, cleanup)
}

///|
fn compile_stmt(b : Builder, u : ScriptUnit, id : UInt32) -> Unit {
  if id == NIL || b.error.length() > 0 {
    return
  }
  if b.depth >= 384U {
    b.error = "Statement nesting limit"
    return
  }
  b.depth = b.depth + 1U
  let saved = b.next
  let n = u.tree.nodes[u32i(id)]
  match n.op {
    @parse.Op::ExportDefault => {
      let r = b.reg()
      compile_expr(b, u, n.a, r)
      write_ref(b, u, n.b, r, true)
    }
    @parse.Op::ExprStmt =>
      if b.script {
        compile_expr(b, u, n.a, 0U)
      } else {
        compile_effect(b, u, n.a)
      }
    @parse.Op::Empty | @parse.Op::Debugger => ()
    @parse.Op::Block => {
      enter_scope(b, u, n.b)
      hoist(b, u, n.b)
      compile_statements(b, u, n.a)
      leave_scope(b, u, n.b)
    }
    @parse.Op::VarDecl => {
      let r = b.reg()
      let items = u.tree.list(n.a)
      for i = 0; i < items.length(); i = i + 1 {
        let d = u.tree.nodes[u32i(items[i])]
        if n.flags == 0 && d.b == NIL {
          continue
        }
        let lhs = u.tree.nodes[u32i(d.a)]
        if n.flags < 3 &&
          lhs.op == @parse.Op::Ident &&
          !u.tree.refs[u32i(lhs.b)].dynamic &&
          d.b != NIL &&
          u.tree.nodes[u32i(d.b)].op == @parse.Op::Class &&
          anonymous(u, d.b) {
          let before = b.next
          compile_class(b, u, u.tree.nodes[u32i(d.b)].a, r, lhs.a)
          b.next = before
          write_ref(b, u, lhs.b, r, n.flags != 0)
          continue
        }
        if n.flags < 3 &&
          lhs.op == @parse.Op::Ident &&
          u.tree.refs[u32i(lhs.b)].dynamic {
          let p = compile_place(b, u, d.a)
          compile_expr(b, u, d.b, r)
          infer_binding_name(b, u, d.a, d.b, r)
          write_place(b, u, p, r, n.flags != 0)
          b.next = r + 1U
          continue
        }
        if n.flags < 3 && lhs.op == @parse.Op::Ident {
          match b.locals.get(u.tree.refs[u32i(lhs.b)].binding) {
            Some(local_reg) =>
              if into_local(b, u, d.b, local_reg) {
                infer_binding_name(b, u, d.a, d.b, local_reg)
                b.next = r + 1U
                continue
              }
            None => ()
          }
        }
        compile_expr(b, u, d.b, r)
        infer_binding_name(b, u, d.a, d.b, r)
        if n.flags >= 3 {
          if b.resource == NIL {
            b.error = "Missing disposal scope"
            break
          }
          b.emit(OP_ACQUIRE, b.resource, r, n.flags.to_uint())
        }
        pattern(b, u, d.a, r, n.flags != 0)
      }
    }
    @parse.Op::ClassDecl => {
      let r = b.reg()
      compile_class(b, u, n.a, r, NIL)
      write_ref(b, u, n.b, r, true)
    }
    @parse.Op::FunctionDecl =>
      if n.c != NIL {
        let r = b.reg()
        read_ref(b, u, n.b, r, false)
        let outside = u.tree.refs[u32i(n.c)]
        if !b.locals.contains(outside.binding) &&
          !b.locals.contains(u.tree.refs[u32i(n.b)].binding) &&
          address(b, u, outside.binding).0 == NIL {
          b.emit(OP_WRITE, r, outside.name, 3U)
        } else {
          write_ref(b, u, n.c, r, false)
        }
      } else {
        assign_implicit_arguments(b, u, n)
      }
    @parse.Op::If => {
      let ends : Array[UInt32] = []
      let mut at = n
      while true {
        b.next = saved
        let r = b.reg()
        if b.script {
          b.load(0U, val_undefined)
        }
        let other : Array[UInt32] = []
        compile_branch(b, u, at.a, r, false, other)
        compile_stmt(b, u, at.b)
        if at.c == NIL || b.error.length() > 0 {
          for j = 0; j < other.length(); j = j + 1 {
            b.patch(other[j])
          }
          break
        }
        ends.push(b.jump(OP_JMP, 0U))
        for j = 0; j < other.length(); j = j + 1 {
          b.patch(other[j])
        }
        if u.tree.nodes[u32i(at.c)].op == @parse.Op::If {
          at = u.tree.nodes[u32i(at.c)]
          continue
        }
        compile_stmt(b, u, at.c)
        break
      }
      for j = 0; j < ends.length(); j = j + 1 {
        b.patch(ends[j])
      }
    }
    @parse.Op::Return | @parse.Op::Throw => {
      let mut r = if n.a == NIL || b.async_gen {
        NIL
      } else {
        local_read(b, u, u.tree.nodes[u32i(n.a)])
      }
      if r == NIL {
        r = b.reg()
        compile_expr(b, u, n.a, r)
      }
      if b.async_gen && n.op == @parse.Op::Return && n.a != NIL {
        await_value(b, r)
      }
      b.emit(if n.op == @parse.Op::Throw { OP_RAISE } else { OP_RET }, r, 0U, 0U)
    }
    @parse.Op::While
    | @parse.Op::DoWhile
    | @parse.Op::For
    | @parse.Op::ForOf
    | @parse.Op::ForIn => loop_stmt(b, u, n, NIL)
    @parse.Op::Switch => switch_stmt(b, u, n)
    @parse.Op::Break | @parse.Op::Continue =>
      jump_out(b, n.a, n.op == @parse.Op::Continue)
    @parse.Op::With => {
      let r = b.reg()
      compile_expr(b, u, n.a, r)
      b.emit(OP_DYNAMIC, 1U, r, 0U)
      b.load(0U, val_undefined)
      b.scopes = b.scopes + 1U
      b.envs.push(NIL)
      compile_stmt(b, u, n.b)
      b.emit(OP_LEAVE, 1U, 0U, 0U)
      b.scopes = b.scopes - 1U
      b.envs.truncate(b.envs.length() - 1)
    }
    @parse.Op::Try => try_stmt(b, u, n)
    @parse.Op::Labeled => {
      let saved_labels = b.aliases.length()
      let mut target = n.b
      while u.tree.nodes[u32i(target)].op == @parse.Op::Labeled {
        b.aliases.push((u.tree.nodes[u32i(target)].a, n.a))
        target = u.tree.nodes[u32i(target)].b
      }
      let item = u.tree.nodes[u32i(target)]
      if item.op == @parse.Op::While ||
        item.op == @parse.Op::DoWhile ||
        item.op == @parse.Op::For ||
        item.op == @parse.Op::ForOf ||
        item.op == @parse.Op::ForIn {
        loop_stmt(b, u, item, n.a)
      } else {
        push_target(b, n.a, false)
        compile_stmt(b, u, target)
        finish_target(b)
      }
      b.aliases.truncate(saved_labels)
    }
    _ => b.error = "Unsupported statement"
  }
  b.next = saved
  b.depth = b.depth - 1U
}

///|
fn bytes_eq_ascii(bs : ArrayView[Byte], s : String) -> Bool {
  if bs.length() != s.length() {
    return false
  }
  for i = 0; i < bs.length(); i = i + 1 {
    if bs[i].to_uint() != s.code_unit_at(i).to_uint() {
      return false
    }
  }
  true
}

///|
fn assign_implicit_arguments(b : Builder, u : ScriptUnit, n : @parse.Node) -> Unit {
  let r = u.tree.refs[u32i(n.b)]
  if r.binding == NIL {
    return
  }
  let scope = u.tree.bindings[u32i(r.binding)].scope
  let s = u.tree.scopes[u32i(scope)]
  if s.kind != @parse.ScopeKind::Block && s.kind != @parse.ScopeKind::Switch {
    return
  }
  let f = u.tree.funcs[u32i(s.func)]
  if f.strict ||
    !f.uses_arguments ||
    !bytes_eq_ascii(u.tree.str(r.name), "arguments") {
    return
  }
  let mut parent = s.parent
  while parent != NIL {
    let binds = u.tree.list(u.tree.scopes[u32i(parent)].bindings)
    for i = 0; i < binds.length(); i = i + 1 {
      let ix = binds[i]
      let outer = u.tree.bindings[u32i(ix)]
      if outer.name != r.name {
        continue
      }
      if outer.kind != @parse.BindKind::Arguments {
        return
      }
      let reg = b.reg()
      read_ref(b, u, n.b, reg, false)
      let (levels, slot) = address(b, u, ix)
      match b.locals.get(ix) {
        Some(dst) => b.emit(OP_MOV, dst, reg, 0U)
        None =>
          if levels != NIL {
            b.emit(OP_SET_SCOPED, reg, levels * 2U + 1U, slot)
          } else {
            b.emit(
              OP_WRITE,
              reg,
              r.name,
              if u.tree.bindings[u32i(r.binding)].captured { 3U } else { 0U },
            )
          }
      }
      return
    }
    if parent == f.scope {
      break
    }
    parent = u.tree.scopes[u32i(parent)].parent
  }
}

///|
fn try_stmt(b : Builder, u : ScriptUnit, n : @parse.Node) -> Unit {
  let r = b.reg()
  if n.c != NIL {
    for _i = 0; _i < 4; _i = _i + 1 {
      let _ = b.reg()
    }
  }
  let outer = if n.c != NIL {
    b.tries = b.tries + 1U
    b.jump(OP_FINALLY, r)
  } else {
    NIL
  }
  let handler = if n.b != NIL {
    b.tries = b.tries + 1U
    b.jump(OP_TRY, r)
  } else {
    NIL
  }
  b.load(0U, val_undefined)
  compile_stmt(b, u, n.a)
  if n.b != NIL {
    b.tries = b.tries - 1U
    b.emit(OP_END_TRY, 0U, 0U, 0U)
    let end = b.jump(OP_JMP, 0U)
    b.patch(handler)
    let c = u.tree.nodes[u32i(n.b)]
    enter_scope(b, u, c.c)
    if c.a != NIL {
      pattern(b, u, c.a, r, true)
    }
    b.load(0U, val_undefined)
    compile_stmt(b, u, c.b)
    leave_scope(b, u, c.c)
    b.patch(end)
  }
  if n.c != NIL {
    b.tries = b.tries - 1U
    b.emit(OP_END_TRY, 0U, 0U, 0U)
    b.emit(OP_MOV, r, 0U, 0U)
    b.load(r + 1U, val_undefined)
    b.patch(outer)
    b.load(0U, val_undefined)
    compile_stmt(b, u, n.c)
    b.emit(OP_RESUME, r, 0U, 0U)
  }
}

///|
fn push_target(b : Builder, label : UInt32, iteration : Bool) -> Unit {
  b.loops.push({
    level: b.scopes,
    tries: b.tries,
    label,
    iteration,
    breaks: [],
    continues: [],
  })
}

///|
fn jump_out(b : Builder, label : UInt32, again : Bool) -> Unit {
  let mut actual = label
  for i = 0; i < b.aliases.length(); i = i + 1 {
    if b.aliases[i].0 == label {
      actual = b.aliases[i].1
    }
  }
  let mut i = b.loops.length()
  while i > 0 {
    i = i - 1
    let t = b.loops[i]
    if (again && !t.iteration) || (actual != NIL && t.label != actual) {
      continue
    }
    let count = b.scopes - t.level
    let saved = b.reg()
    b.emit(OP_MOV, saved, 1U, 0U)
    for _k = 0U; _k < count; _k = _k + 1U {
      b.emit(OP_LEAVE, saved, 0U, 0U)
    }
    b.emit(OP_EXIT, saved, NIL, t.tries)
    let at = i2u32(b.code.length() - 2)
    if again {
      t.continues.push(at)
    } else {
      t.breaks.push(at)
    }
    return
  }
  b.error = "Invalid jump"
}

///|
fn patch_jumps(b : Builder, again : Bool) -> Unit {
  let t = b.loops[b.loops.length() - 1]
  let list = if again { t.continues } else { t.breaks }
  for i = 0; i < list.length(); i = i + 1 {
    b.patch(list[i])
  }
  list.clear()
}

///|
fn finish_target(b : Builder) -> Unit {
  patch_jumps(b, false)
  b.loops.truncate(b.loops.length() - 1)
}

///|
fn switch_stmt(b : Builder, u : ScriptUnit, n : @parse.Node) -> Unit {
  let value = b.reg()
  compile_expr(b, u, n.a, value)
  b.load(0U, val_undefined)
  enter_scope(b, u, n.c)
  hoist(b, u, n.c)
  push_target(b, NIL, false)
  let jumps : Array[UInt32] = []
  let tmp = b.reg()
  let arms = u.tree.list(n.b)
  for i = 0; i < arms.length(); i = i + 1 {
    let item = u.tree.nodes[u32i(arms[i])]
    if item.a == NIL {
      jumps.push(NIL)
      continue
    }
    compile_expr(b, u, item.a, tmp)
    b.emit(OP_BIN + 14U, tmp, value, tmp)
    jumps.push(b.jump(OP_JT, tmp))
  }
  let mut other = b.jump(OP_JMP, 0U)
  for i = 0; i < arms.length(); i = i + 1 {
    if jumps[i] == NIL {
      b.patch(other)
      other = NIL
    } else {
      b.patch(jumps[i])
    }
    compile_statements(b, u, u.tree.nodes[u32i(arms[i])].b)
  }
  if other != NIL {
    b.patch(other)
  }
  finish_target(b)
  leave_scope(b, u, n.c)
}

///|
fn iterator_guard(b : Builder, pending : UInt32) -> UInt32 {
  for _i = 0; _i < 4; _i = _i + 1 {
    let _ = b.reg()
  }
  b.tries = b.tries + 1U
  b.jump(OP_FINALLY, pending)
}

///|
fn iterator_cleanup(
  b : Builder,
  pending : UInt32,
  it : UInt32,
  close : UInt32,
) -> Unit {
  b.tries = b.tries - 1U
  b.emit(OP_END_TRY, 0U, 0U, 0U)
  b.emit(OP_MOV, pending, 0U, 0U)
  b.load(pending + 1U, val_undefined)
  b.patch(close)
  b.emit(OP_CLOSE_ITER, it, pending + 1U, 1U)
  b.emit(OP_RESUME, pending, 0U, 0U)
}

///|
fn loop_stmt(b : Builder, u : ScriptUnit, n : @parse.Node, label : UInt32) -> Unit {
  if n.op == @parse.Op::ForOf {
    let lhs = u.tree.nodes[u32i(u.tree.nodes[u32i(n.a)].a)]
    if b.resumable ||
      (n.flags & @parse.F_AWAIT) != 0 ||
      (lhs.op == @parse.Op::VarDecl && lhs.flags >= 3) {
      for_await(b, u, n, label)
      return
    }
  }
  let mut cleanup : ResourceScope = { at: NIL, outer: NIL }
  let scope = if n.op == @parse.Op::For ||
    n.op == @parse.Op::ForIn ||
    n.op == @parse.Op::ForOf {
    n.c
  } else {
    NIL
  }
  let iter = n.op == @parse.Op::ForIn || n.op == @parse.Op::ForOf
  enter_scope(b, u, scope)
  let cond_reg = b.reg()
  let mut cond = n.a
  let mut body = n.b
  let mut step = NIL
  let it = b.reg()
  let source = if n.op == @parse.Op::ForIn { b.reg() } else { cond_reg }
  if n.op == @parse.Op::For {
    let head = u.tree.nodes[u32i(n.a)]
    if head.a != NIL {
      if u.tree.nodes[u32i(head.a)].op == @parse.Op::VarDecl {
        if u.tree.nodes[u32i(head.a)].flags >= 3 {
          cleanup = begin_resources(b)
        }
        compile_stmt(b, u, head.a)
      } else {
        compile_expr(b, u, head.a, cond_reg)
      }
    }
    if scope != NIL && u.tree.scopes[u32i(scope)].heap {
      b.emit(OP_REENV, 1U, 0U, 0U)
    }
    cond = head.b
    step = head.c
  } else if iter {
    let head = u.tree.nodes[u32i(n.a)]
    if n.op == @parse.Op::ForIn &&
      u.tree.nodes[u32i(head.a)].op == @parse.Op::VarDecl &&
      u.tree.nodes[u32i(head.a)].flags == 0 {
      compile_stmt(b, u, head.a)
    }
    compile_expr(b, u, head.b, source)
    b.emit(
      if n.op == @parse.Op::ForIn { OP_FOR_KEYS } else { OP_ITER },
      it,
      source,
      0U,
    )
  } else if n.op == @parse.Op::DoWhile {
    body = n.a
    cond = n.b
  }
  b.load(0U, val_undefined)
  let start = b.here()
  let mut end = NIL
  let mut ends : Array[UInt32] = []
  let mut close = NIL
  let mut pending = b.next
  if iter {
    let mut target = u.tree.nodes[u32i(n.a)].a
    let lhs = u.tree.nodes[u32i(target)]
    if lhs.op == @parse.Op::VarDecl {
      target = u.tree.nodes[u32i(u.tree.list(lhs.a)[0])].a
    }
    let mut direct = NIL
    if n.op == @parse.Op::ForIn {
      let item = u.tree.nodes[u32i(target)]
      if item.op == @parse.Op::Ident {
        direct = if lhs.op == @parse.Op::VarDecl {
          local_read(b, u, item)
        } else {
          mutable_local(b, u, item)
        }
      }
      b.emit(
        OP_ENUM_NEXT,
        if direct == NIL { cond_reg } else { direct },
        NIL,
        it,
      )
      end = i2u32(b.code.length() - 2)
    } else {
      b.emit(OP_NEXT, cond_reg, it, 0U)
      end = b.jump(OP_JEMPTY, cond_reg)
      pending = b.reg()
      close = iterator_guard(b, pending)
    }
    if scope != NIL && u.tree.scopes[u32i(scope)].heap {
      b.emit(OP_REENV, 1U, 0U, 0U)
    }
    if direct == NIL {
      pattern(b, u, target, cond_reg, lhs.op == @parse.Op::VarDecl)
    }
  } else if cond != NIL && n.op != @parse.Op::DoWhile {
    compile_branch(b, u, cond, cond_reg, false, ends)
    if ends.length() == 1 {
      end = ends[0]
      ends = []
    }
  }
  push_target(b, label, true)
  compile_stmt(b, u, body)
  patch_jumps(b, true)
  if close != NIL {
    b.emit(OP_END_TRY, 0U, 0U, 0U)
  }
  if !iter && scope != NIL && u.tree.scopes[u32i(scope)].heap {
    b.emit(OP_REENV, 1U, 0U, 0U)
  }
  let latch = step != NIL && counted_loop(b, u, step, start, end)
  if !latch && step != NIL {
    loop_step(b, u, step, cond_reg)
  }
  if n.op == @parse.Op::DoWhile {
    compile_expr(b, u, cond, cond_reg)
    b.emit(OP_JT, cond_reg, start, 0U)
  } else if !latch {
    b.emit(OP_JMP, 0U, start, 0U)
  }
  finish_target(b)
  if close != NIL {
    iterator_cleanup(b, pending, it, close)
  }
  if end != NIL {
    b.patch(end)
  }
  for j = 0; j < ends.length(); j = j + 1 {
    b.patch(ends[j])
  }
  end_resources(b, cleanup)
  leave_scope(b, u, scope)
}

///|
fn compile_class(
  b : Builder,
  u : ScriptUnit,
  id : UInt32,
  dst : UInt32,
  inferred : UInt32,
) -> Unit {
  let cl = u.tree.classes[u32i(id)]
  enter_scope(b, u, cl.scope)
  let parent = b.reg()
  compile_expr(b, u, cl.heritage, parent)
  b.emit(OP_CLASS_NEW, dst, parent, id)
  if inferred != NIL {
    b.emit(OP_NAME_VALUE, dst, inferred, 0U)
  }
  let key = b.reg()
  for i = cl.first_member; i < cl.first_member + cl.member_count; i = i + 1U {
    let m = u.tree.members[u32i(i)]
    if m.private {
      match b.locals.get(m.binding) {
        Some(r) => b.emit(OP_MOV, key, r, 0U)
        None => {
          let (levels, slot) = address(b, u, m.binding)
          if levels != NIL {
            b.emit(OP_SCOPED, key, levels, slot)
          } else {
            b.emit(OP_READ, key, m.key, 0U)
          }
        }
      }
    } else {
      compile_expr(b, u, m.key, key)
    }
    b.emit(OP_CLASS_MEMBER, dst, key, i)
  }
  if cl.binding != NIL {
    match b.locals.get(cl.binding) {
      Some(r) => b.emit(OP_MOV, r, dst, 0U)
      None => {
        let (levels, slot) = address(b, u, cl.binding)
        if levels != NIL {
          b.emit(OP_SET_SCOPED, dst, levels * 2U + 1U, slot)
        } else {
          b.emit(OP_WRITE, dst, cl.name, 1U)
        }
      }
    }
  }
  b.emit(OP_CLASS_INIT, dst, 0U, 0U)
  leave_scope(b, u, cl.scope)
}

///|
fn Runtime::check_wtf8_str_len(
  self : Runtime,
  b : ArrayView[Byte],
) -> Unit raise Throw {
  let mut units = 0UL
  let mut wide = false
  let mut i = 0
  let n = b.length()
  while i < n {
    let x = b[i].to_int()
    if x < 0x80 {
      units = units + 1UL
      i = i + 1
    } else if (x & 0xE0) == 0xC0 {
      units = units + 1UL
      if x >= 0xC4 {
        wide = true
      }
      i = i + 2
    } else if (x & 0xF0) == 0xE0 {
      units = units + 1UL
      wide = true
      i = i + 3
    } else {
      units = units + 2UL
      wide = true
      i = i + 4
    }
  }
  self.check_string_len(units, wide)
}

///|
fn Runtime::template_object_from_sids(
  self : Runtime,
  unit : UInt32,
  clist : ArrayView[UInt32],
  rlist : ArrayView[UInt32],
) -> Value raise Throw {
  let tree = self.units[u32i(unit)].tree
  let raw = self.new_array([])
  let cooked = self.new_array([])
  self.check_array_len(clist.length().to_uint64())
  for i = 0; i < clist.length(); i = i + 1 {
    self.check_wtf8_str_len(tree.str(rlist[i]))
    let text = self.unit_name(unit, rlist[i])
    let c = clist[i]
    let value = if c == NIL {
      val_undefined
    } else {
      self.check_wtf8_str_len(tree.str(c))
      self.unit_name(unit, c)
    }
    self.array_push_checked(raw, text)
    self.array_push_checked(cooked, value)
  }
  self.define_flags(cooked, sym_raw, raw, 0U)
  self.stop_extending(raw.ix())
  self.lock_elems(raw.ix(), true)
  self.heap[u32i(raw.ix())] = self.heap[u32i(raw.ix())] | HF_FIXED_LENGTH
  self.stop_extending(cooked.ix())
  self.lock_elems(cooked.ix(), true)
  self.heap[u32i(cooked.ix())] = self.heap[u32i(cooked.ix())] | HF_FIXED_LENGTH
  cooked
}

///|
fn Runtime::template_object(
  self : Runtime,
  unit : UInt32,
  node : UInt32,
) -> Value raise Throw {
  let tree = self.units[u32i(unit)].tree
  let n = tree.nodes[u32i(node)]
  self.template_object_from_sids(unit, tree.list(n.a), tree.list(n.b))
}

///|
fn constant_value(u : ScriptUnit, id : UInt32) -> Value {
  let n = u.tree.nodes[u32i(id)]
  match n.op {
    @parse.Op::Num => Value::num(u.tree.nums[u32i(n.a)])
    @parse.Op::Str => u.names[u32i(n.a)]
    @parse.Op::True => val_true
    @parse.Op::False => val_false
    @parse.Op::Null => val_null
    @parse.Op::Unary => {
      let arg = u.tree.nodes[u32i(n.a)]
      let flag = n.flags.to_uint() & 7U
      if arg.op == @parse.Op::Num {
        let v = u.tree.nums[u32i(arg.a)]
        if flag == 5U {
          val_undefined
        } else if flag == 2U {
          Value::bool(v == 0.0)
        } else if flag == 0U {
          Value::num(-v)
        } else {
          val_empty
        }
      } else {
        val_empty
      }
    }
    _ => val_empty
  }
}

///|
fn local_read(b : Builder, u : ScriptUnit, n : @parse.Node) -> UInt32 {
  if (n.op != @parse.Op::Ident && n.op != @parse.Op::This) || n.b == NIL {
    return NIL
  }
  let r = u.tree.refs[u32i(n.b)]
  if r.tdz || r.dynamic {
    return NIL
  }
  match b.locals.get(r.binding) {
    Some(reg) => reg
    None => NIL
  }
}

///|
fn simple_rhs(u : ScriptUnit, id : UInt32) -> Bool {
  let op = u.tree.nodes[u32i(id)].op
  op == @parse.Op::Ident ||
  op == @parse.Op::This ||
  !constant_value(u, id).is_empty()
}

///|
fn left_spine(u : ScriptUnit, id : UInt32, logic : Bool) -> Array[UInt32] {
  let out : Array[UInt32] = []
  let mut at = id
  while true {
    let left = u.tree.nodes[u32i(at)].a
    if left == NIL {
      break
    }
    let op = u.tree.nodes[u32i(left)].op
    let ok = if logic {
      op == @parse.Op::And || op == @parse.Op::Or || op == @parse.Op::Coalesce
    } else {
      op == @parse.Op::Binary
    }
    if !ok {
      break
    }
    out.push(at)
    at = left
  }
  out
}

///|
fn binary_rhs(b : Builder, u : ScriptUnit, id : UInt32) -> UInt32 {
  let n = u.tree.nodes[u32i(id)]
  if n.op == @parse.Op::Num {
    let v = Value::num(u.tree.nums[u32i(n.a)])
    if v.is_int() && v.ix() < 0x3FFF_FF80U {
      return v.ix() + 128U
    }
  }
  let known = constant_value(u, id)
  if !known.is_empty() {
    return RHS_CONST | b.constant(known)
  }
  let loc = local_read(b, u, n)
  if loc != NIL {
    return rhs_reg(loc)
  }
  let r = b.reg()
  compile_expr(b, u, id, r)
  rhs_reg(r)
}

///|
fn binary_left(b : Builder, u : ScriptUnit, n : @parse.Node, dst : UInt32) -> UInt32 {
  if simple_rhs(u, n.b) {
    let r = local_read(b, u, u.tree.nodes[u32i(n.a)])
    if r != NIL {
      return r
    }
  }
  compile_expr(b, u, n.a, dst)
  dst
}

///|
fn compile_branch(
  b : Builder,
  u : ScriptUnit,
  id : UInt32,
  tmp : UInt32,
  when : Bool,
  to : Array[UInt32],
) -> Unit {
  if b.error.length() > 0 {
    return
  }
  if b.depth >= 384U {
    b.error = "Expression nesting limit"
    return
  }
  let n = u.tree.nodes[u32i(id)]
  let op = n.flags.to_uint() & 31U
  b.depth = b.depth + 1U
  match n.op {
    @parse.Op::Paren => {
      compile_branch(b, u, n.a, tmp, when, to)
      b.depth = b.depth - 1U
      return
    }
    @parse.Op::Unary if (op & 7U) == 2U => {
      compile_branch(b, u, n.a, tmp, !when, to)
      b.depth = b.depth - 1U
      return
    }
    @parse.Op::And | @parse.Op::Or if b.depth > 128U &&
      left_spine(u, id, true).length() > 64 => ()
    @parse.Op::And | @parse.Op::Or => {
      if when == (n.op == @parse.Op::Or) {
        compile_branch(b, u, n.a, tmp, when, to)
        compile_branch(b, u, n.b, tmp, when, to)
      } else {
        let past : Array[UInt32] = []
        compile_branch(b, u, n.a, tmp, !when, past)
        compile_branch(b, u, n.b, tmp, when, to)
        for j = 0; j < past.length(); j = j + 1 {
          b.patch(past[j])
        }
      }
      b.depth = b.depth - 1U
      return
    }
    @parse.Op::Binary if op >= 12U && op < (if when { 16U } else { 20U }) => {
      let relation = if when { op ^ 1U } else { op }
      let saved = b.next
      let lhs = binary_left(b, u, n, tmp)
      let rhs = if op <= 15U && u.tree.nodes[u32i(n.b)].op == @parse.Op::Null {
        NIL
      } else {
        binary_rhs(b, u, n.b)
      }
      b.emit_raw(OP_JFCMP | (relation << 24), lhs, NIL, rhs)
      b.next = saved
      to.push(i2u32(b.code.length() - 2))
      b.depth = b.depth - 1U
      return
    }
    _ => ()
  }
  let mut from = local_read(b, u, n)
  if from == NIL {
    compile_expr(b, u, id, tmp)
    from = tmp
  }
  to.push(b.jump(if when { OP_JT } else { OP_JF }, from))
  b.depth = b.depth - 1U
}

///|
fn into_local(b : Builder, u : ScriptUnit, id : UInt32, loc : UInt32) -> Bool {
  if id == NIL {
    return false
  }
  let n = u.tree.nodes[u32i(id)]
  match n.op {
    @parse.Op::Num
    | @parse.Op::Str
    | @parse.Op::True
    | @parse.Op::False
    | @parse.Op::Null
    | @parse.Op::Ident
    | @parse.Op::Function
    | @parse.Op::Arrow
    | @parse.Op::Regex
    | @parse.Op::Call
    | @parse.Op::New => compile_expr(b, u, id, loc)
    @parse.Op::Member | @parse.Op::Index if (n.flags & @parse.F_OPTIONAL) == 0 &&
      u.tree.nodes[u32i(n.a)].op != @parse.Op::Super =>
      compile_expr(b, u, id, loc)
    @parse.Op::Binary => {
      let left = b.reg()
      let lhs = binary_left(b, u, n, left)
      let rhs = binary_rhs(b, u, n.b)
      b.emit_raw(OP_BIN + (n.flags.to_uint() & 31U), loc, lhs, rhs)
    }
    @parse.Op::Object => return record_literal(b, u, n.a, loc)
    _ => return false
  }
  true
}

///|
fn compile_effect(b : Builder, u : ScriptUnit, id : UInt32) -> Unit {
  if b.error.length() > 0 {
    return
  }
  if b.depth >= 384U {
    b.error = "Expression nesting limit"
    return
  }
  b.depth = b.depth + 1U
  let n = u.tree.nodes[u32i(id)]
  let saved = b.next
  match n.op {
    @parse.Op::Paren => compile_effect(b, u, n.a)
    @parse.Op::Seq => {
      let items = u.tree.list(n.a)
      for i = 0; i < items.length(); i = i + 1 {
        compile_effect(b, u, items[i])
      }
    }
    @parse.Op::Unary if (n.flags & 7) == 2 || (n.flags & 7) == 5 =>
      compile_effect(b, u, n.a)
    @parse.Op::And | @parse.Op::Or => {
      let end : Array[UInt32] = []
      let tmp = b.reg()
      compile_branch(b, u, n.a, tmp, n.op == @parse.Op::Or, end)
      compile_effect(b, u, n.b)
      for j = 0; j < end.length(); j = j + 1 {
        b.patch(end[j])
      }
    }
    @parse.Op::Cond => {
      let other : Array[UInt32] = []
      let tmp = b.reg()
      compile_branch(b, u, n.a, tmp, false, other)
      compile_effect(b, u, n.b)
      let end = b.jump(OP_JMP, 0U)
      for j = 0; j < other.length(); j = j + 1 {
        b.patch(other[j])
      }
      compile_effect(b, u, n.c)
      b.patch(end)
    }
    @parse.Op::Assign if u.tree.nodes[u32i(n.a)].op == @parse.Op::Ident => {
      let r = mutable_local(b, u, u.tree.nodes[u32i(n.a)])
      if r != NIL && into_local(b, u, n.b, r) {
        infer_binding_name(b, u, n.a, n.b, r)
      } else {
        compile_expr(b, u, id, 0U)
      }
    }
    _ =>
      if !discarded(b, u, id) {
        compile_expr(b, u, id, 0U)
      }
  }
  b.next = saved
  b.depth = b.depth - 1U
}

///|
fn loop_step(b : Builder, u : ScriptUnit, id : UInt32, tmp : UInt32) -> Unit {
  let n = u.tree.nodes[u32i(id)]
  if n.op == @parse.Op::Update {
    let r = mutable_local(b, u, u.tree.nodes[u32i(n.a)])
    if r != NIL {
      b.emit(
        OP_STEP_LOCAL,
        r,
        0U,
        if (n.flags & @parse.F_DEC) == 0 { 0U } else { 1U },
      )
      return
    }
  }
  if b.script {
    compile_expr(b, u, id, tmp)
  } else {
    compile_effect(b, u, id)
  }
}

///|
fn anonymous(u : ScriptUnit, value : UInt32) -> Bool {
  anonymous_node(u.tree, value)
}

///|
fn anonymous_node(tree : @parse.Program, value : UInt32) -> Bool {
  if value == NIL {
    return false
  }
  let n = tree.nodes[u32i(value)]
  match n.op {
    @parse.Op::Class => tree.classes[u32i(n.a)].name == NIL
    @parse.Op::Function | @parse.Op::Arrow => tree.funcs[u32i(n.a)].name == NIL
    _ => false
  }
}

///|
fn infer_binding_name(
  b : Builder,
  u : ScriptUnit,
  target : UInt32,
  value : UInt32,
  dst : UInt32,
) -> Unit {
  let n = u.tree.nodes[u32i(target)]
  if n.op == @parse.Op::Ident &&
    (n.flags & @parse.F_PARENED) == 0 &&
    anonymous(u, value) {
    b.emit(OP_NAME_VALUE, dst, n.a, 0U)
  }
}

///|
fn yield_expr(b : Builder, u : ScriptUnit, n : @parse.Node, dst : UInt32) -> Unit {
  compile_expr(b, u, n.a, dst)
  let mode = b.reg()
  if n.op == @parse.Op::YieldStar {
    let missing = b.reg()
    let it = b.reg()
    let done = b.reg()
    b.emit(if b.async_gen { OP_ASYNC_ITER } else { OP_ITER }, it, dst, 0U)
    b.load(dst, val_undefined)
    b.load(mode, val_undefined)
    let start = b.here()
    if b.async_gen {
      b.emit(OP_ASYNC_DELEGATE, dst, it, mode)
      await_value(b, dst)
      let normal = b.jump(OP_JNULL, missing)
      let close = b.jump(OP_JF, missing)
      b.emit(OP_RET, dst, 0U, 0U)
      b.patch(close)
      b.emit(OP_NO_THROW, 0U, 0U, 0U)
      b.patch(normal)
    } else {
      b.emit(OP_DELEGATE, dst, it, mode)
    }
    b.emit(OP_UNWRAP_ITER, dst, done, if b.async_gen { 1U } else { 0U })
    let end = b.jump(OP_JT, done)
    b.emit(OP_PAUSE_DELEGATE, dst, mode, b.next)
    b.emit(OP_JMP, 0U, start, 0U)
    b.patch(end)
  } else {
    if b.async_gen {
      await_value(b, dst)
    }
    b.emit(OP_PAUSE, dst, mode, b.next)
    let ok = b.jump(OP_JNULL, mode)
    let ret = b.jump(OP_JT, mode)
    b.emit(OP_RAISE, dst, 0U, 0U)
    b.patch(ret)
    b.emit(OP_RET, dst, 0U, 0U)
    b.patch(ok)
    return
  }
  let ok = b.jump(OP_JF, mode)
  b.emit(OP_RET, dst, 0U, 0U)
  b.patch(ok)
}

///|
fn await_value(b : Builder, dst : UInt32) -> Unit {
  let mode = b.reg()
  b.emit(OP_AWAIT_VALUE, dst, mode, b.next)
  let ok = b.jump(OP_JNULL, mode)
  b.emit(OP_RAISE, dst, 0U, 0U)
  b.patch(ok)
  b.next = mode
}

///|
fn direct_place(b : Builder, u : ScriptUnit, id : UInt32) -> Place {
  let n = u.tree.nodes[u32i(id)]
  if (n.flags & @parse.F_OPTIONAL) == 0 &&
    (n.op == @parse.Op::Member || n.op == @parse.Op::Index) {
    let obj = local_read(b, u, u.tree.nodes[u32i(n.a)])
    if obj != NIL {
      if n.op == @parse.Op::Member {
        let key = b.site({ bits: u.keys[u32i(n.b)].bits })
        return { op: OP_GET, base: obj, key }
      }
      let k = local_read(b, u, u.tree.nodes[u32i(n.b)])
      if k != NIL {
        return { op: OP_INDEX, base: obj, key: k }
      }
    }
  }
  compile_place(b, u, id)
}

///|
fn preserves_locals(u : ScriptUnit, id : UInt32, budget : UInt32) -> Bool {
  if simple_rhs(u, id) {
    return true
  }
  if budget == 0U {
    return false
  }
  let n = u.tree.nodes[u32i(id)]
  if n.op == @parse.Op::Member {
    return preserves_locals(u, n.a, budget - 1U)
  }
  if n.op == @parse.Op::Call || n.op == @parse.Op::New {
    if (n.flags & @parse.F_EVAL) != 0 || !preserves_locals(u, n.a, budget - 1U) {
      return false
    }
    let args = u.tree.list(n.b)
    for i = 0; i < args.length(); i = i + 1 {
      if !preserves_locals(u, args[i], budget - 1U) {
        return false
      }
    }
    return true
  }
  if n.op == @parse.Op::Binary || n.op == @parse.Op::Index {
    return preserves_locals(u, n.a, budget - 1U) &&
      preserves_locals(u, n.b, budget - 1U)
  }
  false
}

///|
fn mutable_local(b : Builder, u : ScriptUnit, arg : @parse.Node) -> UInt32 {
  let r = local_read(b, u, arg)
  if r != NIL {
    let kind = u.tree.bindings[u32i(u.tree.refs[u32i(arg.b)].binding)].kind
    if kind == @parse.BindKind::Let ||
      kind == @parse.BindKind::Var ||
      kind == @parse.BindKind::Param ||
      kind == @parse.BindKind::CatchParam {
      return r
    }
  }
  NIL
}

///|
fn discarded(b : Builder, u : ScriptUnit, id : UInt32) -> Bool {
  let n = u.tree.nodes[u32i(id)]
  if n.op == @parse.Op::AssignOp || n.op == @parse.Op::Update {
    let r = mutable_local(b, u, u.tree.nodes[u32i(n.a)])
    if r == NIL {
      return false
    }
    if n.op == @parse.Op::Update {
      b.emit(
        OP_STEP_LOCAL,
        r,
        0U,
        if (n.flags & @parse.F_DEC) == 0 { 0U } else { 1U },
      )
      return true
    }
    if !preserves_locals(u, n.b, 5U) {
      return false
    }
    let rhs = binary_rhs(b, u, n.b)
    b.emit_raw(OP_BIN + (n.flags.to_uint() & 31U), r, r, rhs)
    return true
  }
  if n.op == @parse.Op::Assign &&
    (
      u.tree.nodes[u32i(n.a)].op == @parse.Op::Member ||
      u.tree.nodes[u32i(n.a)].op == @parse.Op::Index
    ) &&
    preserves_locals(u, n.b, 5U) {
    let p = direct_place(b, u, n.a)
    let mut src = local_read(b, u, u.tree.nodes[u32i(n.b)])
    if src == NIL {
      src = b.reg()
      compile_expr(b, u, n.b, src)
    }
    write_place(b, u, p, src, false)
    return true
  }
  false
}

///|
fn counted_loop(
  b : Builder,
  u : ScriptUnit,
  step : UInt32,
  start : UInt32,
  end : UInt32,
) -> Bool {
  let i = start - b.origin
  if end == NIL ||
    end != i + 2U ||
    b.code[u32i(i)] != (OP_JFCMP | (16U << 24) | 128U) {
    return false
  }
  let n = u.tree.nodes[u32i(step)]
  if n.op != @parse.Op::Update || (n.flags & @parse.F_DEC) != 0 {
    return false
  }
  let r = mutable_local(b, u, u.tree.nodes[u32i(n.a)])
  if r == NIL || r != b.code[u32i(i + 1U)] {
    return false
  }
  let rhs = b.code[u32i(i + 3U)]
  b.emit(OP_LOOP_LT, r, start + 4U, rhs)
  true
}

///|
fn for_await(b : Builder, u : ScriptUnit, n : @parse.Node, label : UInt32) -> Unit {
  enter_scope(b, u, n.c)
  let head = u.tree.nodes[u32i(n.a)]
  let value = b.reg()
  let it = b.reg()
  let done = b.reg()
  let r = b.reg()
  for _i = 0; _i < 4; _i = _i + 1 {
    let _ = b.reg()
  }
  compile_expr(b, u, head.b, value)
  let is_async = (n.flags & @parse.F_AWAIT) != 0
  b.emit(if is_async { OP_ASYNC_ITER } else { OP_ITER }, it, value, 0U)
  b.load(0U, val_undefined)
  let start = b.here()
  let end = if is_async {
    b.emit(OP_ASYNC_NEXT, value, it, 0U)
    await_value(b, value)
    b.emit(OP_UNWRAP_ITER, value, done, 2U)
    b.jump(OP_JT, done)
  } else {
    b.emit(OP_NEXT, value, it, 0U)
    b.jump(OP_JEMPTY, value)
  }
  let close = b.jump(OP_FINALLY, r)
  b.tries = b.tries + 1U
  if n.c != NIL && u.tree.scopes[u32i(n.c)].heap {
    b.emit(OP_REENV, 1U, 0U, 0U)
  }
  let mut target = head.a
  let lhs = u.tree.nodes[u32i(target)]
  if lhs.op == @parse.Op::VarDecl {
    target = u.tree.nodes[u32i(u.tree.list(lhs.a)[0])].a
  }
  push_target(b, label, true)
  let mut cleanup : ResourceScope = { at: NIL, outer: NIL }
  if lhs.op == @parse.Op::VarDecl && lhs.flags >= 3 {
    cleanup = begin_resources(b)
    b.emit(OP_ACQUIRE, b.resource, value, lhs.flags.to_uint())
  }
  pattern(b, u, target, value, lhs.op == @parse.Op::VarDecl)
  compile_stmt(b, u, n.b)
  end_resources(b, cleanup)
  patch_jumps(b, true)
  b.emit(OP_END_TRY, 0U, 0U, 0U)
  b.emit(OP_JMP, 0U, start, 0U)
  finish_target(b)
  b.tries = b.tries - 1U
  b.emit(OP_END_TRY, 0U, 0U, 0U)
  b.emit(OP_MOV, r, 0U, 0U)
  b.load(r + 1U, val_undefined)
  b.patch(close)
  let failed = b.jump(OP_TRY, value)
  if is_async {
    b.emit(OP_ASYNC_CLOSE, value, it, 0U)
    let absent = b.jump(OP_JEMPTY, value)
    await_value(b, value)
    b.emit(OP_CHECK_RESULT, value, 0U, 0U)
    b.patch(absent)
  } else {
    b.emit(OP_CLOSE_ITER, it, 0U, 0U)
  }
  b.emit(OP_END_TRY, 0U, 0U, 0U)
  let resume_jmp = b.jump(OP_JMP, 0U)
  b.patch(failed)
  b.load(done, val_false)
  b.emit(OP_BIN + 14U, done, done, r + 1U)
  let preserve = b.jump(OP_JT, done)
  b.emit(OP_RAISE, value, 0U, 0U)
  b.patch(preserve)
  b.patch(resume_jmp)
  b.emit(OP_RESUME, r, 0U, 0U)
  b.patch(end)
  leave_scope(b, u, n.c)
}

///|
fn begin_resources(b : Builder) -> ResourceScope {
  let outer = b.resource
  let head = b.reg()
  b.resource = head
  b.load(head, val_undefined)
  let flag = b.reg()
  b.load(flag, val_false)
  let r = b.reg()
  for _i = 0; _i < 4; _i = _i + 1 {
    let _ = b.reg()
  }
  b.tries = b.tries + 1U
  { at: b.jump(OP_FINALLY, r), outer }
}

///|
fn end_resources(b : Builder, cleanup : ResourceScope) -> Unit {
  if cleanup.at == NIL {
    return
  }
  let head = b.resource
  let r = head + 2U
  b.tries = b.tries - 1U
  b.emit(OP_END_TRY, 0U, 0U, 0U)
  b.emit(OP_MOV, r, 0U, 0U)
  b.load(r + 1U, val_undefined)
  b.patch(cleanup.at)
  let value = b.reg()
  let start = b.here()
  let failed = b.jump(OP_TRY, value)
  b.emit(OP_DISPOSE_NEXT, value, head, 0U)
  let done = b.jump(OP_JEMPTY, value)
  await_value(b, value)
  b.emit(OP_END_TRY, 0U, 0U, 0U)
  b.emit(OP_JMP, 0U, start, 0U)
  b.patch(failed)
  b.emit(OP_SUPPRESS, r, value, 0U)
  b.emit(OP_JMP, 0U, start, 0U)
  b.patch(done)
  b.emit(OP_END_TRY, 0U, 0U, 0U)
  b.emit(OP_RESUME, r, 0U, 0U)
  b.resource = cleanup.outer
  b.next = head
}
