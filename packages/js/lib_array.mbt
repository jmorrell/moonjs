// Additional Array.prototype methods (flat, flatMap, toLocaleString),
// @@unscopables, species allocation, Array.of, Array.from, and concat.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_array.blood.

///|
let array_unscopables : ReadOnlyArray[String] = [
  "at", "copyWithin", "entries", "fill", "find", "findIndex", "findLast",
  "findLastIndex", "flat", "flatMap", "includes", "keys", "toReversed",
  "toSorted", "toSpliced", "values",
]

///|
fn Runtime::install_lib_array(self : Runtime) -> Unit {
  let m = self.add_mod({ f: lib_array_dispatch })
  let p = self.proto(P_ARRAY)
  self.install(p, m, [
    def_method("flat", 0U),
    def_method("flatMap", 1U, len=1U),
    def_method("toLocaleString", 2U),
  ])
  let skip = self.new_object_with(val_null, CLASS_OBJECT, 0U)
  for i = 0; i < array_unscopables.length(); i = i + 1 {
    self.define_prop(skip, self.key(array_unscopables[i]), val_true)
  }
  self.define_flags(p, sym_at_unscopables, skip, CONFIGURABLE)
}

///|
fn lib_array_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let a : Args = { base, argc }
  let v = try {
    rt.lib_array_extra(id, a)
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
priv struct FlatFrame {
  src : Value
  mut index : UInt64
  len : UInt64
  depth : Double
}

///|
fn Runtime::lib_array_extra(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let o = self.to_object(self.this_val(a))
  let len = self.length_of(o)
  if id == 2U {
    let locales = self.arg(a, 0U)
    let options = self.arg(a, 1U)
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
      let max_len = self.max_allowed_string_len()
      let half_heap = self.heap_limit / 2UL
      let limit = if max_len < half_heap { max_len } else { half_heap }
      let buf = StrBuf::new()
      for i = 0UL; i < len; i = i + 1UL {
        if i % 256UL == 0UL {
          self.poll()
        }
        if i != 0UL {
          if buf.len().to_uint64() + 1UL > limit {
            raise self.range_error("Invalid string length")
          }
          let comma = self.str_unit(44U)
          buf.push_value(self, comma)
        }
        let v = self.get(o, self.key_at(i))
        if !v.is_nullish() {
          let item = self.invoke(v, sym_to_locale_string, [locales, options])
          let text = self.to_string(item)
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
    return res
  }
  let x = self.arg(a, 0U)
  if id == 1U && !self.is_callable(x) {
    raise self.type_error("Mapper must be a function")
  }
  let depth = if id == 1U || x.is_undefined() {
    1.0
  } else {
    self.to_integer(x)
  }
  let result = self.lib_species_array(o, 0UL)
  let frames : Array[FlatFrame] = []
  let mut current : FlatFrame = { src: o, index: 0UL, len, depth }
  let mut output = 0UL
  let _ = self.push(o)
  let _ = self.push(result)
  while true {
    if current.index >= current.len {
      match frames.pop() {
        None => break
        Some(prev) => {
          current = prev
          continue
        }
      }
    }
    let i = current.index
    current.index = i + 1UL
    if i % 256UL == 0UL {
      self.poll()
    }
    let k = self.key_at(i)
    if !self.has(current.src, k) {
      continue
    }
    let mut v = self.get(current.src, k)
    if id == 1U && frames.is_empty() {
      v = self.call_rooted(x, self.arg(a, 1U), [v, Value::uint(i), o])
    }
    if current.depth > 0.0 && self.is_array(v) {
      if frames.length() >= 65536 {
        raise self.range_error("Maximum flattening depth exceeded")
      }
      frames.push(current)
      current = {
        src: v,
        index: 0UL,
        len: self.length_of(v),
        depth: current.depth - 1.0,
      }
    } else {
      if output >= 9007199254740991UL {
        raise self.type_error("Too many flattened elements")
      }
      self.check_array_len(output + 1UL)
      self.create(result, self.key_at(output), v)
      output = output + 1UL
    }
  }
  result
}

///|
/// Only a default species guarantees a fresh dense array. Never bulk
/// copy to a user-provided array: it can be frozen or even the source.
fn Runtime::array_species_ctor(
  self : Runtime,
  src : Value,
) -> Value raise Throw {
  if !self.is_array(src) {
    return val_undefined
  }
  let mut ctor = self.get(src, sym_constructor)
  if self.is_constructor(ctor) {
    let intrinsic = self.default_prototype(ctor, F_ARRAY)
    if ctor == intrinsic && intrinsic != self.proto(F_ARRAY) {
      return val_undefined
    }
  }
  if ctor.is_object() {
    ctor = self.get(ctor, sym_at_species)
    if ctor.is_null() {
      return val_undefined
    }
  }
  if ctor == self.proto(F_ARRAY) {
    return val_undefined
  }
  if !ctor.is_undefined() && !self.is_constructor(ctor) {
    raise self.type_error("Invalid array species")
  }
  ctor
}

///|
fn Runtime::array_alloc(
  self : Runtime,
  ctor : Value,
  n : UInt64,
) -> Value raise Throw {
  if self.is_constructor(ctor) && ctor != self.proto(F_ARRAY) {
    return self.construct(ctor, [Value::uint(n)])
  }
  if n > 0xFFFF_FFFFUL {
    raise self.range_error("Invalid array length")
  }
  self.new_array_sized(n.to_uint())
}

///|
fn Runtime::lib_species_array(
  self : Runtime,
  o : Value,
  n : UInt64,
) -> Value raise Throw {
  let ctor = self.array_species_ctor(o)
  self.array_alloc(ctor, n)
}

///|
fn Runtime::lib_array_of(
  self : Runtime,
  ctor : Value,
  a : Args,
) -> Value raise Throw {
  self.check_array_len(a.argc.to_uint64())
  let result = self.array_alloc(ctor, a.argc.to_uint64())
  for i = 0U; i < a.argc; i = i + 1U {
    if (i & 255U) == 0U {
      self.poll()
    }
    self.create(result, Key::index(i), self.arg(a, i))
  }
  self.set(result, sym_length, Value::uint(a.argc.to_uint64()))
  result
}

///|
fn Runtime::lib_array_from(
  self : Runtime,
  ctor : Value,
  src : Value,
  map : Value,
  this : Value,
) -> Value raise Throw {
  if !map.is_undefined() && !self.is_callable(map) {
    raise self.type_error("Invalid mapping function")
  }
  let f = self.get_method(src, sym_at_iterator)
  if !f.is_undefined() {
    let result = if self.is_constructor(ctor) {
      self.construct(ctor, [])
    } else {
      self.new_array([])
    }
    let object = self.call(f, src, [])
    if !object.is_object() {
      raise self.type_error("Iterator must be an object")
    }
    let it : Iter = { object, next: self.get(object, sym_next) }
    let mut i = 0UL
    let _ = self.push(result)
    let _ = self.push(it.object)
    let _ = self.push(it.next)
    while true {
      match self.step(it) {
        None => break
        Some(v) => {
          {
            errdefer {
              self.close_after_throw(it)
            }
            if i % 256UL == 0UL {
              self.poll()
            }
            if i >= 9007199254740991UL {
              raise self.type_error("Too many iterator results")
            }
            self.check_array_len(i + 1UL)
            let x = if map.is_undefined() {
              v
            } else {
              self.call_rooted(map, this, [v, Value::uint(i)])
            }
            self.create(result, self.key_at(i), x)
          }
          i = i + 1UL
        }
      }
    }
    self.set(result, sym_length, Value::uint(i))
    return result
  }
  let o = self.to_object(src)
  let n = self.length_of(o)
  self.check_array_len(n)
  let result = self.array_alloc(ctor, n)
  let _ = self.push(o)
  let _ = self.push(result)
  for i = 0UL; i < n; i = i + 1UL {
    if i % 256UL == 0UL {
      self.poll()
    }
    let k = self.key_at(i)
    let v = self.get(o, k)
    let x = if map.is_undefined() {
      v
    } else {
      self.call_rooted(map, this, [v, Value::uint(i)])
    }
    self.create(result, k, x)
  }
  self.set(result, sym_length, Value::uint(n))
  result
}

///|
fn Runtime::lib_array_concat(
  self : Runtime,
  o : Value,
  a : Args,
) -> Value raise Throw {
  let result = self.lib_species_array(o, 0UL)
  let mut index = 0UL
  for j = 0U; j <= a.argc; j = j + 1U {
    let src = if j == 0U { o } else { self.arg(a, j - 1U) }
    let spread = if src.is_object() {
      self.get(src, sym_at_is_concat_spreadable)
    } else {
      val_undefined
    }
    let is_spreadable = if spread.is_undefined() {
      self.is_array(src)
    } else {
      self.truthy(spread)
    }
    if is_spreadable {
      let n = self.length_of(src)
      if index + n > 9007199254740991UL {
        raise self.type_error("Invalid length")
      }
      self.check_array_len(index + n)
      for i = 0UL; i < n; i = i + 1UL {
        if i % 256UL == 0UL {
          self.poll()
        }
        let v = self.maybe_element(src, self.key_at(i))
        if !v.is_empty() {
          self.create(result, self.key_at(index), v)
        }
        index = index + 1UL
      }
    } else {
      if index >= 9007199254740991UL {
        raise self.type_error("Invalid length")
      }
      self.check_array_len(index + 1UL)
      self.create(result, self.key_at(index), src)
      index = index + 1UL
    }
  }
  self.set(result, sym_length, Value::uint(index))
  result
}
