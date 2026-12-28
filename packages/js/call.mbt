// Function descriptors, call/construct dispatch, fuel/cancellation/heap polling, and stack traces.
// Ported from .upstream/blood-browser/pkg/engine/js/call.blood.

///|
priv struct Func {
  unit : UInt32
  index : UInt32
  mut start : UInt32
  mut regs : UInt32
  ctor : Bool
  strict : Bool
  kind : @parse.FuncKind
  generator : Bool
  async_fn : Bool
  mut prefix : Byte
  mut leaf : UInt32
  mut first_site : UInt32
  mut names_value : Bool
  mut this_name : UInt32
}

///|
priv struct ScriptUnit {
  shared_params : Map[UInt32, Array[UInt32]]
  realm : UInt32
  tree : @parse.Program
  precompiled : PreCompiledUnit?
  name : String
  referrer : String?
  first : UInt32
  names : Array[Value]
  keys : Array[Key]
  bindings : Array[NameIC]
  mut lines : Array[UInt32]
  loc_cache : Map[UInt32, (UInt32, UInt32)]
  origin : String
}

///|
priv struct Realm {
  lexical : Value
}

///|
fn Runtime::unlazy_closure(self : Runtime, f : Value) -> Unit {
  let n = self.hidden(f, 0U).ix()
  let info = self.funcs[u32i(n)]
  let previous = self.realm
  self.realm = self.units[u32i(info.unit)].realm
  let ast = self.units[u32i(info.unit)].tree.funcs[u32i(info.index)]
  self.define_flags(
    f,
    sym_length,
    Value::uint(ast.arity.to_uint64()),
    CONFIGURABLE,
  )
  self.define_flags(f, sym_name, self.hidden(f, 4U), CONFIGURABLE)
  if ast.is_generator {
    let parent = self.proto(
      if ast.is_async { P_ASYNC_GENERATOR } else { P_GENERATOR },
    )
    let prototype = self.new_object_with(parent, CLASS_OBJECT, 0U)
    self.define_flags(f, sym_prototype, prototype, WRITABLE)
  }
  if info.ctor && ast.kind == @parse.FuncKind::Normal {
    let p = self.new_object()
    self.define_flags(p, sym_constructor, f, HIDDEN)
    self.define_flags(f, sym_prototype, p, WRITABLE)
  }
  self.realm = previous
}

///|
fn Runtime::is_callable(self : Runtime, v : Value) -> Bool {
  let cls = self.class_of(v)
  if cls == CLASS_NATIVE ||
    cls == CLASS_FUNCTION ||
    cls == CLASS_BOUND ||
    cls == CLASS_HOST_ALL {
    return true
  }
  if cls == CLASS_PROXY {
    return (self.hidden(v, 2U).bits & 3UL) != 0UL
  }
  false
}

///|
fn Runtime::is_constructor(self : Runtime, v : Value) -> Bool {
  let mut f = v
  while self.class_of(f) == CLASS_BOUND {
    f = self.hidden(f, 0U)
  }
  let cls = self.class_of(f)
  if cls == CLASS_NATIVE {
    return (self.hidden(f, 0U).bits & (1UL << 36)) != 0UL
  }
  if cls == CLASS_FUNCTION {
    return self.funcs[u32i(self.hidden(f, 0U).ix())].ctor
  }
  if cls == CLASS_PROXY {
    return (self.hidden(f, 2U).bits & 3UL) == 2UL
  }
  false
}

///|
fn Runtime::proto_from_new_target(
  self : Runtime,
  fallback : UInt32,
) -> Value raise Throw {
  if self.new_target.is_object() {
    let target = self.new_target
    let p = self.get(target, sym_prototype)
    if p.is_object() {
      return p
    }
    return self.default_prototype(target, fallback)
  }
  self.proto(fallback)
}

///|
fn Runtime::call(
  self : Runtime,
  f : Value,
  this : Value,
  args : ArrayView[Value],
) -> Value raise Throw {
  let v = self.call_leaf(f, args)
  if !v.is_empty() {
    return v
  }
  self.apply(f, this, args, val_undefined)
}

///|
fn Runtime::call_leaf(
  self : Runtime,
  f : Value,
  args : ArrayView[Value],
) -> Value {
  if self.no_gc != 0U &&
    self.depth != 0U &&
    self.class_of(f) == CLASS_FUNCTION &&
    self.fuel > 0 &&
    !self.terminated &&
    !self.out_of_memory &&
    self.depth < self.max_depth &&
    self.frames.length() < 16384 {
    let n = self.hidden(f, 0U).ix()
    let info = self.funcs[u32i(n)]
    if info.leaf != 0U &&
      self.top.to_uint64() +
      args.length().to_uint64() +
      2UL +
      info.regs.to_uint64() <=
      self.max_stack.to_uint64() {
      let v = leaf_value(info.leaf, args)
      if !v.is_empty() {
        self.fuel = self.fuel - 1
        return v
      }
    }
  }
  val_empty
}

///|
fn Runtime::call_open(
  self : Runtime,
  f : Value,
  this : Value,
  args : ArrayView[Value],
) -> Value raise Throw {
  self.open = true
  self.apply(f, this, args, val_undefined)
}

///|
fn Runtime::call_rooted(
  self : Runtime,
  f : Value,
  this : Value,
  args : ArrayView[Value],
) -> Value raise Throw {
  let v = self.call_leaf(f, args)
  if !v.is_empty() {
    return v
  }
  if self.no_gc != self.entry.level + 1U {
    return self.apply(f, this, args, val_undefined)
  }
  self.no_gc = self.no_gc - 1U
  let res = {
    errdefer {
      self.no_gc = self.no_gc + 1U
    }
    self.call_open(f, this, args)
  }
  self.no_gc = self.no_gc + 1U
  res
}

///|
fn Runtime::construct(
  self : Runtime,
  f : Value,
  args : ArrayView[Value],
) -> Value raise Throw {
  if !self.is_constructor(f) {
    raise self.type_error("Not a constructor")
  }
  self.apply(f, val_undefined, args, f)
}

///|
/// Non-raising step debit for native helpers (`str_eq`, `str_cmp`, `str_hash`,
/// `flatten`, GC cycles, etc.) that cannot raise directly. Sets `fuel = 0` on
/// exhaustion so the very next `poll()` or VM checkpoint terminates cleanly.
fn Runtime::debit_work(self : Runtime, units : UInt64) -> Unit {
  if units == 0UL {
    return
  }
  let _ = self.flush_fuel()
  self.steps_executed = self.steps_executed + units
  if units >= self.steps_remaining {
    self.steps_remaining = 0UL
    self.fuel = 0
    self.fuel_granted = 0
  } else {
    self.steps_remaining = self.steps_remaining - units
    if self.fuel > 0 && self.fuel.to_uint64() > self.steps_remaining {
      self.fuel = self.steps_remaining.to_int()
      self.fuel_granted = self.fuel
    }
  }
}

///|
/// Discard all queued microtask jobs and their kept references.
fn Runtime::clear_jobs(self : Runtime) -> Unit {
  self.next_job = 0
  self.jobs.clear()
  self.kept.clear()
}

///|
/// Parse JavaScript source under VM step, regex-literal, and heap/AST-node budgets.
fn Runtime::parse_source(
  self : Runtime,
  bytes : ArrayView[Byte],
  goal : @parse.Goal,
  options : @parse.Options,
  name : String,
  with_source_error? : Bool = false,
) -> @parse.Program raise Throw {
  let blen = bytes.length().to_uint64()
  self.poll_work(1UL + blen / 8UL)
  if blen > self.heap_limit {
    self.terminated = true
    self.termination_reason = "JavaScript source exceeds heap limit"
    raise self.range_error("JavaScript source exceeds heap limit")
  }
  if self.live_bytes + self.debt + blen > self.heap_limit && self.no_gc == 0U {
    self.collect()
  }
  let used = self.live_bytes + self.debt
  let avail = if used < self.heap_limit {
    self.heap_limit - used
  } else {
    0UL
  }
  if blen > avail && used + blen > self.heap_limit {
    self.terminated = true
    self.termination_reason = "JavaScript heap limit exceeded"
    raise self.range_error("JavaScript heap limit exceeded")
  }
  let avail_after_src = if avail > blen { avail - blen } else { 0UL }
  let max_nodes_u64 = avail_after_src / 48UL
  let max_nodes = if max_nodes_u64 < 64UL {
    64
  } else if max_nodes_u64 > 2_097_152UL {
    2_097_152
  } else {
    max_nodes_u64.to_int()
  }
  let regex_budget = if self.steps_remaining > 0UL {
    self.steps_remaining
  } else {
    1UL
  }
  let opts = {
    ..options,
    web_compat: true,
    max_nodes,
    regex_budget,
    regex_work: 0UL,
  }
  let tree = try {
    @parse.parse(bytes, goal, opts)
  } catch {
    @parse.SyntaxError(message~, pos~) => {
      if opts.regex_work > 0UL {
        self.poll_work(opts.regex_work)
      }
      if message == "Execution step limit exceeded" {
        self.terminated = true
        self.termination_reason = "Execution step limit exceeded"
        raise self.range_error("Execution step limit exceeded")
      }
      if message == "Script exceeds memory limit" {
        self.terminated = true
        self.termination_reason = "JavaScript heap limit exceeded"
        raise self.range_error("JavaScript heap limit exceeded")
      }
      if with_source_error {
        raise self.source_error(message, bytes, name, pos)
      }
      raise self.syntax_error(message)
    }
  }
  if opts.regex_work > 0UL {
    self.poll_work(opts.regex_work)
  }
  tree
}

///|
/// Charge proportional fuel before parsing a BigInt string/literal so quadratic
/// decimal parsing (`BigInt("9".repeat(5e6))`) cannot bypass `max_steps`.
fn Runtime::charge_big_parse(self : Runtime, bytes : ArrayView[Byte]) -> Unit raise Throw {
  let n = bytes.length()
  let mut lo = 0
  let mut hi = n
  while lo < hi && bytes[lo] <= b' ' {
    lo = lo + 1
  }
  while hi > lo && bytes[hi - 1] <= b' ' {
    hi = hi - 1
  }
  if lo < hi && (bytes[lo] == b'+' || bytes[lo] == b'-') {
    lo = lo + 1
  }
  let mut radix = 10UL
  if hi - lo >= 2 && bytes[lo] == b'0' {
    let p = bytes[lo + 1]
    if p == b'x' || p == b'X' {
      radix = 16UL
      lo = lo + 2
    } else if p == b'o' || p == b'O' {
      radix = 8UL
      lo = lo + 2
    } else if p == b'b' || p == b'B' {
      radix = 2UL
      lo = lo + 2
    }
  }
  let digits = (hi - lo).to_uint64()
  if digits <= 32UL {
    return
  }
  let work = if radix == 10UL {
    let chunks = digits / 9UL
    1UL + digits / 16UL + (chunks * chunks) / 6UL
  } else {
    1UL + digits / 16UL
  }
  self.poll_work(work)
}

///|
fn Runtime::parse_big_text(
  self : Runtime,
  bytes : ArrayView[Byte],
) -> @bigint.BigInt? raise Throw {
  self.charge_big_parse(bytes)
  @num.big_from_text(Bytes::from_array(bytes.to_owned()))
}

///|
fn Runtime::parse_big_literal(
  self : Runtime,
  bytes : ArrayView[Byte],
) -> @bigint.BigInt? raise Throw {
  self.charge_big_parse(bytes)
  @num.big_from_literal(Bytes::from_array(bytes.to_owned()))
}

///|
/// Fuel, cancellation, and heap-limit checkpoint.
/// Triggered on loop back-edges, function calls, native loops, and job turns.
/// Triggers uncatchable termination (`self.terminated = true`) when exceeded.
/// NOTE: Never calls `safepoint()` directly so unrooted native locals stay GC-safe.
fn Runtime::poll(self : Runtime) -> Unit raise Throw {
  let fuel_used = self.flush_fuel()
  self.poll_work(if fuel_used == 0UL { 1UL } else { 0UL })
}

///|
/// Charge explicit `work` steps (e.g. from native array/string/marshaling loops)
/// and enforce step budget, cancellation, and heap limits.
fn Runtime::poll_work(self : Runtime, work : UInt64) -> Unit raise Throw {
  let _ = self.flush_fuel()
  if work > 0UL {
    self.steps_executed = self.steps_executed + work
    self.steps_remaining = if work >= self.steps_remaining {
      0UL
    } else {
      self.steps_remaining - work
    }
  }
  if self.fuel > 0 && self.fuel.to_uint64() > self.steps_remaining {
    self.fuel = self.steps_remaining.to_int()
    self.fuel_granted = self.fuel
  }
  if self.terminated {
    let msg = if self.termination_reason.length() > 0 {
      self.termination_reason
    } else {
      "Execution terminated"
    }
    raise self.range_error(msg)
  }
  if self.steps_remaining == 0UL && self.steps_executed >= self.limits.max_steps {
    self.terminated = true
    self.termination_reason = "Execution step limit exceeded"
    raise self.range_error("Execution step limit exceeded")
  }
  if self.host_bridge.check_cancelled() {
    self.terminated = true
    self.termination_reason = "Execution cancelled"
    raise Throw(self.new_error(P_ERROR, "Execution cancelled"))
  }
  if self.out_of_memory {
    self.terminated = true
    self.termination_reason = "JavaScript heap limit exceeded"
    raise self.range_error("JavaScript heap limit exceeded")
  }
  if self.live_bytes + self.debt > self.heap_limit {
    self.want_gc()
    let hard_cap = if self.heap_limit <= 0x7FFF_FFFF_FFFF_FFFFUL {
      self.heap_limit + self.heap_limit
    } else {
      self.heap_limit
    }
    if self.live_bytes + self.debt > hard_cap {
      self.terminated = true
      self.termination_reason = "JavaScript heap limit exceeded"
      raise self.range_error("JavaScript heap limit exceeded")
    }
  }
}

///|
fn Runtime::tick(self : Runtime) -> Unit raise Throw {
  self.fuel = self.fuel - 4
  if self.fuel <= 0 ||
    self.terminated ||
    self.out_of_memory ||
    self.live_bytes + self.debt > self.heap_limit {
    self.poll()
    self.refuel()
  }
}

///|
fn Runtime::apply(
  self : Runtime,
  f : Value,
  this : Value,
  args : ArrayView[Value],
  target : Value,
) -> Value raise Throw {
  let open = self.open
  self.open = false
  if self.class_of(f) == CLASS_FUNCTION {
    self.tick()
  } else {
    self.poll()
    if self.fuel <= 0 {
      self.refuel()
    }
  }
  if self.depth >= self.max_depth ||
    self.top.to_uint64() + args.length().to_uint64() + 2UL >
    self.max_stack.to_uint64() {
    raise self.range_error("Maximum call stack size exceeded")
  }
  if !open {
    self.no_gc = self.no_gc + 1U
  }
  let top = self.top
  let saved = self.new_target
  self.depth = self.depth + 1U
  self.new_target = target
  let result = {
    errdefer {
      self.top = top
      self.new_target = saved
      self.depth = self.depth - 1U
      if !open {
        self.no_gc = self.no_gc - 1U
      }
    }
    let _ = self.push(f)
    let _ = self.push(this)
    for i = 0; i < args.length(); i = i + 1 {
      let _ = self.push(args[i])
    }
    let cls = self.class_of(f)
    if cls == CLASS_HOST_ALL {
      val_null
    } else if cls == CLASS_PROXY {
      self.proxy_call(f, this, args, target)
    } else if cls == CLASS_BOUND {
      let callee = self.hidden(f, 0U)
      let receiver = self.hidden(f, 1U)
      let list = self.hidden(f, 2U)
      let all_args = self.elements(list)
      for i = 0; i < args.length(); i = i + 1 {
        all_args.push(args[i])
      }
      self.open = open
      self.apply(
        callee,
        receiver,
        all_args,
        if target == f { callee } else { target },
      )
    } else if cls == CLASS_FUNCTION {
      self.execute(top, i2u32(args.length()), target)
    } else if cls != CLASS_NATIVE {
      raise self.type_error("\{self.value_text(f)} is not a function")
    } else {
      self.native_window(f, top + 2U, i2u32(args.length()), target, false)
    }
  }
  self.top = top
  self.new_target = saved
  self.depth = self.depth - 1U
  if !open {
    self.no_gc = self.no_gc - 1U
  }
  result
}

///|
fn Runtime::native_window(
  self : Runtime,
  f : Value,
  base : UInt32,
  argc : UInt32,
  target : Value,
  window : Bool,
) -> Value raise Throw {
  let top = self.top
  let saved = self.new_target
  if window {
    if self.terminated || self.out_of_memory {
      self.poll()
    }
    if self.depth >= self.max_depth {
      raise self.range_error("Maximum call stack size exceeded")
    }
    if target.is_object() {
      if !self.is_constructor(f) {
        raise self.type_error("Not a constructor")
      }
      self.stack[u32i(base - 1U)] = val_undefined
    }
    self.depth = self.depth + 1U
    self.new_target = target
  }
  let raw = self.heap[u32i(f.ix() + 2U)]
  let previous = self.realm
  self.realm = (raw >> 40).to_uint()
  let dispatch = self.mods[(raw & 4095UL).to_int()].f
  let protect = (raw & (2UL << 36)) == 0UL
  if protect {
    self.no_gc = self.no_gc + 1U
  }
  let ok = dispatch(self, (raw >> 12).to_uint() & 65535U, base, argc)
  if protect {
    self.no_gc = self.no_gc - 1U
  }
  self.realm = previous
  if window {
    self.top = top
    self.new_target = saved
    self.depth = self.depth - 1U
  }
  if !ok {
    raise Throw(self.exc)
  }
  if window {
    self.fuel = self.fuel - 4
  }
  if !window ||
    self.fuel <= 0 ||
    self.terminated ||
    self.out_of_memory ||
    self.live_bytes + self.debt > self.heap_limit {
    self.poll()
    if window {
      self.refuel()
    }
  }
  let result = self.ret
  self.ret = val_undefined
  result
}

///|
fn Runtime::capture_stack(self : Runtime, e : Value) -> Unit {
  let stack = self.stack_text(e, val_undefined)
  if self.class_of(e) == CLASS_ERROR {
    self.set_hidden(e, 0U, stack)
    let get = self.proto(F_STACK_GET)
    if !get.is_undefined() {
      let _ = self.ordinary_define(
        e.ix(),
        sym_stack,
        Desc::accessor(get, self.proto(F_STACK_SET), CONFIGURABLE),
      )
    }
  } else {
    self.define_flags(e, sym_stack, stack, HIDDEN)
  }
}

///|
fn Runtime::describe(self : Runtime, v : Value) -> String {
  let cap = self.max_diag_len()
  if !self.terminated {
    let s = try {
      Some(self.to_text(v))
    } catch {
      _ => None
    }
    match s {
      Some(t) => return trunc_str(t, cap)
      None => ()
    }
  }
  if self.class_of(v) == CLASS_ERROR {
    let err_name = match (try { self.get_own(v.ix(), sym_name) } catch { _ => None }) {
      Some(d) =>
        if d.value.is_string() {
          self.str_prefix(d.value, 256)
        } else {
          "Error"
        }
      None => "Error"
    }
    let msg = try {
      self.get_own(v.ix(), sym_message)
    } catch {
      _ => None
    }
    match msg {
      Some(d) =>
        if d.value.is_string() {
          let text = self.str_prefix(d.value, cap)
          return trunc_str("\{err_name}: \{text}", cap)
        }
      None => ()
    }
  }
  if self.terminated && self.termination_reason.length() > 0 {
    return trunc_str(self.termination_reason, cap)
  }
  "<unprintable exception>"
}

///|
pub fn Runtime::format_uncaught(self : Runtime, v : Value) -> String {
  let cap = self.max_diag_len()
  if self.terminated {
    let saved = if self.class_of(v) == CLASS_ERROR {
      self.hidden(v, 0U)
    } else {
      val_undefined
    }
    return if saved.is_string() {
      self.str_prefix(saved, cap)
    } else {
      self.describe(v)
    }
  }
  if v.is_object() {
    let s = try {
      self.get(v, sym_stack)
    } catch {
      _ => val_undefined
    }
    if self.terminated {
      return if self.termination_reason.length() > 0 {
        trunc_str(self.termination_reason, cap)
      } else {
        "Execution terminated"
      }
    }
    if s.is_string() {
      return self.str_prefix(s, cap)
    }
  }
  self.describe(v)
}

///|
fn Runtime::default_prototype(
  self : Runtime,
  target : Value,
  fallback : UInt32,
) -> Value raise Throw {
  let realm = self.target_realm(target)
  self.intrinsics[u32i(realm * INTRINSICS + fallback)]
}

///|
fn Runtime::target_realm(self : Runtime, target : Value) -> UInt32 raise Throw {
  let mut v = target
  while self.class_of(v) == CLASS_BOUND || self.class_of(v) == CLASS_PROXY {
    v = self.hidden(v, 0U)
    if v.is_null() {
      raise self.type_error("Revoked new.target")
    }
  }
  let cls = self.class_of(v)
  if cls == CLASS_NATIVE {
    (self.hidden(v, 0U).bits >> 40).to_uint()
  } else if cls == CLASS_FUNCTION {
    self.units[u32i(self.funcs[u32i(self.hidden(v, 0U).ix())].unit)].realm
  } else {
    self.realm
  }
}
