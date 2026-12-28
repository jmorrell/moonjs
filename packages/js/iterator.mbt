// ECMAScript Iteration protocol, Array Iterator, and String Iterator.
// Ported from .upstream/blood-browser/pkg/engine/js/iterator.blood.

///|
priv struct Iter {
  object : Value
  next : Value
}

///|
fn Runtime::iterate(self : Runtime, v : Value) -> Iter raise Throw {
  let f = self.get_method(v, sym_at_iterator)
  if f.is_undefined() {
    raise self.type_error("Value is not iterable")
  }
  let object = self.call(f, v, [])
  if !object.is_object() {
    raise self.type_error("Iterator is not an object")
  }
  { object, next: self.get(object, sym_next) }
}

///|
fn Runtime::step(self : Runtime, it : Iter) -> Value? raise Throw {
  let o = self.call(it.next, it.object, [])
  if !o.is_object() {
    raise self.type_error("Iterator result is not an object")
  }
  let done = self.get(o, sym_done)
  if self.truthy(done) {
    return None
  }
  Some(self.get(o, sym_value))
}

///|
fn Runtime::close_iter(self : Runtime, it : Iter) -> Unit raise Throw {
  let f = self.get_method(it.object, sym_return)
  if f.is_undefined() {
    return
  }
  let result = self.call(f, it.object, [])
  if !result.is_object() {
    raise self.type_error("Iterator return must produce an object")
  }
}

///|
/// Close an iterator while already propagating an error (ignoring secondary throws).
fn Runtime::close_after_throw(self : Runtime, it : Iter) -> Unit {
  if self.terminated {
    return
  }
  let _ = try {
    let f = self.get_method(it.object, sym_return)
    if !f.is_undefined() {
      let _ = self.call(f, it.object, [])
    }
  } catch {
    _ => ()
  }
}

///|
fn Runtime::iterate_to_vec(
  self : Runtime,
  v : Value,
) -> Array[Value] raise Throw {
  let it = self.iterate(v)
  let items : Array[Value] = []
  self.no_gc = self.no_gc + 1U
  {
    errdefer {
      self.no_gc = self.no_gc - 1U
    }
    while true {
      match self.step(it) {
        None => break
        Some(x) => {
          if items.length().to_uint64() >= self.max_stack.to_uint64() {
            let _ = try {
              self.close_iter(it)
            } catch {
              _ => ()
            }
            raise self.range_error("Too many iterator results")
          }
          items.push(x)
        }
      }
    }
  }
  self.no_gc = self.no_gc - 1U
  items
}

///|
fn Runtime::iter_result(self : Runtime, v : Value, done : Bool) -> Value {
  let o = self.new_object()
  self.define_prop(o, sym_value, v)
  self.define_prop(o, sym_done, Value::bool(done))
  o
}

///|
fn Runtime::install_iterators(self : Runtime) -> Unit {
  let m = self.add_mod({ f: iterator_dispatch })
  let iterator = self.proto(P_ITERATOR)
  self.install(iterator, m, [def_method("@@iterator", 0U)])
  let array = self.proto(P_ARRAY)
  self.install(array, m, [def_method("keys", 1U), def_method("entries", 2U)])
  let values = self.new_native(m, 3U, "values", 0U)
  self.set_intrinsic(F_ARRAY_VALUES, values)
  let key = self.key("values")
  self.define_flags(array, key, values, HIDDEN)
  self.define_flags(array, sym_at_iterator, values, HIDDEN)
  let ap = self.proto(P_ARRAY_ITERATOR)
  self.set_tag(ap, "Array Iterator")
  let next = self.new_native(m, 4U, "next", 0U)
  self.define_flags(ap, sym_next, next, HIDDEN)
  self.set_intrinsic(F_ARRAY_ITERATOR_NEXT, next)
  let sp = self.proto(P_STRING_ITERATOR)
  self.set_tag(sp, "String Iterator")
  self.install(sp, m, [def_method("next", 6U)])
  self.install(self.proto(P_STRING), m, [def_method("@@iterator", 5U)])
}

///|
fn iterator_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let this = rt.this_val({ base, argc })
  let result = try {
    rt.iterator_call(id, this)
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = result
  true
}

///|
fn Runtime::iterator_call(
  self : Runtime,
  id : UInt32,
  this : Value,
) -> Value raise Throw {
  if id == 0U {
    return this
  }
  if id <= 3U {
    let o = self.to_object(this)
    return self.new_state_object(
      self.proto(P_ARRAY_ITERATOR),
      STATE_ARRAY_ITERATOR,
      [o, Value::int(0), Value::raw(id.to_uint64())],
    )
  }
  if id == 5U {
    if this.is_nullish() {
      raise self.type_error("String iterator needs a receiver")
    }
    let s = self.to_string(this)
    return self.new_state_object(
      self.proto(P_STRING_ITERATOR),
      STATE_STRING_ITERATOR,
      [s, Value::int(0)],
    )
  }
  let kind = if id == 4U { STATE_ARRAY_ITERATOR } else { STATE_STRING_ITERATOR }
  if !self.is_state(this, kind) {
    raise self.type_error("Invalid iterator receiver")
  }
  let o = self.hidden(this, 1U)
  if o.is_undefined() {
    return self.iter_result(val_undefined, true)
  }
  let index = self.hidden(this, 2U)
  let i = index.as_num().to_uint64()
  let len = if id != 4U {
    self.str_len(o).to_uint64()
  } else if self.class_of(o) == CLASS_TYPED_ARRAY {
    if self.view_span(o) is None {
      raise self.type_error("Invalid typed array iterator")
    }
    self.typed_length(o)
  } else {
    self.length_of(o)
  }
  if i >= len {
    self.set_hidden(this, 1U, val_undefined)
    return self.iter_result(val_undefined, true)
  }
  if id == 6U {
    let c = self.chars(o)
    let mut j = i.to_uint() + 1U
    let first = self.unit(c, j - 1U)
    if first >= 0xD800U && first < 0xDC00U && j < c.len {
      let second = self.unit(c, j)
      if second >= 0xDC00U && second < 0xE000U {
        j = j + 1U
      }
    }
    self.set_hidden(this, 2U, Value::uint(j.to_uint64()))
    let s = self.substring(o, i.to_uint(), j)
    return self.iter_result(s, false)
  }
  self.set_hidden(this, 2U, Value::uint(i + 1UL))
  let mode = self.hidden(this, 3U).bits
  if mode == 1UL {
    return self.iter_result(index, false)
  }
  let k = self.key_at(i)
  let mut v = self.get(o, k)
  if mode == 2UL {
    v = self.new_array([index, v])
  }
  self.iter_result(v, false)
}
