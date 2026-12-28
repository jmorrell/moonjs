// Iterator.zip and Iterator.zipKeyed.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_zip.blood.

///|
/// Iterator.zip and zipKeyed keep their iterator records in a traced
/// list: mode, count, then object, next, padding and key per input.
/// Exhausted iterators lose their object immediately.
const ZIP_SHORTEST : UInt32 = 0U

///|
const ZIP_LONGEST : UInt32 = 1U

///|
const ZIP_STRICT : UInt32 = 2U

///|
priv struct ZipBuf {
  mut list : UInt32
  root_slot : UInt32
}

///|
fn Runtime::zip_close(self : Runtime, s : UInt32) -> Unit raise Throw {
  let mut count = self.list_get(s, 1U).ix()
  let mut failure = val_empty
  while count > 0U {
    count = count - 1U
    let at = 2U + count * 4U
    let obj = self.list_get(s, at)
    if obj.is_undefined() {
      continue
    }
    self.list_set(s, at, val_undefined)
    try {
      self.close_iter({ object: obj, next: val_undefined })
    } catch {
      Throw(v) => {
        if self.terminated {
          raise Throw(v)
        }
        if failure.is_empty() {
          failure = v
        }
      }
    }
  }
  if !failure.is_empty() {
    raise Throw(failure)
  }
}

///|
fn Runtime::zip_push(
  self : Runtime,
  state : ZipBuf,
  x : Value,
  key : Value,
) -> Unit raise Throw {
  let n = self.list_get(state.list, 1U).ix()
  if n >= self.max_stack {
    raise self.range_error("Too many zip inputs")
  }
  let it = self.iter_flattenable(x, false)
  let at = 2U + 4U * n
  if at + 4U > self.list_cap(state.list) {
    state.list = self.grow_list(state.list, at * 2U + 4U)
    self.stack[u32i(state.root_slot)] = Value::cell(state.list)
  }
  let s = state.list
  self.list_set(s, at, it.object)
  self.list_set(s, at + 1U, it.next)
  self.list_set(s, at + 2U, val_undefined)
  self.list_set(s, at + 3U, key)
  self.list_set(s, 1U, Value::raw(n.to_uint64() + 1UL))
}

///|
fn Runtime::zip_inputs(
  self : Runtime,
  state : ZipBuf,
  keyed : Bool,
  input : Value,
  padding : Value,
) -> Unit raise Throw {
  if keyed {
    let keys = self.own_keys(input.ix())
    for i = 0; i < keys.length(); i = i + 1 {
      self.poll()
      let k = keys[i]
      match self.get_own(input.ix(), k) {
        None => continue
        Some(d) => {
          if (d.flags & ENUMERABLE) == 0U {
            continue
          }
          let v = self.get(input, k)
          if !v.is_undefined() {
            self.zip_push(state, v, self.key_value(k))
          }
        }
      }
    }
  } else {
    let it = self.iterate(input)
    while true {
      self.poll()
      match self.step(it) {
        None => break
        Some(v) => {
          errdefer {
            self.zip_after_throw(state.list)
            self.close_after_throw(it)
          }
          let n = self.list_get(state.list, 1U).ix()
          self.check_array_len(n.to_uint64() + 1UL)
          self.zip_push(state, v, val_undefined)
        }
      }
    }
  }
  if padding.is_undefined() {
    return
  }
  let s = state.list
  let count = self.list_get(s, 1U).ix()
  if keyed {
    for i = 0U; i < count; i = i + 1U {
      self.poll()
      let at = 2U + 4U * i
      let k = self.to_key(self.list_get(s, at + 3U))
      let v = self.get(padding, k)
      self.list_set(s, at + 2U, v)
    }
  } else {
    let it = self.iterate(padding)
    for i = 0U; i < count; i = i + 1U {
      self.poll()
      match self.step(it) {
        None => return
        Some(v) => self.list_set(s, 4U + 4U * i, v)
      }
    }
    self.close_iter(it)
  }
}

///|
fn Runtime::make_zip(
  self : Runtime,
  id : UInt32,
  input : Value,
  opts : Value,
) -> Value raise Throw {
  if !input.is_object() || (!opts.is_object() && !opts.is_undefined()) {
    raise self.type_error("Expected zip inputs and options")
  }
  let mut mode = ZIP_SHORTEST
  let mut padding = val_undefined
  if opts.is_object() {
    let v = self.get_str(opts, "mode")
    if !v.is_undefined() {
      if !v.is_string() {
        raise self.type_error("Invalid zip mode")
      }
      let name = self.to_mbt_string(v)
      if name == "longest" {
        mode = ZIP_LONGEST
      } else if name == "strict" {
        mode = ZIP_STRICT
      } else if name != "shortest" {
        raise self.type_error("Invalid zip mode")
      }
    }
    if mode == ZIP_LONGEST {
      padding = self.get_str(opts, "padding")
      if !padding.is_object() && !padding.is_undefined() {
        raise self.type_error("Invalid padding")
      }
    }
  }
  let s0 = self.new_list(10U)
  self.list_set(s0, 0U, Value::raw(mode.to_uint64()))
  self.list_set(s0, 1U, Value::raw(0UL))
  let saved_top = self.top
  let root_slot = self.push(Value::cell(s0))
  let state : ZipBuf = { list: s0, root_slot }
  let res : Result[Unit, Throw] = try {
    self.zip_inputs(state, id == HELP_KEYED, input, padding)
    Ok(())
  } catch {
    e => {
      self.zip_after_throw(state.list)
      Err(e)
    }
  }
  self.top = saved_top
  match res {
    Err(e) => raise e
    Ok(_) =>
      self.make_helper(
        id,
        { object: val_undefined, next: val_undefined },
        Value::cell(state.list),
      )
  }
}

///|
fn Runtime::zip_next(
  self : Runtime,
  s : UInt32,
  keyed : Bool,
) -> Value? raise Throw {
  let mode = self.list_get(s, 0U).ix()
  let count = self.list_get(s, 1U).ix()
  if !keyed {
    self.check_array_len(count.to_uint64())
  }
  let result = if keyed {
    self.new_object_with(val_null, CLASS_OBJECT, 0U)
  } else {
    self.new_array([])
  }
  let saved_top = self.top
  let _ = self.push(result)
  let mut check_done = false
  let mut any = false
  {
    errdefer {
      self.top = saved_top
    }
    for i = 0U; i < count; i = i + 1U {
      self.poll()
      let at = 2U + 4U * i
      let it : Iter = {
        object: self.list_get(s, at),
        next: self.list_get(s, at + 1U),
      }
      let mut v = self.list_get(s, at + 2U)
      if it.object.is_object() {
        // A failing step is not itself closed. In strict mode only
        // inspect done, not value, once the first iterator finishes.
        self.list_set(s, at, val_undefined)
        if check_done {
          if self.iter_step_only(it) {
            self.list_set(s, at, it.object)
            raise self.type_error("Unequal zip inputs")
          }
          continue
        }
        match self.step(it) {
          Some(value) => {
            self.list_set(s, at, it.object)
            v = value
            any = true
          }
          None =>
            if mode == ZIP_SHORTEST {
              self.zip_close(s)
              self.top = saved_top
              return None
            } else if mode == ZIP_STRICT {
              if i != 0U {
                raise self.type_error("Unequal zip inputs")
              }
              check_done = true
              continue
            }
        }
      }
      if keyed {
        let key = self.to_key(self.list_get(s, at + 3U))
        self.define_prop(result, key, v)
      } else {
        self.array_push_checked(result, v)
      }
    }
  }
  self.top = saved_top
  if any { Some(result) } else { None }
}

///|
/// As in close_after_throw, the caller is already propagating a throw.
fn Runtime::zip_after_throw(self : Runtime, s : UInt32) -> Unit {
  if self.terminated {
    return
  }
  let _ = try {
    self.zip_close(s)
  } catch {
    _ => ()
  }
}
