// GetSubstitution and callable replacers, shared by String and RegExp searches,
// with SandboxLimits string-length and polling enforcement.
// Ported from .upstream/blood-browser/pkg/engine/js/regexp_replace.blood.

///|
fn Runtime::rx_plain_replace(
  self : Runtime,
  text : Value,
  needle : Value,
  arg : Value,
  all : Bool,
) -> Value raise Throw {
  let replacement = if self.is_callable(arg) {
    arg
  } else {
    self.to_string(arg)
  }
  let input = self.chars(text)
  let pattern = self.chars(needle)
  let positions = self.rx_positions(
    input,
    pattern,
    if all { 0xFFFF_FFFFU } else { 1U },
  )
  if positions.is_empty() {
    return text
  }
  let max_len = self.max_allowed_string_len()
  let b = StrBuf::new()
  let mut from = 0U
  for i = 0; i < positions.length(); i = i + 1 {
    self.rx_poll(i.to_uint64())
    let pos = positions[i]
    let chunk = if pos > from { (pos - from).to_uint64() } else { 0UL }
    if b.len().to_uint64() + chunk > max_len {
      raise self.range_error("Invalid string length")
    }
    b.push_chars(self, input, from, pos)
    if chunk >= 64UL {
      self.poll()
    }
    self.rx_substitute(b, replacement, text, pos, [needle], val_undefined)
    from = pos + pattern.len
  }
  let tail = if input.len > from { (input.len - from).to_uint64() } else { 0UL }
  if b.len().to_uint64() + tail > max_len {
    raise self.range_error("Invalid string length")
  }
  b.push_chars(self, input, from, input.len)
  if tail >= 64UL {
    self.poll()
  }
  self.rx_finish(b)
}

///|
fn Runtime::rx_replace(
  self : Runtime,
  text : Value,
  results : Array[Value],
  replacement : Value,
) -> Value raise Throw {
  if results.is_empty() {
    return text
  }
  let input = self.chars(text)
  let max_len = self.max_allowed_string_len()
  let mut from = 0U
  let b = StrBuf::new()
  let captures : Array[Value] = []
  // All exec calls happen before the first replacement. Read each result only
  // now, since earlier callbacks may have changed later results.
  for r_idx = 0; r_idx < results.length(); r_idx = r_idx + 1 {
    self.rx_poll(r_idx.to_uint64())
    let m = results[r_idx]
    let n = self.length_of(m)
    let matched = self.to_string(self.get(m, Key::index(0U)))
    let index = self.to_integer(self.get(m, sym_index))
    let max_pos = input.len.to_double()
    let clamped = if index > 0.0 {
      if index >= max_pos { max_pos } else { index }
    } else {
      0.0
    }
    let pos = clamped.to_uint()
    captures.clear()
    captures.push(matched)
    if n > 1_048_576UL {
      raise self.range_error("Too many captures")
    }
    let mut i = 1UL
    while i < n {
      if (i & 255UL) == 0UL {
        self.poll()
      }
      let item = self.get(m, Key::index(i.to_uint()))
      captures.push(
        if item.is_undefined() { val_undefined } else { self.to_string(item) },
      )
      i = i + 1UL
    }
    let groups = self.get(m, sym_groups)
    // Even an overlapping custom result must run the replacer.
    if pos < from {
      let discard = StrBuf::new()
      self.rx_substitute(discard, replacement, text, pos, captures, groups)
    } else {
      let chunk = if pos > from { (pos - from).to_uint64() } else { 0UL }
      if b.len().to_uint64() + chunk > max_len {
        raise self.range_error("Invalid string length")
      }
      b.push_chars(self, input, from, pos)
      if chunk >= 64UL {
        self.poll()
      }
      self.rx_substitute(b, replacement, text, pos, captures, groups)
      from = pos + self.str_len(matched)
    }
  }
  if from < input.len {
    let tail = (input.len - from).to_uint64()
    if b.len().to_uint64() + tail > max_len {
      raise self.range_error("Invalid string length")
    }
    b.push_chars(self, input, from, input.len)
    if tail >= 64UL {
      self.poll()
    }
  }
  self.rx_finish(b)
}

///|
fn Runtime::rx_finish(self : Runtime, b : StrBuf) -> Value raise Throw {
  self.check_string_len(b.len().to_uint64(), b.is_wide)
  self.build_str(b)
}

///|
fn Runtime::rx_substitute(
  self : Runtime,
  b : StrBuf,
  replacement : Value,
  text : Value,
  pos : UInt32,
  captures : ArrayView[Value],
  named : Value,
) -> Unit raise Throw {
  let max_len = self.max_allowed_string_len()
  if self.is_callable(replacement) {
    let args : Array[Value] = Array(capacity=captures.length() + 3)
    for i = 0; i < captures.length(); i = i + 1 {
      args.push(captures[i])
    }
    args.push(Value::uint(pos.to_uint64()))
    args.push(text)
    if !named.is_undefined() {
      args.push(named)
    }
    let result = self.call(replacement, val_undefined, args)
    let s = self.to_string(result)
    if b.len().to_uint64() + self.str_len(s).to_uint64() > max_len {
      raise self.range_error("Invalid string length")
    }
    b.push_value(self, s)
    self.check_string_len(b.len().to_uint64(), b.is_wide)
    return
  }
  let groups = if named.is_undefined() {
    val_undefined
  } else {
    self.to_object(named)
  }
  let input = self.chars(text)
  let sub = self.chars(replacement)
  let mut no_close = false
  let mut i = 0U
  while i < sub.len {
    if (i & 1023U) == 0U {
      self.poll()
    }
    if b.len().to_uint64() > max_len {
      raise self.range_error("Invalid string length")
    }
    let c = self.unit(sub, i)
    i = i + 1U
    if c != 36U || i == sub.len {
      b.push_unit(c)
      continue
    }
    let d = self.unit(sub, i)
    if d == 36U {
      b.push_unit(36U)
    } else if d == 38U {
      let m0 = captures[0]
      if b.len().to_uint64() + self.str_len(m0).to_uint64() > max_len {
        raise self.range_error("Invalid string length")
      }
      b.push_value(self, m0)
    } else if d == 96U {
      if b.len().to_uint64() + pos.to_uint64() > max_len {
        raise self.range_error("Invalid string length")
      }
      b.push_chars(self, input, 0U, pos)
      if pos >= 64U {
        self.poll()
      }
    } else if d == 39U {
      let end = pos + self.str_len(captures[0])
      if end < input.len {
        let tail = (input.len - end).to_uint64()
        if b.len().to_uint64() + tail > max_len {
          raise self.range_error("Invalid string length")
        }
        b.push_chars(self, input, end, input.len)
        if tail >= 64UL {
          self.poll()
        }
      }
    } else if d >= 48U && d <= 57U {
      let mut k = u32i(d - 48U)
      if i + 1U < sub.len {
        let e = self.unit(sub, i + 1U)
        if e >= 48U && e <= 57U {
          let two = k * 10 + u32i(e - 48U)
          if two != 0 && two < captures.length() {
            k = two
            i = i + 1U
          }
        }
      }
      if k == 0 || k >= captures.length() {
        b.push_unit(36U)
        continue
      }
      if !captures[k].is_undefined() {
        if b.len().to_uint64() + self.str_len(captures[k]).to_uint64() >
          max_len {
          raise self.range_error("Invalid string length")
        }
        b.push_value(self, captures[k])
      }
    } else if d == 60U && !no_close && !groups.is_undefined() {
      let mut j = i + 1U
      while j < sub.len && self.unit(sub, j) != 62U {
        j = j + 1U
      }
      if j == sub.len {
        no_close = true
        b.push_unit(36U)
        continue
      }
      let name = self.substring(replacement, i + 1U, j)
      let item = self.get(groups, self.key_of(name))
      if !item.is_undefined() {
        let s = self.to_string(item)
        if b.len().to_uint64() + self.str_len(s).to_uint64() > max_len {
          raise self.range_error("Invalid string length")
        }
        b.push_value(self, s)
      }
      i = j
    } else {
      b.push_unit(36U)
      continue
    }
    i = i + 1U
  }
  self.check_string_len(b.len().to_uint64(), b.is_wide)
}
