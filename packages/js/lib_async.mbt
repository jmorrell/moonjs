// AsyncIteratorPrototype, Async-from-Sync Iterator, and Array.fromAsync.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_async.blood.

///|
fn Runtime::install_lib_async(self : Runtime) -> Unit {
  let m = self.add_mod({ f: lib_async_dispatch })
  let ap = self.proto(P_ASYNC_ITERATOR)
  self.install(ap, m, [
    def_method("@@asyncIterator", 0U),
    def_method("@@asyncDispose", 1U),
  ])
  let p = self.proto(P_ASYNC_FROM_SYNC)
  self.change_proto(p.ix(), ap.ix())
  self.install(p, m, [
    def_method("next", 3U, len=1U),
    def_method("return", 4U, len=1U),
    def_method("throw", 5U, len=1U),
  ])
  self.install(self.proto(F_ARRAY), m, [def_method("fromAsync", 8U, len=1U)])
}

///|
fn lib_async_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let a : Args = { base, argc }
  let f = rt.callee(a)
  let m = rt.hidden(f, 0U).ix() & 4095U
  let x = rt.arg(a, 0U)
  if id == 0U {
    rt.ret = rt.this_val(a)
    return true
  }
  if id == 2U {
    rt.ret = val_undefined
    return true
  }
  if id == 6U {
    if rt.shapes[u32i(rt.shape_of(f.ix()))].hidden.to_uint() < 3U {
      return rt.threw(rt.new_error(P_TYPE_ERROR, "Invalid async unwrap state"))
    }
    rt.ret = rt.iter_result(x, rt.hidden(f, 2U) == val_true)
    return true
  }
  if id == 7U {
    if rt.shapes[u32i(rt.shape_of(f.ix()))].hidden.to_uint() < 3U {
      return rt.threw(rt.new_error(P_TYPE_ERROR, "Invalid async close state"))
    }
    let it : Iter = { object: rt.hidden(f, 2U), next: val_undefined }
    rt.close_after_throw(it)
    return rt.threw(x)
  }
  if id <= 5U {
    let promise = try {
      rt.async_iterator_op(m, id, a)
    } catch {
      Throw(v) => {
        if rt.terminated {
          return rt.threw(v)
        }
        let rejected = try {
          rt.new_promise_checked()
        } catch {
          Throw(e) => return rt.threw(e)
        }
        rt.reject(rejected, v)
        rejected
      }
    }
    rt.ret = promise
    return true
  }
  let state = if id == 8U {
    rt.new_list(11U)
  } else {
    if rt.shapes[u32i(rt.shape_of(f.ix()))].hidden.to_uint() < 3U {
      return rt.threw(rt.new_error(P_TYPE_ERROR, "Invalid Array.fromAsync state"))
    }
    let sv = rt.hidden(f, 2U)
    if !sv.is_cell() ||
      rt.kind_of(sv.ix()) != KIND_LIST ||
      rt.list_cap(sv.ix()) < 11U {
      return rt.threw(rt.new_error(P_TYPE_ERROR, "Invalid Array.fromAsync state"))
    }
    sv.ix()
  }
  if id == 8U {
    let p = try {
      rt.new_promise_checked()
    } catch {
      Throw(v) => return rt.threw(v)
    }
    rt.list_set(state, 0U, p)
    rt.list_set(state, 1U, Value::raw(m.to_uint64()))
    let saved_top = rt.top
    let _ = rt.push(Value::cell(state))
    try {
      rt.from_async_init(state, a)
    } catch {
      Throw(v) => {
        rt.top = saved_top
        if rt.terminated {
          return rt.threw(v)
        }
        rt.reject(p, v)
      }
    }
    rt.top = saved_top
    rt.ret = p
  } else {
    try {
      rt.from_async_continue(state, id, x)
    } catch {
      Throw(v) => {
        if rt.terminated {
          return rt.threw(v)
        }
        rt.from_async_fail(state, v)
      }
    }
    rt.ret = val_undefined
  }
  true
}

///|
/// Shared by Array.fromAsync and async iteration in the interpreter.
fn Runtime::async_from_sync(self : Runtime, it : Iter) -> Iter raise Throw {
  let o = self.new_state_object(
    self.proto(P_ASYNC_FROM_SYNC),
    STATE_ASYNC_FROM_SYNC,
    [it.object, it.next],
  )
  self.iter_direct(o)
}

///|
fn Runtime::async_iterate(self : Runtime, v : Value) -> Iter raise Throw {
  let method_fn = self.get_method(v, sym_at_async_iterator)
  if method_fn.is_undefined() {
    return self.async_from_sync(self.iterate(v))
  }
  let obj = self.call(method_fn, v, [])
  self.iter_direct(obj)
}

///|
fn Runtime::async_iterator_op(
  self : Runtime,
  m : UInt32,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let this = self.this_val(a)
  if id == 1U {
    let ret = self.get_method(this, sym_return)
    if ret.is_undefined() {
      return self.promise_of(val_undefined)
    }
    let result = self.call(ret, this, [])
    let p = self.promise_of(result)
    let unwrap = self.new_native(m, 2U, "", 1U)
    return self.then(p, unwrap, val_undefined)
  }
  if !self.is_state(this, STATE_ASYNC_FROM_SYNC) {
    raise self.type_error("Invalid async iterator receiver")
  }
  let o = self.hidden(this, 1U)
  let value = self.arg(a, 0U)
  let mut f = self.hidden(this, 2U)
  if id != 3U {
    f = self.get_method(o, if id == 4U { sym_return } else { sym_throw })
    if f.is_undefined() {
      if id == 4U {
        return self.promise_of(self.iter_result(value, true))
      }
      self.close_iter({ object: o, next: val_undefined })
      raise self.type_error("Iterator has no throw method")
    }
  }
  let result = if a.argc == 0U {
    self.call(f, o, [])
  } else {
    self.call(f, o, [value])
  }
  if !result.is_object() {
    raise self.type_error("Expected iterator result object")
  }
  let flag = self.get(result, sym_done)
  let done = self.truthy(flag)
  let v = self.get(result, sym_value)
  let close = !done && id != 4U
  let promise = try {
    self.promise_of(v)
  } catch {
    Throw(e) => {
      if close {
        self.close_after_throw({ object: o, next: val_undefined })
      }
      raise Throw(e)
    }
  }
  let unwrap = self.new_native_with(m, 6U, "", 1U, [Value::bool(done)])
  let reject = if close {
    self.new_native_with(m, 7U, "", 1U, [o])
  } else {
    val_undefined
  }
  self.then(promise, unwrap, reject)
}

///|
/// Continuation list: result promise, native module, destination, input
/// object, next (val_empty for array-like), length, index, mapper, receiver,
/// close-on-abrupt flag and original rejection while awaiting return().
fn Runtime::from_async_init(
  self : Runtime,
  s : UInt32,
  a : Args,
) -> Unit raise Throw {
  let ctor = self.this_val(a)
  let src = self.arg(a, 0U)
  let mapper = self.arg(a, 1U)
  if !mapper.is_undefined() && !self.is_callable(mapper) {
    raise self.type_error("Invalid mapper")
  }
  self.list_set(s, 7U, mapper)
  self.list_set(s, 8U, self.arg(a, 2U))
  self.list_set(s, 6U, Value::int(0))
  let mut method_fn = self.get_method(src, sym_at_async_iterator)
  let sync = method_fn.is_undefined()
  if sync {
    method_fn = self.get_method(src, sym_at_iterator)
  }
  if method_fn.is_undefined() {
    let obj = self.to_object(src)
    let n = self.length_of(obj)
    let dest = if self.is_constructor(ctor) {
      self.construct(ctor, [Value::uint(n)])
    } else {
      if n > 0xFFFF_FFFFUL {
        raise self.range_error("Invalid array length")
      }
      self.new_array_sized(n.to_uint())
    }
    self.list_set(s, 2U, dest)
    self.list_set(s, 3U, obj)
    self.list_set(s, 5U, Value::uint(n))
  } else {
    let dest = if self.is_constructor(ctor) {
      self.construct(ctor, [])
    } else {
      self.new_array([])
    }
    let obj = self.call(method_fn, src, [])
    let mut it = self.iter_direct(obj)
    if sync {
      it = self.async_from_sync(it)
    }
    self.list_set(s, 2U, dest)
    self.list_set(s, 3U, it.object)
    self.list_set(s, 4U, it.next)
  }
  self.from_async_step(s)
}

///|
fn Runtime::from_async_await(
  self : Runtime,
  s : UInt32,
  value : Value,
  id : UInt32,
) -> Unit raise Throw {
  let m = self.list_get(s, 1U).ix()
  let p = self.promise_of(value)
  let yes = self.new_native_with(m, id, "", 1U, [Value::cell(s)])
  let no = if id == 13U {
    yes
  } else {
    self.new_native_with(m, 12U, "", 1U, [Value::cell(s)])
  }
  let _ = self.then(p, yes, no)
}

///|
fn Runtime::from_async_step(self : Runtime, s : UInt32) -> Unit raise Throw {
  self.poll()
  let obj = self.list_get(s, 3U)
  let next = self.list_get(s, 4U)
  let index = self.list_get(s, 6U).as_num().to_uint64()
  if !next.is_empty() {
    if index >= 9007199254740991UL {
      self.list_set(s, 9U, val_true)
      raise self.type_error("Too many iterator results")
    }
    let v = self.call(next, obj, [])
    self.from_async_await(s, v, 9U)
  } else if index < self.list_get(s, 5U).as_num().to_uint64() {
    let k = self.key_at(index)
    let v = self.get(obj, k)
    self.from_async_await(s, v, 10U)
  } else {
    self.from_async_finish(s)
  }
}

///|
fn Runtime::from_async_finish(self : Runtime, s : UInt32) -> Unit raise Throw {
  let dest = self.list_get(s, 2U)
  self.set(dest, sym_length, self.list_get(s, 6U))
  self.resolve(self.list_get(s, 0U), dest)
}

///|
fn Runtime::from_async_continue(
  self : Runtime,
  s : UInt32,
  id : UInt32,
  x : Value,
) -> Unit raise Throw {
  if id == 13U {
    self.reject(self.list_get(s, 0U), self.list_get(s, 10U))
    return
  }
  if id == 12U {
    raise Throw(x)
  }
  let mut v = x
  if id == 9U {
    if !v.is_object() {
      raise self.type_error("Expected iterator result object")
    }
    let done = self.get(v, sym_done)
    if self.truthy(done) {
      self.from_async_finish(s)
      return
    }
    v = self.get(v, sym_value)
    self.list_set(s, 9U, val_true)
  }
  let idx = self.list_get(s, 6U)
  let mapper = self.list_get(s, 7U)
  if id != 11U && !mapper.is_undefined() {
    let mapped = self.call(mapper, self.list_get(s, 8U), [v, idx])
    self.from_async_await(s, mapped, 11U)
    return
  }
  let idx_u64 = idx.as_num().to_uint64()
  let dest = self.list_get(s, 2U)
  if self.class_of(dest) == CLASS_ARRAY {
    self.check_array_len(idx_u64 + 1UL)
  }
  let k = self.key_at(idx_u64)
  self.create(dest, k, v)
  self.list_set(s, 9U, val_false)
  self.list_set(s, 6U, Value::num(idx.as_num() + 1.0))
  self.from_async_step(s)
}

///|
fn Runtime::from_async_fail(
  self : Runtime,
  s : UInt32,
  reason : Value,
) -> Unit {
  if self.list_get(s, 9U) == val_true {
    let obj = self.list_get(s, 3U)
    let method_fn = try {
      self.get_method(obj, sym_return)
    } catch {
      _ => val_undefined
    }
    if !method_fn.is_undefined() {
      self.list_set(s, 10U, reason)
      let ok = try {
        let v = self.call(method_fn, obj, [])
        self.from_async_await(s, v, 13U)
        true
      } catch {
        _ => false
      }
      if ok {
        return
      }
    }
  }
  self.reject(self.list_get(s, 0U), reason)
}
