// Unified WasmGC foreign_library entrypoint for MoonJS (`@jmorrell/moonjs`).
// Combines BOTH:
//  - Classic `MoonSandbox` (`sandbox_*` exports with symmetric unforgeable wire codec)
//  - Resumable `Sandbox` / Code Mode `Runtime` (`session_*` exports with MJSN v1 snapshots)
//  - Host-delegated `Intl.*` + `check_cancelled` bridge wired into BOTH surfaces!
// Uses `wasm:js-string` builtins so MoonBit String crosses JS<->WasmGC directly as externref.

///|
extern "wasm" fn js_host_call(
  ctx_id : Int,
  name : String,
  args_json : String,
) -> String = "moonjs_host" "call_host"

///|
extern "wasm" fn js_host_check_cancelled(ctx_id : Int) -> Int = "moonjs_host" "check_cancelled"

///|
extern "wasm" fn js_host_intl_call(
  ctx_id : Int,
  op : String,
  locale : String,
  options_json : String,
  value : String,
) -> String = "moonjs_host" "intl_call"

///|
priv struct WasmHostBridge {
  ctx_id : Int
  sandbox_handle : Int
}

///|
impl @js.JsHostBridge for WasmHostBridge with call_host(self, name, args) {
  let args_json = js_values_to_json(args)
  let raw = js_host_call(self.ctx_id, name, args_json)
  if raw.has_prefix("O:") {
    match sandboxes.get(self.sandbox_handle) {
      Some(rt) =>
        match parse_js_value_for_rt(raw[2:].to_owned(), rt) {
          Ok(v) => @js.HostResult::Ok(v)
          Err(msg) => @js.HostResult::Err("Invalid host reply JSON: \{msg}")
        }
      None => @js.HostResult::Err("Sandbox disposed")
    }
  } else if raw.has_prefix("P:") {
    match parse_int_strict(raw[2:].to_owned()) {
      Some(tok) => @js.HostResult::Pending(tok)
      None => @js.HostResult::Err("Invalid pending token from host bridge")
    }
  } else if raw.has_prefix("E:") {
    @js.HostResult::Err(raw[2:].to_owned())
  } else {
    @js.HostResult::Err("Invalid host bridge reply")
  }
}

///|
impl @js.JsHostBridge for WasmHostBridge with check_cancelled(self) {
  js_host_check_cancelled(self.ctx_id) != 0
}

///|
impl @js.JsHostBridge for WasmHostBridge with intl_call(
  self,
  op,
  locale,
  options_json,
  value,
) {
  let raw = js_host_intl_call(self.ctx_id, op, locale, options_json, value)
  if raw.has_prefix("S:") {
    @js.IntlResult::Ok(raw[2:].to_owned())
  } else if raw == "U" {
    @js.IntlResult::Undefined
  } else if raw.has_prefix("E:") {
    @js.IntlResult::Err(raw[2:].to_owned())
  } else {
    @js.IntlResult::Unsupported
  }
}

///|
let sandboxes : Map[Int, @js.Runtime] = Map([])

///|
let sessions : Map[Int, @js.SandboxSession] = Map([])

///|
let next_handle : Ref[Int] = { val: 1 }

///|
fn alloc_handle() -> Int {
  let mut id = next_handle.val
  while sandboxes.contains(id) || sessions.contains(id) {
    id = if id == 0x7FFF_FFFF { 1 } else { id + 1 }
  }
  next_handle.val = if id == 0x7FFF_FFFF { 1 } else { id + 1 }
  id
}

///|
fn clamp_non_neg(v : Int) -> Int {
  if v < 0 { 0 } else { v }
}

///|
fn clamp_depth(v : Int) -> Int {
  if v < 0 { 0 } else if v > 1024 { 1024 } else { v }
}

// ============================================================================
// Classic `MoonSandbox` Exports (`sandbox_*`)
// ============================================================================

///|
fn ok_envelope(rt : @js.Runtime, payload_json : String) -> String {
  "{\"ok\":\{payload_json},\"pending\":\{rt.pending_host_count()},\"steps\":\{rt.steps_used()},\"heap\":\{rt.heap_bytes()}}"
}

///|
fn ok_envelope_with_logs(
  rt : @js.Runtime,
  payload_json : String,
  log_start : Int,
) -> String {
  let sb = StringBuilder(capacity=payload_json.length() + 96)
  sb.write_string("{\"ok\":")
  sb.write_string(payload_json)
  sb.write_string(",\"pending\":\{rt.pending_host_count()},\"steps\":\{rt.steps_used()},\"heap\":\{rt.heap_bytes()},\"logs\":")
  write_json_str_array(rt.logs_since(log_start), sb)
  sb.write_char('}')
  sb.to_string()
}

///|
fn pending_result_envelope(rt : @js.Runtime) -> String {
  "{\"pendingResult\":true,\"pending\":\{rt.pending_host_count()},\"steps\":\{rt.steps_used()},\"heap\":\{rt.heap_bytes()}}"
}

///|
fn err_envelope(
  rt : @js.Runtime,
  message : String,
  terminated : Bool,
) -> String {
  "{\"err\":\{json_quote(message)},\"terminated\":\{terminated},\"pending\":\{rt.pending_host_count()},\"steps\":\{rt.steps_used()},\"heap\":\{rt.heap_bytes()}}"
}

///|
fn invalid_handle_envelope() -> String {
  "{\"err\":\"Invalid sandbox handle\",\"terminated\":true,\"pending\":0,\"steps\":0,\"heap\":0}"
}

///|
fn[T] with_rt_or(handle : Int, default : T, f : (@js.Runtime) -> T) -> T {
  match sandboxes.get(handle) {
    Some(rt) => f(rt)
    None => default
  }
}

///|
fn with_rt(
  handle : Int,
  f : (@js.Runtime) -> String raise @js.JsError,
) -> String {
  with_rt_or(handle, invalid_handle_envelope(), fn(rt) {
    try f(rt) catch {
      @js.JsError(message~, terminated~) =>
        err_envelope(rt, message, terminated)
    }
  })
}

///|
#export_name("sandbox_create")
pub fn sandbox_create(
  ctx_id : Int,
  max_steps_lo : Int,
  max_steps_hi : Int,
  heap_limit : Int,
  max_string_len : Int,
  max_array_len : Int,
  max_pending_promises : Int,
  max_value_depth : Int,
  web_globals : Int,
) -> Int {
  let id = alloc_handle()
  let max_steps = max_steps_lo.reinterpret_as_uint().to_uint64() |
    (max_steps_hi.reinterpret_as_uint().to_uint64() << 32)
  let limits : @js.SandboxLimits = {
    max_steps,
    heap_limit: clamp_non_neg(heap_limit),
    max_string_len: clamp_non_neg(max_string_len),
    max_array_len: clamp_non_neg(max_array_len),
    max_pending_promises: clamp_non_neg(max_pending_promises),
    max_value_depth: clamp_depth(max_value_depth),
  }
  let bridge : WasmHostBridge = { ctx_id, sandbox_handle: id }
  let rt = @js.Runtime::new(limits~, bridge~, web_globals=web_globals != 0)
  sandboxes.set(id, rt)
  id
}

///|
#export_name("sandbox_destroy")
pub fn sandbox_destroy(handle : Int) -> Unit {
  match sandboxes.get(handle) {
    Some(rt) => {
      rt.dispose()
      sandboxes.remove(handle)
    }
    None => ()
  }
}

///|
#export_name("sandbox_live_count")
pub fn sandbox_live_count() -> Int {
  sandboxes.length()
}

///|
#export_name("sandbox_define_host_fn")
pub fn sandbox_define_host_fn(
  handle : Int,
  global_name : String,
  host_name : String,
  arity : Int,
) -> Unit {
  with_rt_or(handle, (), fn(rt) {
    rt.define_host_function(global_name, host_name~, arity~)
  })
}

///|
#export_name("sandbox_set_global_json")
pub fn sandbox_set_global_json(
  handle : Int,
  name : String,
  value_json : String,
) -> String {
  with_rt(handle, (rt) => {
    match parse_js_value_for_rt(value_json, rt) {
      Ok(v) => {
        rt.set_global_js_value(name, v)
        ok_envelope(rt, "true")
      }
      Err(msg) => err_envelope(rt, "Invalid wire JSON: \{msg}", false)
    }
  })
}

///|
#export_name("sandbox_add_module")
pub fn sandbox_add_module(
  handle : Int,
  url : String,
  source : String,
) -> Unit {
  with_rt_or(handle, (), fn(rt) { rt.add_module_source(url, source) })
}

///|
#export_name("sandbox_set_now_ms")
pub fn sandbox_set_now_ms(handle : Int, ms : Double) -> Unit {
  with_rt_or(handle, (), fn(rt) { rt.set_now_ms(ms) })
}

///|
#export_name("sandbox_reset_budget")
pub fn sandbox_reset_budget(handle : Int) -> Unit {
  with_rt_or(handle, (), fn(rt) { rt.reset_budget() })
}

///|
#export_name("sandbox_collect")
pub fn sandbox_collect(handle : Int) -> Unit {
  with_rt_or(handle, (), fn(rt) { rt.collect() })
}

///|
#export_name("sandbox_logs")
pub fn sandbox_logs(handle : Int) -> String {
  with_rt_or(handle, "[]", fn(rt) {
    let sb = StringBuilder()
    write_json_str_array(rt.logs(), sb)
    sb.to_string()
  })
}

///|
#export_name("sandbox_clear_logs")
pub fn sandbox_clear_logs(handle : Int) -> Unit {
  with_rt_or(handle, (), fn(rt) { rt.clear_logs() })
}

///|
#export_name("sandbox_eval")
pub fn sandbox_eval(handle : Int, source : String, name : String) -> String {
  with_rt_or(handle, invalid_handle_envelope(), fn(rt) {
    let log_start = rt.log_count()
    try {
      let v = rt.eval(source, name~)
      if rt.pending_host_count() > 0 {
        let _ = rt.cancel_all_host_pending(
          "Pending host call not supported in sync eval",
        )
      }
      match rt.drain_unhandled_error() {
        Some(msg) => {
          rt.finalize_abrupt_turn("Unhandled promise rejection")
          err_envelope(rt, msg, rt.is_terminated())
        }
        None => ok_envelope_with_logs(rt, js_value_to_json(v), log_start)
      }
    } catch {
      @js.JsError(message~, terminated~) => {
        rt.finalize_abrupt_turn("Sync evaluation failed")
        err_envelope(rt, message, terminated)
      }
    }
  })
}

///|
#export_name("sandbox_resolve_pending")
pub fn sandbox_resolve_pending(
  handle : Int,
  token : Int,
  value_json : String,
) -> String {
  with_rt(handle, (rt) => {
    match parse_js_value_for_rt(value_json, rt) {
      Ok(v) => {
        let ok = rt.resolve_host_pending(token, v)
        rt.drain_jobs()
        ok_envelope(rt, if ok { "true" } else { "false" })
      }
      Err(msg) => {
        let ok = rt.reject_host_pending(token, "Invalid wire JSON: \{msg}")
        rt.drain_jobs()
        ok_envelope(rt, if ok { "true" } else { "false" })
      }
    }
  })
}

///|
#export_name("sandbox_reject_pending")
pub fn sandbox_reject_pending(
  handle : Int,
  token : Int,
  message : String,
) -> String {
  with_rt(handle, (rt) => {
    let ok = rt.reject_host_pending(token, message)
    rt.drain_jobs()
    ok_envelope(rt, if ok { "true" } else { "false" })
  })
}

///|
#export_name("sandbox_cancel_all_pending")
pub fn sandbox_cancel_all_pending(
  handle : Int,
  message : String,
) -> String {
  with_rt(handle, (rt) => {
    let count = rt.pending_host_count()
    rt.finalize_abrupt_turn(message)
    ok_envelope(rt, count.to_string())
  })
}

///|
#export_name("sandbox_eval_async_start")
pub fn sandbox_eval_async_start(
  handle : Int,
  source : String,
  name : String,
) -> String {
  with_rt(handle, (rt) => {
    match rt.eval_async_start(source, name~) {
      Some(v) => ok_envelope(rt, js_value_to_json(v))
      None => pending_result_envelope(rt)
    }
  })
}

///|
#export_name("sandbox_eval_async_finish")
pub fn sandbox_eval_async_finish(handle : Int) -> String {
  with_rt(handle, (rt) => {
    let v = rt.eval_async_finish()
    ok_envelope(rt, js_value_to_json(v))
  })
}

///|
#export_name("sandbox_take_unhandled")
pub fn sandbox_take_unhandled(handle : Int) -> String {
  with_rt_or(handle, "", fn(rt) {
    match rt.drain_unhandled_error() {
      Some(msg) => {
        rt.finalize_abrupt_turn("Unhandled promise rejection")
        err_envelope(rt, msg, rt.is_terminated())
      }
      None => ""
    }
  })
}

// ============================================================================
// Resumable `SandboxSession` / Code Mode Exports (`session_*`)
// ============================================================================

///|
fn session_envelope(
  handle : Int,
  sess : @js.SandboxSession,
  res : @js.SandboxStepResult,
) -> String {
  let sb = StringBuilder(capacity=256)
  sb.write_string("{\"handle\":\{handle},\"status\":")
  match res {
    @js.SandboxStepResult::Completed(val_json, logs, unh) => {
      sb.write_string("\"completed\",\"valueJson\":")
      sb.write_string(json_quote(val_json))
      sb.write_string(",\"pendingCalls\":[],\"logs\":")
      write_json_str_array(logs, sb)
      sb.write_string(",\"unhandledRejections\":")
      write_json_str_array(unh, sb)
    }
    @js.SandboxStepResult::Suspended(calls, logs, unh) => {
      sb.write_string("\"suspended\",\"pendingCalls\":")
      write_pending_calls_json(calls, sb)
      sb.write_string(",\"logs\":")
      write_json_str_array(logs, sb)
      sb.write_string(",\"unhandledRejections\":")
      write_json_str_array(unh, sb)
    }
    @js.SandboxStepResult::Failed(err, logs, unh) => {
      sb.write_string("\"failed\",\"error\":")
      sb.write_string(json_quote(err))
      sb.write_string(",\"pendingCalls\":[],\"logs\":")
      write_json_str_array(logs, sb)
      sb.write_string(",\"unhandledRejections\":")
      write_json_str_array(unh, sb)
    }
  }
  sb.write_string(",\"steps\":\{sess.steps_used()},\"heap\":\{sess.heap_bytes()}}")
  sb.to_string()
}

///|
fn session_err_json(msg : String) -> String {
  "{\"err\":\{json_quote(msg)}}"
}

///|
priv struct ParsedSessionConfig {
  limits : @js.SandboxLimits
  namespaces : Map[String, Array[(String, Int)]]
  has_namespaces : Bool
  determinism : @js.DeterminismConfig?
  name : String
  web_globals : Bool?
}

///|
fn parse_session_config(
  config_json : String,
) -> Result[ParsedSessionConfig, String] {
  let def = @js.SandboxLimits::default()
  let mut max_steps = def.max_steps
  let mut heap_limit = def.heap_limit
  let mut max_string_len = def.max_string_len
  let mut max_array_len = def.max_array_len
  let mut max_pending_promises = def.max_pending_promises
  let mut max_value_depth = def.max_value_depth
  let namespaces : Map[String, Array[(String, Int)]] = Map([])
  let mut has_namespaces = false
  let mut determinism : @js.DeterminismConfig? = None
  let mut name = "<sandbox>"
  let mut web_globals : Bool? = None

  if config_json.is_empty() || config_json == "{}" {
    return Ok({
      limits: def,
      namespaces,
      has_namespaces,
      determinism,
      name,
      web_globals,
    })
  }
  let root = match parse_plain_json(config_json) {
    Ok(@js.JsValue::Object(m)) => m
    Ok(_) => return Err("Config must be a JSON object")
    Err(msg) => return Err(msg)
  }

  match root.get("name") {
    Some(@js.JsValue::String(s)) => name = s
    _ => ()
  }
  match root.get("webGlobals") {
    Some(@js.JsValue::Bool(b)) => web_globals = Some(b)
    _ => ()
  }
  match root.get("maxSteps") {
    Some(@js.JsValue::Number(n)) =>
      if n >= 0.0 && n.is_finite() {
        max_steps = n.to_uint64()
      }
    Some(@js.JsValue::String(s)) =>
      match parse_u64_decimal(s) {
        Some(v) => max_steps = v
        None => return Err("Invalid maxSteps")
      }
    _ => ()
  }
  match root.get("maxMemoryBytes") {
    Some(@js.JsValue::Number(n)) =>
      if n >= 0.0 && n.is_finite() {
        heap_limit = clamp_non_neg(n.to_int())
      }
    _ => ()
  }
  match root.get("heapLimit") {
    Some(@js.JsValue::Number(n)) =>
      if n >= 0.0 && n.is_finite() {
        heap_limit = clamp_non_neg(n.to_int())
      }
    _ => ()
  }
  match root.get("maxStringLen") {
    Some(@js.JsValue::Number(n)) =>
      if n >= 0.0 && n.is_finite() {
        max_string_len = clamp_non_neg(n.to_int())
      }
    _ => ()
  }
  match root.get("maxArrayLen") {
    Some(@js.JsValue::Number(n)) =>
      if n >= 0.0 && n.is_finite() {
        max_array_len = clamp_non_neg(n.to_int())
      }
    _ => ()
  }
  match root.get("maxPendingPromises") {
    Some(@js.JsValue::Number(n)) =>
      if n >= 0.0 && n.is_finite() {
        max_pending_promises = clamp_non_neg(n.to_int())
      }
    _ => ()
  }
  match root.get("maxValueDepth") {
    Some(@js.JsValue::Number(n)) =>
      if n >= 0.0 && n.is_finite() {
        max_value_depth = clamp_depth(n.to_int())
      }
    _ => ()
  }
  match root.get("determinism") {
    Some(@js.JsValue::Object(dm)) => {
      let now_ms = match dm.get("nowMs") {
        Some(@js.JsValue::Number(n)) => n
        _ => 1700000000000.0
      }
      let seed = match dm.get("seed") {
        Some(@js.JsValue::Number(n)) =>
          if n >= 0.0 && n.is_finite() {
            n.to_uint64()
          } else {
            0UL
          }
        Some(@js.JsValue::String(s)) =>
          match parse_u64_decimal(s) {
            Some(v) => v
            None => return Err("Invalid determinism seed")
          }
        _ => 0x9E37_79B9_7F4A_7C15UL
      }
      determinism = Some({ now_ms, seed })
    }
    _ => ()
  }
  match root.get("namespaces") {
    Some(@js.JsValue::Object(ns_obj)) => {
      has_namespaces = true
      ns_obj.each(fn(ns_name, entry) {
        match entry {
          @js.JsValue::Array(items) => {
            let ms : Array[(String, Int)] = []
            for item in items {
              match item {
                @js.JsValue::String(fname) => ms.push((fname, 1))
                @js.JsValue::Array(pair) =>
                  if pair.length() >= 1 {
                    match pair[0] {
                      @js.JsValue::String(fname) => {
                        let arity = if pair.length() >= 2 {
                          match pair[1] {
                            @js.JsValue::Number(a) => a.to_int()
                            _ => 1
                          }
                        } else {
                          1
                        }
                        ms.push((fname, arity))
                      }
                      _ => ()
                    }
                  }
                _ => ()
              }
            }
            namespaces.set(ns_name, ms)
          }
          @js.JsValue::Object(obj) => {
            let ms : Array[(String, Int)] = []
            obj.each(fn(fname, av) {
              let arity = match av {
                @js.JsValue::Number(a) => a.to_int()
                _ => 1
              }
              ms.push((fname, arity))
            })
            namespaces.set(ns_name, ms)
          }
          _ => ()
        }
      })
    }
    _ => ()
  }
  Ok({
    limits: {
      max_steps,
      heap_limit,
      max_string_len,
      max_array_len,
      max_pending_promises,
      max_value_depth,
    },
    namespaces,
    has_namespaces,
    determinism,
    name,
    web_globals,
  })
}

///|
fn parse_resolutions(
  resolutions_json : String,
) -> Result[Array[@js.HostCallResolution], String] {
  let root = match parse_plain_json(resolutions_json) {
    Ok(@js.JsValue::Array(items)) => items
    Ok(_) => return Err("Resolutions must be a JSON array")
    Err(msg) => return Err(msg)
  }
  let out : Array[@js.HostCallResolution] = Array(capacity=root.length())
  for item in root {
    match item {
      @js.JsValue::Object(m) => {
        let pid = match m.get("promiseId") {
          Some(@js.JsValue::Number(n)) => n.to_int()
          _ => return Err("Resolution missing numeric promiseId")
        }
        let ok = match m.get("ok") {
          Some(@js.JsValue::Bool(b)) => b
          _ => return Err("Resolution missing boolean ok")
        }
        let value_json = match m.get("valueJson") {
          Some(@js.JsValue::String(s)) => s
          _ => ""
        }
        let error = match m.get("error") {
          Some(@js.JsValue::String(s)) => s
          _ => ""
        }
        out.push({ promise_id: pid, ok, value_json, error })
      }
      _ => return Err("Resolution item must be a JSON object")
    }
  }
  Ok(out)
}

///|
#export_name("session_start")
pub fn session_start(
  ctx_id : Int,
  source : String,
  config_json : String,
) -> String {
  let cfg = match parse_session_config(config_json) {
    Ok(c) => c
    Err(msg) => return session_err_json(msg)
  }
  let bridge : WasmHostBridge = { ctx_id, sandbox_handle: 0 }
  let sess = @js.SandboxSession::new(
    namespaces=cfg.namespaces,
    limits=cfg.limits,
    determinism=cfg.determinism,
    bridge~,
    web_globals=cfg.web_globals.unwrap_or(true),
  )
  let handle = alloc_handle()
  let res = sess.start(source, name=cfg.name)
  let env = session_envelope(handle, sess, res)
  sessions.set(handle, sess)
  env
}

///|
#export_name("session_step")
pub fn session_step(handle : Int, resolutions_json : String) -> String {
  match sessions.get(handle) {
    None => session_err_json("Invalid session handle")
    Some(sess) =>
      match parse_resolutions(resolutions_json) {
        Ok(resolutions) => {
          let res = sess.step(resolutions[:])
          session_envelope(handle, sess, res)
        }
        Err(msg) => session_err_json(msg)
      }
  }
}

///|
#export_name("session_to_bytes_b64")
pub fn session_to_bytes_b64(handle : Int) -> String {
  match sessions.get(handle) {
    None => session_err_json("Invalid session handle")
    Some(sess) =>
      try {
        let bs = sess.to_bytes()
        let sb = StringBuilder(capacity=(bs.length() * 4) / 3 + 16)
        sb.write_string("{\"ok\":\"")
        write_base64(bs, sb)
        sb.write_string("\"}")
        sb.to_string()
      } catch {
        @js.JsError(message~, ..) => session_err_json(message)
      }
  }
}

///|
#export_name("session_from_bytes_b64")
pub fn session_from_bytes_b64(
  ctx_id : Int,
  b64 : String,
  config_json : String,
) -> String {
  let cfg = match parse_session_config(config_json) {
    Ok(c) => c
    Err(msg) => return session_err_json(msg)
  }
  let max_bytes = if cfg.limits.heap_limit < 65536 {
    131072
  } else if cfg.limits.heap_limit > 0x3FFF_FFFF {
    0x7FFF_FFFF
  } else {
    cfg.limits.heap_limit * 2
  }
  let bytes = try {
    decode_base64_strict(b64, max_bytes)
  } catch {
    WireErr(msg) => return session_err_json(msg)
  }
  let expected_namespaces : Map[String, Array[(String, Int)]]? = if cfg.has_namespaces {
    Some(cfg.namespaces)
  } else {
    None
  }
  let bridge : WasmHostBridge = { ctx_id, sandbox_handle: 0 }
  try {
    let sess = @js.SandboxSession::from_bytes(
      bytes,
      limits=cfg.limits,
      expected_namespaces~,
      bridge~,
      expected_web_globals=cfg.web_globals,
    )
    let handle = alloc_handle()
    let env = session_envelope(handle, sess, sess.current_result())
    sessions.set(handle, sess)
    env
  } catch {
    @js.JsError(message~, ..) => session_err_json(message)
  }
}

///|
#export_name("session_destroy")
pub fn session_destroy(handle : Int) -> Unit {
  match sessions.get(handle) {
    Some(sess) => {
      sess.dispose()
      sessions.remove(handle)
    }
    None => ()
  }
}

///|
#export_name("session_live_count")
pub fn session_live_count() -> Int {
  sessions.length()
}

// ============================================================================
// Shared JSON, Base64, and Bounded Wire Codec
// ============================================================================

///|
fn json_quote(s : String) -> String {
  let sb = StringBuilder(capacity=s.length() + 4)
  sb.write_char('"')
  for i = 0; i < s.length(); i = i + 1 {
    let u = s.code_unit_at(i).to_int()
    if u == 34 {
      sb.write_string("\\\"")
    } else if u == 92 {
      sb.write_string("\\\\")
    } else if u == 10 {
      sb.write_string("\\n")
    } else if u == 13 {
      sb.write_string("\\r")
    } else if u == 9 {
      sb.write_string("\\t")
    } else if u < 32 {
      sb.write_string("\\u00")
      let hex = "0123456789abcdef"
      sb.write_char(hex.code_unit_at((u >> 4) & 15).to_int().unsafe_to_char())
      sb.write_char(hex.code_unit_at(u & 15).to_int().unsafe_to_char())
    } else {
      sb.write_char(u.unsafe_to_char())
    }
  }
  sb.write_char('"')
  sb.to_string()
}

///|
fn write_json_str_array(items : Array[String], sb : StringBuilder) -> Unit {
  sb.write_char('[')
  for i = 0; i < items.length(); i = i + 1 {
    if i > 0 {
      sb.write_char(',')
    }
    sb.write_string(json_quote(items[i]))
  }
  sb.write_char(']')
}

///|
fn write_pending_calls_json(
  calls : Array[@js.PendingHostCall],
  sb : StringBuilder,
) -> Unit {
  sb.write_char('[')
  for i = 0; i < calls.length(); i = i + 1 {
    if i > 0 {
      sb.write_char(',')
    }
    let c = calls[i]
    sb.write_string("{\"promiseId\":\{c.promise_id},\"namespace\":")
    sb.write_string(json_quote(c.ns))
    sb.write_string(",\"name\":")
    sb.write_string(json_quote(c.name))
    sb.write_string(",\"argsJson\":")
    sb.write_string(json_quote(c.args_json))
    sb.write_char('}')
  }
  sb.write_char(']')
}

///|
let b64_alphabet : String = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

///|
fn write_base64(bs : Bytes, sb : StringBuilder) -> Unit {
  let n = bs.length()
  let mut i = 0
  while i + 3 <= n {
    let triple = (bs[i].to_int() << 16) |
      (bs[i + 1].to_int() << 8) |
      bs[i + 2].to_int()
    sb.write_char(
      b64_alphabet.code_unit_at((triple >> 18) & 63).to_int().unsafe_to_char(),
    )
    sb.write_char(
      b64_alphabet.code_unit_at((triple >> 12) & 63).to_int().unsafe_to_char(),
    )
    sb.write_char(
      b64_alphabet.code_unit_at((triple >> 6) & 63).to_int().unsafe_to_char(),
    )
    sb.write_char(
      b64_alphabet.code_unit_at(triple & 63).to_int().unsafe_to_char(),
    )
    i = i + 3
  }
  let rem = n - i
  if rem == 1 {
    let b0 = bs[i].to_int()
    sb.write_char(
      b64_alphabet.code_unit_at((b0 >> 2) & 63).to_int().unsafe_to_char(),
    )
    sb.write_char(
      b64_alphabet.code_unit_at((b0 << 4) & 63).to_int().unsafe_to_char(),
    )
    sb.write_string("==")
  } else if rem == 2 {
    let b0 = bs[i].to_int()
    let b1 = bs[i + 1].to_int()
    sb.write_char(
      b64_alphabet.code_unit_at((b0 >> 2) & 63).to_int().unsafe_to_char(),
    )
    sb.write_char(
      b64_alphabet
      .code_unit_at(((b0 << 4) | (b1 >> 4)) & 63)
      .to_int()
      .unsafe_to_char(),
    )
    sb.write_char(
      b64_alphabet.code_unit_at((b1 << 2) & 63).to_int().unsafe_to_char(),
    )
    sb.write_char('=')
  }
}

///|
fn b64_val(c : Int) -> Int {
  if c >= 65 && c <= 90 {
    c - 65
  } else if c >= 97 && c <= 122 {
    c - 71
  } else if c >= 48 && c <= 57 {
    c + 4
  } else if c == 43 {
    62
  } else if c == 47 {
    63
  } else {
    -1
  }
}

///|
priv suberror WireErr {
  WireErr(String)
}

///|
fn decode_base64_strict(s : String, max_bytes : Int) -> Bytes raise WireErr {
  let n = s.length()
  if n == 0 {
    return Bytes::make(0, b'\x00')
  }
  if (n & 3) != 0 {
    raise WireErr("Malformed base64 payload")
  }
  let mut pad = 0
  if s.code_unit_at(n - 1).to_int() == 61 {
    pad = pad + 1
    if s.code_unit_at(n - 2).to_int() == 61 {
      pad = pad + 1
    }
  }
  let out_len = (n / 4) * 3 - pad
  if out_len > max_bytes {
    raise WireErr("Array length exceeds sandbox limit")
  }
  let buf = FixedArray::make(out_len, b'\x00')
  let mut oi = 0
  let mut i = 0
  while i < n {
    let c0 = b64_val(s.code_unit_at(i).to_int())
    let c1 = b64_val(s.code_unit_at(i + 1).to_int())
    let last_quad = i + 4 == n
    let u2 = s.code_unit_at(i + 2).to_int()
    let u3 = s.code_unit_at(i + 3).to_int()
    let c2 = if last_quad && pad == 2 && u2 == 61 { 0 } else { b64_val(u2) }
    let c3 = if last_quad && pad >= 1 && u3 == 61 { 0 } else { b64_val(u3) }
    if c0 < 0 || c1 < 0 || c2 < 0 || c3 < 0 {
      raise WireErr("Invalid base64 character")
    }
    if last_quad &&
      ((pad == 1 && (c2 & 3) != 0) || (pad == 2 && (c1 & 15) != 0)) {
      raise WireErr("Non-canonical base64 padding bits")
    }
    let triple = (c0 << 18) | (c1 << 12) | (c2 << 6) | c3
    if oi < out_len {
      buf[oi] = ((triple >> 16) & 255).to_byte()
      oi = oi + 1
    }
    if oi < out_len {
      buf[oi] = ((triple >> 8) & 255).to_byte()
      oi = oi + 1
    }
    if oi < out_len {
      buf[oi] = (triple & 255).to_byte()
      oi = oi + 1
    }
    i = i + 4
  }
  Bytes::from_array(buf)
}

///|
fn write_tagged_str(tag : String, s : String, sb : StringBuilder) -> Unit {
  sb.write_string("{\"$t\":\"\{tag}\",\"v\":")
  sb.write_string(json_quote(s))
  sb.write_char('}')
}

///|
fn write_js_value_json(v : @js.JsValue, sb : StringBuilder) -> Unit {
  match v {
    @js.JsValue::Undefined => sb.write_string("{\"$t\":\"undef\"}")
    @js.JsValue::Null => sb.write_string("null")
    @js.JsValue::Bool(b) => sb.write_string(if b { "true" } else { "false" })
    @js.JsValue::Number(n) =>
      if n.is_nan() {
        write_tagged_str("num", "NaN", sb)
      } else if n.is_inf() {
        write_tagged_str(
          "num",
          if n > 0.0 { "Infinity" } else { "-Infinity" },
          sb,
        )
      } else if n.reinterpret_as_uint64() == 0x8000_0000_0000_0000UL {
        write_tagged_str("num", "-0", sb)
      } else {
        sb.write_string(n.to_string())
      }
    @js.JsValue::String(s) => sb.write_string(json_quote(s))
    @js.JsValue::BigInt(s) => write_tagged_str("bigint", s, sb)
    @js.JsValue::Symbol(s) => write_tagged_str("symbol", s, sb)
    @js.JsValue::Array(items) => write_js_values_json(items, sb)
    @js.JsValue::Object(map) => {
      sb.write_string("{\"$t\":\"obj\",\"v\":{")
      let mut first = true
      map.each(fn(k, val) {
        if !first {
          sb.write_char(',')
        }
        first = false
        sb.write_string(json_quote(k))
        sb.write_char(':')
        write_js_value_json(val, sb)
      })
      sb.write_string("}}")
    }
    @js.JsValue::Bytes(bs) => {
      sb.write_string("{\"$t\":\"bytes\",\"v\":\"")
      write_base64(bs, sb)
      sb.write_string("\"}")
    }
  }
}

///|
fn write_js_values_json(
  items : ArrayView[@js.JsValue],
  sb : StringBuilder,
) -> Unit {
  sb.write_char('[')
  for i = 0; i < items.length(); i = i + 1 {
    if i > 0 {
      sb.write_char(',')
    }
    write_js_value_json(items[i], sb)
  }
  sb.write_char(']')
}

///|
fn js_value_to_json(v : @js.JsValue) -> String {
  let sb = StringBuilder()
  write_js_value_json(v, sb)
  sb.to_string()
}

///|
fn js_values_to_json(items : ArrayView[@js.JsValue]) -> String {
  let sb = StringBuilder()
  write_js_values_json(items, sb)
  sb.to_string()
}

///|
fn parse_int_strict(s : String) -> Int? {
  let n = s.length()
  if n == 0 || n > 11 {
    return None
  }
  let mut neg = false
  let mut i = 0
  if s.code_unit_at(0).to_int() == 45 {
    neg = true
    i = 1
    if n == 1 {
      return None
    }
  }
  let mut acc = 0L
  while i < n {
    let c = s.code_unit_at(i).to_int()
    if c < 48 || c > 57 {
      return None
    }
    acc = acc * 10L + (c - 48).to_int64()
    if acc > 0x8000_0000L {
      return None
    }
    i = i + 1
  }
  let signed = if neg { -acc } else { acc }
  if signed < -0x8000_0000L || signed > 0x7FFF_FFFFL {
    return None
  }
  Some(signed.to_int())
}

///|
fn parse_u64_decimal(s : String) -> UInt64? {
  if s.is_empty() || s.length() > 20 {
    return None
  }
  let mut acc = 0UL
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c < 48 || c > 57 {
      return None
    }
    let d = (c - 48).to_uint64()
    if acc > (0xFFFF_FFFF_FFFF_FFFFUL - d) / 10UL {
      return None
    }
    acc = acc * 10UL + d
  }
  Some(acc)
}

///|
priv struct MiniJson {
  s : String
  mut pos : Int
  tagged : Bool
  max_depth : Int
  max_string_len : Int
  max_array_len : Int
  max_nodes : Int
  max_bytes : UInt64
  mut nodes : Int
  mut bytes : UInt64
}

///|
fn MiniJson::charge(self : MiniJson, extra_bytes : UInt64) -> Unit raise WireErr {
  self.nodes = self.nodes + 1
  self.bytes = self.bytes + 16UL + extra_bytes
  if self.nodes > self.max_nodes || self.bytes > self.max_bytes {
    raise WireErr("Wire payload exceeds sandbox limit")
  }
}

///|
fn MiniJson::skip_ws(self : MiniJson) -> Unit {
  while self.pos < self.s.length() {
    let c = self.s.code_unit_at(self.pos).to_int()
    if c == 32 || c == 9 || c == 10 || c == 13 {
      self.pos = self.pos + 1
    } else {
      break
    }
  }
}

///|
fn hex_digit(h : Int) -> Int? {
  if h >= 48 && h <= 57 {
    Some(h - 48)
  } else if h >= 65 && h <= 70 {
    Some(h - 55)
  } else if h >= 97 && h <= 102 {
    Some(h - 87)
  } else {
    None
  }
}

///|
fn MiniJson::parse_str(self : MiniJson, limit : Int) -> String raise WireErr {
  if self.pos >= self.s.length() || self.s.code_unit_at(self.pos).to_int() != 34 {
    raise WireErr("Expected string")
  }
  self.pos = self.pos + 1
  let sb = StringBuilder()
  let mut out_len = 0
  while self.pos < self.s.length() {
    let u = self.s.code_unit_at(self.pos).to_int()
    self.pos = self.pos + 1
    if u == 34 {
      return sb.to_string()
    }
    out_len = out_len + 1
    if out_len > limit {
      raise WireErr("Invalid string length")
    }
    if u == 92 {
      if self.pos >= self.s.length() {
        raise WireErr("Unterminated escape sequence")
      }
      let esc = self.s.code_unit_at(self.pos).to_int()
      self.pos = self.pos + 1
      match esc {
        34 => sb.write_char('"')
        92 => sb.write_char('\\')
        47 => sb.write_char('/')
        98 => sb.write_char('\b')
        102 => sb.write_char('\u{0C}')
        110 => sb.write_char('\n')
        114 => sb.write_char('\r')
        116 => sb.write_char('\t')
        117 => {
          if self.pos + 4 > self.s.length() {
            raise WireErr("Truncated unicode escape")
          }
          let mut v = 0
          for j = 0; j < 4; j = j + 1 {
            match hex_digit(self.s.code_unit_at(self.pos + j).to_int()) {
              Some(d) => v = (v << 4) | d
              None => raise WireErr("Invalid unicode escape")
            }
          }
          self.pos = self.pos + 4
          sb.write_char(v.unsafe_to_char())
        }
        _ => raise WireErr("Invalid escape character")
      }
    } else if u < 32 {
      raise WireErr("Unescaped control character in string")
    } else {
      sb.write_char(u.unsafe_to_char())
    }
  }
  raise WireErr("Unterminated string")
}

///|
fn parse_js_value_for_rt(
  s : String,
  rt : @js.Runtime,
) -> Result[@js.JsValue, String] {
  let lim = rt.limits()
  let max_bytes = if lim.heap_limit < 65536 {
    65536UL
  } else {
    lim.heap_limit.to_uint64()
  }
  let mut max_nodes = max_bytes / 16UL
  if max_nodes > 262_144UL {
    max_nodes = 262_144UL
  }
  let p : MiniJson = {
    s,
    pos: 0,
    tagged: true,
    max_depth: rt.max_value_depth(),
    max_string_len: clamp_non_neg(lim.max_string_len),
    max_array_len: clamp_non_neg(lim.max_array_len),
    max_nodes: max_nodes.to_int(),
    max_bytes,
    nodes: 0,
    bytes: 0UL,
  }
  try {
    let v = p.parse_val(0)
    p.skip_ws()
    if p.pos != p.s.length() {
      raise WireErr("Trailing characters in wire JSON")
    }
    Ok(v)
  } catch {
    WireErr(msg) => Err(msg)
  }
}

///|
fn parse_plain_json(s : String) -> Result[@js.JsValue, String] {
  let p : MiniJson = {
    s,
    pos: 0,
    tagged: false,
    max_depth: 64,
    max_string_len: 16 * 1024 * 1024,
    max_array_len: 1_000_000,
    max_nodes: 262_144,
    max_bytes: 64UL * 1024UL * 1024UL,
    nodes: 0,
    bytes: 0UL,
  }
  try {
    let v = p.parse_val(0)
    p.skip_ws()
    if p.pos != p.s.length() {
      raise WireErr("Trailing JSON")
    }
    Ok(v)
  } catch {
    WireErr(msg) => Err(msg)
  }
}

///|
fn MiniJson::decode_raw_obj(
  self : MiniJson,
  map : Map[String, @js.JsValue],
) -> @js.JsValue raise WireErr {
  if !self.tagged {
    return @js.JsValue::Object(map)
  }
  match map.get("$t") {
    Some(@js.JsValue::String("undef")) => @js.JsValue::Undefined
    Some(@js.JsValue::String("num")) =>
      match map.get("v") {
        Some(@js.JsValue::String("NaN")) =>
          @js.JsValue::Number(
            (0x7FF8_0000_0000_0000UL).reinterpret_as_double(),
          )
        Some(@js.JsValue::String("Infinity")) =>
          @js.JsValue::Number(
            (0x7FF0_0000_0000_0000UL).reinterpret_as_double(),
          )
        Some(@js.JsValue::String("-Infinity")) =>
          @js.JsValue::Number(
            (0xFFF0_0000_0000_0000UL).reinterpret_as_double(),
          )
        Some(@js.JsValue::String("-0")) =>
          @js.JsValue::Number(
            (0x8000_0000_0000_0000UL).reinterpret_as_double(),
          )
        _ => raise WireErr("Malformed num wire tag")
      }
    Some(@js.JsValue::String("bigint")) =>
      match map.get("v") {
        Some(@js.JsValue::String(bs)) => {
          if bs.length() > self.max_string_len {
            raise WireErr("Invalid string length")
          }
          self.charge(bs.length().to_uint64() * 2UL)
          @js.JsValue::BigInt(bs)
        }
        _ => raise WireErr("Malformed bigint wire tag")
      }
    Some(@js.JsValue::String("symbol")) =>
      match map.get("v") {
        Some(@js.JsValue::String(ss)) => {
          if ss.length() > self.max_string_len {
            raise WireErr("Invalid string length")
          }
          self.charge(ss.length().to_uint64() * 2UL)
          @js.JsValue::Symbol(ss)
        }
        _ => raise WireErr("Malformed symbol wire tag")
      }
    Some(@js.JsValue::String("bytes")) =>
      match map.get("v") {
        Some(@js.JsValue::String(b64)) => {
          let bs = decode_base64_strict(b64, self.max_array_len)
          self.charge(bs.length().to_uint64())
          @js.JsValue::Bytes(bs)
        }
        Some(@js.JsValue::Array(xs)) => {
          let buf = FixedArray::make(xs.length(), b'\x00')
          for i = 0; i < xs.length(); i = i + 1 {
            match xs[i] {
              @js.JsValue::Number(n) => {
                if !n.is_finite() || n < 0.0 || n > 255.0 || n.trunc() != n {
                  raise WireErr("Byte element out of range [0, 255]")
                }
                buf[i] = n.to_int().to_byte()
              }
              _ => raise WireErr("Malformed byte element")
            }
          }
          @js.JsValue::Bytes(Bytes::from_array(buf))
        }
        _ => raise WireErr("Malformed bytes wire tag")
      }
    Some(@js.JsValue::String("obj")) =>
      match map.get("v") {
        Some(@js.JsValue::Object(inner)) => @js.JsValue::Object(inner)
        _ => raise WireErr("Malformed obj wire tag")
      }
    Some(_) => raise WireErr("Unknown wire tag")
    None => @js.JsValue::Object(map)
  }
}

///|
fn MiniJson::parse_raw_obj(
  self : MiniJson,
  depth : Int,
  allow_tag_wrapper : Bool,
) -> Map[String, @js.JsValue] raise WireErr {
  self.pos = self.pos + 1
  self.skip_ws()
  let map : Map[String, @js.JsValue] = Map([])
  if self.pos >= self.s.length() {
    raise WireErr("Unterminated object")
  }
  if self.s.code_unit_at(self.pos).to_int() == 125 {
    self.pos = self.pos + 1
    return map
  }
  while true {
    self.skip_ws()
    let key_cap = if allow_tag_wrapper && self.max_string_len < 16 {
      16
    } else {
      self.max_string_len
    }
    let k = self.parse_str(key_cap)
    if !allow_tag_wrapper {
      self.charge(k.length().to_uint64() * 2UL)
    }
    self.skip_ws()
    if self.pos >= self.s.length() || self.s.code_unit_at(self.pos).to_int() != 58 {
      raise WireErr("Expected ':' in object")
    }
    self.pos = self.pos + 1
    self.skip_ws()
    let v = if allow_tag_wrapper && k == "$t" {
      @js.JsValue::String(self.parse_str(32))
    } else if allow_tag_wrapper && k == "v" {
      let c = if self.pos < self.s.length() {
        self.s.code_unit_at(self.pos).to_int()
      } else {
        -1
      }
      if c == 123 {
        @js.JsValue::Object(self.parse_raw_obj(depth, false))
      } else if c == 34 {
        let b64_cap = if self.max_array_len > 0x5FFF_FFFF {
          0x7FFF_FFFF
        } else {
          ((self.max_array_len + 2) / 3) * 4
        }
        let mut lim = if b64_cap > self.max_string_len {
          b64_cap
        } else {
          self.max_string_len
        }
        if lim < 16 {
          lim = 16
        }
        @js.JsValue::String(self.parse_str(lim))
      } else if c == 91 {
        self.parse_array(depth, false)
      } else {
        self.parse_val(depth)
      }
    } else {
      self.parse_val(depth + 1)
    }
    map.set(k, v)
    self.skip_ws()
    if self.pos >= self.s.length() {
      raise WireErr("Unterminated object")
    }
    let sep = self.s.code_unit_at(self.pos).to_int()
    if sep == 44 {
      self.pos = self.pos + 1
    } else if sep == 125 {
      self.pos = self.pos + 1
      return map
    } else {
      raise WireErr("Expected ',' or '}' in object")
    }
  }
  map
}

///|
fn MiniJson::parse_array(
  self : MiniJson,
  depth : Int,
  bump_depth : Bool,
) -> @js.JsValue raise WireErr {
  self.pos = self.pos + 1
  self.skip_ws()
  let arr : Array[@js.JsValue] = []
  if self.pos >= self.s.length() {
    raise WireErr("Unterminated array")
  }
  if self.s.code_unit_at(self.pos).to_int() == 93 {
    self.pos = self.pos + 1
    return @js.JsValue::Array(arr)
  }
  let child_depth = if bump_depth { depth + 1 } else { depth }
  while true {
    if arr.length() >= self.max_array_len {
      raise WireErr("Array length exceeds sandbox limit")
    }
    arr.push(self.parse_val(child_depth))
    self.skip_ws()
    if self.pos >= self.s.length() {
      raise WireErr("Unterminated array")
    }
    let sep = self.s.code_unit_at(self.pos).to_int()
    if sep == 44 {
      self.pos = self.pos + 1
    } else if sep == 93 {
      self.pos = self.pos + 1
      return @js.JsValue::Array(arr)
    } else {
      raise WireErr("Expected ',' or ']' in array")
    }
  }
  @js.JsValue::Array(arr)
}

///|
fn MiniJson::parse_number(self : MiniJson) -> Double raise WireErr {
  let start = self.pos
  let len = self.s.length()
  let max_end = if start + 1024 < len { start + 1024 } else { len }
  if self.pos < max_end && self.s.code_unit_at(self.pos).to_int() == 45 {
    self.pos = self.pos + 1
  }
  if self.pos >= max_end {
    raise WireErr("Invalid number in wire JSON")
  }
  let c0 = self.s.code_unit_at(self.pos).to_int()
  if c0 == 48 {
    self.pos = self.pos + 1
  } else if c0 >= 49 && c0 <= 57 {
    self.pos = self.pos + 1
    while self.pos < max_end {
      let d = self.s.code_unit_at(self.pos).to_int()
      if d >= 48 && d <= 57 {
        self.pos = self.pos + 1
      } else {
        break
      }
    }
  } else {
    raise WireErr("Invalid number in wire JSON")
  }
  if self.pos < max_end && self.s.code_unit_at(self.pos).to_int() == 46 {
    self.pos = self.pos + 1
    let frac_start = self.pos
    while self.pos < max_end {
      let d = self.s.code_unit_at(self.pos).to_int()
      if d >= 48 && d <= 57 {
        self.pos = self.pos + 1
      } else {
        break
      }
    }
    if self.pos == frac_start {
      raise WireErr("Invalid number fraction in wire JSON")
    }
  }
  if self.pos < max_end {
    let e = self.s.code_unit_at(self.pos).to_int()
    if e == 101 || e == 69 {
      self.pos = self.pos + 1
      if self.pos < max_end {
        let sign = self.s.code_unit_at(self.pos).to_int()
        if sign == 43 || sign == 45 {
          self.pos = self.pos + 1
        }
      }
      let exp_start = self.pos
      while self.pos < max_end {
        let d = self.s.code_unit_at(self.pos).to_int()
        if d >= 48 && d <= 57 {
          self.pos = self.pos + 1
        } else {
          break
        }
      }
      if self.pos == exp_start {
        raise WireErr("Invalid number exponent in wire JSON")
      }
    }
  }
  if self.pos == max_end && max_end < len {
    let nxt = self.s.code_unit_at(self.pos).to_int()
    if (nxt >= 48 && nxt <= 57) || nxt == 46 || nxt == 101 || nxt == 69 {
      raise WireErr("Number literal too long in wire JSON")
    }
  }
  let num_str = self.s[start:self.pos]
  try @string.parse_double(num_str) catch {
    _ => raise WireErr("Invalid number in wire JSON")
  }
}

///|
fn MiniJson::parse_val(
  self : MiniJson,
  depth : Int,
) -> @js.JsValue raise WireErr {
  if depth > self.max_depth {
    raise WireErr("Maximum value depth exceeded")
  }
  self.skip_ws()
  if self.pos >= self.s.length() {
    raise WireErr("Unexpected end of wire JSON")
  }
  let c = self.s.code_unit_at(self.pos).to_int()
  if c == 34 {
    let s = self.parse_str(self.max_string_len)
    self.charge(s.length().to_uint64() * 2UL)
    return @js.JsValue::String(s)
  }
  if c == 91 {
    self.charge(0UL)
    return self.parse_array(depth, true)
  }
  if c == 123 {
    self.charge(0UL)
    let map = self.parse_raw_obj(depth, self.tagged)
    return self.decode_raw_obj(map)
  }
  if c == 116 &&
    self.pos + 4 <= self.s.length() &&
    self.s[self.pos:self.pos + 4] == "true" {
    self.pos = self.pos + 4
    self.charge(0UL)
    return @js.JsValue::Bool(true)
  }
  if c == 102 &&
    self.pos + 5 <= self.s.length() &&
    self.s[self.pos:self.pos + 5] == "false" {
    self.pos = self.pos + 5
    self.charge(0UL)
    return @js.JsValue::Bool(false)
  }
  if c == 110 &&
    self.pos + 4 <= self.s.length() &&
    self.s[self.pos:self.pos + 4] == "null" {
    self.pos = self.pos + 4
    self.charge(0UL)
    return @js.JsValue::Null
  }
  let n = self.parse_number()
  self.charge(0UL)
  @js.JsValue::Number(n)
}
