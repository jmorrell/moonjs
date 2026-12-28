// First-class "Code Mode" concurrent async host-call batching & SandboxSession.
// Provides capability-clean frozen host namespaces whose methods return real guest
// Promises, structured `unhandledRejections` tracking, console log capture, and
// deterministic `Date.now()` / `Math.random()` replay across pause & resume.

///|
/// Deterministic clock and PRNG seed configuration preserved across pause/resume.
#derive(Eq, Debug)
pub(all) struct DeterminismConfig {
  now_ms : Double
  seed : UInt64
}

///|
/// An unresolved async host function invocation queued by guest code.
#derive(Eq, Debug)
pub(all) struct PendingHostCall {
  promise_id : Int
  ns : String
  name : String
  args : Array[JsValue]
}

///|
/// Host resolution applied to a queued `PendingHostCall` during `SandboxSession::step`.
#derive(Eq, Debug)
pub(all) struct HostCallResolution {
  promise_id : Int
  ok : Bool
  value : JsValue
  error : String
}

///|
pub fn HostCallResolution::ok(
  promise_id : Int,
  value : JsValue,
) -> HostCallResolution {
  { promise_id, ok: true, value, error: "" }
}

///|
pub fn HostCallResolution::err(
  promise_id : Int,
  error : String,
) -> HostCallResolution {
  { promise_id, ok: false, value: JsValue::Undefined, error }
}

///|
/// Tagged outcome of `SandboxSession::start` or `SandboxSession::step`.
#derive(Eq, Debug)
pub(all) enum SandboxStepResult {
  Completed(JsValue, Array[String], Array[String])
  Suspended(Array[PendingHostCall], Array[String], Array[String])
  Failed(String, Array[String], Array[String])
}

///|
#derive(Eq)
priv enum SessionStatus {
  Ready
  Suspended
  Completed
  Failed
}

///|
const MAX_SESSION_LOGS : Int = 1024

///|
const MAX_LOG_LINE_LEN : Int = 16384

///|
const MAX_UNHANDLED_REJECTIONS : Int = 100

///|
priv struct SessionMethod {
  ns : String
  name : String
}

///|
priv struct SessionState {
  methods : Array[SessionMethod]
  namespaces : Array[(String, Array[(String, Int)])]
  mut next_promise_id : Int
  pending_calls : Array[PendingHostCall]
  unhandled_rejections : Array[String]
  mut status : SessionStatus
  mut terminal_value : JsValue
  mut terminal_text : String
  mut in_turn : Bool
  mut core_base_end : UInt32
  mut session_base_end : UInt32
  mut session_mod : UInt32
}

///|
/// Resumable "Code Mode" sandbox session supporting concurrent async host-call
/// batching (`Promise.all`), `console` log capture, structured `unhandledRejections`,
/// deterministic replay, and binary live VM snapshots (`MJSN` v1).
struct SandboxSession {
  rt : Runtime
  state : SessionState
}

///|
pub type CodeModeSandbox = SandboxSession

///|
fn normalize_namespaces(
  namespaces : Map[String, Array[(String, Int)]],
) -> Array[(String, Array[(String, Int)])] {
  let ns_names : Array[String] = []
  namespaces.each(fn(k, _v) { ns_names.push(k) })
  ns_names.sort()
  let out : Array[(String, Array[(String, Int)])] = Array(
    capacity=ns_names.length(),
  )
  for ns_name in ns_names {
    match namespaces.get(ns_name) {
      Some(raw_methods) => {
        let sorted : Array[(String, Int)] = Array(capacity=raw_methods.length())
        for m in raw_methods {
          sorted.push(m)
        }
        sorted.sort_by(fn(a, b) { a.0.compare(b.0) })
        let dedup : Array[(String, Int)] = []
        for m in sorted {
          let arity = if m.1 < 0 { 0 } else if m.1 > 255 { 255 } else { m.1 }
          if dedup.is_empty() || dedup[dedup.length() - 1].0 != m.0 {
            dedup.push((m.0, arity))
          } else {
            dedup[dedup.length() - 1] = (m.0, arity)
          }
        }
        out.push((ns_name, dedup))
      }
      None => ()
    }
  }
  out
}

///|
fn make_session_dispatch(
  state : SessionState,
) -> (Runtime, UInt32, UInt32, UInt32) -> Bool {
  fn(rt : Runtime, id : UInt32, base : UInt32, argc : UInt32) -> Bool {
    let a : Args = { base, argc }
    let idx = u32i(id)
    if idx < 0 || idx >= state.methods.length() {
      let err = rt.new_error(P_TYPE_ERROR, "Unknown host method")
      return rt.threw(err)
    }
    let m = state.methods[idx]
    let res = try {
      let args : Array[JsValue] = Array(capacity=u32i(argc))
      let budget = rt.new_marshal_budget()
      for i = 0U; i < argc; i = i + 1U {
        args.push(rt.to_js_value_depth(rt.arg(a, i), 0, budget))
      }
      let p = rt.new_promise_checked()
      let pid = state.next_promise_id
      state.next_promise_id = pid + 1
      rt.host_pending.set(pid, p)
      state.pending_calls.push({
        promise_id: pid,
        ns: m.ns,
        name: m.name,
        args,
      })
      p
    } catch {
      Throw(v) => return rt.threw(v)
    }
    rt.ret = res
    true
  }
}

///|
fn freeze_native_fn(rt : Runtime, fn_val : Value) -> Unit {
  let o = fn_val.ix()
  rt.unlazy(o)
  let shape = rt.shape_of(o)
  let pos_len = rt.find_prop(shape, sym_length)
  if pos_len != NIL {
    rt.set_prop_flags(o, pos_len, 0U)
  }
  let pos_name = rt.find_prop(rt.shape_of(o), sym_name)
  if pos_name != NIL {
    rt.set_prop_flags(o, pos_name, 0U)
  }
  rt.stop_extending(o)
}

///|
fn clear_free_pools(rt : Runtime) -> Unit {
  for i = 0; i < rt.free_lists.length(); i = i + 1 {
    rt.free_lists[i] = 0U
  }
  rt.runs.clear()
}

///|
fn install_session_globals(rt : Runtime, state : SessionState) -> Unit {
  // Pin core baseline (< core_base_end) and flush free pools left by
  // Runtime::new() so session globals never overwrite retired core slots.
  state.core_base_end = rt.bump
  rt.baseline_end = rt.bump
  clear_free_pools(rt)
  let m = rt.add_mod({ f: make_session_dispatch(state) })
  state.session_mod = m
  let global = rt.global()

  // Install frozen async host namespace objects in deterministic sorted order
  for ns_entry in state.namespaces {
    let (ns_name, methods) = ns_entry
    if ns_name.is_empty() {
      for meth in methods {
        let (fn_name, arity) = meth
        let fn_id = i2u32(state.methods.length())
        state.methods.push({ ns: "", name: fn_name })
        let fn_val = rt.new_native(m, fn_id, fn_name, i2u32(arity))
        freeze_native_fn(rt, fn_val)
        rt.define_flags(global, rt.key(fn_name), fn_val, ENUMERABLE)
      }
    } else {
      let ns_obj = rt.new_object()
      for meth in methods {
        let (fn_name, arity) = meth
        let fn_id = i2u32(state.methods.length())
        state.methods.push({ ns: ns_name, name: fn_name })
        let fn_val = rt.new_native(m, fn_id, fn_name, i2u32(arity))
        freeze_native_fn(rt, fn_val)
        rt.define_flags(ns_obj, rt.key(fn_name), fn_val, ENUMERABLE)
      }
      rt.stop_extending(ns_obj.ix())
      rt.define_flags(global, rt.key(ns_name), ns_obj, ENUMERABLE)
    }
  }

  // Pin baseline cells (< session_base_end) and flush free pools so no user
  // allocation can ever be placed at an address < session_base_end.
  state.session_base_end = rt.bump
  rt.baseline_end = rt.bump
  clear_free_pools(rt)
  rt.reset_budget()
}

///|
/// Create a new resumable "Code Mode" sandbox session with declared async host
/// namespaces, `SandboxLimits`, optional deterministic clock/PRNG state, optional
/// `JsHostBridge` (for host-delegated `Intl.*` and cancellation), and `web_globals`.
pub fn SandboxSession::new(
  namespaces? : Map[String, Array[(String, Int)]] = Map([]),
  limits? : SandboxLimits = SandboxLimits::default(),
  determinism? : DeterminismConfig? = None,
  bridge? : &JsHostBridge = NoopHostBridge::new(),
  web_globals? : Bool = true,
  crypto_key? : Bytes? = None,
  strip_types? : Bool = false,
) -> SandboxSession {
  let rt = Runtime::new(limits~, bridge~, web_globals~, strip_types~)
  let norm_ns = normalize_namespaces(namespaces)
  let state : SessionState = {
    methods: [],
    namespaces: norm_ns,
    next_promise_id: 1,
    pending_calls: [],
    unhandled_rejections: [],
    status: Ready,
    terminal_value: JsValue::Undefined,
    terminal_text: "",
    in_turn: false,
    core_base_end: 0U,
    session_base_end: 0U,
    session_mod: NIL,
  }
  install_session_globals(rt, state)
  match determinism {
    Some(det) => {
      rt.init_now_ms(det.now_ms)
      rt.set_random_seed(det.seed)
    }
    None => ()
  }
  match crypto_key {
    Some(k) => {
      let _ = rt.set_crypto_key(k)
    }
    None => ()
  }
  { rt, state }
}

///|
fn SandboxSession::copy_logs(self : SandboxSession) -> Array[String] {
  self.rt.logs()
}

///|
fn SessionState::copy_unhandled(self : SessionState) -> Array[String] {
  let out : Array[String] = Array(capacity=self.unhandled_rejections.length())
  for s in self.unhandled_rejections {
    out.push(s)
  }
  out
}

///|
fn SessionState::copy_pending(self : SessionState) -> Array[PendingHostCall] {
  let out : Array[PendingHostCall] = Array(capacity=self.pending_calls.length())
  for c in self.pending_calls {
    out.push(c)
  }
  out
}

///|
fn SandboxSession::flush_unhandled(self : SandboxSession) -> Unit {
  let drained = self.rt.take_unhandled_rejections()
  for msg in drained {
    if self.state.unhandled_rejections.length() < MAX_UNHANDLED_REJECTIONS {
      self.state.unhandled_rejections.push(msg)
    }
  }
}

///|
fn SandboxSession::fail_step(
  self : SandboxSession,
  msg : String,
) -> SandboxStepResult {
  self.state.status = Failed
  self.state.terminal_value = JsValue::Undefined
  self.state.terminal_text = msg
  SandboxStepResult::Failed(
    msg,
    self.copy_logs(),
    self.state.copy_unhandled(),
  )
}

///|
fn SandboxSession::finish_step(
  self : SandboxSession,
  completion : Value,
) -> SandboxStepResult {
  let res : Result[SandboxStepResult, Throw] = try {
    if self.rt.class_of(completion) == CLASS_PROMISE {
      let pstate = self.rt.hidden(completion, 0U).bits
      if pstate == 1UL {
        self.rt.async_result = val_undefined
        let val = self.rt.to_js_value(self.rt.hidden(completion, 1U))
        self.rt.run_jobs()
        if !self.state.pending_calls.is_empty() {
          let _ = self.rt.cancel_all_host_pending("Unawaited host call")
          self.state.pending_calls.clear()
        }
        self.flush_unhandled()
        self.state.status = Completed
        self.state.terminal_value = val
        Ok(
          SandboxStepResult::Completed(
            val,
            self.copy_logs(),
            self.state.copy_unhandled(),
          ),
        )
      } else if pstate == 2UL {
        self.rt.async_result = val_undefined
        self.rt.mark_promise_handled(completion)
        let reason = self.rt.hidden(completion, 1U)
        let err_msg = self.rt.format_uncaught(reason)
        if !self.state.pending_calls.is_empty() {
          let _ = self.rt.cancel_all_host_pending("Execution failed")
          self.state.pending_calls.clear()
        }
        self.flush_unhandled()
        Ok(self.fail_step(err_msg))
      } else {
        self.rt.async_result = completion
        self.flush_unhandled()
        if self.state.pending_calls.is_empty() {
          Ok(
            self.fail_step(
              "Error: Top-level Promise remained pending with no pending host calls",
            ),
          )
        } else {
          self.state.status = Suspended
          Ok(
            SandboxStepResult::Suspended(
              self.state.copy_pending(),
              self.copy_logs(),
              self.state.copy_unhandled(),
            ),
          )
        }
      }
    } else {
      self.rt.async_result = val_undefined
      let val = self.rt.to_js_value(completion)
      self.rt.run_jobs()
      if !self.state.pending_calls.is_empty() {
        let _ = self.rt.cancel_all_host_pending("Unawaited host call")
        self.state.pending_calls.clear()
      }
      self.flush_unhandled()
      self.state.status = Completed
      self.state.terminal_value = val
      Ok(
        SandboxStepResult::Completed(
          val,
          self.copy_logs(),
          self.state.copy_unhandled(),
        ),
      )
    }
  } catch {
    Throw(v) => Err(Throw(v))
  }
  match res {
    Ok(step_res) => step_res
    Err(Throw(v)) => {
      let err_msg = self.rt.format_uncaught(v)
      self.flush_unhandled()
      self.fail_step(err_msg)
    }
  }
}

///|
fn has_unbound_await_ref(tree : @parse.Program) -> Bool {
  for r in tree.refs {
    if r.binding == NIL {
      let bytes = tree.str(r.name)
      if bytes.length() == 5 &&
        bytes[0] == b'a' &&
        bytes[1] == b'w' &&
        bytes[2] == b'a' &&
        bytes[3] == b'i' &&
        bytes[4] == b't' {
        return true
      }
    }
  }
  false
}

///|
fn Runtime::precompile_code_mode(
  self : Runtime,
  tree : @parse.Program,
  name : String,
) -> CompiledScript raise Throw {
  let precompiled = try {
    precompile_program(tree, name)
  } catch {
    JsError(message~, ..) =>
      if message.has_prefix("SyntaxError: ") {
        raise self.syntax_error(message[13:message.length()].to_owned())
      } else {
        raise self.syntax_error(message)
      }
  }
  { precompiled, name }
}

///|
fn Runtime::compile_code_mode_source(
  self : Runtime,
  source : String,
  name : String,
  strip_types : Bool,
) -> CompiledScript raise Throw {
  let bytes = string_to_wtf8_bytes(source)
  let opts = @parse.Options::new(web_compat=true, strip_types~)
  let direct : Result[@parse.Program, Throw] = try {
    Ok(self.parse_source(bytes[:], @parse.Goal::Script, opts, name))
  } catch {
    Throw(v) =>
      if self.terminated {
        raise Throw(v)
      } else {
        Err(Throw(v))
      }
  }
  match direct {
    Ok(tree) =>
      if !has_unbound_await_ref(tree) {
        return self.precompile_code_mode(tree, name)
      }
    Err(_) => ()
  }
  let wrapped = "(async function() {\n\{source}\n})()"
  let wrapped_bytes = string_to_wtf8_bytes(wrapped)
  try {
    let wtree = self.parse_source(
      wrapped_bytes[:],
      @parse.Goal::Script,
      opts,
      name,
    )
    self.precompile_code_mode(wtree, name)
  } catch {
    Throw(wv) =>
      if self.terminated {
        raise Throw(wv)
      } else {
        match direct {
          Err(Throw(orig_v)) =>
            if source.contains("await") || source.contains("return") {
              raise Throw(wv)
            } else {
              raise Throw(orig_v)
            }
          Ok(_) => raise Throw(wv)
        }
      }
  }
}

///|
/// Compile and begin executing `source` inside this session.
/// Supports both classic scripts/expressions and async function bodies with
/// top-level `await` and `return`.
pub fn SandboxSession::start(
  self : SandboxSession,
  source : String,
  name? : String = "<sandbox>",
  strip_types? : Bool = self.rt.strip_types,
) -> SandboxStepResult {
  if self.rt.disposed {
    return SandboxStepResult::Failed(
      "Runtime disposed",
      self.copy_logs(),
      self.state.copy_unhandled(),
    )
  }
  if self.state.in_turn {
    return SandboxStepResult::Failed(
      "Sandbox session is already executing a turn",
      self.copy_logs(),
      self.state.copy_unhandled(),
    )
  }
  if self.state.status != Ready {
    return self.current_result()
  }
  self.state.in_turn = true
  let run_res : Result[SandboxStepResult, Throw] = try {
    self.rt.poll()
    let compiled = self.rt.compile_code_mode_source(source, name, strip_types)
    let v = self.rt.eval_compiled(compiled)
    let out = self.rt.with_root(v, (root) => {
      self.rt.run_jobs()
      self.finish_step(self.rt.rooted(root))
    })
    Ok(out)
  } catch {
    Throw(v) => Err(Throw(v))
  }
  self.state.in_turn = false
  match run_res {
    Ok(step_res) => step_res
    Err(Throw(v)) => {
      let err_msg = self.rt.format_uncaught(v)
      self.flush_unhandled()
      self.fail_step(err_msg)
    }
  }
}

///|
fn remove_pending_call(calls : Array[PendingHostCall], pid : Int) -> Bool {
  for i = 0; i < calls.length(); i = i + 1 {
    if calls[i].promise_id == pid {
      let _ = calls.remove(i)
      return true
    }
  }
  false
}

///|
/// Validate that a batch of resolutions targets live, distinct pending calls
/// without mutating session state.
pub fn SandboxSession::validate_resolutions(
  self : SandboxSession,
  resolutions : ArrayView[HostCallResolution],
) -> Result[Unit, String] {
  if self.rt.disposed {
    return Err("Runtime disposed")
  }
  if self.state.in_turn {
    return Err("Sandbox session is already executing a turn")
  }
  match self.state.status {
    Suspended => ()
    Ready => return Err("Sandbox session has not started")
    Completed | Failed => return Ok(())
  }
  let seen : Set[Int] = Set([])
  for r in resolutions {
    if seen.contains(r.promise_id) || !self.rt.host_pending.contains(r.promise_id) {
      return Err("Unknown or duplicate pending promise_id: \{r.promise_id}")
    }
    seen.insert(r.promise_id)
  }
  Ok(())
}

///|
/// Apply a batch of host-call resolutions (resolving or rejecting their guest
/// Promises), drain microtasks under `SandboxLimits`, and return the next
/// `SandboxStepResult`.
pub fn SandboxSession::step(
  self : SandboxSession,
  resolutions : ArrayView[HostCallResolution],
) -> SandboxStepResult {
  if self.rt.disposed {
    return SandboxStepResult::Failed(
      "Runtime disposed",
      self.copy_logs(),
      self.state.copy_unhandled(),
    )
  }
  if self.state.in_turn {
    return SandboxStepResult::Failed(
      "Sandbox session is already executing a turn",
      self.copy_logs(),
      self.state.copy_unhandled(),
    )
  }
  match self.state.status {
    Completed | Failed => return self.current_result()
    Ready => return self.fail_step("Sandbox session has not started")
    Suspended => ()
  }

  // Validate all resolution IDs without permanently killing the session on caller mistake.
  match self.validate_resolutions(resolutions) {
    Ok(_) => ()
    Err(msg) =>
      return SandboxStepResult::Failed(
        msg,
        self.copy_logs(),
        self.state.copy_unhandled(),
      )
  }

  self.state.in_turn = true
  let step_res : Result[SandboxStepResult, Throw] = try {
    for r in resolutions {
      match self.rt.host_pending.get(r.promise_id) {
        Some(p) => {
          self.rt.host_pending.remove(r.promise_id)
          let _ = remove_pending_call(self.state.pending_calls, r.promise_id)
          self.rt.with_root(p, (proot) => {
            if r.ok {
              let val = try {
                self.rt.from_js_value(r.value)
              } catch {
                Throw(err) => {
                  if self.rt.terminated {
                    raise Throw(err)
                  }
                  self.rt.reject(self.rt.rooted(proot), err)
                  return
                }
              }
              self.rt.resolve(self.rt.rooted(proot), val)
            } else {
              let safe = self.rt.check_host_error_message(r.error)
              let err = self.rt.new_error(P_ERROR, safe)
              self.rt.reject(self.rt.rooted(proot), err)
            }
          })
        }
        None => ()
      }
    }
    self.rt.run_jobs()
    let completion = self.rt.async_result
    Ok(self.finish_step(completion))
  } catch {
    Throw(v) => Err(Throw(v))
  }
  self.state.in_turn = false
  match step_res {
    Ok(out) => out
    Err(Throw(v)) => {
      let err_msg = self.rt.format_uncaught(v)
      self.flush_unhandled()
      self.fail_step(err_msg)
    }
  }
}

///|
/// Return the current snapshot of this session's step result without advancing execution.
pub fn SandboxSession::current_result(self : SandboxSession) -> SandboxStepResult {
  match self.state.status {
    Completed =>
      SandboxStepResult::Completed(
        self.state.terminal_value,
        self.copy_logs(),
        self.state.copy_unhandled(),
      )
    Failed =>
      SandboxStepResult::Failed(
        self.state.terminal_text,
        self.copy_logs(),
        self.state.copy_unhandled(),
      )
    Suspended | Ready =>
      SandboxStepResult::Suspended(
        self.state.copy_pending(),
        self.copy_logs(),
        self.state.copy_unhandled(),
      )
  }
}

///|
pub fn SandboxSession::limits(self : SandboxSession) -> SandboxLimits {
  self.rt.limits()
}

///|
pub fn SandboxSession::pending_calls(
  self : SandboxSession,
) -> Array[PendingHostCall] {
  self.state.copy_pending()
}

///|
pub fn SandboxSession::logs(self : SandboxSession) -> Array[String] {
  self.copy_logs()
}

///|
pub fn SandboxSession::unhandled_rejections(
  self : SandboxSession,
) -> Array[String] {
  self.state.copy_unhandled()
}

///|
pub fn SandboxSession::steps_used(self : SandboxSession) -> UInt64 {
  self.rt.steps_used()
}

///|
pub fn SandboxSession::heap_bytes(self : SandboxSession) -> UInt64 {
  self.rt.heap_bytes()
}

///|
pub fn SandboxSession::is_suspended(self : SandboxSession) -> Bool {
  self.state.status == Suspended
}

///|
pub fn SandboxSession::is_completed(self : SandboxSession) -> Bool {
  self.state.status == Completed
}

///|
pub fn SandboxSession::is_failed(self : SandboxSession) -> Bool {
  self.state.status == Failed
}

///|
pub fn SandboxSession::dispose(self : SandboxSession) -> Unit {
  self.rt.dispose()
  self.state.pending_calls.clear()
}
