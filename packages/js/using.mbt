// Explicit Resource Management: `using` and `await using` runtime resource stack.
// Ported from .upstream/blood-browser/pkg/engine/js/using.blood.

///|
// The compiler gives each scope with resources one cleanup handler and a
// list head in a register. Each node snapshots the method, not just its
// receiver. Both the list and the pending completion survive suspensions.
fn Runtime::acquire_resource(
  self : Runtime,
  head : Value,
  v : Value,
  is_async : Bool,
) -> Value raise Throw {
  let mut method_fn = val_undefined
  let mut mode : UInt64 = if is_async { 1UL } else { 0UL }
  if v.is_nullish() {
    if !is_async {
      return head
    }
  } else {
    if !v.is_object() {
      raise self.type_error("Resource is not an object")
    }
    if is_async {
      method_fn = self.get_method(v, sym_at_async_dispose)
    }
    if method_fn.is_undefined() {
      method_fn = self.get_method(v, sym_at_dispose)
      if method_fn.is_undefined() {
        raise self.type_error("Missing dispose method")
      }
      if is_async {
        mode = 2UL
      }
    }
  }
  let node = self.new_list(4U)
  self.list_set(node, 0U, head)
  self.list_set(node, 1U, Value::raw(mode))
  self.list_set(node, 2U, v)
  self.list_set(node, 3U, method_fn)
  Value::cell(node)
}

///|
// The second register is false before an await, true after, and undefined
// for an empty async resource that still needs a turn. Consecutive empty
// resources can share one await. val_empty means the whole stack is drained.
fn Runtime::dispose_next(
  self : Runtime,
  head_reg : UInt32,
) -> Value raise Throw {
  let at = u32i(head_reg)
  let flag_at = u32i(head_reg + 1U)
  while self.stack[at].is_cell() {
    self.poll()
    let list = self.stack[at].ix()
    if self.kind_of(list) != KIND_LIST || self.list_cap(list) < 4U {
      raise self.type_error("Invalid disposal resource list")
    }
    let mode = self.list_get(list, 1U).bits
    if mode == 0UL && self.stack[flag_at].is_undefined() {
      self.stack[flag_at] = val_false
      return val_undefined
    }
    let receiver = self.list_get(list, 2U)
    let method_fn = self.list_get(list, 3U)
    self.stack[at] = self.list_get(list, 0U)
    if method_fn.is_undefined() {
      if self.stack[flag_at] == val_false {
        self.stack[flag_at] = val_undefined
      }
      continue
    }
    if mode == 2UL {
      // Async wrapper for a synchronous method: ignore its result,
      // but convert any exception into a rejection.
      self.stack[flag_at] = val_true
      let rejected : Value? = try {
        let _ = self.call(method_fn, receiver, [])
        None
      } catch {
        Throw(v) => {
          if self.terminated {
            raise Throw(v)
          }
          let p = self.new_promise_checked()
          self.reject(p, v)
          Some(p)
        }
      }
      match rejected {
        Some(p) => return p
        None => return val_undefined
      }
    }
    let v = self.call(method_fn, receiver, [])
    if mode == 1UL {
      self.stack[flag_at] = val_true
      return v
    }
  }
  if self.stack[flag_at].is_undefined() {
    self.stack[flag_at] = val_true
    return val_undefined
  }
  val_empty
}
