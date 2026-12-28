// RegExp Symbol protocols (@@match, @@matchAll, @@search, @@replace, @@split),
// String.prototype RegExp methods, RegExp String Iterator, and string position search.
// Ported from .upstream/blood-browser/pkg/engine/js/regexp_methods.blood
// (with scalar find_places fallback from find.blood).

///|
fn Runtime::rx_string(
  self : Runtime,
  id : UInt32,
  o : Value,
  x : Value,
  y : Value,
) -> Value raise Throw {
  if o.is_nullish() {
    raise self.type_error("String method called on null or undefined")
  }
  let key = match id {
    20U => sym_at_match
    21U => sym_at_match_all
    22U => sym_at_search
    24U => sym_at_split
    _ => sym_at_replace
  }
  // Only objects participate in the symbol protocol. Do not box primitives
  // here: even looking up an inherited getter is observable.
  if x.is_object() {
    if (id == 21U || id == 25U) && self.is_regexp(x) {
      let f = self.get(x, sym_flags)
      if f.is_nullish() || !self.rx_has(self.to_string(f), 103U) {
        raise self.type_error("Expected a global regular expression")
      }
    }
    let method_fn = self.get_method(x, key)
    if !method_fn.is_nullish() {
      if id < 23U {
        return self.call(method_fn, x, [o])
      }
      return self.call(method_fn, x, [o, y])
    }
  }
  let text = self.to_string(o)
  if id <= 22U {
    let flags = if id == 21U { self.str_unit(103U) } else { val_undefined }
    let re = self.new_regexp(x, flags)
    return self.invoke(re, key, [text])
  }
  if id == 24U {
    return self.rx_plain_split(text, x, y)
  }
  let needle = self.to_string(x)
  self.rx_plain_replace(text, needle, y, id == 25U)
}

///|
fn Runtime::rx_unicode(self : Runtime, flags : Value) -> Bool {
  self.rx_has(flags, 117U) || self.rx_has(flags, 118U)
}

///|
fn Runtime::rx_symbol(
  self : Runtime,
  id : UInt32,
  o : Value,
  text : Value,
  arg : Value,
) -> Value raise Throw {
  if id == 12U {
    let old = self.get(o, sym_last_index)
    if !self.same_value(old, Value::int(0)) {
      self.set(o, sym_last_index, Value::int(0))
    }
    let m = self.rx_exec(o, text)
    let now = self.get(o, sym_last_index)
    if !self.same_value(now, old) {
      self.set(o, sym_last_index, old)
    }
    return if m.is_null() { Value::int(-1) } else { self.get(m, sym_index) }
  }
  let ctor = if id == 11U || id == 14U {
    self.rx_species(o)
  } else {
    val_undefined
  }
  let replacement = if id == 13U && !self.is_callable(arg) {
    self.to_string(arg)
  } else {
    arg
  }
  let flags = self.to_string(self.get(o, sym_flags))
  let global = self.rx_has(flags, 103U)
  let unicode = self.rx_unicode(flags)
  if id == 11U {
    let matcher = self.construct(ctor, [o, flags])
    let index = self.to_length(self.get(o, sym_last_index))
    self.set(matcher, sym_last_index, Value::uint(index))
    return self.new_state_object(
      self.proto(P_REGEXP_STRING_ITERATOR),
      STATE_REGEXP_ITERATOR,
      [matcher, text, Value::bool(global), Value::bool(unicode), val_false],
    )
  }
  if id == 14U {
    let f = if self.rx_has(flags, 121U) {
      flags
    } else {
      self.concat(flags, self.str_unit(121U))
    }
    let splitter = self.construct(ctor, [o, f])
    let lim = self.rx_limit(arg)
    return self.rx_split(splitter, text, unicode, lim)
  }
  if id == 10U && !global {
    return self.rx_exec(o, text)
  }
  if global {
    self.set(o, sym_last_index, Value::int(0))
  }
  let results : Array[Value] = []
  while true {
    self.rx_poll(results.length().to_uint64())
    let m = self.rx_exec(o, text)
    if m.is_null() {
      break
    }
    if id == 13U {
      results.push(m)
    }
    if !global {
      break
    }
    let matched = self.to_string(self.get(m, Key::index(0U)))
    if id == 10U {
      self.check_array_len(results.length().to_uint64() + 1UL)
      results.push(matched)
    }
    if self.str_len(matched) == 0U {
      self.rx_bump(o, text, unicode)
    }
  }
  if id == 13U {
    return self.rx_replace(text, results, replacement)
  }
  if results.is_empty() {
    val_null
  } else {
    self.check_array_len(results.length().to_uint64())
    self.new_array(results)
  }
}

///|
/// Reentrant user exec can report success forever without advancing.
fn Runtime::rx_poll(self : Runtime, count : UInt64) -> Unit raise Throw {
  if (count & 255UL) == 0UL {
    self.fuel = self.fuel - 1
    self.poll()
    if self.fuel <= 0 {
      self.refuel()
    }
    if count >= 4_194_304UL {
      raise self.range_error("Too many regular expression results")
    }
  }
}

///|
fn Runtime::rx_species(self : Runtime, o : Value) -> Value raise Throw {
  let c = self.get(o, sym_constructor)
  if c.is_undefined() {
    return self.proto(F_REGEXP)
  }
  if !c.is_object() {
    raise self.type_error("Invalid RegExp constructor")
  }
  let species = self.get(c, sym_at_species)
  if species.is_nullish() {
    return self.proto(F_REGEXP)
  }
  if !self.is_constructor(species) {
    raise self.type_error("RegExp species is not a constructor")
  }
  species
}

///|
fn Runtime::rx_advance(
  self : Runtime,
  c : Chars,
  i : UInt64,
  unicode : Bool,
) -> UInt64 {
  if unicode && i + 1UL < c.len.to_uint64() {
    let iu = i.to_uint()
    let a = self.unit(c, iu)
    let b = self.unit(c, iu + 1U)
    if a >= 0xD800U && a < 0xDC00U && b >= 0xDC00U && b < 0xE000U {
      return i + 2UL
    }
  }
  i + 1UL
}

///|
fn Runtime::rx_bump(
  self : Runtime,
  o : Value,
  text : Value,
  unicode : Bool,
) -> Unit raise Throw {
  let index = self.to_length(self.get(o, sym_last_index))
  let c = self.chars(text)
  self.set(o, sym_last_index, Value::uint(self.rx_advance(c, index, unicode)))
}

///|
fn Runtime::rx_next(self : Runtime, o : Value) -> Value raise Throw {
  if !self.is_state(o, STATE_REGEXP_ITERATOR) {
    raise self.type_error("Invalid RegExp String Iterator")
  }
  let mut value = val_undefined
  if self.hidden(o, 5U) != val_true {
    let matcher = self.hidden(o, 1U)
    let text = self.hidden(o, 2U)
    let m = self.rx_exec(matcher, text)
    if m.is_null() {
      self.set_hidden(o, 5U, val_true)
    } else {
      value = m
      if self.hidden(o, 3U) != val_true {
        self.set_hidden(o, 5U, val_true)
      } else {
        let matched = self.to_string(self.get(m, Key::index(0U)))
        if self.str_len(matched) == 0U {
          self.rx_bump(matcher, text, self.hidden(o, 4U) == val_true)
        }
      }
    }
  }
  self.iter_result(value, value.is_undefined())
}

///|
fn Runtime::rx_limit(self : Runtime, v : Value) -> UInt32 raise Throw {
  if v.is_undefined() {
    0xFFFF_FFFFU
  } else {
    self.to_uint32(v)
  }
}

///|
fn Runtime::rx_split(
  self : Runtime,
  o : Value,
  text : Value,
  unicode : Bool,
  limit : UInt32,
) -> Value raise Throw {
  let items : Array[Value] = []
  if limit == 0U {
    return self.new_array([])
  }
  let c = self.chars(text)
  if c.len == 0U {
    let m = self.rx_exec(o, text)
    return if m.is_null() {
      self.check_array_len(1UL)
      self.new_array([text])
    } else {
      self.new_array([])
    }
  }
  let mut p = 0U
  let mut q = 0U
  let mut steps = 0UL
  let lim64 = limit.to_uint64()
  while q < c.len {
    self.rx_poll(steps)
    steps = steps + 1UL
    self.set(o, sym_last_index, Value::uint(q.to_uint64()))
    let m = self.rx_exec(o, text)
    if !m.is_null() {
      let last = self.to_length(self.get(o, sym_last_index))
      let end = if last < c.len.to_uint64() { last.to_uint() } else { c.len }
      if end != p {
        self.check_array_len(items.length().to_uint64() + 1UL)
        items.push(self.substring(text, p, q))
        if items.length().to_uint64() >= lim64 {
          return self.new_array(items)
        }
        p = end
        let n = self.length_of(m)
        let mut i = 1UL
        while i < n {
          self.rx_poll(items.length().to_uint64())
          self.check_array_len(items.length().to_uint64() + 1UL)
          items.push(self.get(m, self.key_at(i)))
          if items.length().to_uint64() >= lim64 {
            return self.new_array(items)
          }
          i = i + 1UL
        }
        q = p
        continue
      }
    }
    q = self.rx_advance(c, q.to_uint64(), unicode).to_uint()
  }
  self.check_array_len(items.length().to_uint64() + 1UL)
  items.push(self.substring(text, p, c.len))
  self.new_array(items)
}

///|
priv enum RxFind {
  At(UInt32)
  Nowhere
  Slow(UInt32)
}

///|
fn rx_find_bytes(
  h : ArrayView[Byte],
  n : ArrayView[Byte],
  from : UInt32,
) -> RxFind {
  let m = n.length()
  let len = h.length()
  let mut i = u32i(from)
  if m == 0 {
    return At(from)
  }
  if i + m > len {
    return Nowhere
  }
  let first = n[0]
  let last = n[m - 1]
  let from_i = i
  let mut spent = 0UL
  let m64 = m.to_uint64()
  while i + m <= len {
    if h[i] == first && h[i + m - 1] == last {
      let mut eq = true
      for k = 1; k < m - 1; k = k + 1 {
        if h[i + k] != n[k] {
          eq = false
          break
        }
      }
      if eq {
        return At(i2u32(i))
      }
      spent = spent + m64
      if spent > (i - from_i).to_uint64() * 8UL + 8192UL {
        return Slow(i2u32(i + 1))
      }
    }
    i = i + 1
  }
  Nowhere
}

///|
fn rx_find_wide(
  h : ArrayView[UInt16],
  n : ArrayView[UInt16],
  from : UInt32,
) -> RxFind {
  let m = n.length()
  let len = h.length()
  let mut i = u32i(from)
  if m == 0 {
    return At(from)
  }
  if i + m > len {
    return Nowhere
  }
  let first = n[0]
  let last = n[m - 1]
  let from_i = i
  let mut spent = 0UL
  let m64 = m.to_uint64()
  while i + m <= len {
    if h[i] == first && h[i + m - 1] == last {
      let mut eq = true
      for k = 1; k < m - 1; k = k + 1 {
        if h[i + k] != n[k] {
          eq = false
          break
        }
      }
      if eq {
        return At(i2u32(i))
      }
      spent = spent + m64
      if spent > (i - from_i).to_uint64() * 8UL + 8192UL {
        return Slow(i2u32(i + 1))
      }
    }
    i = i + 1
  }
  Nowhere
}

///|
fn Runtime::rx_find_places(
  self : Runtime,
  text : Chars,
  pat : Chars,
  limit : UInt32,
) -> (Array[UInt32], UInt32?) raise Throw {
  let out : Array[UInt32] = []
  let wide_pat : Array[UInt16] = if text.wide && !pat.wide {
    let pn = self.rx_narrow(pat)
    let arr : Array[UInt16] = Array(capacity=pn.length())
    for i = 0; i < pn.length(); i = i + 1 {
      arr.push(pn[i].to_uint16())
    }
    arr
  } else {
    []
  }
  let thin_pat : Array[Byte] = if !text.wide && pat.wide {
    let pu = self.rx_units(pat)
    let arr : Array[Byte] = Array(capacity=pu.length())
    for i = 0; i < pu.length(); i = i + 1 {
      if pu[i] > 255 {
        return (out, None)
      }
      arr.push(pu[i].to_byte())
    }
    arr
  } else {
    []
  }
  let lim64 = limit.to_uint64()
  let mut at = 0U
  while out.length().to_uint64() < lim64 {
    self.rx_poll(out.length().to_uint64())
    let next = if text.wide {
      let p = if pat.wide { self.rx_units(pat) } else { wide_pat[:] }
      rx_find_wide(self.rx_units(text), p, at)
    } else {
      let p = if pat.wide { thin_pat[:] } else { self.rx_narrow(pat) }
      rx_find_bytes(self.rx_narrow(text), p, at)
    }
    match next {
      At(i) => {
        let scanned = (if i >= at { (i - at).to_uint64() } else { 0UL }) +
          pat.len.to_uint64()
        if scanned >= 64UL {
          self.poll_work(scanned / 16UL)
        }
        out.push(i)
        at = i + pat.len
      }
      Nowhere => {
        let scanned = if text.len >= at { (text.len - at).to_uint64() } else { 0UL }
        if scanned >= 64UL {
          self.poll_work(scanned / 16UL)
        }
        break
      }
      Slow(from) => {
        let scanned = if from >= at { (from - at).to_uint64() } else { 0UL }
        if scanned >= 64UL {
          self.poll_work(scanned / 16UL)
        }
        return (out, Some(from))
      }
    }
  }
  (out, None)
}

///|
/// Where String split and replace find their text without a symbol hook.
/// Falls back to KMP prefix function after too many near misses.
fn Runtime::rx_positions(
  self : Runtime,
  text : Chars,
  needle : Chars,
  limit : UInt32,
) -> Array[UInt32] raise Throw {
  if limit == 0U || needle.len > text.len {
    return []
  }
  let lim64 = limit.to_uint64()
  if needle.len == 0U {
    let want = if lim64 < text.len.to_uint64() + 1UL {
      lim64
    } else {
      text.len.to_uint64() + 1UL
    }
    self.check_array_len(want)
    if want * 4UL > self.heap_limit {
      raise self.range_error("Array length exceeds sandbox limit")
    }
    let out : Array[UInt32] = []
    for i = 0U; i <= text.len; i = i + 1U {
      if i > 0U && (i & 1023U) == 0U {
        self.poll_work(128UL)
      }
      out.push(i)
      if out.length().to_uint64() == lim64 {
        break
      }
    }
    let rem_p = out.length().to_uint64() & 1023UL
    if rem_p >= 64UL {
      self.poll_work(rem_p / 8UL)
    }
    return out
  }
  let (out, rest) = self.rx_find_places(text, needle, limit)
  self.rx_poll(0UL)
  let from = match rest {
    Some(f) => f
    None => return out
  }
  let prefix : Array[UInt32] = Array(capacity=u32i(needle.len))
  prefix.push(0U)
  let mut k = 0U
  for i = 1U; i < needle.len; i = i + 1U {
    if (i & 4095U) == 0U {
      self.poll()
    }
    let u = self.unit(needle, i)
    while k > 0U && u != self.unit(needle, k) {
      k = prefix[u32i(k - 1U)]
    }
    if u == self.unit(needle, k) {
      k = k + 1U
    }
    prefix.push(k)
  }
  k = 0U
  for i = from; i < text.len; i = i + 1U {
    if ((i - from) & 4095U) == 0U {
      self.poll()
    }
    let u = self.unit(text, i)
    while k > 0U && u != self.unit(needle, k) {
      k = prefix[u32i(k - 1U)]
    }
    if u == self.unit(needle, k) {
      k = k + 1U
    }
    if k == needle.len {
      self.rx_poll(out.length().to_uint64())
      out.push(i + 1U - k)
      if out.length().to_uint64() == lim64 {
        break
      }
      k = 0U
    }
  }
  out
}

///|
fn Runtime::rx_plain_split(
  self : Runtime,
  text : Value,
  sep : Value,
  arg : Value,
) -> Value raise Throw {
  let limit = self.rx_limit(arg)
  let s = self.to_string(sep)
  if limit == 0U {
    return self.new_array([])
  }
  if sep.is_undefined() {
    self.check_array_len(1UL)
    return self.new_array([text])
  }
  let c = self.chars(text)
  let needle = self.chars(s)
  let items : Array[Value] = []
  if needle.len == 0U {
    let n = if c.len < limit { c.len } else { limit }
    self.check_array_len(n.to_uint64())
    for i = 0U; i < n; i = i + 1U {
      self.rx_poll(i.to_uint64())
      items.push(self.str_unit(self.unit(c, i)))
    }
  } else {
    let max_arr = self.max_allowed_array_len()
    let cap = if max_arr < 0xFFFF_FFFEUL && limit.to_uint64() > max_arr + 1UL {
      (max_arr + 1UL).to_uint()
    } else {
      limit
    }
    let mut from = 0U
    let positions = self.rx_positions(c, needle, cap)
    for i = 0; i < positions.length(); i = i + 1 {
      self.rx_poll(i.to_uint64())
      self.check_array_len(items.length().to_uint64() + 1UL)
      let pos = positions[i]
      items.push(self.substring(text, from, pos))
      from = pos + needle.len
    }
    if items.length().to_uint64() < limit.to_uint64() {
      self.check_array_len(items.length().to_uint64() + 1UL)
      items.push(self.substring(text, from, c.len))
    }
  }
  self.new_array(items)
}
