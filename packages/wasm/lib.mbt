// Unified WasmGC foreign_library entrypoint for MoonJS (`@jmorrell/moonjs`).
// Combines:
//  - Reusable multi-turn `LiveSandbox` (`sandbox_*` exports)
//  - Resumable `ResumableSandbox` / Code Mode `Sandbox.run` (`session_*` exports + MJSN v1 snapshots)
//  - Shared structured wire codec (`packages/js/wire.mbt`) across ALL surfaces!
//  - Host-delegated `Intl.*` + `check_cancelled` bridge wired into ALL surfaces!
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
  let args_json = @js.js_values_to_wire_json(args)
  let raw = js_host_call(self.ctx_id, name, args_json)
  if raw.has_prefix("O:") {
    match sandboxes.get(self.sandbox_handle) {
      Some(rt) =>
        match @js.parse_wire_json(raw[2:].to_owned(), rt.limits()) {
          Ok(v) => @js.HostResult::Ok(v)
          Err(msg) => @js.HostResult::Err("Invalid host reply JSON: \{msg}")
        }
      None => @js.HostResult::Err("Sandbox disposed")
    }
  } else if raw.has_prefix("P:") {
    match @js.parse_int_strict(raw[2:].to_owned()) {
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

///|
fn decode_strip_mode(mode : Int, fallback : Bool) -> Bool {
  if mode < 0 { fallback } else { mode != 0 }
}

// ============================================================================
// Reusable Multi-Turn `LiveSandbox` Exports (`sandbox_*`)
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
  sb.write_string(
    ",\"pending\":\{rt.pending_host_count()},\"steps\":\{rt.steps_used()},\"heap\":\{rt.heap_bytes()},\"logs\":",
  )
  @js.write_json_str_array(rt.logs_since(log_start), sb)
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
  "{\"err\":\{@js.json_quote(message)},\"terminated\":\{terminated},\"pending\":\{rt.pending_host_count()},\"steps\":\{rt.steps_used()},\"heap\":\{rt.heap_bytes()}}"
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
  max_memory_bytes : Int,
  max_string_len : Int,
  max_array_len : Int,
  max_pending_promises : Int,
  max_value_depth : Int,
  web_globals : Int,
  strip_types : Int,
) -> Int {
  let id = alloc_handle()
  let max_steps = max_steps_lo.reinterpret_as_uint().to_uint64() |
    (max_steps_hi.reinterpret_as_uint().to_uint64() << 32)
  let limits : @js.SandboxLimits = {
    max_steps,
    heap_limit: clamp_non_neg(max_memory_bytes),
    max_string_len: clamp_non_neg(max_string_len),
    max_array_len: clamp_non_neg(max_array_len),
    max_pending_promises: clamp_non_neg(max_pending_promises),
    max_value_depth: clamp_depth(max_value_depth),
  }
  let bridge : WasmHostBridge = { ctx_id, sandbox_handle: id }
  let rt = @js.Runtime::new(
    limits~,
    bridge~,
    web_globals=web_globals != 0,
    strip_types=strip_types != 0,
  )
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
#export_name("sandbox_define_host_ns_fn")
pub fn sandbox_define_host_ns_fn(
  handle : Int,
  ns_name : String,
  fn_name : String,
  host_name : String,
  arity : Int,
) -> Unit {
  with_rt_or(handle, (), fn(rt) {
    rt.define_host_namespace_function(ns_name, fn_name, host_name~, arity~)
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
    match @js.parse_wire_json(value_json, rt.limits()) {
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
  strip_types_mode : Int,
) -> Unit {
  let strip_types : Bool? = if strip_types_mode < 0 {
    None
  } else {
    Some(strip_types_mode != 0)
  }
  with_rt_or(handle, (), fn(rt) {
    rt.add_module_source(url, source, strip_types~)
  })
}

///|
#export_name("sandbox_init_now_ms")
pub fn sandbox_init_now_ms(handle : Int, ms : Double) -> Unit {
  with_rt_or(handle, (), fn(rt) { rt.init_now_ms(ms) })
}

///|
#export_name("sandbox_set_now_ms")
pub fn sandbox_set_now_ms(handle : Int, ms : Double) -> Unit {
  with_rt_or(handle, (), fn(rt) { rt.set_now_ms(ms) })
}

///|
#export_name("sandbox_set_random_seed")
pub fn sandbox_set_random_seed(handle : Int, lo : Int, hi : Int) -> Unit {
  let seed = lo.reinterpret_as_uint().to_uint64() |
    (hi.reinterpret_as_uint().to_uint64() << 32)
  with_rt_or(handle, (), fn(rt) { rt.set_random_seed(seed) })
}

///|
#export_name("sandbox_set_crypto_key_b64")
pub fn sandbox_set_crypto_key_b64(handle : Int, b64 : String) -> Unit {
  with_rt_or(handle, (), fn(rt) {
    match @js.decode_base64_strict(b64, 32) {
      Ok(key) => {
        let _ = rt.set_crypto_key(key)
      }
      Err(_) => ()
    }
  })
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
    @js.write_json_str_array(rt.logs(), sb)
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
pub fn sandbox_eval(
  handle : Int,
  source : String,
  name : String,
  strip_types_mode : Int,
) -> String {
  with_rt_or(handle, invalid_handle_envelope(), fn(rt) {
    let log_start = rt.log_count()
    let strip_types = decode_strip_mode(strip_types_mode, rt.strip_types())
    try {
      let v = rt.eval(source, name~, strip_types~)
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
        None => ok_envelope_with_logs(rt, @js.js_value_to_wire_json(v), log_start)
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
    match @js.parse_wire_json(value_json, rt.limits()) {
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
  strip_types_mode : Int,
) -> String {
  with_rt(handle, (rt) => {
    let strip_types = decode_strip_mode(strip_types_mode, rt.strip_types())
    match rt.eval_async_start(source, name~, strip_types~) {
      Some(v) => ok_envelope(rt, @js.js_value_to_wire_json(v))
      None => pending_result_envelope(rt)
    }
  })
}

///|
#export_name("sandbox_eval_async_finish")
pub fn sandbox_eval_async_finish(handle : Int) -> String {
  with_rt(handle, (rt) => {
    let v = rt.eval_async_finish()
    ok_envelope(rt, @js.js_value_to_wire_json(v))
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
fn write_pending_calls_wire_json(
  calls : Array[@js.PendingHostCall],
  sb : StringBuilder,
) -> Unit {
  sb.write_char('[')
  for i = 0; i < calls.length(); i = i + 1 {
    if i > 0 {
      sb.write_char(',')
    }
    let c = calls[i]
    sb.write_string("{\"id\":\{c.promise_id},\"namespace\":")
    sb.write_string(@js.json_quote(c.ns))
    sb.write_string(",\"name\":")
    sb.write_string(@js.json_quote(c.name))
    sb.write_string(",\"args\":")
    @js.write_js_values_wire_json(c.args, sb)
    sb.write_char('}')
  }
  sb.write_char(']')
}

///|
fn session_envelope(
  handle : Int,
  sess : @js.SandboxSession,
  res : @js.SandboxStepResult,
) -> String {
  let sb = StringBuilder(capacity=256)
  sb.write_string("{\"handle\":\{handle},\"status\":")
  let (logs, unh) = match res {
    @js.SandboxStepResult::Completed(val, logs, unh) => {
      sb.write_string("\"completed\",\"value\":")
      @js.write_js_value_wire_json(val, sb)
      sb.write_string(",\"pendingCalls\":[]")
      (logs, unh)
    }
    @js.SandboxStepResult::Suspended(calls, logs, unh) => {
      sb.write_string("\"suspended\",\"pendingCalls\":")
      write_pending_calls_wire_json(calls, sb)
      (logs, unh)
    }
    @js.SandboxStepResult::Failed(err, logs, unh) => {
      sb.write_string("\"failed\",\"error\":")
      sb.write_string(@js.json_quote(err))
      sb.write_string(",\"pendingCalls\":[]")
      (logs, unh)
    }
  }
  sb.write_string(",\"logs\":")
  @js.write_json_str_array(logs, sb)
  sb.write_string(",\"unhandledRejections\":")
  @js.write_json_str_array(unh, sb)
  sb.write_string(",\"steps\":\{sess.steps_used()},\"heap\":\{sess.heap_bytes()}}")
  sb.to_string()
}

///|
fn session_err_json(msg : String) -> String {
  "{\"err\":\{@js.json_quote(msg)}}"
}

///|
priv struct ParsedSessionConfig {
  limits : @js.SandboxLimits
  capabilities : Map[String, Array[(String, Int)]]
  has_capabilities : Bool
  det_now_ms : Double?
  det_seed : UInt64?
  det_crypto_key : Bytes?
  name : String
  web_globals : Bool?
  strip_types : Bool?
}

///|
fn int_field(
  root : Map[String, @js.JsValue],
  key : String,
  default : Int,
  clamp : (Int) -> Int,
) -> Int {
  match root.get(key) {
    Some(@js.JsValue::Number(n)) =>
      if n >= 0.0 && n.is_finite() {
        clamp(n.to_int())
      } else {
        default
      }
    _ => default
  }
}

///|
fn parse_session_config(
  config_json : String,
) -> Result[ParsedSessionConfig, String] {
  let def = @js.SandboxLimits::default()
  let mut max_steps = def.max_steps
  let capabilities : Map[String, Array[(String, Int)]] = Map([])
  let mut has_capabilities = false
  let mut det_now_ms : Double? = None
  let mut det_seed : UInt64? = None
  let mut det_crypto_key : Bytes? = None
  let mut name = "<sandbox>"
  let mut web_globals : Bool? = None
  let mut strip_types : Bool? = None

  if config_json.is_empty() || config_json == "{}" {
    return Ok({
      limits: def,
      capabilities,
      has_capabilities,
      det_now_ms,
      det_seed,
      det_crypto_key,
      name,
      web_globals,
      strip_types,
    })
  }
  let root = match @js.parse_plain_json(config_json) {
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
  match root.get("stripTypes") {
    Some(@js.JsValue::Bool(b)) => strip_types = Some(b)
    _ => ()
  }
  match root.get("maxSteps") {
    Some(@js.JsValue::Number(n)) =>
      if n >= 0.0 && n.is_finite() {
        max_steps = n.to_uint64()
      }
    Some(@js.JsValue::String(s)) =>
      match @js.parse_u64_decimal(s) {
        Some(v) => max_steps = v
        None => return Err("Invalid maxSteps")
      }
    _ => ()
  }
  let heap_limit = int_field(root, "maxMemoryBytes", def.heap_limit, clamp_non_neg)
  let max_string_len = int_field(root, "maxStringLen", def.max_string_len, clamp_non_neg)
  let max_array_len = int_field(root, "maxArrayLen", def.max_array_len, clamp_non_neg)
  let max_pending_promises = int_field(
    root,
    "maxPendingPromises",
    def.max_pending_promises,
    clamp_non_neg,
  )
  let max_value_depth = int_field(root, "maxValueDepth", def.max_value_depth, clamp_depth)
  match root.get("determinism") {
    Some(@js.JsValue::Object(dm)) => {
      match dm.get("nowMs") {
        Some(@js.JsValue::Number(n)) =>
          if n.is_finite() {
            det_now_ms = Some(n)
          } else {
            return Err("Invalid determinism nowMs")
          }
        _ => ()
      }
      match dm.get("seed") {
        Some(@js.JsValue::Number(n)) =>
          if n >= 0.0 && n.is_finite() {
            det_seed = Some(n.to_uint64())
          } else {
            return Err("Invalid determinism seed")
          }
        Some(@js.JsValue::String(s)) =>
          match @js.parse_u64_decimal(s) {
            Some(v) => det_seed = Some(v)
            None => return Err("Invalid determinism seed")
          }
        _ => ()
      }
      match dm.get("cryptoKey") {
        Some(@js.JsValue::String(b64)) =>
          match @js.decode_base64_strict(b64, 32) {
            Ok(bs) =>
              if bs.length() == 32 {
                det_crypto_key = Some(bs)
              } else {
                return Err("Invalid determinism cryptoKey length")
              }
            Err(msg) => return Err("Invalid determinism cryptoKey: \{msg}")
          }
        _ => ()
      }
    }
    _ => ()
  }
  match root.get("capabilities") {
    Some(@js.JsValue::Object(ns_obj)) => {
      has_capabilities = true
      ns_obj.each(fn(ns_name, entry) {
        match entry {
          @js.JsValue::Array(items) => {
            let ms : Array[(String, Int)] = []
            for item in items {
              match item {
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
                @js.JsValue::String(fname) => ms.push((fname, 1))
                _ => ()
              }
            }
            capabilities.set(ns_name, ms)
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
    capabilities,
    has_capabilities,
    det_now_ms,
    det_seed,
    det_crypto_key,
    name,
    web_globals,
    strip_types,
  })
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
  let determinism : @js.DeterminismConfig? = match
    (cfg.det_now_ms, cfg.det_seed) {
    (None, None) => None
    (now_opt, seed_opt) =>
      Some({
        now_ms: now_opt.unwrap_or(1700000000000.0),
        seed: seed_opt.unwrap_or(0x9E37_79B9_7F4A_7C15UL),
      })
  }
  let bridge : WasmHostBridge = { ctx_id, sandbox_handle: 0 }
  let sess = @js.SandboxSession::new(
    namespaces=cfg.capabilities,
    limits=cfg.limits,
    determinism~,
    bridge~,
    web_globals=cfg.web_globals.unwrap_or(true),
    crypto_key=cfg.det_crypto_key,
    strip_types=cfg.strip_types.unwrap_or(false),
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
      match @js.parse_resolutions_wire_json(resolutions_json, sess.limits()) {
        Ok(resolutions) =>
          match sess.validate_resolutions(resolutions[:]) {
            Ok(_) => {
              let res = sess.step(resolutions[:])
              session_envelope(handle, sess, res)
            }
            Err(msg) => session_err_json(msg)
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
        @js.write_base64(bs, sb)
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
  let bytes = match @js.decode_base64_strict(b64, max_bytes) {
    Ok(bs) => bs
    Err(msg) => return session_err_json(msg)
  }
  let expected_namespaces : Map[String, Array[(String, Int)]]? = if cfg.has_capabilities {
    Some(cfg.capabilities)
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
      now_ms=cfg.det_now_ms,
      seed=cfg.det_seed,
      crypto_key=cfg.det_crypto_key,
      expected_strip_types=cfg.strip_types,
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
