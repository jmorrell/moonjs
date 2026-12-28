// Extended Iterator helpers: includes, join, chunks, windows, and zip registration.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_iterator_more.blood.

///|
const HELP_INCLUDES : UInt32 = 23U

///|
const HELP_JOIN : UInt32 = 24U

///|
const HELP_CHUNKS : UInt32 = 25U

///|
const HELP_WINDOWS : UInt32 = 26U

///|
const HELP_ZIP : UInt32 = 27U

///|
const HELP_KEYED : UInt32 = 28U

///|
fn Runtime::install_more_helpers(
  self : Runtime,
  m : UInt32,
  p : Value,
  ctor : Value,
) -> Unit {
  self.install(p, m, [
    def_method("includes", HELP_INCLUDES, len=1U),
    def_method("join", HELP_JOIN, len=1U),
    def_method("chunks", HELP_CHUNKS, len=1U),
    def_method("windows", HELP_WINDOWS, len=1U),
  ])
  self.install(ctor, m, [
    def_method("zip", HELP_ZIP, len=1U),
    def_method("zipKeyed", HELP_KEYED, len=1U),
  ])
}

///|
fn Runtime::extra_helper_arg(
  self : Runtime,
  id : UInt32,
  x : Value,
  y : Value,
) -> Value raise Throw {
  if id == HELP_JOIN {
    return if x.is_undefined() {
      self.str_unit(44U)
    } else {
      self.to_string(x)
    }
  }
  let skip = id == HELP_INCLUDES
  let arg = if skip { y } else { x }
  if skip && arg.is_undefined() {
    return Value::int(0)
  }
  if !arg.is_number() {
    raise self.type_error("Expected a numeric count")
  }
  let n = arg.as_num()
  if @num.to_integer(n) != n || (!skip && (n == @num.inf || n == @num.neg_inf)) {
    raise self.type_error("Expected an integral count")
  }
  if skip {
    if n < 0.0 || (n != @num.inf && n > 9007199254740991.0) {
      raise self.range_error("Invalid skip count")
    }
    return arg
  }
  if n < 1.0 || n > 4294967295.0 {
    raise self.range_error("Invalid group size")
  }
  let mut partial = id == HELP_CHUNKS
  if id == HELP_WINDOWS && !y.is_undefined() {
    if !y.is_string() {
      raise self.type_error("Invalid undersized option")
    }
    let mode = self.to_mbt_string(y)
    partial = mode == "allow-partial"
    if !partial && mode != "only-full" {
      raise self.type_error("Invalid undersized option")
    }
  }
  let list = self.new_list(3U)
  self.list_set(list, 0U, arg)
  self.list_set(list, 1U, Value::bool(partial))
  Value::cell(list)
}

///|
fn Runtime::more_helpers(
  self : Runtime,
  id : UInt32,
  o : Value,
  x : Value,
  y : Value,
) -> Value raise Throw {
  if id >= HELP_ZIP {
    return self.make_zip(id, x, y)
  }
  if !o.is_object() {
    raise self.type_error("Iterator must be an object")
  }
  let arg = {
    errdefer {
      self.close_after_throw({ object: o, next: val_undefined })
    }
    self.extra_helper_arg(id, x, y)
  }
  let it = self.iter_direct(o)
  if id >= HELP_CHUNKS {
    return self.make_helper(id, it, arg)
  }
  if id == HELP_INCLUDES {
    let mut n = arg.as_num()
    while n > 0.0 {
      self.poll()
      if !self.iter_step_only(it) {
        return val_false
      }
      n = n - 1.0
    }
    while true {
      self.poll()
      match self.step(it) {
        None => break
        Some(v) =>
          if self.same_value_zero(v, x) {
            self.close_iter(it)
            return val_true
          }
      }
    }
    return val_false
  }
  let mut first = true
  let buf = StrBuf::new()
  let max_s = self.max_allowed_string_len()
  let half_heap = self.heap_limit / 2UL
  let max_len = if max_s < half_heap { max_s } else { half_heap }
  let sep_len = self.str_len(arg).to_uint64()
  while true {
    self.poll()
    match self.step(it) {
      None => break
      Some(v) => {
        if !first {
          if buf.len().to_uint64() + sep_len > max_len {
            self.close_after_throw(it)
            raise self.range_error("Invalid string length")
          }
          buf.push_value(self, arg)
        }
        first = false
        if !v.is_nullish() {
          let s = {
            errdefer {
              self.close_after_throw(it)
            }
            self.to_string(v)
          }
          if buf.len().to_uint64() + self.str_len(s).to_uint64() > max_len {
            self.close_after_throw(it)
            raise self.range_error("Invalid string length")
          }
          buf.push_value(self, s)
        }
      }
    }
  }
  self.build_str(buf)
}

///|
fn Runtime::iter_step_only(self : Runtime, it : Iter) -> Bool raise Throw {
  let v = self.call(it.next, it.object, [])
  if !v.is_object() {
    raise self.type_error("Iterator result must be an object")
  }
  let done = self.get(v, sym_done)
  !self.truthy(done)
}

///|
/// Grow only as input arrives: a size of 2^32 - 1 is legal even on
/// tiny iterators. Never share a window's mutable elements with the caller.
fn Runtime::group_next(
  self : Runtime,
  o : Value,
  it : Iter,
  id : UInt32,
  s : UInt32,
) -> Value? raise Throw {
  if it.object.is_undefined() {
    return None
  }
  let n = self.list_get(s, 0U).as_num().to_uint()
  let mut buf = self.list_get(s, 2U)
  if !buf.is_object() {
    buf = self.new_array([])
  }
  let full = self.array_len(buf.ix()) == n
  let saved_top = self.top
  let _ = self.push(buf)
  let filled = {
    errdefer {
      self.top = saved_top
    }
    let mut reached = false
    while true {
      self.poll()
      let v = match self.step(it) {
        Some(x) => x
        None => {
          self.set_hidden(o, 2U, val_undefined)
          break
        }
      }
      if full {
        let elems = self.elems(buf.ix())
        let start = u32i(elems + 1U)
        if n > 1U {
          let shift = u32i(n - 1U)
          let mut k = 0
          while k < shift {
            let chunk = if shift - k > 1024 { 1024 } else { shift - k }
            self.poll_work(((chunk + 7) / 8).to_uint64())
            for j = 0; j < chunk; j = j + 1 {
              self.heap[start + k + j] = self.heap[start + 1 + k + j]
            }
            k = k + chunk
          }
        }
        self.list_set(elems, n - 1U, v)
      } else {
        self.array_push_checked(buf, v)
      }
      if self.array_len(buf.ix()) == n {
        reached = true
        break
      }
    }
    reached
  }
  self.top = saved_top
  if !filled {
    if !full &&
      self.list_get(s, 1U) == val_true &&
      self.array_len(buf.ix()) > 0U {
      return Some(buf)
    }
    return None
  }
  if id == HELP_CHUNKS {
    return Some(buf)
  }
  self.list_set(s, 2U, buf)
  let out = self.new_array_sized(n)
  if self.elems(out.ix()) == 0U {
    self.set_elems(out.ix(), self.new_list(n))
  }
  let dst = u32i(self.elems(out.ix()) + 1U)
  let src = u32i(self.elems(buf.ix()) + 1U)
  let count = u32i(n)
  let mut k = 0
  while k < count {
    let chunk = if count - k > 1024 { 1024 } else { count - k }
    self.poll_work(((chunk + 7) / 8).to_uint64())
    for j = 0; j < chunk; j = j + 1 {
      self.heap[dst + k + j] = self.heap[src + k + j]
    }
    k = k + chunk
  }
  Some(out)
}
