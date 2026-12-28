// Runtime initialization, realms, atoms, and core intrinsics wiring.
// Ported from .upstream/blood-browser/pkg/engine/js/realm.blood.

///|
let error_names : ReadOnlyArray[String] = [
  "Error", "TypeError", "RangeError", "SyntaxError", "ReferenceError",
  "EvalError", "URIError", "AggregateError", "SuppressedError",
]

///|
let next_runtime_serial : Ref[UInt32] = { val: 1U }

///|
/// Create a new sandboxed JS VM runtime with optional `SandboxLimits`, `JsHostBridge`,
/// and `web_globals` (pure-data WinterCG globals: URL, URLSearchParams, TextEncoder,
/// TextDecoder, atob, btoa, structuredClone, AbortController, AbortSignal, queueMicrotask, console).
/// Starts completely capability-clean (no ambient host authority).
pub fn Runtime::new(
  limits? : SandboxLimits = SandboxLimits::default(),
  bridge? : &JsHostBridge = NoopHostBridge::new(),
  web_globals? : Bool = false,
  strip_types? : Bool = false,
) -> Runtime {
  let serial = next_runtime_serial.val
  next_runtime_serial.val = if serial == 0xFFFF_FFFFU { 1U } else { serial + 1U }
  let hl = if limits.heap_limit <= 0 {
    65536UL
  } else {
    limits.heap_limit.to_uint64()
  }
  let rt : Runtime = {
    limits,
    web_globals,
    strip_types,
    logs: [],
    bypass_array_cap: false,
    baseline_end: 0U,
    host_bridge: bridge,
    host_mod: NIL,
    host_fn_names: [],
    host_pending: Map([]),
    pending_promises: 0,
    pending_reactions: 0,
    steps_executed: 0UL,
    steps_remaining: limits.max_steps,
    fuel_granted: 0,
    termination_reason: "",
    ret: val_undefined,
    exc: val_empty,
    new_target: val_undefined,
    desc: Desc::data(val_undefined, 0U),
    keys: [],
    stack: [],
    top: 0U,
    frames: [],
    code: [],
    call_positions: [],
    sites: [],
    handlers: [],
    consts: [],
    funcs: [],
    units: [],
    modules: ModuleMap::new(),
    epoch: 1U,
    absent: 0U,
    depth: 0U,
    max_depth: 200U,
    nesting: 0U,
    max_stack: 1048576U,
    fuel: 0,
    terminated: false,
    disposed: false,
    mods: [],
    core_mods: 0U,
    quick: [],
    mod_next: NIL,
    regexp_cache: RegExpCache::new(),
    realm: 0U,
    intrinsics: Array::make(u32i(INTRINSICS), val_undefined),
    realms: [],
    heap: [KIND_LIST.to_uint64() << 32, 0UL],
    bump: 2U,
    bump_end: 2U,
    entry: Entry::empty(),
    young: [],
    handed: 0UL,
    sifted_from: 0UL,
    sifted_to: 0UL,
    free_lists: Array::make(33, 0U),
    runs: [],
    latin: [],
    wide: [],
    buffers: [],
    buffer_caps: [],
    free_buffers: [],
    resizable_view_max_bytes: Map([]),
    buffer_bytes: 0UL,
    atoms: Array::make(512, 0U),
    atom_count: 0UL,
    shapes: [],
    tables: [],
    transitions: Array::make(128, {
      from: 0U,
      to: 0U,
      key: 0UL,
      flags: 0U,
    }),
    transition_count: 0UL,
    index_protos: false,
    no_gc: 0U,
    open: false,
    gc_stress: false,
    gc_due: false,
    full_due: false,
    debt: 0UL,
    gc_at: 4194304UL,
    gc_min: 4194304UL,
    metadata_bytes: 0UL,
    module_bytes: 0UL,
    live_bytes: 0UL,
    heap_limit: hl,
    out_of_memory: false,
    gc_count: 0UL,
    marks: [],
    weak: [],
    kept: Set([]),
    live_chars: [],
    live_wide: [],
    roots: [],
    root_alive: [],
    root_gen: [],
    serial,
    free_roots: [],
    jobs: [],
    running_jobs: false,
    promise_mod: 0U,
    private_slots: Map([]),
    class_mod: 0U,
    next_job: 0,
    unhandled: [],
    async_result: val_undefined,
    exotic_mod: { f: no_exotic },
    symbol_registry: [],
    symbol_buckets: Map([]),
    symbol_set: Set([]),
    joining: [],
    random: 0x9E37_79B9_7F4A_7C15UL,
    crypto_key: derive_crypto_key_from_seed(0x9E37_79B9_7F4A_7C15UL),
    crypto_counter: 0UL,
    date_zone: @date.Zone::utc(),
    now_ms_val: 1700000000000.0,
    perf_origin_ms: 1700000000000.0,
    perf_last_now: 0.0,
    clock_fn: None,
  }
  rt.shapes.push({
    proto: 0U,
    table: 0U,
    count: 0U,
    class: b'\x00',
    flags: b'\x00',
    words: 0,
    hidden: b'\x00',
    inline_slots: b'\x00',
    marked: false,
  })
  rt.tables.push({ props: [], index: [], live: 0U, marked: false })
  rt.init_atoms()
  rt.init_intrinsics()
  let nothing = rt.new_state_object(val_null, 0U, [val_undefined])
  rt.consts.push(nothing)
  rt.absent = nothing.ix() + 3U
  rt.find_quick()
  rt.core_mods = i2u32(rt.mods.length())
  // Reset GC/budget counters after bootstrap so initial VM overhead is baseline
  rt.reset_budget()
  rt
}

///|
/// Return whether erasable TypeScript syntax stripping is enabled by default on this Runtime.
pub fn Runtime::strip_types(self : Runtime) -> Bool {
  self.strip_types
}

///|
/// Create another realm sharing the same heap, symbols, and job queue.
pub fn Runtime::create_realm(self : Runtime) -> Value raise Throw {
  let index = self.new_realm()
  self.intrinsics[u32i(index * INTRINSICS + P_GLOBAL)]
}

///|
fn Runtime::new_realm(self : Runtime) -> UInt32 raise Throw {
  if self.realms.length() >= 250 || self.mods.length() > 3900 {
    raise self.range_error("Realm limit")
  }
  let old = self.realm
  let new_id = i2u32(self.realms.length())
  self.realm = new_id
  for _i = 0U; _i < INTRINSICS; _i = _i + 1U {
    self.intrinsics.push(val_undefined)
  }
  self.mod_next = 0U
  self.init_intrinsics()
  self.mod_next = NIL
  self.realm = old
  self.poll()
  new_id
}

///|
fn Runtime::init_intrinsics(self : Runtime) -> Unit {
  let obj = self.new_object_with(val_null, CLASS_OBJECT, 0U)
  self.set_intrinsic(P_OBJECT, obj)
  let lexical = self.new_object_with(val_null, CLASS_ENV, 3U)
  self.realms.push({ lexical, })
  let global = self.new_object_with(obj, CLASS_GLOBAL, 0U)
  self.set_intrinsic(P_GLOBAL, global)
  let m = self.add_mod({ f: core_dispatch })
  let fp = self.new_native(m, 0U, "", 0U)
  self.change_proto(fp.ix(), obj.ix())
  self.set_intrinsic(P_FUNCTION, fp)
  let arr = self.new_object_with(obj, CLASS_ARRAY, 1U)
  self.set_array_len(arr.ix(), 0U)
  self.set_intrinsic(P_ARRAY, arr)
  for i = P_ERROR; i <= P_ASYNC_DISPOSABLE_STACK; i = i + 1U {
    let p = if i > P_ERROR && i <= P_SUPPRESSED_ERROR {
      self.proto(P_ERROR)
    } else if i >= P_ARRAY_ITERATOR && i <= P_GENERATOR {
      self.proto(P_ITERATOR)
    } else {
      obj
    }
    let v = self.new_object_with(p, CLASS_OBJECT, 0U)
    self.set_intrinsic(i, v)
  }
  self.define_global("globalThis", global)
  self.define_flags(global, sym_undefined, val_undefined, 0U)
  self.define_flags(global, sym_nan, val_nan, 0U)
  self.define_flags(global, sym_infinity, Value::double(@num.inf), 0U)
  self.install_core(m)
  self.class_mod = self.add_mod({ f: class_dispatch })
  self.install_fundamentals()
  self.install_jsnum()
  self.install_strings()
  self.install_escape()
  self.install_typed()
  self.install_atomics()
  if self.web_globals {
    self.install_clone()
    self.install_web_globals()
  }
  self.install_temporal()
  self.install_shadow()
  self.install_intl()
  self.install_regexp()
  self.install_iterators()
  self.install_generators()
  self.install_array()
  let array_text = try {
    self.get(self.proto(P_ARRAY), sym_to_string)
  } catch {
    _ => val_undefined
  }
  self.define_flags(self.proto(P_TYPED_ARRAY), sym_to_string, array_text, HIDDEN)
  self.install_promise()
  self.install_collections()
  self.install_helpers()
  self.install_proxy()
  self.install_disposable()
  self.install_lib_async()
  self.install_lib_array()
  self.install_lib_fundamentals()
  self.install_uri_functions()
}

///|
fn Runtime::init_atoms(self : Runtime) -> Unit {
  let empty = self.string_cell(0U, 0U, false)
  self.consts.push(empty)
  for i = 0U; i < 256U; i = i + 1U {
    self.latin.push(i.to_byte())
    let c = self.string_cell(i, 1U, false)
    self.consts.push(c)
  }
  for i = 0; i < sym_names.length(); i = i + 1 {
    let k = self.key(sym_names[i])
    self.consts.push({ bits: k.bits })
  }
  for _i = 0; _i < sym_symbols.length(); _i = _i + 1 {
    let v = self.new_symbol(val_undefined)
    self.consts.push(v)
  }
  for i = 0; i < sym_symbols.length(); i = i + 1 {
    let s = self.str("Symbol.\{sym_symbols[i]}")
    self.set_val(SYM_FIRST_SYMBOL + i2u32(i) * 2U + 1U, s)
  }
}

///|
fn core_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let a : Args = { base, argc }
  let v = try {
    if id == 0U {
      val_undefined
    } else {
      rt.error_builtin(id, a)
    }
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
fn Runtime::install_core(self : Runtime, m : UInt32) -> Unit {
  for i = 0; i < error_names.length(); i = i + 1 {
    let iu = i2u32(i)
    let p = self.proto(P_ERROR + iu)
    let name = self.str(error_names[i])
    self.define_flags(p, sym_name, name, HIDDEN)
    self.define_flags(p, sym_message, empty_string, HIDDEN)
    let arity = if i == 7 { 2U } else if i == 8 { 3U } else { 1U }
    let f = self.new_ctor(m, P_ERROR + iu, error_names[i], arity, p)
    if i == 0 {
      self.install_error_extras(m, f)
    } else {
      self.change_proto(f.ix(), self.proto(F_STACK_ERROR).ix())
    }
    self.define_global(error_names[i], f)
  }
}
