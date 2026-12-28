// HTML structuredClone built-in and shared-buffer owner / collection entry helpers.
// Ported from .upstream/blood-browser/pkg/engine/js/typed_clone.blood.
//
// Records each cloned object before traversing children (handling cycles) and
// delays detaching transfer buffers until the entire graph succeeds.

///|
fn Runtime::install_clone(self : Runtime) -> Unit {
  let m = self.add_mod({ f: clone_dispatch })
  let f = self.new_native(m, 0U, "structuredClone", 1U)
  self.define_global("structuredClone", f)
}

///|
fn clone_dispatch(
  rt : Runtime,
  _id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let result = try {
    rt.clone_call({ base, argc })
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = result
  true
}

///|
fn Runtime::clone_error(self : Runtime) -> Throw {
  Throw(self.named_dom_error("DataCloneError", "Value could not be cloned"))
}

///|
fn Runtime::clone_call(self : Runtime, a : Args) -> Value raise Throw {
  if a.argc == 0U {
    raise self.type_error("structuredClone requires a value")
  }
  let opts = self.arg(a, 1U)
  let list = if opts.is_nullish() {
    val_undefined
  } else {
    self.get_str(opts, "transfer")
  }
  let transfer : Array[Value] = if list.is_undefined() {
    []
  } else {
    self.iterate_to_vec(list)
  }
  let seen_transfer : Set[UInt32] = Set([])
  for i = 0; i < transfer.length(); i = i + 1 {
    let buffer = transfer[i]
    if self.class_of(buffer) != CLASS_ARRAY_BUFFER ||
      self.hidden(buffer, 2U) == val_true ||
      self.detached(buffer) ||
      self.immutable_buffer(buffer) ||
      self.typed_wasm_locked(buffer) ||
      !seen_transfer.insert_and_check(buffer.ix()) {
      raise self.clone_error()
    }
  }
  let copy = self.structured_clone(self.arg(a, 0U))
  for i = 0; i < transfer.length(); i = i + 1 {
    if self.detached(transfer[i]) {
      raise self.clone_error()
    }
  }
  for i = 0; i < transfer.length(); i = i + 1 {
    self.detach_buffer(transfer[i])
  }
  copy
}

///|
fn Runtime::structured_clone(self : Runtime, value : Value) -> Value raise Throw {
  self.no_gc = self.no_gc + 1U
  let res = {
    errdefer {
      self.no_gc = self.no_gc - 1U
    }
    let seen : Map[UInt32, Value] = Map([])
    self.clone_value(value, seen, 0)
  }
  self.no_gc = self.no_gc - 1U
  res
}

///|
fn Runtime::clone_enumerable_names(
  self : Runtime,
  obj : Value,
) -> Array[Key] raise Throw {
  let result : Array[Key] = []
  let keys = self.own_keys(obj.ix())
  for i = 0; i < keys.length(); i = i + 1 {
    let k = keys[i]
    if k.is_symbol() {
      continue
    }
    match self.get_own(obj.ix(), k) {
      Some(d) => if (d.flags & ENUMERABLE) != 0U { result.push(k) }
      None => ()
    }
  }
  result
}

///|
fn Runtime::clone_value(
  self : Runtime,
  x : Value,
  seen : Map[UInt32, Value],
  depth : Int,
) -> Value raise Throw {
  if x.is_symbol() {
    raise self.clone_error()
  }
  if !x.is_object() {
    self.check_value_depth(depth)
    return x
  }
  match seen.get(x.ix()) {
    Some(v) => return v
    None => ()
  }
  self.check_value_depth(depth)
  self.poll()
  let cls = self.class_of(x)
  let v : Value = if cls == CLASS_ARRAY {
    self.new_array_sized(self.array_len(x.ix()))
  } else if cls == CLASS_OBJECT {
    self.new_object()
  } else if cls == CLASS_MAP || cls == CLASS_SET {
    self.ordered_new(
      self.proto(if cls == CLASS_MAP { P_MAP } else { P_SET }),
      cls,
    )
  } else if cls == CLASS_STRING ||
    cls == CLASS_BOOLEAN ||
    cls == CLASS_BIGINT ||
    cls == CLASS_NUMBER {
    self.to_object(self.hidden(x, 0U))
  } else if cls == CLASS_DATE {
    let d = self.new_object_with(self.proto(P_DATE), CLASS_DATE, 1U)
    self.set_hidden(d, 0U, self.hidden(x, 0U))
    d
  } else if cls == CLASS_REGEXP {
    let pat = self.hidden(x, 0U)
    let flg = self.hidden(x, 1U)
    self.regexp_literal(
      if pat.is_undefined() { empty_string } else { pat },
      if flg.is_undefined() { empty_string } else { flg },
    )
  } else if cls == CLASS_ERROR {
    let message = self.get(x, sym_message)
    let text = self.to_text(message)
    let name = self.get(x, sym_name)
    let name_s = self.to_text(name)
    if self.web_globals &&
      self.proto_of(x.ix()) == self.proto(P_DOM_EXCEPTION) {
      self.named_dom_error(name_s, text)
    } else {
      let which = match name_s {
        "TypeError" => P_TYPE_ERROR
        "RangeError" => P_RANGE_ERROR
        "SyntaxError" => P_SYNTAX_ERROR
        "ReferenceError" => P_REFERENCE_ERROR
        "EvalError" => P_EVAL_ERROR
        "URIError" => P_URI_ERROR
        _ => P_ERROR
      }
      self.new_error(which, text)
    }
  } else if self.web_globals && self.is_state(x, STATE_BLOB) {
    let src_buf = self.hidden(x, 1U)
    let ty = self.hidden(x, 2U)
    let b = self.new_buffer(
      self.proto(P_ARRAY_BUFFER),
      self.buffer_size(src_buf),
      val_undefined,
      false,
    )
    self.copy_buffer(b, src_buf, 0UL)
    self.new_state_object(self.proto(P_BLOB), STATE_BLOB, [b, ty])
  } else if cls == CLASS_ARRAY_BUFFER {
    if self.detached(x) {
      raise self.clone_error()
    }
    if self.hidden(x, 2U) == val_true {
      // A raw (non-int) backing index marks this as a non-owning alias to the
      // GC; slot 3 roots the owning SharedArrayBuffer instead.
      let owner = self.shared_owner(x)
      let alias_buf = self.new_object_with(
        self.proto(P_SHARED_ARRAY_BUFFER),
        CLASS_ARRAY_BUFFER,
        4U,
      )
      self.set_hidden(
        alias_buf,
        0U,
        Value::raw(self.hidden(owner, 0U).ix().to_uint64()),
      )
      self.set_hidden(alias_buf, 1U, self.hidden(owner, 1U))
      self.set_hidden(alias_buf, 2U, val_true)
      self.set_hidden(alias_buf, 3U, owner)
      alias_buf
    } else {
      let b = self.new_buffer(
        self.proto(P_ARRAY_BUFFER),
        self.buffer_size(x),
        self.hidden(x, 1U),
        false,
      )
      self.copy_buffer(b, x, 0UL)
      if self.immutable_buffer(x) {
        self.set_hidden(b, 3U, val_true)
      }
      b
    }
  } else if cls == CLASS_DATA_VIEW || cls == CLASS_TYPED_ARRAY {
    if self.view_span(x) is None {
      raise self.clone_error()
    }
    let b = self.clone_value(self.hidden(x, 0U), seen, depth + 1)
    let kind = self.hidden(x, 3U).ix()
    let data = cls == CLASS_DATA_VIEW
    let proto = self.proto(if data { P_DATA_VIEW } else { P_INT8_ARRAY + kind })
    self.new_view(
      proto,
      b,
      self.hidden(x, 1U).as_num().to_uint64(),
      self.hidden(x, 2U),
      kind,
      data,
    )
  } else {
    raise self.clone_error()
  }
  seen.set(x.ix(), v)
  if cls == CLASS_MAP || cls == CLASS_SET {
    // Snapshot the insertion log before cloning children: a getter reached
    // through a key could mutate or clear the collection.
    self.check_array_len(self.ordered_size(x).to_uint64())
    let entries : Array[(Value, Value)] = []
    let cursor = OrderedCursor::new()
    let mut snap = 0UL
    while true {
      let at = self.ordered_next(x, cursor)
      if at == 0U {
        break
      }
      snap = snap + 1UL
      if (snap & 255UL) == 0UL {
        self.poll_work(32UL)
      }
      entries.push((self.val(at), self.val(at + 1U)))
    }
    let rem_snap = snap & 255UL
    if rem_snap >= 32UL {
      self.poll_work(rem_snap / 8UL)
    }
    for i = 0; i < entries.length(); i = i + 1 {
      if i > 0 && (i & 255) == 0 {
        self.poll_work(32UL)
      }
      let (ek, ev) = entries[i]
      let k = self.clone_value(ek, seen, depth + 1)
      let val = if cls == CLASS_SET {
        k
      } else {
        self.clone_value(ev, seen, depth + 1)
      }
      self.ordered_insert(v, k, val)
    }
  }
  if cls == CLASS_OBJECT || cls == CLASS_ARRAY {
    let keys = self.clone_enumerable_names(x)
    for i = 0; i < keys.length(); i = i + 1 {
      let k = keys[i]
      let child = self.get(x, k)
      let copy = self.clone_value(child, seen, depth + 1)
      self.define_prop(v, k, copy)
      if self.debt >= self.heap_limit {
        self.poll()
      }
    }
  }
  v
}

///|
fn Runtime::shared_owner(self : Runtime, b : Value) -> Value {
  if self.hidden(b, 0U).is_int() { b } else { self.hidden(b, 3U) }
}
