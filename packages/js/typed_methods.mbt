// TypedArray prototype and static methods (set, subarray, slice, fill, copyWithin,
// reverse, toReversed, with, join, iterators, search, higher-order ops, sort, toSorted).
// Ported from .upstream/blood-browser/pkg/engine/js/typed_methods.blood.

///|
fn Runtime::install_typed_methods(
  self : Runtime,
  p : Value,
  m : UInt32,
) -> Unit {
  self.install(p, m, [
    def_method("at", 80U, len=1U),
    def_method("set", 81U, len=1U),
    def_method("subarray", 82U, len=2U),
    def_method("slice", 83U, len=2U),
    def_method("fill", 84U, len=1U),
    def_method("copyWithin", 85U, len=2U),
    def_method("reverse", 86U),
    def_method("toReversed", 87U),
    def_method("with", 88U, len=2U),
    def_method("join", 89U, len=1U),
    def_method("toLocaleString", 91U),
    def_method("keys", 92U),
    def_method("entries", 93U),
    def_method("values", 94U),
    def_method("includes", 95U, len=1U),
    def_method("indexOf", 96U, len=1U),
    def_method("lastIndexOf", 97U, len=1U),
  ])
  self.install(p, m, [
    def_method("every", 100U, len=1U),
    def_method("some", 101U, len=1U),
    def_method("map", 102U, len=1U),
    def_method("filter", 103U, len=1U),
    def_method("find", 104U, len=1U),
    def_method("findIndex", 105U, len=1U),
    def_method("findLast", 106U, len=1U),
    def_method("findLastIndex", 107U, len=1U),
    def_method("reduce", 108U, len=1U),
    def_method("reduceRight", 109U, len=1U),
    def_method("forEach", 110U, len=1U),
    def_method("sort", 111U, len=1U),
    def_method("toSorted", 112U, len=1U),
  ])
  let f = try {
    self.get_str(p, "values")
  } catch {
    _ => val_undefined
  }
  self.define_flags(p, sym_at_iterator, f, HIDDEN)
  match self.ordinary_get_own(self.proto(P_ARRAY).ix(), sym_to_string) {
    Some(d) => self.define_flags(p, sym_to_string, d.value, HIDDEN)
    None => ()
  }
}

///|
fn Runtime::typed_append_string(
  self : Runtime,
  b : StrBuf,
  s : Value,
) -> Unit raise Throw {
  let c = self.chars(s)
  let next_len = b.len().to_uint64() + c.len.to_uint64()
  self.check_string_len(next_len, b.is_wide || c.wide)
  b.push_chars(self, c, 0U, c.len)
}

///|
fn Runtime::typed_method(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let v = self.this_val(a)
  if id == 71U || id == 72U {
    return self.typed_static(id, a)
  }
  if self.class_of(v) != CLASS_TYPED_ARRAY ||
    (id != 82U && self.view_span(v) is None) {
    raise self.type_error("Invalid typed array")
  }
  let x = self.arg(a, 0U)
  let y = self.arg(a, 1U)
  let len = self.typed_length(v)
  let kind = self.hidden(v, 3U).ix()
  let width = typed_widths[u32i(kind)]
  if (id == 81U || (id >= 84U && id <= 86U) || id == 111U) &&
    self.immutable_view(v) {
    raise self.type_error("Immutable buffer")
  }
  if id >= 100U {
    return self.typed_each(id, a, v, len, kind)
  }
  if id == 80U {
    let mut i = self.to_integer(x)
    if i < 0.0 {
      i = i + len.to_double()
    }
    if i < 0.0 || i >= len.to_double() {
      return val_undefined
    }
    return self.typed_read(v, i.to_uint64())
  }
  if id == 81U {
    let off = self.to_index(y)
    if self.view_span(v) is None {
      raise self.type_error("Invalid target")
    }
    let available = self.typed_length(v)
    let src = self.to_object(x)
    let typed = self.class_of(src) == CLASS_TYPED_ARRAY
    if typed &&
      (
        self.view_span(src) is None ||
        is_big_type(kind) != is_big_type(self.hidden(src, 3U).ix())
      ) {
      raise self.type_error("Invalid source")
    }
    let count = if typed { self.typed_length(src) } else { self.length_of(src) }
    if count > available || off > available - count {
      raise self.range_error("Source too large")
    }
    if typed && self.copy_elements(v, off, src, 0UL, count) {
      return val_undefined
    }
    let temp : Array[Value] = []
    let overlap = typed &&
      self.shared_owner(self.hidden(src, 0U)) ==
      self.shared_owner(self.hidden(v, 0U))
    if overlap {
      self.check_array_len(count)
      if count > self.heap_limit / 8UL {
        raise self.range_error("Source too large")
      }
      for i = 0UL; i < count; i = i + 1UL {
        temp.push(self.typed_read(src, i))
        if i % 4096UL == 0UL {
          self.poll()
        }
      }
    }
    for i = 0UL; i < count; i = i + 1UL {
      let item = if overlap {
        temp[i.to_int()]
      } else if typed {
        self.typed_read(src, i)
      } else {
        self.get(src, Key::index(i.to_uint()))
      }
      self.typed_write(v, off + i, item)
      if i % 4096UL == 0UL {
        self.poll()
      }
    }
    return val_undefined
  }
  if id == 82U || id == 83U {
    let start = self.to_position(x, len, 0UL)
    let end_pos = self.to_position(y, len, len)
    let count = if end_pos > start { end_pos - start } else { 0UL }
    let p = self.proto(P_INT8_ARRAY + kind)
    if id == 82U {
      let offset = self.hidden(v, 1U).as_num().to_uint64() + start * width
      let bytes = if y.is_undefined() && self.hidden(v, 2U).is_undefined() {
        val_undefined
      } else {
        Value::uint(count * width)
      }
      let ctor = self.view_species(v)
      if ctor.is_undefined() {
        return self.new_view(p, self.hidden(v, 0U), offset, bytes, kind, false)
      }
      let buffer = self.hidden(v, 0U)
      let result = if bytes.is_undefined() {
        self.construct(ctor, [buffer, Value::uint(offset)])
      } else {
        self.construct(ctor, [buffer, Value::uint(offset), Value::uint(count)])
      }
      return self.checked_species(result, kind, 0UL, false)
    }
    let dest = self.typed_species(v, kind, count)
    if count > 0UL && self.view_span(v) is None {
      raise self.type_error("Invalid view")
    }
    let cur_len = self.typed_length(v)
    let avail = if cur_len > start { cur_len - start } else { 0UL }
    let left = if count < avail { count } else { avail }
    if self.copy_elements(dest, 0UL, v, start, left) {
      return dest
    }
    for i = 0UL; i < left; i = i + 1UL {
      let item = self.typed_read(v, i + start)
      self.typed_write(dest, i, item)
      if i % 4096UL == 0UL {
        self.poll()
      }
    }
    return dest
  }
  if id == 84U || id == 85U {
    let raw = if id == 84U { self.encode_element(kind, x) } else { 0UL }
    let target = if id == 85U { self.to_position(x, len, 0UL) } else { 0UL }
    let start = self.to_position(y, len, 0UL)
    let end = self.to_position(self.arg(a, 2U), len, len)
    let span = match self.view_span(v) {
      Some(s) => s
      None => raise self.type_error("Invalid view")
    }
    let cur = span.bytes / width
    let n = if cur < len { cur } else { len }
    let dst_avail = if n > target { n - target } else { 0UL }
    let end_clamped = if end < n { end } else { n }
    let src_avail = if end_clamped > start { end_clamped - start } else { 0UL }
    let count = if dst_avail < src_avail { dst_avail } else { src_avail }
    let base_dst = if id == 84U { start } else { target }
    let mut charged = 0UL
    for i = 0UL; i < count; i = i + 1UL {
      let j = if target > start { count - 1UL - i } else { i }
      let bits = if id == 84U {
        raw
      } else {
        self.read_bits(span, (start + j) * width, width, true)
      }
      self.write_bits(span, (base_dst + j) * width, width, true, bits)
      if (i & 1023UL) == 1023UL {
        self.poll_work(128UL)
        charged = charged + 1024UL
      }
    }
    let rem = count - charged
    if rem > 0UL {
      self.poll_work((rem + 7UL) / 8UL)
    }
    return v
  }
  if id >= 86U && id <= 88U {
    let mut at = if id == 88U { self.to_integer(x) } else { 0.0 }
    if at < 0.0 {
      at = at + len.to_double()
    }
    let replace = if id == 88U { self.encode_element(kind, y) } else { 0UL }
    if id == 88U && (at < 0.0 || at >= self.typed_length(v).to_double()) {
      raise self.range_error("Invalid index")
    }
    let dest = if id == 86U {
      v
    } else {
      self.typed_alloc(self.proto(P_INT8_ARRAY + kind), kind, len)
    }
    let src = match self.view_span(v) {
      Some(s) => s
      None => raise self.type_error("Invalid view")
    }
    let dst = match self.view_span(dest) {
      Some(s) => s
      None => raise self.type_error("Invalid view")
    }
    let limit = if id == 86U { len / 2UL } else { len }
    let at_u = if id == 88U { at.to_uint64() } else { 0UL }
    for i = 0UL; i < limit; i = i + 1UL {
      let j = if id == 88U { i } else { len - 1UL - i }
      let bits = if id == 88U && i == at_u {
        replace
      } else if j >= src.bytes / width {
        self.encode_element(kind, val_undefined)
      } else {
        self.read_bits(src, j * width, width, true)
      }
      if id == 86U {
        self.write_bits(
          src,
          j * width,
          width,
          true,
          self.read_bits(src, i * width, width, true),
        )
      }
      self.write_bits(dst, i * width, width, true, bits)
      if ((i + 1UL) & 1023UL) == 0UL {
        self.poll_work(128UL)
      }
    }
    let rem = limit & 1023UL
    if rem >= 64UL {
      self.poll_work(rem / 8UL)
    }
    return dest
  }
  if id <= 91U {
    let sep = if id != 89U || x.is_undefined() {
      self.str_unit(44U)
    } else {
      self.to_string(x)
    }
    let b = StrBuf::new()
    for i = 0UL; i < len; i = i + 1UL {
      if i > 0UL {
        self.typed_append_string(b, sep)
      }
      let val = self.typed_read(v, i)
      if !val.is_undefined() {
        let item = if id == 91U {
          self.invoke(val, sym_to_locale_string, [x, y])
        } else {
          val
        }
        let s = self.to_string(item)
        self.typed_append_string(b, s)
      }
      if ((i + 1UL) & 1023UL) == 0UL {
        self.poll_work(128UL)
      }
    }
    let rem = len & 1023UL
    if rem >= 64UL {
      self.poll_work(rem / 8UL)
    }
    return self.build_str(b)
  }
  if id <= 94U {
    return self.new_state_object(
      self.proto(P_ARRAY_ITERATOR),
      STATE_ARRAY_ITERATOR,
      [v, Value::int(0), Value::raw(id.to_uint64() - 91UL)],
    )
  }
  let miss = if id == 95U { val_false } else { Value::int(-1) }
  if len == 0UL {
    return miss
  }
  let mut start = if id == 97U && a.argc < 2U {
    len.to_double() - 1.0
  } else {
    self.to_integer(y)
  }
  if start < 0.0 {
    start = start + len.to_double()
  }
  if id == 97U && start < 0.0 {
    return miss
  }
  if id != 97U && start >= len.to_double() {
    return miss
  }
  let mut i : UInt64 = if id == 97U {
    if start >= (len - 1UL).to_double() {
      len - 1UL
    } else {
      start.to_uint64()
    }
  } else if start < 0.0 {
    0UL
  } else {
    start.to_uint64()
  }
  let mut scanned = 0UL
  while i < len {
    scanned = scanned + 1UL
    if (scanned & 1023UL) == 0UL {
      self.poll_work(128UL)
    }
    let val = self.typed_read(v, i)
    if id == 95U && self.same_value_zero(val, x) {
      let rem = scanned & 1023UL
      if rem >= 64UL {
        self.poll_work(rem / 8UL)
      }
      return val_true
    }
    if id != 95U && !val.is_undefined() && self.strict_eq(val, x) {
      let rem = scanned & 1023UL
      if rem >= 64UL {
        self.poll_work(rem / 8UL)
      }
      return Value::uint(i)
    }
    if id == 97U {
      if i == 0UL {
        break
      }
      i = i - 1UL
    } else {
      i = i + 1UL
    }
  }
  let rem = scanned & 1023UL
  if rem >= 64UL {
    self.poll_work(rem / 8UL)
  }
  miss
}

///|
fn Runtime::typed_static(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let ctor = self.this_val(a)
  if !self.is_constructor(ctor) {
    raise self.type_error("Expected a constructor")
  }
  let map_fn = if id == 71U { self.arg(a, 1U) } else { val_undefined }
  if !map_fn.is_undefined() && !self.is_callable(map_fn) {
    raise self.type_error("Expected a callback")
  }
  let x = self.arg(a, 0U)
  let method_fn = if id == 71U {
    self.get_method(x, sym_at_iterator)
  } else {
    val_undefined
  }
  let values = self.typed_iter_values(x, method_fn)
  let n = if id == 72U {
    a.argc.to_uint64()
  } else if method_fn.is_undefined() {
    self.length_of(x)
  } else {
    values.length().to_uint64()
  }
  let result = self.construct(ctor, [Value::uint(n)])
  if self.class_of(result) != CLASS_TYPED_ARRAY ||
    self.immutable_view(result) ||
    self.view_span(result) is None ||
    self.typed_length(result) < n {
    raise self.type_error("Invalid typed array result")
  }
  for i = 0UL; i < n; i = i + 1UL {
    let mut val = if id == 72U {
      self.arg(a, i.to_uint())
    } else if method_fn.is_undefined() {
      self.get(x, Key::index(i.to_uint()))
    } else {
      values[i.to_int()]
    }
    if !map_fn.is_undefined() {
      val = self.call(map_fn, self.arg(a, 2U), [val, Value::uint(i)])
    }
    self.typed_write(result, i, val)
    if i % 4096UL == 0UL {
      self.poll()
    }
  }
  result
}

///|
fn Runtime::typed_each(
  self : Runtime,
  id : UInt32,
  a : Args,
  v : Value,
  len : UInt64,
  kind : UInt32,
) -> Value raise Throw {
  let f = self.arg(a, 0U)
  let receiver = self.arg(a, 1U)
  if id >= 111U {
    return self.typed_sort(v, kind, len, f, id == 112U)
  }
  if !self.is_callable(f) {
    raise self.type_error("Expected a callable")
  }
  let right = id == 106U || id == 107U || id == 109U
  let reduce = id == 108U || id == 109U
  let mut acc = receiver
  let result = if id == 102U {
    self.typed_species(v, kind, len)
  } else {
    val_undefined
  }
  let selected : Array[Value] = []
  if reduce && len == 0UL && a.argc < 2U {
    raise self.type_error("No initial value")
  }
  for j = 0UL; j < len; j = j + 1UL {
    let i = if right { len - j - 1UL } else { j }
    let x = self.typed_read(v, i)
    if reduce {
      if j == 0UL && a.argc < 2U {
        acc = x
      } else {
        acc = self.call(f, val_undefined, [acc, x, Value::uint(i), v])
      }
      continue
    }
    let r = self.call(f, receiver, [x, Value::uint(i), v])
    let test_result = self.truthy(r)
    match id {
      100U => if !test_result { return val_false }
      101U => if test_result { return val_true }
      102U => self.typed_write(result, i, r)
      103U =>
        if test_result {
          let next_len = selected.length().to_uint64() + 1UL
          self.check_array_len(next_len)
          if selected.length().to_uint64() >= self.heap_limit / 8UL {
            raise self.range_error("Too many elements")
          }
          selected.push(x)
        }
      104U | 106U => if test_result { return x }
      105U | 107U => if test_result { return Value::uint(i) }
      _ => ()
    }
  }
  match id {
    100U => val_true
    101U => val_false
    102U => result
    103U => {
      let arr = self.typed_species(v, kind, selected.length().to_uint64())
      for i = 0; i < selected.length(); i = i + 1 {
        self.typed_write(arr, i.to_uint64(), selected[i])
      }
      arr
    }
    105U | 107U => Value::int(-1)
    108U | 109U => acc
    _ => val_undefined
  }
}

///|
fn Runtime::typed_compare(
  self : Runtime,
  f : Value,
  x : Value,
  y : Value,
) -> Int raise Throw {
  if !f.is_undefined() {
    let r = self.call(f, val_undefined, [x, y])
    let n = self.to_number(r)
    return if n < 0.0 { -1 } else if n > 0.0 { 1 } else { 0 }
  }
  if x.is_bigint() {
    return self.runtime_big(x).compare(self.runtime_big(y))
  }
  let a = x.as_num()
  let b = y.as_num()
  if a.is_nan() {
    return if b.is_nan() { 0 } else { 1 }
  }
  if b.is_nan() || a < b {
    return -1
  }
  if a > b {
    return 1
  }
  if a == 0.0 {
    return b.reinterpret_as_uint64().compare(a.reinterpret_as_uint64())
  }
  0
}

///|
/// Top-down merge sort of `from..to` into `out` (matching V8 comparison order).
fn Runtime::typed_halves(
  self : Runtime,
  f : Value,
  work : Array[Value],
  out : Array[Value],
  from : Int,
  to : Int,
) -> Unit raise Throw {
  if to - from < 2 {
    return
  }
  let mid = from + ((to - from) >> 1)
  self.typed_halves(f, out, work, from, mid)
  self.typed_halves(f, out, work, mid, to)
  let mut l = from
  let mut r = mid
  for i = from; i < to; i = i + 1 {
    if i > from && ((i - from) & 1023) == 0 {
      self.poll_work(256UL)
    }
    if l < mid && (r >= to || self.typed_compare(f, work[l], work[r]) <= 0) {
      out[i] = work[l]
      l = l + 1
    } else {
      out[i] = work[r]
      r = r + 1
    }
  }
  let span = to - from
  if span >= 32 {
    self.poll_work((span / 4).to_uint64())
  }
}

///|
/// Stable merge sort on a snapshot. A comparison callback can detach or
/// resize the original, so write-back goes through `typed_write`.
fn Runtime::typed_sort(
  self : Runtime,
  v : Value,
  kind : UInt32,
  len : UInt64,
  f : Value,
  is_copy : Bool,
) -> Value raise Throw {
  if !f.is_undefined() && !self.is_callable(f) {
    raise self.type_error("Expected a comparator")
  }
  self.check_array_len(len)
  if len > self.heap_limit / 32UL {
    raise self.range_error("Too many elements")
  }
  let dest = if is_copy {
    self.typed_alloc(self.proto(P_INT8_ARRAY + kind), kind, len)
  } else {
    v
  }
  let n = len.to_int()
  let mut src : Array[Value] = Array(capacity=n)
  let mut tmp : Array[Value] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    if i > 0 && (i & 1023) == 0 {
      self.poll_work(128UL)
    }
    src.push(self.typed_read(v, i.to_uint64()))
  }
  if n >= 64 {
    self.poll_work((n / 8).to_uint64())
  }
  if !f.is_undefined() {
    for i = 0; i < n; i = i + 1 {
      if i > 0 && (i & 1023) == 0 {
        self.poll_work(128UL)
      }
      tmp.push(src[i])
    }
    self.typed_halves(f, tmp, src, 0, n)
    for i = 0; i < n; i = i + 1 {
      if i > 0 && (i & 1023) == 0 {
        self.poll_work(128UL)
      }
      self.typed_write(dest, i.to_uint64(), src[i])
    }
    return dest
  }
  let mut step = 1
  while step < n {
    let mut start = 0
    let mut merged = 0UL
    while start < n {
      let mid = if start + step < n { start + step } else { n }
      let end = if mid + step < n { mid + step } else { n }
      let mut i = start
      let mut j = mid
      while i < mid || j < end {
        if j == end ||
          (i < mid && self.typed_compare(f, src[i], src[j]) <= 0) {
          tmp.push(src[i])
          i = i + 1
        } else {
          tmp.push(src[j])
          j = j + 1
        }
        merged = merged + 1UL
        if (merged & 1023UL) == 0UL {
          self.poll_work(256UL)
        }
      }
      start = end
    }
    let rem_m = merged & 1023UL
    if rem_m >= 32UL {
      self.poll_work(rem_m / 4UL)
    }
    let swap = src
    src = tmp
    tmp = swap
    tmp.clear()
    step = step * 2
    self.poll()
  }
  for i = 0; i < n; i = i + 1 {
    if i > 0 && (i & 1023) == 0 {
      self.poll_work(128UL)
    }
    self.typed_write(dest, i.to_uint64(), src[i])
  }
  if n >= 64 {
    self.poll_work((n / 8).to_uint64())
  }
  dest
}

///|
fn Runtime::typed_species(
  self : Runtime,
  src : Value,
  kind : UInt32,
  length : UInt64,
) -> Value raise Throw {
  let f = self.view_species(src)
  if f.is_undefined() {
    return self.typed_alloc(self.proto(P_INT8_ARRAY + kind), kind, length)
  }
  let v = self.construct(f, [Value::uint(length)])
  self.checked_species(v, kind, length, true)
}

///|
fn Runtime::checked_species(
  self : Runtime,
  v : Value,
  kind : UInt32,
  length : UInt64,
  writing : Bool,
) -> Value raise Throw {
  if self.class_of(v) != CLASS_TYPED_ARRAY ||
    self.view_span(v) is None ||
    self.typed_length(v) < length ||
    is_big_type(self.hidden(v, 3U).ix()) != is_big_type(kind) ||
    (writing && self.immutable_view(v)) {
    raise self.type_error("Invalid typed array species result")
  }
  v
}
