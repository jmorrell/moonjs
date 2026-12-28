// ES2025 Iterator constructor, Iterator.from, Iterator.concat, and Iterator.prototype helpers.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_iterator.blood.

///|
const F_ITERATOR_LIB : UInt32 = 119U

///|
fn Runtime::iter_direct(self : Runtime, v : Value) -> Iter raise Throw {
  if !v.is_object() {
    raise self.type_error("Iterator must be an object")
  }
  { object: v, next: self.get(v, sym_next) }
}

///|
fn Runtime::install_helpers(self : Runtime) -> Unit {
  let m = self.add_mod({ f: helper_dispatch })
  let p = self.proto(P_ITERATOR)
  let ctor = self.new_ctor(m, 0U, "Iterator", 0U, p)
  self.set_intrinsic(F_ITERATOR_LIB, ctor)
  self.define_global("Iterator", ctor)
  self.install(ctor, m, [
    def_method("from", 1U, len=1U),
    def_method("concat", 7U),
  ])
  self.install(p, m, [
    def_method("map", 2U, len=1U),
    def_method("filter", 3U, len=1U),
    def_method("take", 4U, len=1U),
    def_method("drop", 5U, len=1U),
    def_method("flatMap", 6U, len=1U),
    def_method("reduce", 8U, len=1U),
    def_method("toArray", 9U),
    def_method("forEach", 10U, len=1U),
    def_method("some", 11U, len=1U),
    def_method("every", 12U, len=1U),
    def_method("find", 13U, len=1U),
    def_getter("constructor", 14U),
    def_setter("constructor", 15U),
    def_getter("@@toStringTag", 16U),
    def_setter("@@toStringTag", 17U),
    def_method("@@dispose", 18U),
  ])
  self.install_more_helpers(m, p, ctor)
  let helper = self.proto(P_ITERATOR_HELPER)
  self.change_proto(helper.ix(), p.ix())
  self.set_tag(helper, "Iterator Helper")
  self.install(helper, m, [
    def_method("next", 19U),
    def_method("return", 20U),
  ])
  let wrap = self.proto(P_WRAP_ITERATOR)
  self.change_proto(wrap.ix(), p.ix())
  self.install(wrap, m, [
    def_method("next", 21U),
    def_method("return", 22U),
  ])
}

///|
fn helper_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let value = try {
    rt.iterator_helper(id, { base, argc })
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = value
  true
}

///|
fn Runtime::iter_flattenable(
  self : Runtime,
  x : Value,
  strings : Bool,
) -> Iter raise Throw {
  if !x.is_object() && !(strings && x.is_string()) {
    raise self.type_error("Not an iterable object")
  }
  let method_fn = self.get_method(x, sym_at_iterator)
  let obj = if method_fn.is_undefined() {
    x
  } else {
    self.call(method_fn, x, [])
  }
  self.iter_direct(obj)
}

///|
fn Runtime::helper_arg(
  self : Runtime,
  id : UInt32,
  x : Value,
) -> Value raise Throw {
  if id == 4U || id == 5U {
    let n = self.to_number(x)
    let count = @num.to_integer(n)
    if n != n ||
      count < 0.0 ||
      (n != @num.inf && count > 9007199254740991.0) {
      raise self.range_error("Invalid iterator limit")
    }
    return Value::num(count)
  }
  if id != 9U && !self.is_callable(x) {
    raise self.type_error("Callback is not callable")
  }
  x
}

///|
fn Runtime::iterator_helper(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let this = self.this_val(a)
  let x = self.arg(a, 0U)
  if id == 0U {
    if self.new_target.is_undefined() || self.new_target == self.callee(a) {
      raise self.type_error("Iterator is abstract")
    }
    let p = self.proto_from_new_target(P_ITERATOR)
    return self.new_object_with(p, CLASS_OBJECT, 0U)
  }
  if id == 1U {
    let it = self.iter_flattenable(x, true)
    if self.ordinary_instance(self.proto(F_ITERATOR_LIB), it.object) ==
      val_true {
      return it.object
    }
    return self.new_state_object(
      self.proto(P_WRAP_ITERATOR),
      STATE_WRAP_ITERATOR,
      [it.object, it.next],
    )
  }
  if id == 7U {
    let list = self.new_list(2U * a.argc + 1U)
    self.list_set(list, 0U, Value::raw(a.argc.to_uint64()))
    let saved_top = self.top
    let _ = self.push(Value::cell(list))
    {
      errdefer {
        self.top = saved_top
      }
      for i = 0U; i < a.argc; i = i + 1U {
        self.poll()
        let item = self.arg(a, i)
        if !item.is_object() {
          raise self.type_error("Expected iterable object")
        }
        let method_fn = self.get_method(item, sym_at_iterator)
        if method_fn.is_undefined() {
          raise self.type_error("Expected iterable")
        }
        self.list_set(list, 1U + 2U * i, item)
        self.list_set(list, 2U + 2U * i, method_fn)
      }
    }
    self.top = saved_top
    return self.make_helper(
      id,
      { object: val_undefined, next: val_undefined },
      Value::cell(list),
    )
  }
  if id == 14U {
    return self.proto(F_ITERATOR_LIB)
  }
  if id == 16U {
    return self.str("Iterator")
  }
  if id == 15U || id == 17U {
    if !this.is_object() || this == self.proto(P_ITERATOR) {
      raise self.type_error("Read-only property")
    }
    let k = if id == 15U { sym_constructor } else { sym_at_to_string_tag }
    if self.get_own(this.ix(), k) is Some(_) {
      self.set(this, k, x)
    } else {
      self.create(this, k, x)
    }
    return val_undefined
  }
  if id == 18U {
    let f = self.get_method(this, sym_return)
    if !f.is_undefined() {
      let _ = self.call(f, this, [])
    }
    return val_undefined
  }
  if id >= HELP_INCLUDES {
    return self.more_helpers(id, this, x, self.arg(a, 1U))
  }
  if id >= 21U {
    if !self.is_state(this, STATE_WRAP_ITERATOR) {
      raise self.type_error("Invalid wrapper receiver")
    }
    let obj = self.hidden(this, 1U)
    if id == 21U {
      return self.call(self.hidden(this, 2U), obj, [])
    }
    let f = self.get_method(obj, sym_return)
    if f.is_undefined() {
      return self.iter_result(val_undefined, true)
    }
    return self.call(f, obj, [])
  }
  if id >= 19U {
    return self.helper_resume(this, id == 20U)
  }
  if !this.is_object() {
    raise self.type_error("Expected an iterator object")
  }
  let arg = {
    errdefer {
      self.close_after_throw({ object: this, next: val_undefined })
    }
    self.helper_arg(id, x)
  }
  let it = self.iter_direct(this)
  if id <= 6U {
    return self.make_helper(id, it, arg)
  }
  self.consume_iterator(
    it,
    id,
    arg,
    if a.argc > 1U { self.arg(a, 1U) } else { val_empty },
  )
}

///|
fn Runtime::consume_iterator(
  self : Runtime,
  it : Iter,
  id : UInt32,
  cb : Value,
  initial : Value,
) -> Value raise Throw {
  let mut acc = if id == 9U { self.new_array([]) } else { initial }
  let mut i : UInt64 = 0UL
  let saved_top = self.top
  let _ = self.push(it.object)
  let _ = self.push(it.next)
  let acc_slot = self.push(acc)
  let item = self.push(val_undefined)
  let result : Value = {
    errdefer {
      self.top = saved_top
    }
    let mut early : Value? = None
    while true {
      self.poll()
      match self.step(it) {
        None => break
        Some(x) => {
          let idx = Value::uint(i)
          i = i + 1UL
          if id == 9U {
            {
              errdefer {
                self.close_after_throw(it)
              }
              self.array_push_checked(acc, x)
            }
            continue
          }
          if id == 8U && acc.is_empty() {
            acc = x
            self.stack[u32i(acc_slot)] = acc
            continue
          }
          let v = {
            errdefer {
              self.close_after_throw(it)
            }
            self.stack[u32i(item)] = x
            if id == 8U {
              self.call_rooted(cb, val_undefined, [acc, x, idx])
            } else {
              self.call_rooted(cb, val_undefined, [x, idx])
            }
          }
          if id == 8U {
            acc = v
            self.stack[u32i(acc_slot)] = acc
          }
          if id >= 11U && self.truthy(v) == (id != 12U) {
            self.close_iter(it)
            early = Some(if id == 13U { x } else { Value::bool(id == 11U) })
            break
          }
        }
      }
    }
    match early {
      Some(v) => v
      None => {
        if id == 8U && acc.is_empty() {
          raise self.type_error("Reduce of empty iterator with no initial value")
        }
        if id <= 9U {
          acc
        } else if id == 11U || id == 12U {
          Value::bool(id == 12U)
        } else {
          val_undefined
        }
      }
    }
  }
  self.top = saved_top
  result
}

///|
/// Slots: kind, operation, outer record (2), callback/remaining/list,
/// index, active flatMap or concat inner record (2), execution state.
fn Runtime::make_helper(
  self : Runtime,
  id : UInt32,
  it : Iter,
  arg : Value,
) -> Value {
  self.new_state_object(self.proto(P_ITERATOR_HELPER), STATE_ITERATOR_HELPER, [
    Value::raw(id.to_uint64()),
    it.object,
    it.next,
    arg,
    Value::uint(0UL),
    val_undefined,
    val_undefined,
    Value::raw(0UL),
  ])
}

///|
fn Runtime::finish_helper_step(
  self : Runtime,
  o : Value,
  done : Bool,
) -> Unit {
  self.set_hidden(o, 8U, Value::raw(if done { 3UL } else { 2UL }))
  if done {
    for i = 2U; i < 8U; i = i + 1U {
      self.set_hidden(o, i, val_undefined)
    }
  }
}

///|
fn Runtime::helper_resume(
  self : Runtime,
  o : Value,
  closing : Bool,
) -> Value raise Throw {
  if !self.is_state(o, STATE_ITERATOR_HELPER) {
    raise self.type_error("Invalid iterator helper receiver")
  }
  let state = self.hidden(o, 8U).bits
  if state == 3UL {
    return self.iter_result(val_undefined, true)
  }
  if state == 1UL {
    raise self.type_error("Iterator helper already running")
  }
  self.set_hidden(
    o,
    8U,
    Value::raw(if closing && state == 0UL { 3UL } else { 1UL }),
  )
  let mut done = true
  let res : Result[Value, Throw] = try {
    let outer : Iter = {
      object: self.hidden(o, 2U),
      next: self.hidden(o, 3U),
    }
    if closing {
      if self.hidden(o, 1U).ix() >= HELP_ZIP {
        self.zip_close(self.hidden(o, 4U).ix())
      }
      let inner : Iter = {
        object: self.hidden(o, 6U),
        next: self.hidden(o, 7U),
      }
      if inner.object.is_object() {
        errdefer {
          if outer.object.is_object() {
            self.close_after_throw(outer)
          }
        }
        self.close_iter(inner)
      }
      if outer.object.is_object() {
        self.close_iter(outer)
      }
      Ok(self.iter_result(val_undefined, true))
    } else {
      match self.helper_advance(o, outer) {
        Some(x) => {
          done = false
          Ok(self.iter_result(x, false))
        }
        None => Ok(self.iter_result(val_undefined, true))
      }
    }
  } catch {
    e => Err(e)
  }
  self.finish_helper_step(o, done)
  match res {
    Ok(v) => v
    Err(e) => raise e
  }
}

///|
fn Runtime::helper_advance(
  self : Runtime,
  o : Value,
  it : Iter,
) -> Value? raise Throw {
  let id = self.hidden(o, 1U).ix()
  let arg = self.hidden(o, 4U)
  if id >= HELP_ZIP {
    errdefer {
      self.zip_after_throw(arg.ix())
    }
    return self.zip_next(arg.ix(), id == HELP_KEYED)
  }
  if id >= HELP_CHUNKS {
    return self.group_next(o, it, id, arg.ix())
  }
  if id == 4U {
    if arg.as_num() == 0.0 {
      self.close_iter(it)
      return None
    }
    self.set_hidden(o, 4U, Value::num(arg.as_num() - 1.0))
  } else if id == 5U {
    let mut n = arg.as_num()
    while n > 0.0 {
      self.poll()
      let step = self.call(it.next, it.object, [])
      if !step.is_object() {
        raise self.type_error("Iterator result must be an object")
      }
      let finished = self.get(step, sym_done)
      if self.truthy(finished) {
        return None
      }
      n = n - 1.0
    }
    self.set_hidden(o, 4U, Value::int(0))
  }
  while true {
    self.poll()
    let inner : Iter = {
      object: self.hidden(o, 6U),
      next: self.hidden(o, 7U),
    }
    if inner.object.is_object() {
      let next = {
        errdefer {
          if id == 6U {
            self.close_after_throw(it)
          }
        }
        self.step(inner)
      }
      if next is Some(_) {
        return next
      }
      self.set_hidden(o, 6U, val_undefined)
      self.set_hidden(o, 7U, val_undefined)
    }
    let idx = self.hidden(o, 5U)
    if id == 7U {
      let list = arg.ix()
      let i = idx.as_num().to_uint()
      if i >= self.list_get(list, 0U).ix() {
        return None
      }
      let obj = self.call(
        self.list_get(list, 2U + 2U * i),
        self.list_get(list, 1U + 2U * i),
        [],
      )
      let record = self.iter_direct(obj)
      self.set_hidden(o, 6U, record.object)
      self.set_hidden(o, 7U, record.next)
      self.set_hidden(o, 5U, Value::uint(i.to_uint64() + 1UL))
      continue
    }
    let x = match self.step(it) {
      Some(v) => v
      None => return None
    }
    if id == 4U || id == 5U {
      return Some(x)
    }
    self.set_hidden(o, 5U, Value::num(idx.as_num() + 1.0))
    let res : Value? = {
      errdefer {
        self.close_after_throw(it)
      }
      let v = self.call(arg, val_undefined, [x, idx])
      if id == 2U {
        Some(v)
      } else if id == 3U && self.truthy(v) {
        Some(x)
      } else if id == 6U {
        let record = self.iter_flattenable(v, false)
        self.set_hidden(o, 6U, record.object)
        self.set_hidden(o, 7U, record.next)
        None
      } else {
        None
      }
    }
    if res is Some(_) {
      return res
    }
  }
  None
}
