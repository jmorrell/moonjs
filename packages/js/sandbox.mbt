// Sandbox host API, capability-clean host globals, async Pending(token) settlement,
// and JsValue <-> VM Value marshaling with SandboxLimits & GC-root safety.

///|
priv struct MarshalBudget {
  mut nodes : Int
  mut bytes : UInt64
  max_nodes : Int
  max_bytes : UInt64
}

///|
/// Return the runtime's configured `SandboxLimits`.
pub fn Runtime::limits(self : Runtime) -> SandboxLimits {
  self.limits
}

///|
/// Return the runtime's configured maximum logical value nesting depth.
pub fn Runtime::max_value_depth(self : Runtime) -> Int {
  let d = self.limits.max_value_depth
  if d < 0 { 0 } else if d > 1024 { 1024 } else { d }
}

///|
fn Runtime::new_marshal_budget(self : Runtime) -> MarshalBudget {
  let max_bytes = if self.heap_limit < 65536UL {
    65536UL
  } else {
    self.heap_limit
  }
  let mut lim = max_bytes / 16UL
  if lim > 262_144UL {
    lim = 262_144UL
  }
  { nodes: 0, bytes: 0UL, max_nodes: lim.to_int(), max_bytes }
}

///|
fn Runtime::charge_marshal_bytes(
  self : Runtime,
  budget : MarshalBudget,
  extra_bytes : UInt64,
) -> Unit raise Throw {
  budget.bytes = budget.bytes + extra_bytes
  if budget.bytes > budget.max_bytes {
    raise self.range_error("Marshaled value exceeds sandbox limit")
  }
  if extra_bytes >= 64UL {
    self.poll_work(extra_bytes / 16UL)
  }
}

///|
fn Runtime::charge_marshal(
  self : Runtime,
  budget : MarshalBudget,
  extra_bytes : UInt64,
) -> Unit raise Throw {
  budget.nodes = budget.nodes + 1
  budget.bytes = budget.bytes + 16UL + extra_bytes
  if budget.nodes > budget.max_nodes || budget.bytes > budget.max_bytes {
    raise self.range_error("Marshaled value exceeds sandbox limit")
  }
  let mut work = 0UL
  if (budget.nodes & 63) == 0 {
    work = work + 64UL
  }
  if extra_bytes >= 64UL {
    work = work + extra_bytes / 16UL
  }
  if work > 0UL {
    self.poll_work(work)
  }
}

///|
/// Estimate worst-case JSON-escaped UTF-16 output bytes for a string so
/// control-character expansion (up to 6x in `\u00xx`) cannot blow past `max_bytes`.
fn escaped_wire_bytes(s : String) -> UInt64 {
  let mut total = 0UL
  for i = 0; i < s.length(); i = i + 1 {
    let u = s.code_unit_at(i).to_int()
    total = total + (if u < 32 { 12UL } else if u == 34 || u == 92 { 4UL } else { 2UL })
  }
  total
}

///|
fn Runtime::check_value_depth(self : Runtime, depth : Int) -> Unit raise Throw {
  if depth > self.max_value_depth() {
    raise self.range_error("Maximum value depth exceeded")
  }
}

///|
fn[T] Runtime::with_root(
  self : Runtime,
  v : Value,
  f : (Root) -> T raise Throw,
) -> T raise Throw {
  let root = self.root(v)
  errdefer {
    self.unroot(root)
  }
  let out = f(root)
  self.unroot(root)
  out
}

///|
fn Runtime::check_host_error_message(
  self : Runtime,
  message : String,
) -> String {
  let max_len = self.max_allowed_string_len().to_int()
  if message.length() <= max_len {
    message
  } else {
    message[:max_len].to_owned()
  }
}

///|
fn Runtime::to_js_error(self : Runtime, v : Value) -> JsError {
  JsError(message=self.format_uncaught(v), terminated=self.terminated)
}

///|
/// Marshal an internal VM `Value` into a host-facing `JsValue`, enforcing
/// `SandboxLimits` (`max_value_depth`, `max_array_len`, `heap_limit`, `max_steps`,
/// and `check_cancelled`) with GC-safe rooting across getter invocations.
pub fn Runtime::to_js_value(self : Runtime, v : Value) -> JsValue raise Throw {
  let budget = self.new_marshal_budget()
  self.to_js_value_depth(v, 0, budget)
}

///|
fn Runtime::to_js_value_eval(self : Runtime, v : Value) -> JsValue raise Throw {
  let budget = self.new_marshal_budget()
  self.to_js_value_depth(v, 0, budget, strict=false)
}

///|
fn Runtime::to_js_value_depth(
  self : Runtime,
  v : Value,
  depth : Int,
  budget : MarshalBudget,
  strict? : Bool = true,
) -> JsValue raise Throw {
  self.check_value_depth(depth)
  if v.is_undefined() {
    self.charge_marshal(budget, 0UL)
    return JsValue::Undefined
  }
  if v.is_null() {
    self.charge_marshal(budget, 0UL)
    return JsValue::Null
  }
  if v.is_bool() {
    self.charge_marshal(budget, 0UL)
    return JsValue::Bool(v.bits == val_true.bits)
  }
  if v.is_number() {
    self.charge_marshal(budget, 0UL)
    return JsValue::Number(v.as_num())
  }
  if v.is_string() {
    let slen = self.str_len(v).to_uint64()
    self.check_string_len(slen, true)
    self.charge_marshal(budget, slen * 2UL)
    let s = self.to_mbt_string(v)
    let esc = escaped_wire_bytes(s)
    if esc > slen * 2UL {
      self.charge_marshal_bytes(budget, esc - slen * 2UL)
    }
    return JsValue::String(s)
  }
  if v.is_bigint() {
    let s = self.to_mbt_string(self.bigint_to_string(v, 10U))
    self.check_string_len(s.length().to_uint64(), false)
    self.charge_marshal(budget, s.length().to_uint64() * 2UL)
    return JsValue::BigInt(s)
  }
  if v.is_symbol() {
    let d = self.val(v.ix() + 1U)
    let s = if d.is_string() {
      let dlen = self.str_len(d).to_uint64()
      self.check_string_len(dlen, true)
      self.to_mbt_string(d)
    } else {
      ""
    }
    self.charge_marshal(budget, escaped_wire_bytes(s))
    return JsValue::Symbol(s)
  }
  if !v.is_object() {
    self.charge_marshal(budget, 0UL)
    return JsValue::Undefined
  }
  self.with_root(v, (root) => {
    let obj = self.rooted(root)
    let cls = self.class_of(obj)
    if cls == CLASS_ARRAY {
      let n = self.array_len(obj.ix())
      self.check_array_len(n.to_uint64())
      if n.to_uint64() > (budget.max_nodes - budget.nodes).to_uint64() {
        raise self.range_error("Marshaled value exceeds sandbox limit")
      }
      self.charge_marshal(budget, 0UL)
      let len = u32i(n)
      let out : Array[JsValue] = []
      for i = 0; i < len; i = i + 1 {
        let elem = self.get(self.rooted(root), Key::index(i2u32(i)))
        out.push(self.to_js_value_depth(elem, depth + 1, budget))
      }
      return JsValue::Array(out)
    }
    if cls == CLASS_ARRAY_BUFFER {
      let owner = self.shared_owner(obj)
      let idx_v = self.hidden(owner, 0U)
      if idx_v.is_int() && idx_v.as_int() >= 0 {
        let idx = idx_v.as_int()
        if idx < self.buffers.length() {
          let blen = self.buffers[idx].length().to_uint64()
          self.check_array_len(blen)
          self.charge_marshal(budget, blen * 2UL)
          let bs = Bytes::from_array(self.buffers[idx])
          return JsValue::Bytes(bs)
        }
      }
      self.charge_marshal(budget, 0UL)
      return JsValue::Bytes(Bytes::make(0, b'\x00'))
    }
    if cls == CLASS_TYPED_ARRAY {
      let kind = self.hidden(obj, 3U).ix()
      let kname = typed_names[u32i(kind)]
      match self.view_span(obj) {
        Some(span) => {
          self.check_array_len(span.bytes)
          self.charge_marshal(budget, span.bytes * 2UL)
          let buf = self.buffers[u32i(span.index)]
          let off = span.off.to_int()
          let len = span.bytes.to_int()
          let out = FixedArray::make(len, b'\x00')
          for i = 0; i < len; i = i + 1 {
            out[i] = buf[off + i]
          }
          return JsValue::TypedArray(kname, Bytes::from_array(out))
        }
        None => {
          self.charge_marshal(budget, 0UL)
          return JsValue::TypedArray(kname, Bytes::make(0, b'\x00'))
        }
      }
    }
    if cls == CLASS_DATA_VIEW {
      match self.view_span(obj) {
        Some(span) => {
          self.check_array_len(span.bytes)
          self.charge_marshal(budget, span.bytes * 2UL)
          let buf = self.buffers[u32i(span.index)]
          let off = span.off.to_int()
          let len = span.bytes.to_int()
          let out = FixedArray::make(len, b'\x00')
          for i = 0; i < len; i = i + 1 {
            out[i] = buf[off + i]
          }
          return JsValue::Bytes(Bytes::from_array(out))
        }
        None => {
          self.charge_marshal(budget, 0UL)
          return JsValue::Bytes(Bytes::make(0, b'\x00'))
        }
      }
    }
    if cls == CLASS_DATE {
      self.charge_marshal(budget, 0UL)
      return JsValue::Date(self.hidden(obj, 0U).as_num())
    }
    if cls == CLASS_REGEXP {
      let pat = self.hidden(obj, 0U)
      let flg = self.hidden(obj, 1U)
      let ps = if pat.is_string() {
        self.check_string_len(self.str_len(pat).to_uint64(), true)
        self.to_mbt_string(pat)
      } else {
        ""
      }
      let fs = if flg.is_string() {
        self.check_string_len(self.str_len(flg).to_uint64(), true)
        self.to_mbt_string(flg)
      } else {
        ""
      }
      self.charge_marshal(budget, escaped_wire_bytes(ps) + escaped_wire_bytes(fs))
      return JsValue::RegExp(ps, fs)
    }
    if cls == CLASS_MAP {
      let sz = self.ordered_size(obj)
      self.check_array_len(sz.to_uint64())
      if u32i(sz) > budget.max_nodes - budget.nodes {
        raise self.range_error("Marshaled value exceeds sandbox limit")
      }
      self.charge_marshal(budget, 0UL)
      let snap = self.new_array([])
      return self.with_root(snap, (sroot) => {
        let cur = OrderedCursor::new()
        let mut count = 0U
        while true {
          let at = self.ordered_next(self.rooted(root), cur)
          if at == 0U {
            break
          }
          self.array_push(self.rooted(sroot), self.val(at))
          self.array_push(self.rooted(sroot), self.val(at + 1U))
          count = count + 1U
          if (count & 255U) == 0U {
            self.poll_work(32UL)
          }
        }
        let n = u32i(self.array_len(self.rooted(sroot).ix())) / 2
        let out : Array[(JsValue, JsValue)] = Array(capacity=n)
        for i = 0; i < n; i = i + 1 {
          let kv = self.get(self.rooted(sroot), Key::index(i2u32(i * 2)))
          let vv = self.get(self.rooted(sroot), Key::index(i2u32(i * 2 + 1)))
          let jk = self.to_js_value_depth(kv, depth + 1, budget)
          let jv = self.to_js_value_depth(vv, depth + 1, budget)
          out.push((jk, jv))
        }
        JsValue::Map(out)
      })
    }
    if cls == CLASS_SET {
      let sz = self.ordered_size(obj)
      self.check_array_len(sz.to_uint64())
      if u32i(sz) > budget.max_nodes - budget.nodes {
        raise self.range_error("Marshaled value exceeds sandbox limit")
      }
      self.charge_marshal(budget, 0UL)
      let snap = self.new_array([])
      return self.with_root(snap, (sroot) => {
        let cur = OrderedCursor::new()
        let mut count = 0U
        while true {
          let at = self.ordered_next(self.rooted(root), cur)
          if at == 0U {
            break
          }
          self.array_push(self.rooted(sroot), self.val(at))
          count = count + 1U
          if (count & 255U) == 0U {
            self.poll_work(32UL)
          }
        }
        let n = u32i(self.array_len(self.rooted(sroot).ix()))
        let out : Array[JsValue] = Array(capacity=n)
        for i = 0; i < n; i = i + 1 {
          let iv = self.get(self.rooted(sroot), Key::index(i2u32(i)))
          out.push(self.to_js_value_depth(iv, depth + 1, budget))
        }
        JsValue::Set(out)
      })
    }
    if cls == CLASS_ERROR {
      let nv = self.stack_data(obj, sym_name)
      let mv = self.stack_data(obj, sym_message)
      let ns = if nv.is_string() {
        self.check_string_len(self.str_len(nv).to_uint64(), true)
        self.to_mbt_string(nv)
      } else {
        "Error"
      }
      let ms = if mv.is_string() {
        self.check_string_len(self.str_len(mv).to_uint64(), true)
        self.to_mbt_string(mv)
      } else {
        ""
      }
      self.charge_marshal(budget, escaped_wire_bytes(ns) + escaped_wire_bytes(ms))
      if self.is_dom_exception(obj) {
        return JsValue::DomException(ns, ms)
      }
      return JsValue::Error(ns, ms)
    }
    if cls == CLASS_STATE || cls == CLASS_WEAK_MAP || cls == CLASS_WEAK_REF {
      raise self.clone_error()
    }
    if cls == CLASS_PROMISE || cls == CLASS_GENERATOR || self.is_callable(obj) {
      if !strict && depth == 0 {
        self.charge_marshal(budget, 0UL)
        return JsValue::Undefined
      }
      raise self.clone_error()
    }
    self.charge_marshal(budget, 0UL)
    let map : Map[String, JsValue] = Map([])
    let keys = self.own_keys(obj.ix())
    if keys.length() > budget.max_nodes - budget.nodes {
      raise self.range_error("Marshaled value exceeds sandbox limit")
    }
    for i = 0; i < keys.length(); i = i + 1 {
      let k = keys[i]
      if k.is_symbol() {
        continue
      }
      let cur = self.rooted(root)
      match self.get_own(cur.ix(), k) {
        Some(d) =>
          if (d.flags & ENUMERABLE) != 0U {
            let name = self.key_text(k)
            self.check_string_len(name.length().to_uint64(), true)
            self.charge_marshal_bytes(budget, escaped_wire_bytes(name))
            let val = self.get(self.rooted(root), k)
            map.set(name, self.to_js_value_depth(val, depth + 1, budget))
          }
        None => ()
      }
    }
    JsValue::Object(map)
  })
}

///|
/// Unmarshal a host-provided `JsValue` into a VM `Value`, enforcing
/// `SandboxLimits` (`max_value_depth`, `max_string_len`, `max_array_len`, `heap_limit`).
pub fn Runtime::from_js_value(
  self : Runtime,
  v : JsValue,
) -> Value raise Throw {
  let budget = self.new_marshal_budget()
  self.from_js_value_depth(v, 0, budget)
}

///|
fn Runtime::from_js_value_depth(
  self : Runtime,
  v : JsValue,
  depth : Int,
  budget : MarshalBudget,
) -> Value raise Throw {
  self.check_value_depth(depth)
  match v {
    Undefined => {
      self.charge_marshal(budget, 0UL)
      val_undefined
    }
    Null => {
      self.charge_marshal(budget, 0UL)
      val_null
    }
    Bool(b) => {
      self.charge_marshal(budget, 0UL)
      Value::bool(b)
    }
    Number(n) => {
      self.charge_marshal(budget, 0UL)
      Value::num(n)
    }
    String(s) => {
      self.check_string_len(s.length().to_uint64(), true)
      self.charge_marshal(budget, s.length().to_uint64() * 2UL)
      self.str(s)
    }
    BigInt(s) => {
      self.check_string_len(s.length().to_uint64(), false)
      self.charge_marshal(budget, s.length().to_uint64() * 2UL)
      let bytes = string_to_wtf8_bytes(s)
      match self.parse_big_text(bytes) {
        Some(n) => self.store_big(n)
        None => raise self.syntax_error("Invalid BigInt value: \{s}")
      }
    }
    Symbol(desc) => {
      self.check_string_len(desc.length().to_uint64(), true)
      self.charge_marshal(budget, desc.length().to_uint64() * 2UL)
      self.new_symbol(self.str(desc))
    }
    Array(items) => {
      self.check_array_len(items.length().to_uint64())
      self.charge_marshal(budget, 0UL)
      let arr = self.new_array([])
      self.with_root(arr, (root) => {
        for i = 0; i < items.length(); i = i + 1 {
          let elem = self.from_js_value_depth(items[i], depth + 1, budget)
          self.array_push_checked(self.rooted(root), elem)
        }
        self.rooted(root)
      })
    }
    Object(map) => {
      self.charge_marshal(budget, 0UL)
      let obj = self.new_object()
      self.with_root(obj, (root) => {
        let entries = map.to_array()
        for i = 0; i < entries.length(); i = i + 1 {
          let (k, val) = entries[i]
          self.check_string_len(k.length().to_uint64(), true)
          self.charge_marshal_bytes(budget, k.length().to_uint64() * 2UL)
          // Convert child BEFORE interning key atom so any GC during recursive
          // conversion can never sweep a freshly interned key.
          let vm_val = self.from_js_value_depth(val, depth + 1, budget)
          self.with_root(vm_val, (vroot) => {
            let key = self.key(k)
            self.define_prop(self.rooted(root), key, self.rooted(vroot))
          })
        }
        self.rooted(root)
      })
    }
    Bytes(bs) => {
      let len = bs.length().to_uint64()
      self.check_array_len(len)
      self.charge_marshal(budget, len)
      let ab = self.new_buffer(
        self.proto(P_ARRAY_BUFFER),
        len,
        val_undefined,
        false,
      )
      let idx = self.hidden(ab, 0U).as_int()
      for i = 0; i < bs.length(); i = i + 1 {
        self.buffers[idx][i] = bs[i]
      }
      ab
    }
    TypedArray(kind_name, bs) => {
      let kind_idx = match wire_typed_array_kind(kind_name) {
        Some(k) => k
        None => raise self.type_error("Unknown TypedArray type: \{kind_name}")
      }
      let width = typed_widths[kind_idx]
      let blen = bs.length().to_uint64()
      if blen % width != 0UL {
        raise self.range_error("Misaligned TypedArray byte length")
      }
      let count = blen / width
      self.check_array_len(blen)
      self.check_array_len(count)
      self.charge_marshal(budget, blen)
      let ku = i2u32(kind_idx)
      let ta = self.typed_alloc(self.proto(P_INT8_ARRAY + ku), ku, count)
      let bidx = self.hidden(self.hidden(ta, 0U), 0U).as_int()
      let dst = self.buffers[bidx]
      for i = 0; i < bs.length(); i = i + 1 {
        dst[i] = bs[i]
      }
      ta
    }
    Date(ms) => {
      self.charge_marshal(budget, 0UL)
      let d = self.new_object_with(self.proto(P_DATE), CLASS_DATE, 1U)
      self.set_hidden(d, 0U, Value::num(@date.clip(ms)))
      d
    }
    RegExp(src, flg) => {
      self.check_string_len(src.length().to_uint64(), true)
      self.check_string_len(flg.length().to_uint64(), true)
      self.charge_marshal(budget, (src.length() + flg.length()).to_uint64() * 2UL)
      let pv = self.str(src)
      self.with_root(pv, (proot) => {
        let fv = self.str(flg)
        self.with_root(fv, (froot) => {
          self.rx_create(
            self.proto(P_REGEXP),
            self.rooted(proot),
            self.rooted(froot),
            true,
          )
        })
      })
    }
    Map(entries) => {
      self.check_array_len(entries.length().to_uint64())
      self.charge_marshal(budget, 0UL)
      let m = self.ordered_new(self.proto(P_MAP), CLASS_MAP)
      self.with_root(m, (mroot) => {
        for i = 0; i < entries.length(); i = i + 1 {
          let (ek, ev) = entries[i]
          let kv = self.from_js_value_depth(ek, depth + 1, budget)
          self.with_root(kv, (kroot) => {
            let vv = self.from_js_value_depth(ev, depth + 1, budget)
            self.with_root(vv, (vroot) => {
              self.ordered_insert(
                self.rooted(mroot),
                collection_key(self.rooted(kroot)),
                self.rooted(vroot),
              )
            })
          })
        }
        self.rooted(mroot)
      })
    }
    Set(items) => {
      self.check_array_len(items.length().to_uint64())
      self.charge_marshal(budget, 0UL)
      let s = self.ordered_new(self.proto(P_SET), CLASS_SET)
      self.with_root(s, (sroot) => {
        for i = 0; i < items.length(); i = i + 1 {
          let iv = self.from_js_value_depth(items[i], depth + 1, budget)
          self.with_root(iv, (iroot) => {
            let ck = collection_key(self.rooted(iroot))
            self.ordered_insert(self.rooted(sroot), ck, ck)
          })
        }
        self.rooted(sroot)
      })
    }
    Error(name, msg) => {
      self.check_string_len(name.length().to_uint64(), true)
      self.check_string_len(msg.length().to_uint64(), true)
      self.charge_marshal(budget, (name.length() + msg.length()).to_uint64() * 2UL)
      match name {
        "TypeError" => self.new_error(P_TYPE_ERROR, msg)
        "RangeError" => self.new_error(P_RANGE_ERROR, msg)
        "SyntaxError" => self.new_error(P_SYNTAX_ERROR, msg)
        "ReferenceError" => self.new_error(P_REFERENCE_ERROR, msg)
        "EvalError" => self.new_error(P_EVAL_ERROR, msg)
        "URIError" => self.new_error(P_URI_ERROR, msg)
        "Error" => self.new_error(P_ERROR, msg)
        _ => {
          let e = self.new_error(P_ERROR, msg)
          let nv = self.str(name)
          self.define_flags(e, sym_name, nv, HIDDEN)
          e
        }
      }
    }
    DomException(name, msg) => {
      self.check_string_len(name.length().to_uint64(), true)
      self.check_string_len(msg.length().to_uint64(), true)
      self.charge_marshal(budget, (name.length() + msg.length()).to_uint64() * 2UL)
      self.named_dom_error(name, msg)
    }
  }
}

///|
fn host_fn_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let result = try {
    let name = rt.host_fn_names[u32i(id)]
    let args : Array[JsValue] = Array(capacity=u32i(argc))
    let a : Args = { base, argc }
    let budget = rt.new_marshal_budget()
    for i = 0U; i < argc; i = i + 1U {
      args.push(rt.to_js_value_depth(rt.arg(a, i), 0, budget))
    }
    match rt.host_bridge.call_host(name, args) {
      HostResult::Ok(v) => rt.from_js_value(v)
      HostResult::Err(msg) => {
        let safe = rt.check_host_error_message(msg)
        raise Throw(rt.new_error(P_ERROR, safe))
      }
      HostResult::Pending(token) => {
        if rt.host_pending.contains(token) {
          raise rt.range_error("Duplicate pending host token")
        }
        let p = rt.new_promise_checked()
        rt.host_pending.set(token, p)
        p
      }
    }
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = result
  true
}

///|
fn Runtime::alloc_host_fn_id(self : Runtime, host_name : String) -> Int {
  if self.host_mod == NIL {
    self.host_mod = self.add_mod({ f: host_fn_dispatch })
  }
  // Reuse existing host_name slot on redefinition and stay within 16-bit native dispatch ID.
  for i = 0; i < self.host_fn_names.length(); i = i + 1 {
    if self.host_fn_names[i] == host_name {
      return i
    }
  }
  if self.host_fn_names.length() >= 65535 {
    return -1
  }
  let id_idx = self.host_fn_names.length()
  self.host_fn_names.push(host_name)
  id_idx
}

///|
/// Register a capability-clean host function on `globalThis`.
/// Calls to `globalThis[global_name]` are forwarded to `JsHostBridge::call_host(host_name, args)`.
pub fn Runtime::define_host_function(
  self : Runtime,
  global_name : String,
  host_name? : String = global_name,
  arity? : Int = 0,
) -> Unit {
  let id_idx = self.alloc_host_fn_id(host_name)
  if id_idx < 0 {
    return
  }
  let fn_arity = if arity < 0 { 0U } else { i2u32(arity) }
  let f = self.new_native(self.host_mod, i2u32(id_idx), global_name, fn_arity)
  self.define_global(global_name, f)
}

///|
/// Register a capability-clean host function on `globalThis[ns_name][fn_name]`.
pub fn Runtime::define_host_namespace_function(
  self : Runtime,
  ns_name : String,
  fn_name : String,
  host_name? : String = "\{ns_name}.\{fn_name}",
  arity? : Int = 0,
) -> Unit {
  let id_idx = self.alloc_host_fn_id(host_name)
  if id_idx < 0 {
    return
  }
  let g = self.global()
  let ns_key = self.key(ns_name)
  let ns_obj = match self.ordinary_get_own(g.ix(), ns_key) {
    Some(d) =>
      if d.value.is_object() {
        d.value
      } else {
        let o = self.new_object()
        self.define_flags(g, ns_key, o, PLAIN)
        o
      }
    None => {
      let o = self.new_object()
      self.define_flags(g, ns_key, o, PLAIN)
      o
    }
  }
  let r = self.root(ns_obj)
  let fn_arity = if arity < 0 { 0U } else { i2u32(arity) }
  let f = self.new_native(self.host_mod, i2u32(id_idx), fn_name, fn_arity)
  let fr = self.root(f)
  let fk = self.key(fn_name)
  self.define_flags(self.rooted(r), fk, self.rooted(fr), PLAIN)
  self.unroot(fr)
  self.unroot(r)
}

///|
/// Set a plain value on `globalThis` from host `JsValue`.
pub fn Runtime::set_global_js_value(
  self : Runtime,
  name : String,
  value : JsValue,
) -> Unit raise JsError {
  if self.disposed {
    raise JsError(message="Runtime disposed", terminated=true)
  }
  try {
    self.check_string_len(name.length().to_uint64(), true)
    let v = self.from_js_value(value)
    self.with_root(v, (root) => {
      if self.no_gc == 0U &&
        (self.gc_due || self.live_bytes + self.debt > self.heap_limit) {
        self.safepoint()
      }
      self.poll()
      let g = self.global()
      let k = self.key(name)
      let ok = self.ordinary_define(
        g.ix(),
        k,
        Desc::data(self.rooted(root), WRITABLE | ENUMERABLE | CONFIGURABLE),
      )
      if !ok {
        raise self.type_error("Cannot define global property '\{name}'")
      }
    })
  } catch {
    Throw(v) => raise self.to_js_error(v)
  }
}

///|
fn Runtime::settle_host_error(
  self : Runtime,
  token : Int,
  message : String,
  cancel : Bool,
) -> Bool {
  match self.host_pending.get(token) {
    None => false
    Some(p) => {
      let root = self.root(p)
      self.host_pending.remove(token)
      let msg = self.check_host_error_message(message)
      let err = if cancel {
        self.new_error_no_stack(P_ERROR, msg)
      } else {
        self.new_error(P_ERROR, msg)
      }
      let pr = self.rooted(root)
      if cancel {
        self.abandon_promise(pr, err)
      } else {
        self.reject(pr, err)
      }
      self.unroot(root)
      true
    }
  }
}

///|
/// Resolve a pending async host call created by `HostResult::Pending(token)`.
/// Returns `true` if the token was found and settled.
/// Non-terminated value-conversion errors reject the guest Promise so guest
/// `try/catch` can handle them consistently with synchronous host calls.
pub fn Runtime::resolve_host_pending(
  self : Runtime,
  token : Int,
  value : JsValue,
) -> Bool raise JsError {
  if self.disposed {
    raise JsError(message="Runtime disposed", terminated=true)
  }
  match self.host_pending.get(token) {
    None => false
    Some(p) =>
      try {
        self.with_root(p, (root) => {
          let v = try {
            self.from_js_value(value)
          } catch {
            Throw(err) => {
              self.host_pending.remove(token)
              if self.terminated {
                self.abandon_promise(self.rooted(root), err)
                raise Throw(err)
              }
              self.reject(self.rooted(root), err)
              return true
            }
          }
          self.host_pending.remove(token)
          self.resolve(self.rooted(root), v)
          true
        })
      } catch {
        Throw(err) => raise self.to_js_error(err)
      }
  }
}

///|
/// Reject a pending async host call created by `HostResult::Pending(token)`.
/// Returns `true` if the token was found and settled.
pub fn Runtime::reject_host_pending(
  self : Runtime,
  token : Int,
  message : String,
) -> Bool {
  self.settle_host_error(token, message, false)
}

///|
/// Cancel an abandoned pending async host call during teardown/abort.
/// Detaches dependent reactions and marks the rejection handled so it cannot
/// leak into subsequent evaluations.
pub fn Runtime::cancel_host_pending(
  self : Runtime,
  token : Int,
  message : String,
) -> Bool {
  self.settle_host_error(token, message, true)
}

///|
/// Cancel all currently pending async host calls and clear any retained
/// top-level async completion Promise.
pub fn Runtime::cancel_all_host_pending(
  self : Runtime,
  message : String,
) -> Int {
  self.async_result = val_undefined
  let toks = self.pending_host_tokens()
  if toks.is_empty() {
    return 0
  }
  // Allocate one lightweight stackless error shared across all abandoned host
  // promises so teardown cannot amplify guest-controlled `Error.prototype.name`.
  let err = self.new_error_no_stack(
    P_ERROR,
    self.check_host_error_message(message),
  )
  let err_root = self.root(err)
  for i = 0; i < toks.length(); i = i + 1 {
    let tok = toks[i]
    match self.host_pending.get(tok) {
      Some(p) => {
        self.host_pending.remove(tok)
        self.abandon_promise(p, self.rooted(err_root))
      }
      None => ()
    }
  }
  self.unroot(err_root)
  // Any module suspended awaiting a cancelled host call can no longer settle.
  self.rollback_terminated_modules()
  toks.length()
}

///|
/// Number of currently pending async host call tokens.
pub fn Runtime::pending_host_count(self : Runtime) -> Int {
  self.host_pending.length()
}

///|
/// Return the list of currently pending async host call tokens.
pub fn Runtime::pending_host_tokens(self : Runtime) -> Array[Int] {
  let out : Array[Int] = []
  self.host_pending.each(fn(tok, _p) { out.push(tok) })
  out
}

///|
/// Pop and format the first unhandled rejected promise error, if any.
pub fn Runtime::take_unhandled_error(self : Runtime) -> String? {
  while !self.unhandled.is_empty() {
    let p = self.unhandled.remove(0)
    if self.class_of(p) == CLASS_PROMISE &&
      self.hidden(p, 0U).bits == 2UL &&
      self.hidden(p, 4U) != val_true {
      self.set_hidden(p, 4U, val_true)
      return Some(self.format_uncaught(self.hidden(p, 1U)))
    }
  }
  None
}

///|
/// Drain all currently unhandled Promise rejections and return them as
/// formatted error strings (e.g. `"TypeError: ..."`), emitting at most once per
/// rejected Promise and capping output at 100 entries between drains.
/// GC-safe and bounded even if a guest `stack` getter triggers allocations or
/// creates secondary rejected Promises.
pub fn Runtime::take_unhandled_rejections(self : Runtime) -> Array[String] {
  let out : Array[String] = []
  let mut remaining = self.unhandled.length()
  while remaining > 0 && !self.unhandled.is_empty() {
    remaining = remaining - 1
    let p = self.unhandled.remove(0)
    if self.class_of(p) == CLASS_PROMISE &&
      self.hidden(p, 0U).bits == 2UL &&
      self.hidden(p, 4U) != val_true {
      self.set_hidden(p, 4U, val_true)
      if out.length() < 100 {
        let reason = self.hidden(p, 1U)
        out.push(self.format_uncaught(reason))
      }
    }
  }
  out
}

///|
/// Pop and format the first unhandled rejected promise error and discard any
/// remaining unhandled rejections from the completed turn so they cannot bleed
/// into subsequent unrelated evaluations.
pub fn Runtime::drain_unhandled_error(self : Runtime) -> String? {
  let first = self.take_unhandled_error()
  self.unhandled.clear()
  first
}

///|
/// Clean up all pending host calls, queued microtasks, retained async result,
/// and secondary unhandled rejections after an abrupt evaluation turn so stale
/// state cannot leak into subsequent unrelated turns.
pub fn Runtime::finalize_abrupt_turn(self : Runtime, reason : String) -> Unit {
  let _ = self.cancel_all_host_pending(reason)
  self.clear_jobs()
  self.unhandled.clear()
  // Clearing all host pending calls and microtask jobs severs any unsettled
  // module evaluation (terminated or non-terminated); roll them back cleanly.
  self.rollback_terminated_modules()
}

///|
/// Reset step counters, termination flag, and stale terminated jobs for a new
/// evaluation turn (keeping existing heap / globals intact).
pub fn Runtime::reset_budget(self : Runtime) -> Unit {
  if self.disposed {
    self.terminated = true
    self.termination_reason = "Runtime disposed"
    self.fuel = 0
    self.fuel_granted = 0
    self.steps_remaining = 0UL
    return
  }
  if self.terminated {
    self.rollback_terminated_modules()
    self.clear_jobs()
  }
  self.steps_executed = 0UL
  self.steps_remaining = self.limits.max_steps
  self.terminated = false
  self.termination_reason = ""
  self.out_of_memory = false
  self.fuel = 0
  self.fuel_granted = 0
}

///|
/// Update `SandboxLimits` on an existing runtime.
pub fn Runtime::set_limits(self : Runtime, limits : SandboxLimits) -> Unit {
  self.limits = limits
  self.heap_limit = if limits.heap_limit <= 0 {
    65536UL
  } else {
    limits.heap_limit.to_uint64()
  }
  self.reset_budget()
}

///|
/// Return total bytecode/checkpoint steps executed so far.
pub fn Runtime::steps_used(self : Runtime) -> UInt64 {
  let _ = self.flush_fuel()
  self.steps_executed
}

///|
/// Return live managed heap bytes (excluding GC-collected garbage).
pub fn Runtime::heap_bytes(self : Runtime) -> UInt64 {
  self.live_bytes + self.debt
}

///|
/// Return whether the VM was terminated by a sandbox limit or cancellation.
pub fn Runtime::is_terminated(self : Runtime) -> Bool {
  self.terminated
}

///|
fn[T] Runtime::eval_rooted(
  self : Runtime,
  source : String,
  name : String,
  strip_types : Bool,
  finish : (Value) -> T raise Throw,
) -> T raise JsError {
  if self.disposed {
    raise JsError(message="Runtime disposed", terminated=true)
  }
  try {
    let v = self.eval_script(source, name, strip_types~)
    let out = self.with_root(v, (root) => {
      self.run_jobs()
      finish(self.rooted(root))
    })
    // Drain any VM microtasks scheduled by completion getters during marshaling.
    self.run_jobs()
    out
  } catch {
    Throw(v) => {
      let err = self.to_js_error(v)
      self.finalize_abrupt_turn("Evaluation failed")
      raise err
    }
  }
}

///|
fn Runtime::unwrap_completion(
  self : Runtime,
  cur : Value,
  allow_pending : Bool,
) -> JsValue? raise Throw {
  if self.class_of(cur) == CLASS_PROMISE {
    let state = self.hidden(cur, 0U).bits
    if state == 1UL {
      return Some(self.to_js_value(self.hidden(cur, 1U)))
    }
    if state == 2UL {
      self.mark_promise_handled(cur)
      raise Throw(self.hidden(cur, 1U))
    }
    if allow_pending {
      self.async_result = cur
      return None
    }
    raise Throw(
      self.new_error(
        P_ERROR,
        "Top-level Promise remained pending with no active host operations",
      ),
    )
  }
  Some(self.to_js_value(cur))
}

///|
/// Evaluate a JS script and return the completion value marshaled as `JsValue`.
/// Roots the completion value across `run_jobs()` and marshaling to guarantee GC safety.
pub fn Runtime::eval(
  self : Runtime,
  source : String,
  name? : String = "<eval>",
  strip_types? : Bool = self.strip_types,
) -> JsValue raise JsError {
  self.eval_rooted(source, name, strip_types, (cur) => self.to_js_value_eval(cur))
}

///|
/// Clear any pending async completion Promise retained across host settlement.
pub fn Runtime::clear_async_result(self : Runtime) -> Unit {
  self.async_result = val_undefined
}

///|
/// Begin an async evaluation: if the script's completion value is a Promise that is
/// still pending after microtasks drain, retain it in `self.async_result` and return `None`;
/// if it is already fulfilled or not a Promise, return `Some(value)`; if rejected, raise `JsError`.
pub fn Runtime::eval_async_start(
  self : Runtime,
  source : String,
  name? : String = "<eval>",
  strip_types? : Bool = self.strip_types,
) -> JsValue? raise JsError {
  self.async_result = val_undefined
  self.eval_rooted(source, name, strip_types, (cur) => self.unwrap_completion(cur, true))
}

///|
/// Finish an async evaluation after host promises settle: unwrap the retained Promise
/// if fulfilled, or raise `JsError` if rejected or still unresolved.
pub fn Runtime::eval_async_finish(self : Runtime) -> JsValue raise JsError {
  if self.disposed {
    raise JsError(message="Runtime disposed", terminated=true)
  }
  let p = self.async_result
  self.async_result = val_undefined
  if p.is_undefined() {
    return JsValue::Undefined
  }
  try {
    let out = self.with_root(p, (root) => {
      match self.unwrap_completion(self.rooted(root), false) {
        Some(out) => out
        None => JsValue::Undefined
      }
    })
    self.run_jobs()
    out
  } catch {
    Throw(v) => {
      let err = self.to_js_error(v)
      self.finalize_abrupt_turn("Async evaluation failed")
      raise err
    }
  }
}

///|
/// Drain all pending microtask jobs (Promises / async continuations).
pub fn Runtime::drain_jobs(self : Runtime) -> Unit raise JsError {
  if self.disposed {
    raise JsError(message="Runtime disposed", terminated=true)
  }
  try {
    self.run_jobs()
  } catch {
    Throw(v) => {
      let err = self.to_js_error(v)
      self.finalize_abrupt_turn("Microtask drain failed")
      raise err
    }
  }
}

///|
/// Evaluate a JS script and format its completion value as a string.
/// Roots the completion value across `run_jobs()` and formatting to guarantee GC safety.
pub fn Runtime::eval_to_string(
  self : Runtime,
  source : String,
  name? : String = "<eval>",
  strip_types? : Bool = self.strip_types,
) -> String raise JsError {
  self.eval_rooted(source, name, strip_types, (cur) => self.to_text(cur))
}

///|
/// Pre-compiled, immutable ECMAScript script bytecode that can be linked and
/// executed across multiple `Runtime` instances without re-lexing, re-parsing,
/// or re-compiling AST nodes, and serialized via `to_bytes` / `from_bytes`.
struct CompiledScript {
  precompiled : PreCompiledUnit
  name : String
}

///|
/// Parse and ahead-of-time compile a classic ECMAScript script into a reusable
/// `CompiledScript` bytecode unit. Source text, line-number tables, and
/// `//# sourceURL` directives are omitted for compact payloads (so
/// `Function.prototype.toString()` returns `[native code]` and stack traces
/// report `:1:1`).
pub fn compile_script(
  source : String,
  name? : String = "<script>",
  strip_types? : Bool = false,
) -> CompiledScript raise JsError {
  let bytes = string_to_wtf8_bytes(source)
  let tree = try {
    @parse.parse(
      bytes,
      @parse.Goal::Script,
      @parse.Options::new(web_compat=true, strip_types~),
    )
  } catch {
    @parse.SyntaxError(message~, ..) =>
      raise JsError(message="SyntaxError: \{message}", terminated=false)
  }
  let precompiled = precompile_program(tree, name)
  { precompiled, name }
}

///|
/// Execute a pre-compiled `CompiledScript`, draining microtasks and returning
/// the completion value marshaled as `JsValue`.
pub fn Runtime::run_compiled(
  self : Runtime,
  script : CompiledScript,
) -> JsValue raise JsError {
  if self.disposed {
    raise JsError(message="Runtime disposed", terminated=true)
  }
  try {
    self.poll()
    let v = self.eval_compiled(script)
    let out = self.with_root(v, (root) => {
      self.run_jobs()
      self.to_js_value_eval(self.rooted(root))
    })
    self.run_jobs()
    out
  } catch {
    Throw(v) => {
      let err = self.to_js_error(v)
      self.finalize_abrupt_turn("Evaluation failed")
      raise err
    }
  }
}

///|
/// Execute a pre-compiled `CompiledScript` returning an array-like JS value and
/// return GC-rooted handles to its first `count` indexed elements (`arr[0..count]`).
pub fn Runtime::eval_compiled_roots(
  self : Runtime,
  script : CompiledScript,
  count : Int,
) -> Array[Root] raise JsError {
  if self.disposed {
    raise JsError(message="Runtime disposed", terminated=true)
  }
  try {
    self.poll()
    let v = self.eval_compiled(script)
    self.with_root(v, (arr_root) => {
      let n = if count < 0 { 0 } else { count }
      let roots : Array[Root] = Array(capacity=n)
      errdefer {
        for r in roots {
          self.unroot(r)
        }
      }
      for i = 0; i < n; i = i + 1 {
        let elem = self.get(self.rooted(arr_root), Key::index(i2u32(i)))
        roots.push(self.root(elem))
      }
      roots
    })
  } catch {
    Throw(v) => {
      let err = self.to_js_error(v)
      self.finalize_abrupt_turn("Evaluation failed")
      raise err
    }
  }
}

///|
/// Evaluate a pre-compiled `CompiledScript` (e.g. a function expression) and
/// invoke a rooted JS function with the resulting VM value as its sole argument.
pub fn Runtime::call_rooted_with_compiled(
  self : Runtime,
  fn_root : Root,
  script : CompiledScript,
) -> Unit raise JsError {
  if self.disposed {
    raise JsError(message="Runtime disposed", terminated=true)
  }
  try {
    self.poll()
    let arg = self.eval_compiled(script)
    self.with_root(arg, (ar) => {
      let _ = self.call_open(
        self.rooted(fn_root),
        val_undefined,
        [self.rooted(ar)],
      )
      self.run_jobs()
    })
  } catch {
    Throw(v) => {
      let err = self.to_js_error(v)
      self.finalize_abrupt_turn("Evaluation failed")
      raise err
    }
  }
}

///|
/// Invoke a rooted JS function directly with marshaled `JsValue` arguments,
/// draining microtasks and returning the marshaled result.
pub fn Runtime::call_rooted_js(
  self : Runtime,
  fn_root : Root,
  args : ArrayView[JsValue],
) -> JsValue raise JsError {
  if self.disposed {
    raise JsError(message="Runtime disposed", terminated=true)
  }
  try {
    self.poll()
    let roots : Array[Root] = Array(capacity=args.length())
    errdefer {
      for r in roots {
        self.unroot(r)
      }
    }
    for i = 0; i < args.length(); i = i + 1 {
      let v = self.from_js_value(args[i])
      roots.push(self.root(v))
    }
    let vm_args : Array[Value] = Array(capacity=roots.length())
    for r in roots {
      vm_args.push(self.rooted(r))
    }
    let res = self.call_open(self.rooted(fn_root), val_undefined, vm_args)
    for r in roots {
      self.unroot(r)
    }
    roots.clear()
    let out = self.with_root(res, (rr) => {
      self.run_jobs()
      self.to_js_value(self.rooted(rr))
    })
    self.run_jobs()
    out
  } catch {
    Throw(v) => {
      let err = self.to_js_error(v)
      self.finalize_abrupt_turn("Evaluation failed")
      raise err
    }
  }
}

///|
/// Permanently dispose this runtime, severing all host/module callback reference
/// cycles so native Perceus RC frees the runtime and all VM buffers immediately.
/// Subsequent evaluations reject cleanly without trapping.
pub fn Runtime::dispose(self : Runtime) -> Unit {
  if self.disposed {
    return
  }
  self.disposed = true
  self.terminated = true
  self.termination_reason = "Runtime disposed"
  self.fuel = 0
  self.fuel_granted = 0
  self.steps_remaining = 0UL
  self.modules.resolver = None
  self.modules.import_loader = None
  self.clock_fn = None
  self.modules.pending_imports.clear()
  self.host_pending.clear()
  self.clear_jobs()
  self.unhandled.clear()
  self.roots.clear()
  self.root_alive.clear()
  self.root_gen.clear()
  self.free_roots.clear()
  self.ret = val_undefined
  self.exc = val_empty
  self.new_target = val_undefined
  self.async_result = val_undefined
}
