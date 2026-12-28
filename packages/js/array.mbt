// Array constructor and Array.prototype methods with SandboxLimits enforcement.
// Ported from .upstream/blood-browser/pkg/engine/js/array.blood.

///|
fn Runtime::install_array(self : Runtime) -> Unit {
  let m = self.add_mod({ f: array_dispatch })
  let p = self.proto(P_ARRAY)
  let ctor = self.new_ctor(m, 0U, "Array", 1U, p)
  self.set_intrinsic(F_ARRAY, ctor)
  self.define_global("Array", ctor)
  self.install(ctor, m, [
    def_method("isArray", 1U, len=1U),
    def_method("of", 2U),
    def_method("from", 3U, len=1U),
    def_getter("@@species", 4U),
  ])
  self.install(p, m, [
    def_method("toString", 5U),
    def_method("join", 6U, len=1U),
    def_method("push", 7U, len=1U),
    def_method("pop", 8U),
    def_method("slice", 9U, len=2U),
    def_method("at", 10U, len=1U),
    def_method("indexOf", 11U, len=1U),
    def_method("includes", 12U, len=1U),
    def_method("lastIndexOf", 13U, len=1U),
    def_method("fill", 14U, len=1U),
    def_method("concat", 15U, len=1U),
    def_method("reverse", 16U),
    def_method("shift", 17U),
    def_method("unshift", 18U, len=1U),
    def_method("sort", 19U, len=1U),
    def_method("map", 20U, len=1U),
    def_method("filter", 21U, len=1U),
    def_method("some", 22U, len=1U),
    def_method("every", 23U, len=1U),
    def_method("forEach", 24U, len=1U),
    def_method("find", 25U, len=1U),
    def_method("findIndex", 26U, len=1U),
    def_method("reduce", 27U, len=1U),
    def_method("reduceRight", 28U, len=1U),
    def_method("findLast", 29U, len=1U),
    def_method("findLastIndex", 30U, len=1U),
    def_method("splice", 31U, len=2U),
    def_method("copyWithin", 32U, len=2U),
    def_method("toSorted", 33U, len=1U),
    def_method("toReversed", 34U),
    def_method("with", 35U, len=2U),
    def_method("toSpliced", 36U, len=2U),
  ])
}

///|
fn array_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let result = try {
    rt.array_call(id, { base, argc })
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = result
  true
}

///|
fn Runtime::array_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let this = self.this_val(a)
  let x = self.arg(a, 0U)
  let y = self.arg(a, 1U)
  let z = self.arg(a, 2U)
  if id == 1U {
    return Value::bool(self.is_array(x))
  }
  if id == 4U {
    return this
  }
  if id == 2U && this != self.proto(F_ARRAY) {
    return self.lib_array_of(this, a)
  }
  if id == 0U || id == 2U {
    let proto = if id == 0U {
      self.proto_from_new_target(P_ARRAY)
    } else {
      self.proto(P_ARRAY)
    }
    let result = self.new_array([])
    if proto != self.proto(P_ARRAY) {
      self.change_proto(result.ix(), proto.ix())
    }
    if id == 0U && a.argc == 1U && x.is_number() {
      let num = x.as_num()
      if !(num >= 0.0 && num <= 4294967295.0) || num.trunc() != num {
        raise self.range_error("Invalid array length")
      }
      let len = num.to_uint()
      self.check_array_len(len.to_uint64())
      self.set_array_len(result.ix(), len)
    } else {
      self.check_array_len(a.argc.to_uint64())
      for i = 0U; i < a.argc; i = i + 1U {
        if (i & 255U) == 0U {
          self.poll()
        }
        let v = self.arg(a, i)
        self.array_push(result, v)
      }
    }
    return result
  }
  if id == 3U {
    return self.lib_array_from(this, x, y, z)
  }
  if id == 19U || id == 33U {
    if !x.is_undefined() && !self.is_callable(x) {
      raise self.type_error("Invalid compare function")
    }
  }
  let o = self.to_object(this)
  if id == 5U {
    let f = self.get(o, sym_join)
    if self.is_callable(f) {
      return self.call(f, o, [])
    }
    return self.object_string(o)
  }
  if id == 15U {
    return self.lib_array_concat(o, a)
  }
  let n = self.length_of(o)
  if id == 6U {
    return self.array_join(o, n, x)
  }
  if id == 7U {
    let new_len = n + a.argc.to_uint64()
    if new_len > 9007199254740991UL {
      raise self.type_error("Invalid array length")
    }
    self.check_array_len(new_len)
    if self.class_of(o) == CLASS_ARRAY &&
      new_len <= 0xFFFF_FFFFUL &&
      !self.inherits_elements(o.ix()) &&
      (self.heap[u32i(o.ix())] & (HF_FIXED_LENGTH | HF_NO_EXTEND)) == 0UL {
      for i = 0U; i < a.argc; i = i + 1U {
        if (i & 255U) == 0U {
          self.poll()
        }
        let v = self.arg(a, i)
        self.array_push(o, v)
      }
    } else {
      for i = 0U; i < a.argc; i = i + 1U {
        if (i & 255U) == 0U {
          self.poll()
        }
        let key = self.key_at(n + i.to_uint64())
        let v = self.arg(a, i)
        self.set(o, key, v)
      }
      self.set(o, sym_length, Value::uint(new_len))
    }
    return Value::uint(new_len)
  }
  if id == 8U {
    if n == 0UL {
      self.set(o, sym_length, Value::int(0))
      return val_undefined
    }
    let list = self.free_list(o, n)
    if list != 0U {
      let last_idx = n.to_uint() - 1U
      let last = self.list_get(list, last_idx)
      self.list_set(list, last_idx, val_empty)
      self.set_array_len(o.ix(), last_idx)
      return if last.is_empty() { val_undefined } else { last }
    }
    let k = self.key_at(n - 1UL)
    let result = self.get(o, k)
    self.delete_required(o, k)
    self.set(o, sym_length, Value::uint(n - 1UL))
    return result
  }
  if id == 10U || id == 35U {
    let rel = self.to_integer(x)
    let pos = if rel < 0.0 { n.to_double() + rel } else { rel }
    if pos < 0.0 || pos >= n.to_double() {
      if id == 10U {
        return val_undefined
      }
      raise self.range_error("Index out of range")
    }
    let pos_u = pos.to_uint64()
    if id == 10U {
      let k = self.key_at(pos_u)
      return self.get(o, k)
    }
    if n > 0xFFFF_FFFFUL {
      raise self.range_error("Invalid array length")
    }
    self.check_array_len(n)
    let out = self.new_array([])
    for i = 0UL; i < n; i = i + 1UL {
      if (i & 255UL) == 0UL {
        let rem = n - i
        self.poll_work(if rem < 256UL { rem } else { 256UL })
      }
      let v = if i == pos_u {
        y
      } else {
        self.get(o, Key::index(i.to_uint()))
      }
      self.array_push(out, v)
    }
    return out
  }
  if id >= 11U && id <= 13U {
    let miss = if id == 12U { val_false } else { Value::int(-1) }
    if n == 0UL {
      return miss
    }
    let from = if id == 13U && a.argc < 2U {
      n.to_double() - 1.0
    } else {
      self.to_integer(y)
    }
    let start = if from < 0.0 { n.to_double() + from } else { from }
    if id == 13U && start < 0.0 {
      return miss
    }
    let lo = if id == 13U {
      0UL
    } else if start <= 0.0 {
      0UL
    } else if start >= n.to_double() {
      n
    } else {
      start.to_uint64()
    }
    let hi = if id == 13U {
      if start >= (n - 1UL).to_double() {
        n
      } else {
        start.to_uint64() + 1UL
      }
    } else {
      n
    }
    let quick = self.find_dense(o, n, id, x, lo, hi)
    if !quick.is_empty() {
      return quick
    }
    for j = lo; j < hi; j = j + 1UL {
      if ((j - lo) & 255UL) == 0UL {
        let rem = hi - j
        self.poll_work(if rem < 256UL { rem } else { 256UL })
      }
      let i = if id == 13U { hi - 1UL - j } else { j }
      let k = self.key_at(i)
      if id != 12U && !self.has(o, k) {
        continue
      }
      let v = self.get(o, k)
      if id == 12U {
        if self.same_value_zero(v, x) {
          return val_true
        }
      } else if self.strict_eq(v, x) {
        return Value::uint(i)
      }
    }
    return miss
  }
  if id == 9U || id == 14U {
    let lo = self.to_position(if id == 9U { x } else { y }, n, 0UL)
    let hi = self.to_position(if id == 9U { y } else { z }, n, n)
    if id == 9U {
      return self.array_slice(o, lo, hi)
    }
    if hi > lo {
      self.check_array_len(hi)
    }
    let list = self.free_list(o, n)
    if list != 0U {
      for i = lo; i < hi; i = i + 1UL {
        if ((i - lo) & 1023UL) == 0UL {
          let rem = hi - i
          self.poll_work(if rem < 1024UL { rem } else { 1024UL })
        }
        self.list_set(list, i.to_uint(), x)
      }
      return o
    }
    for i = lo; i < hi; i = i + 1UL {
      if ((i - lo) & 255UL) == 0UL {
        let rem = hi - i
        self.poll_work(if rem < 256UL { rem } else { 256UL })
      }
      let key = self.key_at(i)
      self.set(o, key, x)
    }
    return o
  }
  if id == 16U || id == 34U {
    if id == 34U {
      if n > 0xFFFF_FFFFUL {
        raise self.range_error("Invalid array length")
      }
      self.check_array_len(n)
    }
    let result = if id == 34U { self.new_array([]) } else { o }
    let count = if id == 34U { n } else { n / 2UL }
    let list = if id == 16U { self.free_list(o, n) } else { 0U }
    if list != 0U {
      let nu = n.to_uint()
      let cu = count.to_uint()
      for i = 0U; i < cu; i = i + 1U {
        if (i & 1023U) == 0U {
          let rem = cu - i
          self.poll_work(if rem < 1024U { rem.to_uint64() } else { 1024UL })
        }
        let v = self.list_get(list, i)
        self.list_set(list, i, self.list_get(list, nu - 1U - i))
        self.list_set(list, nu - 1U - i, v)
      }
      return o
    }
    for i = 0UL; i < count; i = i + 1UL {
      if (i & 255UL) == 0UL {
        let rem = count - i
        self.poll_work(if rem < 256UL { rem } else { 256UL })
      }
      let l = self.key_at(i)
      let r = self.key_at(n - 1UL - i)
      if id == 34U {
        let value = self.get(o, r)
        self.array_push(result, value)
      } else {
        let left = self.maybe_element(o, l)
        let right = self.maybe_element(o, r)
        if left.is_empty() && right.is_empty() {
          continue
        }
        self.write_element(o, l, right)
        self.write_element(o, r, left)
      }
    }
    return result
  }
  if id == 19U && n < 2UL {
    return o
  }
  if id == 19U || id == 33U {
    return self.array_sort(o, n, x, id == 33U)
  }
  if id == 17U || id == 18U || id >= 31U {
    return self.rearrange(o, n, id, a)
  }
  self.array_callback(o, n, id, a)
}

///|
fn Runtime::array_join(
  self : Runtime,
  o : Value,
  n : UInt64,
  sep : Value,
) -> Value raise Throw {
  let s = if sep.is_undefined() {
    self.str_unit(44U)
  } else {
    self.to_string(sep)
  }
  for i = 0; i < self.joining.length(); i = i + 1 {
    if self.joining[i] == o {
      return empty_string
    }
  }
  self.joining.push(o)
  let res = {
    errdefer {
      self.joining.truncate(self.joining.length() - 1)
    }
    let sep_len = self.str_len(s).to_uint64()
    let max_len = self.max_allowed_string_len()
    let half_heap = self.heap_limit / 2UL
    let limit = if max_len < half_heap { max_len } else { half_heap }
    let buf = StrBuf::new()
    for i = 0UL; i < n; i = i + 1UL {
      if (i & 255UL) == 0UL {
        let rem = n - i
        self.poll_work(if rem < 256UL { rem } else { 256UL })
      }
      if i > 0UL {
        if buf.len().to_uint64() + sep_len > limit {
          raise self.range_error("Invalid string length")
        }
        buf.push_value(self, s)
      }
      let v = self.element(o, i)
      if !v.is_nullish() {
        let text = self.to_string(v)
        let text_len = self.str_len(text).to_uint64()
        if buf.len().to_uint64() + text_len > limit {
          raise self.range_error("Invalid string length")
        }
        buf.push_value(self, text)
      }
    }
    self.check_string_len(buf.len().to_uint64(), buf.is_wide)
    self.build_str(buf)
  }
  self.joining.truncate(self.joining.length() - 1)
  res
}

///|
fn Runtime::array_slice(
  self : Runtime,
  o : Value,
  lo : UInt64,
  hi : UInt64,
) -> Value raise Throw {
  let count = if hi > lo { hi - lo } else { 0UL }
  let ctor = self.array_species_ctor(o)
  self.check_array_len(count)
  let result = self.array_alloc(ctor, count)
  if ctor.is_undefined() &&
    count > 0UL &&
    count <= 1048576UL &&
    self.is_dense(o) &&
    hi <= self.array_len(o.ix()).to_uint64() &&
    !self.inherits_elements(o.ix()) {
    let from = u32i(self.elems(o.ix())) + lo.to_int() + 1
    let to = u32i(self.elems(result.ix())) + 1
    self.poll_work(count)
    heap_copy_within(self.heap, to, from, count.to_int())
    return result
  }
  for i = lo; i < hi; i = i + 1UL {
    if ((i - lo) & 255UL) == 0UL {
      let rem = hi - i
      self.poll_work(if rem < 256UL { rem } else { 256UL })
    }
    let k = self.key_at(i)
    if self.has(o, k) {
      let value = self.get(o, k)
      self.create(result, self.key_at(i - lo), value)
    }
  }
  self.set(result, sym_length, Value::uint(count))
  result
}

///|
fn Runtime::array_callback(
  self : Runtime,
  o : Value,
  n : UInt64,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let f = self.arg(a, 0U)
  if !self.is_callable(f) {
    raise self.type_error("Invalid callback")
  }
  let receiver = self.arg(a, 1U)
  let reduce = id == 27U || id == 28U
  let mut acc = if a.argc >= 2U { receiver } else { val_empty }
  let species = if id == 20U || id == 21U {
    self.array_species_ctor(o)
  } else {
    val_undefined
  }
  if id == 20U {
    self.check_array_len(n)
  }
  let result = if id == 20U || id == 21U {
    self.array_alloc(species, if id == 20U { n } else { 0UL })
  } else {
    val_undefined
  }
  let dense = self.class_of(o) == CLASS_ARRAY
  // A custom species can expose the output, even alias the input.
  let list_out = if id == 20U && species.is_undefined() {
    self.elems(result.ix())
  } else {
    0U
  }
  let mut output = 0UL
  // For `call_rooted`. The callback, its receiver and what `acc` was are arguments.
  let _ = self.push(o)
  let _ = self.push(result)
  let item = self.push(val_undefined)
  for j = 0UL; j < n; j = j + 1UL {
    if j % 256UL == 0UL {
      self.poll()
    }
    let i = if id >= 28U { n - j - 1UL } else { j }
    // The callback can shrink or reallocate the source, remove an
    // element or replace it with an accessor. Reload the list each time.
    let mut v = val_empty
    if dense {
      let list = self.elems(o.ix())
      if i < self.list_cap(list).to_uint64() {
        v = self.list_get(list, i.to_uint())
      }
    }
    if v.is_empty() {
      let key = self.key_at(i)
      if (id < 25U || reduce) && !self.has(o, key) {
        continue
      }
      v = self.get(o, key)
    }
    if reduce {
      if acc.is_empty() {
        acc = v
      } else {
        acc = self.call_rooted(f, val_undefined, [acc, v, Value::uint(i), o])
      }
      self.stack[u32i(item)] = acc
      continue
    }
    self.stack[u32i(item)] = v
    let x = self.call_rooted(f, receiver, [v, Value::uint(i), o])
    let yes = self.truthy(x)
    match id {
      20U =>
        if list_out != 0U {
          self.list_set(list_out, i.to_uint(), x)
        } else {
          self.create(result, self.key_at(i), x)
        }
      21U =>
        if yes {
          if species.is_undefined() && output < 0xFFFF_FFFFUL {
            self.array_push_checked(result, v)
          } else {
            self.check_array_len(output + 1UL)
            self.create(result, self.key_at(output), v)
          }
          output = output + 1UL
        }
      22U => if yes { return val_true }
      23U => if !yes { return val_false }
      25U | 29U => if yes { return v }
      26U | 30U => if yes { return Value::uint(i) }
      _ => ()
    }
  }
  if reduce {
    if acc.is_empty() {
      raise self.type_error("Reduce of empty array with no initial value")
    }
    return acc
  }
  match id {
    22U => val_false
    23U => val_true
    26U | 30U => Value::int(-1)
    _ => result
  }
}

///|
fn Runtime::delete_required(
  self : Runtime,
  o : Value,
  k : Key,
) -> Unit raise Throw {
  if !self.delete(o, k) {
    raise self.type_error("Cannot delete array element")
  }
}

///|
fn Runtime::maybe_element(
  self : Runtime,
  o : Value,
  k : Key,
) -> Value raise Throw {
  if self.has(o, k) {
    self.get(o, k)
  } else {
    val_empty
  }
}

///|
fn Runtime::write_element(
  self : Runtime,
  o : Value,
  k : Key,
  v : Value,
) -> Unit raise Throw {
  if v.is_empty() {
    self.delete_required(o, k)
  } else {
    self.set(o, k, v)
  }
}

///|
fn Runtime::rearrange(
  self : Runtime,
  o : Value,
  n : UInt64,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let lo = if id < 19U {
    0UL
  } else {
    self.to_position(self.arg(a, 0U), n, 0UL)
  }
  if id == 32U {
    let from = self.to_position(self.arg(a, 1U), n, 0UL)
    let end = self.to_position(self.arg(a, 2U), n, n)
    let span = if end > from { end - from } else { 0UL }
    let rem = n - lo
    let count = if rem < span { rem } else { span }
    for j = 0UL; j < count; j = j + 1UL {
      if ((j + 1UL) & 255UL) == 0UL {
        self.poll_work(64UL)
      }
      let i = if lo > from { count - j - 1UL } else { j }
      let src = self.key_at(from + i)
      let dest = self.key_at(lo + i)
      let v = self.maybe_element(o, src)
      self.write_element(o, dest, v)
    }
    let rem_c = count & 255UL
    if rem_c >= 32UL {
      self.poll_work(rem_c / 4UL)
    }
    return o
  }
  let remove = if id == 17U {
    if n < 1UL { n } else { 1UL }
  } else if id == 18U || a.argc == 0U {
    0UL
  } else if a.argc == 1U {
    n - lo
  } else {
    let del_f = self.to_integer(self.arg(a, 1U))
    let max_del = n - lo
    if del_f <= 0.0 {
      0UL
    } else if del_f >= max_del.to_double() {
      max_del
    } else {
      del_f.to_uint64()
    }
  }
  let add = if id == 18U {
    a.argc.to_uint64()
  } else if id == 17U {
    0UL
  } else if a.argc > 2U {
    (a.argc - 2U).to_uint64()
  } else {
    0UL
  }
  let len = n - remove + add
  if len > 9007199254740991UL {
    raise self.type_error("Invalid length")
  }
  if id == 36U {
    if len > 0xFFFF_FFFFUL {
      raise self.range_error("Invalid array length")
    }
    self.check_array_len(len)
    let out = self.new_array([])
    for i = 0UL; i < len; i = i + 1UL {
      if i % 256UL == 0UL {
        self.poll()
      }
      let value = if i >= lo && i < lo + add {
        self.arg(a, (i - lo).to_uint() + 2U)
      } else {
        let src_idx = if i < lo { i } else { i - add + remove }
        self.get(o, self.key_at(src_idx))
      }
      self.array_push(out, value)
    }
    return out
  }
  if len > n {
    self.check_array_len(len)
  }
  let result = if id == 17U && n > 0UL {
    self.get(o, Key::index(0U))
  } else if id == 31U {
    self.array_slice(o, lo, lo + remove)
  } else if id == 18U {
    Value::uint(len)
  } else {
    val_undefined
  }
  if self.open_gap(o, n, lo, remove, add) {
    let list = self.elems(o.ix())
    let arg_off = if id == 18U { 0U } else { 2U }
    for i = 0UL; i < add; i = i + 1UL {
      if (i & 255UL) == 0UL {
        self.poll()
      }
      self.list_set(list, (lo + i).to_uint(), self.arg(a, i.to_uint() + arg_off))
    }
    return result
  }
  if remove != add {
    let count = n - lo - remove
    for j = 0UL; j < count; j = j + 1UL {
      if j % 256UL == 0UL {
        self.poll()
      }
      let i = lo + (if add > remove { count - j - 1UL } else { j })
      let from = self.key_at(i + remove)
      let to = self.key_at(i + add)
      let v = self.maybe_element(o, from)
      self.write_element(o, to, v)
    }
    let shrink = if n > len { n - len } else { 0UL }
    for j = 0UL; j < shrink; j = j + 1UL {
      if j % 256UL == 0UL {
        self.poll()
      }
      let k = self.key_at(n - 1UL - j)
      self.delete_required(o, k)
    }
  }
  let arg_off = if id == 18U { 0U } else { 2U }
  for i = 0UL; i < add; i = i + 1UL {
    if (i & 255UL) == 0UL {
      self.poll()
    }
    let k = self.key_at(lo + i)
    let v = self.arg(a, i.to_uint() + arg_off)
    self.set(o, k, v)
  }
  self.set(o, sym_length, Value::uint(len))
  result
}

///|
/// Collect first, then stable TimSort (with comparator) or bottom-up merges
/// (default string order). Comparator calls may change the original.
fn Runtime::array_sort(
  self : Runtime,
  o : Value,
  n : UInt64,
  compare : Value,
  copy : Bool,
) -> Value raise Throw {
  if copy {
    if n > 0xFFFF_FFFFUL {
      raise self.range_error("Invalid array length")
    }
    self.check_array_len(n)
  }
  if n > self.heap_limit / 32UL {
    raise self.range_error("Array too large to sort")
  }
  let mut items : Array[Value] = []
  for i = 0UL; i < n; i = i + 1UL {
    if ((i + 1UL) & 255UL) == 0UL {
      self.poll_work(64UL)
    }
    let list = if self.class_of(o) == CLASS_ARRAY {
      self.elems(o.ix())
    } else {
      0U
    }
    let v = if i < self.list_cap(list).to_uint64() {
      self.list_get(list, i.to_uint())
    } else {
      val_empty
    }
    if !v.is_empty() {
      items.push(v)
      continue
    }
    let k = self.key_at(i)
    if copy || self.has(o, k) {
      items.push(self.get(o, k))
    }
  }
  let size = items.length()
  // With a comparator `undefined` takes no part and comes last.
  let mut known = size
  if !compare.is_undefined() {
    known = 0
    for i = 0; i < size; i = i + 1 {
      if !items[i].is_undefined() {
        items[known] = items[i]
        known = known + 1
      }
    }
    for i = known; i < size; i = i + 1 {
      items[i] = val_undefined
    }
  }
  // For `call_rooted`: sorting only moves them about.
  let held = self.new_list(i2u32(size))
  for i = 0; i < size; i = i + 1 {
    self.list_set(held, i2u32(i), items[i])
  }
  let _ = self.push(o)
  let _ = self.push(Value::cell(held))
  if !compare.is_undefined() {
    items.truncate(known)
    self.tim_sort(compare, items)
    for _k = known; _k < size; _k = _k + 1 {
      items.push(val_undefined)
    }
  } else {
    let mut temp : Array[Value] = Array::make(size, val_undefined)
    let mut width = 1
    while width < size {
      let mut start = 0
      while start < size {
        let mid = if start + width < size { start + width } else { size }
        let end = if mid + width < size { mid + width } else { size }
        let mut l = start
        let mut r = mid
        for i = start; i < end; i = i + 1 {
          if i > start && ((i - start) & 255) == 0 {
            self.poll_work(64UL)
          }
          let take_left = if r == end {
            true
          } else if l == mid {
            false
          } else {
            self.in_order(items[l], items[r])
          }
          if take_left {
            temp[i] = items[l]
            l = l + 1
          } else {
            temp[i] = items[r]
            r = r + 1
          }
        }
        let span = end - start
        if span >= 32 {
          self.poll_work((span / 4).to_uint64())
        }
        start = end
      }
      let swap = items
      items = temp
      temp = swap
      width = width * 2
    }
  }
  if copy {
    return self.new_array(items)
  }
  let list = self.free_list(o, n)
  if list != 0U {
    let size_u = size.to_uint64()
    for i = 0UL; i < n; i = i + 1UL {
      if ((i + 1UL) & 1023UL) == 0UL {
        self.poll_work(128UL)
      }
      self.list_set(
        list,
        i.to_uint(),
        if i < size_u { items[i.to_int()] } else { val_empty },
      )
    }
    let rem_w = n & 1023UL
    if rem_w >= 64UL {
      self.poll_work(rem_w / 8UL)
    }
    return o
  }
  let size_u = size.to_uint64()
  for i = 0UL; i < n; i = i + 1UL {
    if ((i + 1UL) & 255UL) == 0UL {
      self.poll_work(64UL)
    }
    let k = self.key_at(i)
    if i < size_u {
      self.set(o, k, items[i.to_int()])
    } else {
      self.delete_required(o, k)
    }
  }
  o
}

///|
/// The order without a comparator: as text.
fn Runtime::in_order(self : Runtime, a : Value, b : Value) -> Bool raise Throw {
  if b.is_undefined() {
    return true
  }
  if a.is_undefined() {
    return false
  }
  let x = self.to_string(a)
  let y = self.to_string(b)
  self.str_cmp(x, y) <= 0
}
