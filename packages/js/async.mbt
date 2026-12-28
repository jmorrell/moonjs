// Async functions, async generators, await suspension, and async yield* delegation.
// Ported from .upstream/blood-browser/pkg/engine/js/async.blood.

///|
// Ordinary async functions have one capability for their whole life.
// Async generators instead have a FIFO of {promise, mode, input, next}.
// Only the head request runs, including across nested awaits.
const G_HEAD : UInt32 = 8U

///|
const G_TAIL : UInt32 = 9U

///|
const G_RETURNING : UInt32 = 10U

///|
fn Runtime::start_async(self : Runtime) -> Value raise Throw {
  let p = self.new_promise_checked()
  let g = self.new_object_with(val_null, CLASS_GENERATOR, 10U)
  self.set_hidden(g, G_STATE, Value::raw(G_RUNNING.to_uint64()))
  self.set_hidden(g, G_PROMISE, p)
  self.set_hidden(g, 8U, Value::raw(0UL))
  self.set_hidden(g, 9U, Value::raw(0UL))
  g
}

///|
fn Runtime::await_input(
  self : Runtime,
  g : Value,
  v : Value,
) -> Unit raise Throw {
  if !v.is_object() {
    self.check_job_capacity(1)
    self.enqueue_reaction(g, val_undefined, v, false)
    return
  }
  // PromiseResolve can run a then getter before the temporary wrapper
  // has been recorded anywhere in the heap.
  self.no_gc = self.no_gc + 1U
  let p = {
    errdefer {
      self.no_gc = self.no_gc - 1U
    }
    self.promise_of(v)
  }
  self.react(p, val_undefined, val_undefined, g)
  self.no_gc = self.no_gc - 1U
}

///|
fn Runtime::resume_async(
  self : Runtime,
  g : Value,
  v : Value,
  rejected : Bool,
) -> Unit raise Throw {
  let mut mode = if rejected { val_false } else { val_undefined }
  if self.hidden(g, G_ASYNC).is_undefined() {
    let mid_raw = self.hidden(g, 8U).bits
    if mid_raw != 0UL {
      if mid_raw > 0xFFFF_FFFFUL {
        self.finish_generator(g)
        return
      }
      let mid = (mid_raw - 1UL).to_uint()
      let gen = self.hidden(g, 9U).bits
      if mid >= i2u32(self.modules.entries.length()) ||
        self.modules.entries[u32i(mid)].eval_gen != gen {
        self.finish_generator(g)
        return
      }
    }
    let _ = self.resume_frame(g, mode, v)
  } else {
    if self.hidden(g, G_RETURNING) == val_true {
      self.set_hidden(g, G_RETURNING, val_false)
      if !rejected {
        mode = val_true
      }
    }
    self.no_gc = self.no_gc + 1U
    {
      errdefer {
        self.no_gc = self.no_gc - 1U
      }
      self.drain_generator(g, true, mode, v)
    }
    self.no_gc = self.no_gc - 1U
  }
}

///|
fn Runtime::enqueue_generator(
  self : Runtime,
  g : Value,
  id : UInt32,
  x : Value,
) -> Value raise Throw {
  let p = self.new_promise_checked()
  if self.class_of(g) != CLASS_GENERATOR ||
    self.hidden(g, G_ASYNC) != val_true {
    let e = self.new_error(P_TYPE_ERROR, "Not an AsyncGenerator")
    self.reject(p, e)
    return p
  }
  let mode = if id == 0U { val_undefined } else { Value::bool(id == 1U) }
  let request = self.new_list(4U)
  self.list_set(request, 0U, p)
  self.list_set(request, 1U, mode)
  self.list_set(request, 2U, x)
  let tail = self.hidden(g, G_TAIL)
  self.set_hidden(g, G_TAIL, Value::cell(request))
  if tail.is_cell() {
    self.list_set(tail.ix(), 3U, Value::cell(request))
  } else {
    self.set_hidden(g, G_HEAD, Value::cell(request))
    self.drain_generator(g, false, val_undefined, val_undefined)
  }
  p
}

///|
fn Runtime::drain_generator(
  self : Runtime,
  g : Value,
  resumed : Bool,
  mode : Value,
  x : Value,
) -> Unit raise Throw {
  let mut sent = x
  let mut kind = mode
  let mut ready = resumed
  while self.hidden(g, G_HEAD).is_cell() {
    self.poll()
    let head = self.hidden(g, G_HEAD).ix()
    if self.kind_of(head) != KIND_LIST || self.list_cap(head) < 4U {
      raise self.type_error("Invalid async generator request queue")
    }
    let p = self.list_get(head, 0U)
    if self.class_of(p) != CLASS_PROMISE {
      raise self.type_error("Invalid async generator request promise")
    }
    let state = self.hidden(g, G_STATE).ix()
    if !ready {
      kind = self.list_get(head, 1U)
      sent = self.list_get(head, 2U)
      if kind == val_true {
        self.set_hidden(g, G_RETURNING, val_true)
        let awaited : Result[Unit, Throw] = try {
          self.await_input(g, sent)
          Ok(())
        } catch {
          Throw(v) => Err(Throw(v))
        }
        match awaited {
          Ok(_) => return
          Err(Throw(v)) => {
            if self.terminated {
              raise Throw(v)
            }
            self.set_hidden(g, G_RETURNING, val_false)
            kind = val_false
            sent = v
          }
        }
      }
    }
    ready = false
    let mut result = val_undefined
    let mut is_err = false
    if state == G_DONE || (state == G_START && !kind.is_undefined()) {
      self.finish_generator(g)
      if !kind.is_undefined() {
        result = sent
      }
      is_err = kind == val_false
    } else {
      result = try {
        self.resume_frame(g, kind, sent)
      } catch {
        Throw(v) => {
          if self.terminated {
            raise Throw(v)
          }
          is_err = true
          v
        }
      }
      if self.hidden(g, G_STATE).ix() == G_AWAIT {
        return
      }
    }
    if is_err {
      self.reject(p, result)
    } else {
      let item = self.iter_result(result, self.hidden(g, G_STATE).ix() == G_DONE)
      self.resolve(p, item)
    }
    let next = self.list_get(head, 3U)
    self.set_hidden(g, G_HEAD, next)
    if !next.is_cell() {
      self.set_hidden(g, G_TAIL, val_undefined)
    }
  }
}

///|
// Async yield* awaits method results, not the value of an async iterator
// result. Missing throw requires AsyncIteratorClose before the TypeError.
fn Runtime::async_delegate(
  self : Runtime,
  state : Value,
  x : Value,
  mode_reg : UInt32,
) -> Value raise Throw {
  if !self.is_state_slots(state, 3U) {
    raise self.type_error("Invalid async delegation state")
  }
  let obj = self.hidden(state, 1U)
  let mode = self.stack[u32i(mode_reg)]
  self.stack[u32i(mode_reg + 1U)] = val_undefined
  if mode.is_undefined() {
    return self.call(self.hidden(state, 2U), obj, [x])
  }
  let f = self.get_method(
    obj,
    if mode == val_true { sym_return } else { sym_throw },
  )
  if !f.is_undefined() {
    return self.call(f, obj, [x])
  }
  self.stack[u32i(mode_reg + 1U)] = mode
  if mode == val_true {
    return x
  }
  let close_fn = self.get_method(obj, sym_return)
  if close_fn.is_undefined() {
    raise self.type_error("Missing throw method")
  }
  self.call(close_fn, obj, [])
}
