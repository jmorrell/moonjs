// Core JavaScript Runtime struct, intrinsics, native module installation, and property helpers.
// Ported from .upstream/blood-browser/pkg/engine/js/runtime.blood.

///|
priv struct NativeMod {
  f : (Runtime, UInt32, UInt32, UInt32) -> Bool
}

///|
#derive(Eq)
priv enum DefKind {
  Method
  Getter
  Setter
}

///|
priv struct Def {
  name : String
  id : UInt32
  len : UInt32
  kind : DefKind
  safe : Bool
  flags : UInt32
}

///|
fn def_method(
  name : String,
  id : UInt32,
  len? : UInt32 = 0U,
  safe? : Bool = false,
  flags? : UInt32 = 5U,
) -> Def {
  { name, id, len, kind: Method, safe, flags }
}

///|
fn def_getter(name : String, id : UInt32, flags? : UInt32 = 5U) -> Def {
  { name, id, len: 0U, kind: Getter, safe: false, flags }
}

///|
fn def_setter(name : String, id : UInt32, flags? : UInt32 = 5U) -> Def {
  { name, id, len: 1U, kind: Setter, safe: false, flags }
}

///|
priv struct Job {
  kind : Byte
  a : Value
  b : Value
  c : Value
  d : Value
  realm : UInt32
}

///|
priv struct Frame {
  mut window : UInt32
  args : UInt32
  handler : UInt32
  mut pc : UInt32
  base : UInt32
  func : UInt32
  dst : UInt32
  argc : UInt32
  flags : UInt32
  realm : UInt32
  new_target : Value
  caller_realm : UInt32
  first_site : UInt32
}

///|
const FRAME_CONSTRUCT : UInt32 = 2U

///|
const FRAME_RESUMED : UInt32 = 4U

///|
priv struct ExoticMod {
  f : (Runtime, UInt32, UInt32, Key, Value) -> Bool
}

///|
const EXOTIC_GET : UInt32 = 0U

///|
const EXOTIC_DEFINE : UInt32 = 1U

///|
const EXOTIC_DELETE : UInt32 = 2U

///|
const EXOTIC_KEYS : UInt32 = 3U

///|
const EXOTIC_SET : UInt32 = 4U

///|
fn no_exotic(
  _rt : Runtime,
  _op : UInt32,
  _o : UInt32,
  _key : Key,
  _v : Value,
) -> Bool {
  false
}

///|
/// Intrinsic indices within a realm's 512-slot intrinsic table.
const P_GLOBAL : UInt32 = 0U

///|
const P_OBJECT : UInt32 = 1U

///|
const P_FUNCTION : UInt32 = 2U

///|
const P_ARRAY : UInt32 = 3U

///|
const P_ERROR : UInt32 = 4U

///|
const P_TYPE_ERROR : UInt32 = 5U

///|
const P_RANGE_ERROR : UInt32 = 6U

///|
const P_SYNTAX_ERROR : UInt32 = 7U

///|
const P_REFERENCE_ERROR : UInt32 = 8U

///|
const P_EVAL_ERROR : UInt32 = 9U

///|
const P_URI_ERROR : UInt32 = 10U

///|
const P_AGGREGATE_ERROR : UInt32 = 11U

///|
const P_SUPPRESSED_ERROR : UInt32 = 12U

///|
const P_STRING : UInt32 = 13U

///|
const P_NUMBER : UInt32 = 14U

///|
const P_BOOLEAN : UInt32 = 15U

///|
const P_SYMBOL : UInt32 = 16U

///|
const P_BIGINT : UInt32 = 17U

///|
const P_ITERATOR : UInt32 = 18U

///|
const P_ASYNC_ITERATOR : UInt32 = 19U

///|
const P_ARRAY_ITERATOR : UInt32 = 20U

///|
const P_STRING_ITERATOR : UInt32 = 21U

///|
const P_MAP_ITERATOR : UInt32 = 22U

///|
const P_SET_ITERATOR : UInt32 = 23U

///|
const P_REGEXP_STRING_ITERATOR : UInt32 = 24U

///|
const P_GENERATOR : UInt32 = 25U

///|
const P_ASYNC_GENERATOR : UInt32 = 26U

///|
const P_GENERATOR_FUNCTION : UInt32 = 27U

///|
const P_ASYNC_FUNCTION : UInt32 = 28U

///|
const P_ASYNC_GENERATOR_FUNCTION : UInt32 = 29U

///|
const P_PROMISE : UInt32 = 30U

///|
const P_MAP : UInt32 = 31U

///|
const P_SET : UInt32 = 32U

///|
const P_WEAK_MAP : UInt32 = 33U

///|
const P_WEAK_SET : UInt32 = 34U

///|
const P_WEAK_REF : UInt32 = 35U

///|
const P_FINALIZATION_REGISTRY : UInt32 = 36U

///|
const P_DATE : UInt32 = 37U

///|
const P_REGEXP : UInt32 = 38U

///|
const P_ARRAY_BUFFER : UInt32 = 39U

///|
const P_SHARED_ARRAY_BUFFER : UInt32 = 40U

///|
const P_DATA_VIEW : UInt32 = 41U

///|
const P_TYPED_ARRAY : UInt32 = 42U

///|
const P_INT8_ARRAY : UInt32 = 43U

///|
const P_ITERATOR_HELPER : UInt32 = 55U

///|
const P_WRAP_ITERATOR : UInt32 = 56U

///|
const P_ASYNC_FROM_SYNC : UInt32 = 57U

///|
const P_DISPOSABLE_STACK : UInt32 = 58U

///|
const P_ASYNC_DISPOSABLE_STACK : UInt32 = 59U

///|
const F_PROMISE : UInt32 = 64U

///|
const F_THROW_TYPE_ERROR : UInt32 = 65U

///|
const F_ARRAY_VALUES : UInt32 = 66U

///|
const F_EVAL : UInt32 = 67U

///|
const F_ARRAY : UInt32 = 68U

///|
const F_ARRAY_ITERATOR_NEXT : UInt32 = 69U

///|
const F_PROMISE_THEN : UInt32 = 70U

///|
const F_PROMISE_RESOLVE : UInt32 = 71U

///|
const F_STACK_ERROR : UInt32 = 118U

///|
const F_REGEXP : UInt32 = 120U

///|
const REGEXP_STATICS : UInt32 = 121U

///|
const F_RX_EXEC : UInt32 = 122U

///|
const F_OBJECT_VALUE_OF : UInt32 = 123U

///|
const F_STACK_GET : UInt32 = 124U

///|
const F_STACK_SET : UInt32 = 125U

///|
const F_FUNCTION_CALL : UInt32 = 126U

///|
const F_FUNCTION_APPLY : UInt32 = 127U

///|
const INTRINSICS : UInt32 = 512U

///|
const STATE_ARRAY_ITERATOR : UInt32 = 1U

///|
const STATE_STRING_ITERATOR : UInt32 = 2U

///|
const STATE_MAP_ITERATOR : UInt32 = 3U

///|
const STATE_SET_ITERATOR : UInt32 = 4U

///|
const STATE_REGEXP_ITERATOR : UInt32 = 5U

///|
const STATE_ITERATOR_HELPER : UInt32 = 6U

///|
const STATE_WRAP_ITERATOR : UInt32 = 7U

///|
const STATE_ASYNC_FROM_SYNC : UInt32 = 8U

///|
const STATE_FINALIZATION : UInt32 = 9U

///|
const STATE_DISPOSABLE : UInt32 = 10U

///|
const STATE_ASYNC_DISPOSABLE : UInt32 = 11U

///|
const STATE_CAPABILITY : UInt32 = 12U

///|
const STATE_INTL : UInt32 = 100U

///|
const NATIVE_CTOR : UInt32 = 1U

///|
const NATIVE_SAFE : UInt32 = 2U

///|
priv struct RxEntry {
  pattern : Array[UInt16]
  flags : String
  program : @regexp.Regex
  hash : UInt64
  ticket : UInt64
  weight : UInt64
}

///|
priv struct RegExpCache {
  programs : Array[RxEntry]
  places : Map[UInt64, UInt32]
  mut weight : UInt64
  mut ticket : UInt64
  scratch : @regexp.Scratch
  caps : Array[Int64]
}

///|
fn RegExpCache::new() -> RegExpCache {
  {
    programs: [],
    places: Map([]),
    weight: 0UL,
    ticket: 0UL,
    scratch: @regexp.Scratch::new(),
    caps: [],
  }
}

///|
#derive(Eq)
priv struct ExportSlot {
  target : UInt32
  key : Key
}

///|
priv struct ModuleRecord {
  unit : UInt32
  env : Value
  mut deferred : Value
  ns : Value
  meta : Value
  mut promise : Value
  mut async_promise : Value
  json : Bool
  deps : Array[UInt32]
  explicit : Map[UInt64, UInt32]
  stars : Array[UInt32]
  exports : Map[UInt64, ExportSlot]
  names : Array[Key]
  mut linked : Bool
  mut started : Bool
  mut visiting : Bool
  mut ancestor : UInt32
  mut cycle_root : UInt32
  mut pending : UInt32
  mut eval_gen : UInt64
  mut failure : Value
}

///|
priv struct PendingImport {
  promise : Value
  url : String
  json : Bool
  phase : UInt32
  realm : UInt32
}

///|
priv struct ModuleMap {
  entries : Array[ModuleRecord]
  ids : Map[String, UInt32]
  referrers : Map[UInt32, UInt32]
  by_unit : Map[UInt32, UInt32]
  source_objects : Map[String, Value]
  binary : Map[String, Bytes]
  sources : Map[String, String]
  strip_types_overrides : Map[String, Bool]
  parsed : Map[String, @parse.Program]
  mut dispatcher : UInt32
  mut resolver : ((String, String) -> String?)?
  mut import_loader : ((Int, String, Bool) -> Bool)?
  pending_imports : Map[Int, PendingImport]
  mut next_import_token : Int
}

///|
fn ModuleMap::new() -> ModuleMap {
  {
    entries: [],
    ids: Map([]),
    referrers: Map([]),
    by_unit: Map([]),
    source_objects: Map([]),
    binary: Map([]),
    sources: Map([]),
    strip_types_overrides: Map([]),
    parsed: Map([]),
    dispatcher: NIL,
    resolver: None,
    import_loader: None,
    pending_imports: Map([]),
    next_import_token: 1,
  }
}

///|
/// Sandboxed ECMAScript virtual machine runtime.
struct Runtime {
  // Sandbox limits and host capability bridge
  mut limits : SandboxLimits
  web_globals : Bool
  strip_types : Bool
  logs : Array[String]
  mut bypass_array_cap : Bool
  mut baseline_end : UInt32
  host_bridge : &JsHostBridge
  mut host_mod : UInt32
  host_fn_names : Array[String]
  host_pending : Map[Int, Value]
  mut pending_promises : Int
  mut pending_reactions : Int
  mut steps_executed : UInt64
  mut steps_remaining : UInt64
  mut fuel_granted : Int
  mut termination_reason : String

  // Native / interpreter handoff registers
  mut ret : Value
  mut exc : Value
  mut new_target : Value
  mut desc : Desc
  mut keys : Array[Key]

  // Interpreter state
  stack : Array[Value]
  mut top : UInt32
  frames : Array[Frame]
  code : Array[UInt32]
  call_positions : Array[(UInt32, UInt32)]
  sites : Array[Site]
  handlers : Array[Handler]
  consts : Array[Value]
  funcs : Array[Func]
  units : Array[ScriptUnit]
  modules : ModuleMap
  mut epoch : UInt32
  mut absent : UInt32
  mut depth : UInt32
  max_depth : UInt32
  mut nesting : UInt32
  max_stack : UInt32
  mut fuel : Int
  mut terminated : Bool
  mut disposed : Bool
  mods : Array[NativeMod]
  mut core_mods : UInt32
  mut quick : Array[Byte]
  mut mod_next : UInt32
  regexp_cache : RegExpCache

  // Realms
  mut realm : UInt32
  intrinsics : Array[Value]
  realms : Array[Realm]

  // Heap (heap.mbt)
  heap : Array[UInt64]
  mut bump : UInt32
  mut bump_end : UInt32
  mut entry : Entry
  young : Array[UInt64]
  mut handed : UInt64
  mut sifted_from : UInt64
  mut sifted_to : UInt64
  free_lists : Array[UInt32]
  runs : Array[UInt64]
  latin : Array[Byte]
  wide : Array[UInt16]
  buffers : Array[Array[Byte]]
  buffer_caps : Array[UInt64]
  free_buffers : Array[UInt32]
  resizable_view_max_bytes : Map[UInt32, UInt64]
  mut buffer_bytes : UInt64
  mut atoms : Array[UInt32]
  mut atom_count : UInt64
  shapes : Array[Shape]
  tables : Array[PropTable]
  mut transitions : Array[Transition]
  mut transition_count : UInt64
  mut index_protos : Bool

  // GC state
  mut no_gc : UInt32
  mut open : Bool
  mut gc_stress : Bool
  mut gc_due : Bool
  mut full_due : Bool
  mut debt : UInt64
  mut gc_at : UInt64
  gc_min : UInt64
  mut metadata_bytes : UInt64
  mut module_bytes : UInt64
  mut live_bytes : UInt64
  mut heap_limit : UInt64
  mut out_of_memory : Bool
  mut gc_count : UInt64
  marks : Array[UInt32]
  weak : Array[UInt32]
  kept : Set[UInt64]
  live_chars : Array[UInt64]
  live_wide : Array[UInt64]
  roots : Array[Value]
  root_alive : Array[Bool]
  root_gen : Array[UInt32]
  serial : UInt32
  free_roots : Array[UInt32]

  // Jobs, private slots, symbols, misc
  jobs : Array[Job]
  mut running_jobs : Bool
  mut promise_mod : UInt32
  private_slots : Map[UInt32, Value]
  mut class_mod : UInt32
  mut next_job : Int
  unhandled : Array[Value]
  mut async_result : Value
  exotic_mod : ExoticMod
  symbol_registry : Array[Value]
  symbol_buckets : Map[UInt32, Array[Value]]
  symbol_set : Set[UInt64]
  joining : Array[Value]
  mut random : UInt64
  crypto_key : FixedArray[UInt]
  mut crypto_counter : UInt64
  mut date_zone : @date.Zone
  mut now_ms_val : Double
  mut perf_origin_ms : Double
  mut perf_last_now : Double
  mut clock_fn : (() -> Double)?
}

///|
fn Runtime::arg(self : Runtime, a : Args, i : UInt32) -> Value {
  if i < a.argc {
    self.stack[u32i(a.base + i)]
  } else {
    val_undefined
  }
}

///|
fn Runtime::this_val(self : Runtime, a : Args) -> Value {
  self.stack[u32i(a.base - 1U)]
}

///|
fn Runtime::callee(self : Runtime, a : Args) -> Value {
  self.stack[u32i(a.base - 2U)]
}

///|
fn Runtime::threw(self : Runtime, v : Value) -> Bool {
  self.exc = v
  false
}

///|
fn Runtime::push(self : Runtime, v : Value) -> UInt32 {
  let at = self.top
  self.reserve_stack(at + 1U)
  self.stack[u32i(at)] = v
  self.top = at + 1U
  at
}

///|
fn Runtime::reserve_stack(self : Runtime, n : UInt32) -> Unit {
  let need = u32i(n)
  if need > self.stack.length() {
    let doubled = self.stack.length() * 2
    let target = if need + 1024 > doubled { need + 1024 } else { doubled }
    self.stack.resize(target, val_undefined)
  }
}

///|
fn Runtime::proto(self : Runtime, which : UInt32) -> Value {
  self.intrinsics[u32i(self.realm * INTRINSICS + which)]
}

///|
fn Runtime::set_intrinsic(self : Runtime, which : UInt32, v : Value) -> Unit {
  self.intrinsics[u32i(self.realm * INTRINSICS + which)] = v
}

///|
pub fn Runtime::global(self : Runtime) -> Value {
  self.proto(P_GLOBAL)
}

///|
fn Runtime::new_object(self : Runtime) -> Value {
  let shape = self.root_shape(self.proto(P_OBJECT).ix(), CLASS_OBJECT, 0U, 4U)
  Value::object(self.new_cell(shape))
}

///|
fn Runtime::new_object_with(
  self : Runtime,
  proto : Value,
  cls : Byte,
  hidden : UInt32,
) -> Value {
  let p = if proto.is_object() { proto.ix() } else { 0U }
  let inl = if cls == CLASS_OBJECT { 4U } else { 0U }
  let shape = self.root_shape(p, cls, hidden, inl)
  Value::object(self.new_cell(shape))
}

///|
fn Runtime::new_array(self : Runtime, items : ArrayView[Value]) -> Value {
  let n = i2u32(items.length())
  let v = self.new_array_sized_raw(n)
  if items.length() > 0 {
    let mut list = self.elems(v.ix())
    if list == 0U {
      list = self.new_list(n)
      self.heap[u32i(v.ix() + 1U)] = list.to_uint64()
    }
    let dst = u32i(list + 1U)
    for i = 0; i < items.length(); i = i + 1 {
      self.heap[dst + i] = items[i].bits
    }
  }
  v
}

///|
fn Runtime::new_array_sized_raw(self : Runtime, n : UInt32) -> Value {
  let shape = self.root_shape(self.proto(P_ARRAY).ix(), CLASS_ARRAY, 1U, 0U)
  let o = self.new_cell(shape)
  self.set_array_len(o, n)
  if n > 0U && n <= 0x0010_0000U {
    let list = self.new_list(n)
    self.heap[u32i(o + 1U)] = list.to_uint64()
  }
  Value::object(o)
}

///|
///|
/// GC-safe heap pre-admission check for large bulk allocations (arrays,
/// property descriptor maps, enumeration key lists). Never invokes `collect()`
/// synchronously so unrooted native locals remain GC-safe; defers collection
/// via `want_gc()` when collectable debt pushes past `heap_limit`, and rejects
/// immediately before allocating when the requested size cannot fit.
fn Runtime::check_heap_admission(
  self : Runtime,
  need : UInt64,
) -> Unit raise Throw {
  let slack_cap = if self.heap_limit <= 0xCFFF_FFFF_FFFF_FFFFUL {
    self.heap_limit + self.heap_limit / 4UL
  } else {
    self.heap_limit
  }
  if need > self.heap_limit ||
    self.live_bytes + need > self.heap_limit ||
    self.live_bytes + self.debt + need > slack_cap {
    self.terminated = true
    self.termination_reason = "JavaScript heap limit exceeded"
    raise self.range_error("JavaScript heap limit exceeded")
  }
  if self.live_bytes + self.debt + need > self.heap_limit {
    self.want_gc()
  }
}

///|
fn Runtime::new_array_sized(self : Runtime, n : UInt32) -> Value raise Throw {
  self.check_array_len(n.to_uint64())
  if n > 0U && n <= 0x0010_0000U {
    self.check_heap_admission((n.to_uint64() + 1UL) * 8UL)
  }
  self.new_array_sized_raw(n)
}

///|
fn Runtime::array_push(self : Runtime, o : Value, v : Value) -> Unit {
  let n = self.array_len(o.ix())
  if n == NIL {
    self.out_of_memory = true
    return
  }
  self.set_array_len(o.ix(), n + 1U)
  self.push_elem(o.ix(), n, v)
}

///|
fn Runtime::array_push_checked(
  self : Runtime,
  o : Value,
  v : Value,
) -> Unit raise Throw {
  let n = self.array_len(o.ix())
  if n == NIL {
    self.out_of_memory = true
    raise self.range_error("Array length limit exceeded")
  }
  self.check_array_len(n.to_uint64() + 1UL)
  self.set_array_len(o.ix(), n + 1U)
  self.push_elem(o.ix(), n, v)
}

///|
fn Runtime::class_of(self : Runtime, v : Value) -> Byte {
  if v.is_object() {
    self.kind_of(v.ix())
  } else {
    b'\x00'
  }
}

///|
fn Runtime::hidden(self : Runtime, o : Value, i : UInt32) -> Value {
  self.val(o.ix() + 2U + i)
}

///|
fn Runtime::set_hidden(self : Runtime, o : Value, i : UInt32, v : Value) -> Unit {
  self.set_val(o.ix() + 2U + i, v)
}

///|
fn Runtime::new_state_object(
  self : Runtime,
  proto : Value,
  kind : UInt32,
  state : ArrayView[Value],
) -> Value {
  let o = self.new_object_with(
    proto,
    CLASS_STATE,
    i2u32(state.length()) + 1U,
  )
  self.set_hidden(o, 0U, Value::raw(kind.to_uint64()))
  for i = 0; i < state.length(); i = i + 1 {
    self.set_hidden(o, i2u32(i) + 1U, state[i])
  }
  o
}

///|
fn Runtime::is_state(self : Runtime, v : Value, kind : UInt32) -> Bool {
  self.class_of(v) == CLASS_STATE && self.hidden(v, 0U).bits == kind.to_uint64()
}

///|
fn Runtime::get(self : Runtime, v : Value, key : Key) -> Value raise Throw {
  if v.is_object() {
    return self.get_prop(v.ix(), key, v)
  }
  self.get_of_primitive(v, key)
}

///|
fn Runtime::get_of_primitive(
  self : Runtime,
  v : Value,
  key : Key,
) -> Value raise Throw {
  if v.is_string() {
    if key.bits == sym_length.bits {
      return Value::uint(self.str_len(v).to_uint64())
    }
    if key.is_index() && key.ix() < self.str_len(v) {
      let c = self.chars(v)
      return self.str_unit(self.unit(c, key.ix()))
    }
  }
  let p = self.proto_of_primitive(v)
  if p.is_undefined() {
    let what = self.key_text(key)
    let target = if v.is_null() { "null" } else { "undefined" }
    raise self.type_error(
      "Cannot read properties of \{target} (reading '\{what}')",
    )
  }
  self.get_prop(p.ix(), key, v)
}

///|
fn Runtime::proto_of_primitive(self : Runtime, v : Value) -> Value {
  if v.is_string() {
    return self.proto(P_STRING)
  }
  if v.is_number() {
    return self.proto(P_NUMBER)
  }
  if v.is_bool() {
    return self.proto(P_BOOLEAN)
  }
  if v.is_symbol() {
    return self.proto(P_SYMBOL)
  }
  if v.is_bigint() {
    return self.proto(P_BIGINT)
  }
  val_undefined
}

///|
fn Runtime::set(
  self : Runtime,
  v : Value,
  key : Key,
  x : Value,
) -> Unit raise Throw {
  if !self.try_set(v, key, x) {
    let name = self.key_text(key)
    raise self.type_error(
      "Cannot assign to read only property '\{name}' of object",
    )
  }
}

///|
fn Runtime::try_set(
  self : Runtime,
  v : Value,
  key : Key,
  x : Value,
) -> Bool raise Throw {
  if v.is_object() {
    return self.set_prop(v.ix(), key, x, v)
  }
  let p = self.proto_of_primitive(v)
  if p.is_undefined() {
    let what = self.key_text(key)
    let target = if v.is_null() { "null" } else { "undefined" }
    raise self.type_error(
      "Cannot set properties of \{target} (setting '\{what}')",
    )
  }
  if v.is_string() &&
    (key.bits == sym_length.bits || (key.is_index() && key.ix() < self.str_len(v))) {
    return false
  }
  self.set_prop(p.ix(), key, x, v)
}

///|
fn Runtime::get_str(
  self : Runtime,
  v : Value,
  name : String,
) -> Value raise Throw {
  let k = self.key(name)
  self.get(v, k)
}

///|
pub fn Runtime::set_now_ms(self : Runtime, ms : Double) -> Unit {
  self.now_ms_val = ms
}

///|
/// Initialize both the VM's deterministic `Date.now()` clock and `performance.timeOrigin`
/// at realm start (resetting `performance.now()` to `0`).
pub fn Runtime::init_now_ms(self : Runtime, ms : Double) -> Unit {
  self.now_ms_val = ms
  self.perf_origin_ms = ms
  self.perf_last_now = 0.0
}

///|
pub fn Runtime::now_ms(self : Runtime) -> Double {
  self.now_ms_val
}

///|
/// Deterministic monotonic milliseconds elapsed since `performance.timeOrigin`.
fn Runtime::perf_now(self : Runtime) -> Double {
  let raw = self.date_now() - self.perf_origin_ms
  if raw.is_finite() && raw > self.perf_last_now {
    self.perf_last_now = raw
  }
  self.perf_last_now
}

///|
/// Install an optional clock callback for `Date.now()`. When `None` (default),
/// `Date.now()` returns the deterministic `now_ms_val` with zero ambient authority.
pub fn Runtime::set_clock(self : Runtime, clock : (() -> Double)?) -> Unit {
  self.clock_fn = clock
}

///|
fn splitmix64_next(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E37_79B9_7F4A_7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9UL
  z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EBUL
  z ^ (z >> 31)
}

///|
fn derive_crypto_key_from_seed(seed : UInt64) -> FixedArray[UInt] {
  let st : Ref[UInt64] = { val: seed ^ 0xD1B5_4A32_D192_ED03UL }
  let key : FixedArray[UInt] = FixedArray::make(8, 0U)
  for i = 0; i < 4; i = i + 1 {
    let w = splitmix64_next(st)
    key[i * 2] = (w & 0xFFFF_FFFFUL).to_uint()
    key[i * 2 + 1] = ((w >> 32) & 0xFFFF_FFFFUL).to_uint()
  }
  key
}

///|
fn rotl32(x : UInt, n : Int) -> UInt {
  (x << n) | (x >> (32 - n))
}

///|
fn chacha_qr(s : FixedArray[UInt], a : Int, b : Int, c : Int, d : Int) -> Unit {
  s[a] = s[a] + s[b]
  s[d] = rotl32(s[d] ^ s[a], 16)
  s[c] = s[c] + s[d]
  s[b] = rotl32(s[b] ^ s[c], 12)
  s[a] = s[a] + s[b]
  s[d] = rotl32(s[d] ^ s[a], 8)
  s[c] = s[c] + s[d]
  s[b] = rotl32(s[b] ^ s[c], 7)
}

///|
/// Set the deterministic PRNG seed for `Math.random()` and deterministically
/// derive an independent 256-bit ChaCha20 key for `crypto.*`.
pub fn Runtime::set_random_seed(self : Runtime, seed : UInt64) -> Unit {
  let eff = if seed == 0UL { 0x9E37_79B9_7F4A_7C15UL } else { seed }
  self.random = eff
  let derived = derive_crypto_key_from_seed(eff)
  for i = 0; i < 8; i = i + 1 {
    self.crypto_key[i] = derived[i]
  }
  self.crypto_counter = 0UL
}

///|
/// Seed the independent 256-bit ChaCha20 CSPRNG backing `crypto.getRandomValues`
/// and `crypto.randomUUID` directly from 32 bytes of host cryptographic entropy.
pub fn Runtime::set_crypto_key(self : Runtime, key : Bytes) -> Bool {
  if key.length() != 32 {
    return false
  }
  for i = 0; i < 8; i = i + 1 {
    let base = i * 4
    self.crypto_key[i] = key[base].to_uint() |
      (key[base + 1].to_uint() << 8) |
      (key[base + 2].to_uint() << 16) |
      (key[base + 3].to_uint() << 24)
  }
  self.crypto_counter = 0UL
  true
}

///|
/// Generate the next 64-byte ChaCha20 keystream block (RFC 8439, 20 rounds).
fn Runtime::crypto_next_block(self : Runtime) -> FixedArray[Byte] {
  let init : FixedArray[UInt] = FixedArray::make(16, 0U)
  init[0] = 0x6170_7865U
  init[1] = 0x3320_646EU
  init[2] = 0x7962_2D32U
  init[3] = 0x6B20_6574U
  for i = 0; i < 8; i = i + 1 {
    init[4 + i] = self.crypto_key[i]
  }
  init[12] = (self.crypto_counter & 0xFFFF_FFFFUL).to_uint()
  init[13] = ((self.crypto_counter >> 32) & 0xFFFF_FFFFUL).to_uint()
  init[14] = 0U
  init[15] = 0U
  self.crypto_counter = self.crypto_counter + 1UL
  let st : FixedArray[UInt] = FixedArray::make(16, 0U)
  for i = 0; i < 16; i = i + 1 {
    st[i] = init[i]
  }
  for _r = 0; _r < 10; _r = _r + 1 {
    chacha_qr(st, 0, 4, 8, 12)
    chacha_qr(st, 1, 5, 9, 13)
    chacha_qr(st, 2, 6, 10, 14)
    chacha_qr(st, 3, 7, 11, 15)
    chacha_qr(st, 0, 5, 10, 15)
    chacha_qr(st, 1, 6, 11, 12)
    chacha_qr(st, 2, 7, 8, 13)
    chacha_qr(st, 3, 4, 9, 14)
  }
  let out : FixedArray[Byte] = FixedArray::make(64, b'\x00')
  for i = 0; i < 16; i = i + 1 {
    let w = st[i] + init[i]
    out[i * 4] = (w & 0xFFU).to_byte()
    out[i * 4 + 1] = ((w >> 8) & 0xFFU).to_byte()
    out[i * 4 + 2] = ((w >> 16) & 0xFFU).to_byte()
    out[i * 4 + 3] = ((w >> 24) & 0xFFU).to_byte()
  }
  out
}

///|
/// Advance the VM's xorshift64* PRNG (used exclusively by `Math.random()`).
fn Runtime::next_random_u64(self : Runtime) -> UInt64 {
  let mut x = self.random
  if x == 0UL {
    x = 0x9E37_79B9_7F4A_7C15UL
  }
  x = x ^ (x >> 12)
  x = x ^ (x << 25)
  x = x ^ (x >> 27)
  self.random = x
  x * 0x2545_F491_4F6C_DD1DUL
}

///|
/// Return the current xorshift64* PRNG state for snapshot serialization.
pub fn Runtime::random_state(self : Runtime) -> UInt64 {
  self.random
}

///|
pub fn Runtime::set_date_zone(
  self : Runtime,
  name : String,
  tzif : BytesView,
) -> Bool {
  match @date.Zone::parse(name, tzif) {
    Some(z) => {
      self.date_zone = z
      true
    }
    None => false
  }
}

///|
pub fn Runtime::set_gc_stress(self : Runtime, enable : Bool) -> Unit {
  self.gc_stress = enable
}

///|
fn Runtime::has(self : Runtime, o : Value, key : Key) -> Bool raise Throw {
  if !o.is_object() {
    return false
  }
  self.has_prop(o.ix(), key)
}

///|
fn Runtime::delete(self : Runtime, o : Value, key : Key) -> Bool raise Throw {
  if !o.is_object() {
    return false
  }
  self.delete_own(o.ix(), key)
}

///|
fn Runtime::get_method(
  self : Runtime,
  v : Value,
  key : Key,
) -> Value raise Throw {
  let f = self.get(v, key)
  if f.is_nullish() {
    return val_undefined
  }
  if !self.is_callable(f) {
    let t = self.key_text(key)
    raise self.type_error("\{t} is not a function")
  }
  f
}

///|
fn Runtime::invoke(
  self : Runtime,
  v : Value,
  key : Key,
  args : ArrayView[Value],
) -> Value raise Throw {
  let f = self.get(v, key)
  if !self.is_callable(f) {
    let t = self.key_text(key)
    raise self.type_error("\{t} is not a function")
  }
  self.call(f, v, args)
}

///|
fn Runtime::define_prop(self : Runtime, o : Value, key : Key, x : Value) -> Unit {
  self.define_flags(o, key, x, PLAIN)
}

///|
fn Runtime::define_flags(
  self : Runtime,
  o : Value,
  key : Key,
  x : Value,
  flags : UInt32,
) -> Unit {
  let _ = self.ordinary_define(o.ix(), key, Desc::data(x, flags))
  if key.is_index() &&
    self.kind_of(o.ix()) == CLASS_ARRAY &&
    key.ix() >= self.array_len(o.ix()) {
    self.set_array_len(o.ix(), key.ix() + 1U)
  }
}

///|
fn Runtime::create(
  self : Runtime,
  o : Value,
  key : Key,
  x : Value,
) -> Unit raise Throw {
  if !self.define_own(o.ix(), key, Desc::data(x, PLAIN)) {
    let t = self.key_text(key)
    raise self.type_error(
      "Cannot define property \{t}, object is not extensible",
    )
  }
}

///|
fn Runtime::define_global(self : Runtime, name : String, v : Value) -> Unit {
  let k = self.key(name)
  self.define_flags(self.global(), k, v, HIDDEN)
}

///|
fn Runtime::add_mod(self : Runtime, m : NativeMod) -> UInt32 {
  if self.mod_next < self.core_mods {
    let id = self.mod_next
    self.mod_next = self.mod_next + 1U
    return id
  }
  self.mods.push(m)
  i2u32(self.mods.length() - 1)
}

///|
fn Runtime::native_cell(
  self : Runtime,
  m : UInt32,
  id : UInt32,
  len : UInt32,
  flags : UInt32,
  name : Value,
  state : ArrayView[Value],
) -> Value {
  let shape = self.root_shape(
    self.proto(P_FUNCTION).ix(),
    CLASS_NATIVE,
    2U + i2u32(state.length()),
    0U,
  )
  let o = self.new_cell(shape)
  let capped_len = if len < 255U { len } else { 255U }
  let raw = m.to_uint64() |
    (id.to_uint64() << 12) |
    (capped_len.to_uint64() << 28) |
    (flags.to_uint64() << 36) |
    (self.realm.to_uint64() << 40)
  self.set_val(o + 2U, Value::raw(raw))
  self.set_val(o + 3U, name)
  for i = 0; i < state.length(); i = i + 1 {
    self.set_val(o + 4U + i2u32(i), state[i])
  }
  self.heap[u32i(o)] = self.heap[u32i(o)] | HF_LAZY
  Value::object(o)
}

///|
fn Runtime::new_native(
  self : Runtime,
  m : UInt32,
  id : UInt32,
  name : String,
  len : UInt32,
) -> Value {
  let n = self.str(name)
  self.native_cell(m, id, len, 0U, n, [])
}

///|
fn Runtime::new_native_with(
  self : Runtime,
  m : UInt32,
  id : UInt32,
  name : String,
  len : UInt32,
  state : ArrayView[Value],
) -> Value {
  let n = self.str(name)
  self.native_cell(m, id, len, 0U, n, state)
}

///|
fn Runtime::new_ctor(
  self : Runtime,
  m : UInt32,
  id : UInt32,
  name : String,
  len : UInt32,
  proto : Value,
) -> Value {
  let n = self.str(name)
  let f = self.native_cell(m, id, len, NATIVE_CTOR, n, [])
  if proto.is_object() {
    self.unlazy(f.ix())
    self.define_flags(f, sym_prototype, proto, 0U)
    self.define_flags(proto, sym_constructor, f, HIDDEN)
  }
  f
}

///|
fn well_known_symbol(name : String) -> Key {
  let short = name[2:].to_owned()
  for i = 0; i < sym_symbols.length(); i = i + 1 {
    if sym_symbols[i] == short {
      return { bits: Value::symbol(SYM_FIRST_SYMBOL + i2u32(i) * 2U).bits }
    }
  }
  sym_at_iterator
}

///|
fn Runtime::install(
  self : Runtime,
  o : Value,
  m : UInt32,
  defs : ArrayView[Def],
) -> Unit {
  for i = 0; i < defs.length(); i = i + 1 {
    let d = defs[i]
    let mut key = sym_length
    let mut name = empty_string
    if d.name.has_prefix("@@") {
      key = well_known_symbol(d.name)
      let short = d.name[2:].to_owned()
      name = self.str("[Symbol.\{short}]")
    } else {
      key = self.key(d.name)
      name = self.key_value(key)
    }
    let flags = if d.safe { NATIVE_SAFE } else { 0U }
    if d.kind == Method {
      let f = self.native_cell(m, d.id, d.len, flags, name, [])
      self.define_flags(o, key, f, d.flags)
      continue
    }
    let getter = d.kind == Getter
    let full = self.to_mbt_string(name)
    name = self.str(if getter { "get \{full}" } else { "set \{full}" })
    let f = self.native_cell(
      m,
      d.id,
      if getter { 0U } else { 1U },
      flags,
      name,
      [],
    )
    let e : Desc = if getter {
      {
        value: val_undefined,
        get: f,
        set: val_undefined,
        flags: CONFIGURABLE |
        (d.flags & ENUMERABLE) |
        HAS_GET |
        HAS_ENUMERABLE |
        HAS_CONFIGURABLE,
      }
    } else {
      {
        value: val_undefined,
        get: val_undefined,
        set: f,
        flags: CONFIGURABLE |
        (d.flags & ENUMERABLE) |
        HAS_SET |
        HAS_ENUMERABLE |
        HAS_CONFIGURABLE,
      }
    }
    let _ = self.ordinary_define(o.ix(), key, e)
  }
}

///|
fn Runtime::set_tag(self : Runtime, o : Value, tag : String) -> Unit {
  let t = self.str(tag)
  self.define_flags(o, sym_at_to_string_tag, t, CONFIGURABLE)
}

///|
fn Runtime::unlazy(self : Runtime, o : UInt32) -> Unit {
  let idx = u32i(o)
  if (self.heap[idx] & HF_LAZY) == 0UL {
    return
  }
  self.heap[idx] = self.heap[idx] & HF_LAZY.lnot()
  let f = Value::object(o)
  if self.kind_of(o) == CLASS_STATE {
    self.tp_init_if_temporal(f)
    return
  }
  if self.kind_of(o) == CLASS_NATIVE {
    let raw = self.val(o + 2U).bits
    self.add_prop(
      o,
      sym_length,
      CONFIGURABLE,
      Value::int(((raw >> 28) & 0xFFUL).to_int()),
    )
    self.add_prop(o, sym_name, CONFIGURABLE, self.val(o + 3U))
    return
  }
  self.unlazy_closure(f)
}

///|
fn Runtime::new_error(self : Runtime, which : UInt32, message : String) -> Value {
  let e = self.new_object_with(self.proto(which), CLASS_ERROR, 1U)
  let m = self.str(message)
  self.define_flags(e, sym_message, m, HIDDEN)
  self.capture_stack(e)
  e
}

///|
/// Allocate an Error instance without capturing a formatted stack string
/// (avoids reading guest-mutable `Error.prototype.name` during teardown/cancel).
fn Runtime::new_error_no_stack(
  self : Runtime,
  which : UInt32,
  message : String,
) -> Value {
  let e = self.new_object_with(self.proto(which), CLASS_ERROR, 1U)
  let m = self.str(message)
  self.define_flags(e, sym_message, m, HIDDEN)
  e
}

///|
fn Runtime::type_error(self : Runtime, message : String) -> Throw {
  Throw(self.new_error(P_TYPE_ERROR, message))
}

///|
fn Runtime::range_error(self : Runtime, message : String) -> Throw {
  Throw(self.new_error(P_RANGE_ERROR, message))
}

///|
fn Runtime::syntax_error(self : Runtime, message : String) -> Throw {
  Throw(self.new_error(P_SYNTAX_ERROR, message))
}

///|
fn Runtime::reference_error(self : Runtime, message : String) -> Throw {
  Throw(self.new_error(P_REFERENCE_ERROR, message))
}

///|
fn Runtime::key_text(self : Runtime, key : Key) -> String {
  if key.is_symbol() {
    let d = self.val(key.ix() + 1U)
    if !d.is_string() {
      return "Symbol()"
    }
    let t = self.to_mbt_string(d)
    return if (self.heap[u32i(key.ix())] & HF_PRIVATE) != 0UL {
      t
    } else {
      "Symbol(\{t})"
    }
  }
  let v = self.key_value(key)
  self.to_mbt_string(v)
}

///|
fn Runtime::new_symbol(self : Runtime, description : Value) -> Value {
  let at = self.alloc(2U)
  self.heap[u32i(at)] = head(KIND_SYMBOL, 0U, 2U)
  self.heap[u32i(at + 1U)] = description.bits
  Value::symbol(at)
}

///|
fn Runtime::new_private_name(self : Runtime, description : Value) -> Key {
  let s = self.new_symbol(description)
  self.heap[u32i(s.ix())] = self.heap[u32i(s.ix())] | HF_PRIVATE
  { bits: s.bits }
}

///|
fn Runtime::exotic(
  self : Runtime,
  op : UInt32,
  o : UInt32,
  key : Key,
  v : Value,
) -> Bool raise Throw {
  self.exc = val_empty
  self.ret = val_true
  let f = self.exotic_mod.f
  let done = f(self, op, o, key, v)
  if !self.exc.is_empty() {
    raise Throw(self.exc)
  }
  done
}
