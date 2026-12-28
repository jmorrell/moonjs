// DisposableStack, AsyncDisposableStack, and SuppressedError chaining.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_disposable.blood.

///|
fn Runtime::install_disposable(self : Runtime) -> Unit {
  let m = self.add_mod({ f: disposable_dispatch })
  let offsets : ReadOnlyArray[UInt32] = [0U, 8U]
  for i = 0; i < offsets.length(); i = i + 1 {
    let offset = offsets[i]
    let sync = offset == 0U
    let p = self.proto(
      if sync { P_DISPOSABLE_STACK } else { P_ASYNC_DISPOSABLE_STACK },
    )
    let name = if sync { "DisposableStack" } else { "AsyncDisposableStack" }
    let ctor = self.new_ctor(m, offset, name, 0U, p)
    self.define_global(name, ctor)
    self.set_tag(p, name)
    self.install(p, m, [
      def_getter("disposed", offset + 1U),
      def_method("use", offset + 2U, len=1U),
      def_method("adopt", offset + 3U, len=2U),
      def_method("defer", offset + 4U, len=1U),
      def_method("move", offset + 5U),
    ])
    let f = self.new_native(
      m,
      offset + 6U,
      if sync { "dispose" } else { "disposeAsync" },
      0U,
    )
    self.define_flags(
      p,
      if sync { sym_dispose } else { sym_dispose_async },
      f,
      HIDDEN,
    )
    self.define_flags(
      p,
      if sync { sym_at_dispose } else { sym_at_async_dispose },
      f,
      HIDDEN,
    )
  }
}

///|
fn disposable_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let result = try {
    rt.disposable(id, { base, argc })
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = result
  true
}

///|
fn Runtime::suppress_disposal(
  self : Runtime,
  err : Value,
  prev : Value,
) -> Value {
  if prev.is_empty() {
    return err
  }
  let e = self.new_error(
    P_SUPPRESSED_ERROR,
    "An error was suppressed during disposal",
  )
  self.define_flags(e, sym_error, err, HIDDEN)
  self.define_flags(e, sym_suppressed, prev, HIDDEN)
  e
}

///|
fn Runtime::invoke_resource(self : Runtime, list : UInt32) -> Value raise Throw {
  let op = self.list_get(list, 1U).ix()
  let x = self.list_get(list, 2U)
  let f = self.list_get(list, 3U)
  if f.is_undefined() {
    return val_undefined
  }
  if op == 3U {
    return self.call(f, val_undefined, [x])
  }
  if op == 4U {
    return self.call(f, val_undefined, [])
  }
  let result = self.call(f, x, [])
  // Wrapped synchronous disposers discard the return value.
  if op == 7U { val_undefined } else { result }
}

///|
/// Async disposal swaps the stack into the continuation; another call
/// sees an already disposed stack and resolves independently.
fn Runtime::dispose_resume(
  self : Runtime,
  m : UInt32,
  p : Value,
  head : Value,
  err : Value,
  awaited : Bool,
) -> Unit raise Throw {
  let mut node = head
  let mut failure = err
  let mut empty_await = false
  let saved_top = self.top
  let _ = self.push(p)
  let node_slot = self.push(node)
  let fail_slot = self.push(failure)
  let list_slot = self.push(val_undefined)
  {
    errdefer {
      self.top = saved_top
    }
    while node.is_cell() {
      self.poll()
      let list = node.ix()
      self.stack[u32i(list_slot)] = node
      node = self.list_get(list, 0U)
      self.stack[u32i(node_slot)] = node
      if self.list_get(list, 3U).is_undefined() {
        empty_await = true
        continue
      }
      let res : Result[Value, Throw] = try {
        Ok(self.invoke_resource(list))
      } catch {
        Throw(v) => Err(Throw(v))
      }
      let value = match res {
        Ok(v) => v
        Err(Throw(v)) => {
          if self.terminated {
            raise Throw(v)
          }
          if self.list_get(list, 1U).ix() != 7U {
            failure = self.suppress_disposal(v, failure)
            self.stack[u32i(fail_slot)] = failure
            continue
          }
          let rejected = self.new_promise_checked()
          self.reject(rejected, v)
          rejected
        }
      }
      let wait_res : Result[Value, Throw] = try {
        Ok(self.promise_of(value))
      } catch {
        Throw(v) => Err(Throw(v))
      }
      let wait = match wait_res {
        Ok(w) => w
        Err(Throw(v)) => {
          if self.terminated {
            raise Throw(v)
          }
          failure = self.suppress_disposal(v, failure)
          self.stack[u32i(fail_slot)] = failure
          continue
        }
      }
      let yes = self.new_native_with(m, 16U, "", 1U, [p, node, failure])
      let no = self.new_native_with(m, 17U, "", 1U, [p, node, failure])
      let _ = self.then(wait, yes, no)
      self.top = saved_top
      return
    }
    if empty_await && !awaited {
      let cb = self.new_native_with(m, 16U, "", 1U, [p, node, failure])
      self.jobs.push({
        kind: JOB_CALL,
        a: cb,
        b: val_undefined,
        c: val_undefined,
        d: val_undefined,
        realm: self.realm,
      })
      self.top = saved_top
      return
    }
    if failure.is_empty() {
      self.resolve(p, val_undefined)
    } else {
      self.reject(p, failure)
    }
  }
  self.top = saved_top
}

///|
fn Runtime::disposable(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let o = self.this_val(a)
  let f = self.callee(a)
  let m = self.hidden(f, 0U).ix() & 4095U
  let x = self.arg(a, 0U)
  if id >= 16U {
    if self.shapes[u32i(self.shape_of(f.ix()))].hidden.to_uint() < 5U ||
      self.class_of(self.hidden(f, 2U)) != CLASS_PROMISE {
      raise self.type_error("Invalid async disposal continuation")
    }
    let mut failure = self.hidden(f, 4U)
    if id == 17U {
      failure = self.suppress_disposal(x, failure)
    }
    self.dispose_resume(m, self.hidden(f, 2U), self.hidden(f, 3U), failure, true)
    return val_undefined
  }
  let sync = id < 8U
  let state = if sync { STATE_DISPOSABLE } else { STATE_ASYNC_DISPOSABLE }
  let proto = if sync {
    P_DISPOSABLE_STACK
  } else {
    P_ASYNC_DISPOSABLE_STACK
  }
  let op = id & 7U
  if op == 0U {
    if self.new_target.is_undefined() {
      raise self.type_error("Disposable stack requires new")
    }
    let p = self.proto_from_new_target(proto)
    return self.new_state_object(p, state, [val_false, val_undefined])
  }
  if id == 14U {
    let p = self.new_promise_checked()
    if !self.is_state(o, state) {
      let e = self.new_error(P_TYPE_ERROR, "Invalid async stack receiver")
      self.reject(p, e)
    } else {
      let head = self.hidden(o, 2U)
      self.set_hidden(o, 1U, val_true)
      self.set_hidden(o, 2U, val_undefined)
      self.dispose_resume(m, p, head, val_empty, false)
    }
    return p
  }
  if !self.is_state(o, state) {
    raise self.type_error("Invalid disposable stack receiver")
  }
  if op == 1U {
    return self.hidden(o, 1U)
  }
  if self.hidden(o, 1U) == val_true {
    if op == 6U {
      return val_undefined
    }
    raise self.reference_error("Stack already disposed")
  }
  if op == 5U || op == 6U {
    let mut head = self.hidden(o, 2U)
    self.set_hidden(o, 1U, val_true)
    self.set_hidden(o, 2U, val_undefined)
    if op == 5U {
      return self.new_state_object(self.proto(proto), state, [val_false, head])
    }
    let mut failure = val_empty
    let saved_top = self.top
    let head_slot = self.push(head)
    let fail_slot = self.push(failure)
    {
      errdefer {
        self.top = saved_top
      }
      while head.is_cell() {
        self.poll()
        try {
          let _ = self.invoke_resource(head.ix())
        } catch {
          Throw(v) => {
            if self.terminated {
              raise Throw(v)
            }
            failure = self.suppress_disposal(v, failure)
            self.stack[u32i(fail_slot)] = failure
          }
        }
        head = self.list_get(head.ix(), 0U)
        self.stack[u32i(head_slot)] = head
      }
    }
    self.top = saved_top
    if !failure.is_empty() {
      raise Throw(failure)
    }
    return val_undefined
  }
  let mut method_fn = if op == 3U { self.arg(a, 1U) } else { x }
  let mut mode = op
  if op == 2U {
    if x.is_nullish() {
      if sync {
        return x
      }
      method_fn = val_undefined
    } else {
      if !x.is_object() {
        raise self.type_error("Resource is not an object")
      }
      method_fn = if sync {
        val_undefined
      } else {
        self.get_method(x, sym_at_async_dispose)
      }
      if method_fn.is_undefined() {
        method_fn = self.get_method(x, sym_at_dispose)
        if !sync {
          mode = 7U
        }
      }
      if method_fn.is_undefined() {
        raise self.type_error("Missing dispose method")
      }
    }
  } else if !self.is_callable(method_fn) {
    raise self.type_error("Disposer is not callable")
  }
  let list = self.new_list(4U)
  self.list_set(list, 0U, self.hidden(o, 2U))
  self.list_set(list, 1U, Value::raw(mode.to_uint64()))
  self.list_set(list, 2U, x)
  self.list_set(list, 3U, method_fn)
  self.set_hidden(o, 2U, Value::cell(list))
  if op == 4U { val_undefined } else { x }
}
