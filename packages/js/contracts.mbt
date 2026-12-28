// Tier-1 Sandboxed JS VM Contracts (see docs/CONTRACTS.md).

///|
/// Deterministic resource caps enforced at VM fuel checkpoints and inside
/// built-ins before allocation so single calls cannot OOM between checkpoints.
#derive(Eq, Debug)
pub(all) struct SandboxLimits {
  max_steps : UInt64
  heap_limit : Int
  max_string_len : Int
  max_array_len : Int
  max_pending_promises : Int
  max_value_depth : Int
}

///|
pub fn SandboxLimits::default() -> SandboxLimits {
  {
    max_steps: 10_000_000UL,
    heap_limit: 64 * 1024 * 1024,
    max_string_len: 16 * 1024 * 1024,
    max_array_len: 16 * 1024 * 1024,
    max_pending_promises: 10_000,
    max_value_depth: 512,
  }
}

///|
/// High-level marshaled JavaScript value crossing the host boundary.
#derive(Eq, Debug)
pub(all) enum JsValue {
  Undefined
  Null
  Bool(Bool)
  Number(Double)
  String(String)
  BigInt(String)
  Symbol(String)
  Array(Array[JsValue])
  Object(Map[String, JsValue])
  Bytes(Bytes)
  TypedArray(String, Bytes)
  Date(Double)
  RegExp(String, String)
  Map(Array[(JsValue, JsValue)])
  Set(Array[JsValue])
  Error(String, String)
  DomException(String, String)
}

///|
/// Result of a host capability call invoked via `JsHostBridge::call_host`.
#derive(Eq, Debug)
pub(all) enum HostResult {
  Ok(JsValue)
  Err(String)
  Pending(Int)
}

///|
/// Result of a host-delegated `Intl.*` operation via `JsHostBridge::intl_call`.
#derive(Eq, Debug)
pub(all) enum IntlResult {
  Ok(String)
  Undefined
  Err(String)
  Unsupported
}

///|
/// Host capability & cancellation & Intl delegation bridge.
/// Sandboxes have zero ambient authority by default; host globals are registered
/// explicitly and routed through `call_host`.
pub(open) trait JsHostBridge {
  call_host(Self, name : String, args : ArrayView[JsValue]) -> HostResult
  check_cancelled(Self) -> Bool
  intl_call(
    Self,
    op : String,
    locale : String,
    options_json : String,
    value : String,
  ) -> IntlResult
}

///|
/// Default capability-clean host bridge with no host functions, no cancellation,
/// and no host Intl delegation.
pub(all) struct NoopHostBridge {}

///|
pub fn NoopHostBridge::new() -> NoopHostBridge {
  NoopHostBridge::{  }
}

///|
pub impl JsHostBridge for NoopHostBridge with call_host(
  _self,
  name,
  _args,
) {
  HostResult::Err("Host function '\{name}' is not available")
}

///|
pub impl JsHostBridge for NoopHostBridge with check_cancelled(_self) {
  false
}

///|
pub impl JsHostBridge for NoopHostBridge with intl_call(
  _self,
  _op,
  _locale,
  _options_json,
  _value,
) {
  IntlResult::Unsupported
}

///|
/// Host-facing evaluation error (uncaught JS exception or uncatchable sandbox limit).
#derive(Eq, Debug)
pub suberror JsError {
  JsError(message~ : String, terminated~ : Bool)
}
