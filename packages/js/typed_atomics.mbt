// ES2017+ Atomics object (load, store, RMW ops, wait/waitAsync/notify, pause).
// Ported from .upstream/blood-browser/pkg/engine/js/typed_atomics.blood.
//
// Single-agent sandbox VM: a read/modify/write sequence is indivisible
// provided it invokes no JavaScript between reading and writing the bytes.

///|
fn Runtime::install_atomics(self : Runtime) -> Unit {
  let m = self.add_mod({ f: atomics_dispatch })
  let obj = self.new_object()
  self.define_global("Atomics", obj)
  self.set_tag(obj, "Atomics")
  self.install(obj, m, [
    def_method("isLockFree", 0U, len=1U),
    def_method("load", 1U, len=2U),
    def_method("store", 2U, len=3U),
    def_method("add", 3U, len=3U),
    def_method("sub", 4U, len=3U),
    def_method("and", 5U, len=3U),
    def_method("or", 6U, len=3U),
    def_method("xor", 7U, len=3U),
    def_method("exchange", 8U, len=3U),
    def_method("compareExchange", 9U, len=4U),
    def_method("notify", 10U, len=3U),
    def_method("wait", 11U, len=4U),
    def_method("waitAsync", 12U, len=4U),
    def_method("pause", 13U),
  ])
}

///|
fn atomics_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let v = try {
    rt.atomic_call(id, { base, argc })
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
fn Runtime::atomic_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let v = self.arg(a, 0U)
  if id == 0U {
    let n = self.to_integer(v)
    return Value::bool(n == 1.0 || n == 2.0 || n == 4.0 || n == 8.0)
  }
  if id == 13U {
    if !v.is_undefined() &&
      (!v.is_number() || !v.as_num().is_finite() || v.as_num().trunc() != v.as_num()) {
      raise self.type_error("Expected an integral pause hint")
    }
    return val_undefined
  }
  if self.class_of(v) != CLASS_TYPED_ARRAY || self.view_span(v) is None {
    raise self.type_error("Expected an integer typed array")
  }
  let kind = self.hidden(v, 3U).ix()
  if kind == 2U || kind >= 9U || (id >= 10U && kind != 5U && kind != 7U) {
    raise self.type_error("Invalid element kind")
  }
  let buffer = self.hidden(v, 0U)
  let shared = self.hidden(buffer, 2U) == val_true
  if id > 1U && id < 10U && self.immutable_buffer(buffer) {
    raise self.type_error("Immutable buffer")
  }
  if id >= 11U && !shared {
    raise self.type_error("SharedArrayBuffer required")
  }
  let len = self.typed_length(v)
  let index = self.to_index(self.arg(a, 1U))
  if index >= len {
    raise self.range_error("Invalid atomic index")
  }
  let arg = self.arg(a, 2U)
  let width = typed_widths[u32i(kind)]
  let pos = index * width
  if id == 10U {
    let n = if arg.is_undefined() {
      0xFFFF_FFFF_FFFF_FFFFUL
    } else {
      self.to_length(arg)
    }
    if !shared {
      return Value::int(0)
    }
    return self.notify_waiters(
      self.shared_owner(buffer),
      self.hidden(v, 1U).as_num().to_uint64() + pos,
      n,
    )
  }
  let value = if id == 1U {
    val_undefined
  } else if is_big_type(kind) {
    self.typed_to_big(arg)
  } else {
    Value::num(self.to_integer(arg))
  }
  let x = if id == 1U { 0UL } else { self.encode_element(kind, value) }
  let y = if id == 9U { self.encode_element(kind, self.arg(a, 3U)) } else { 0UL }
  let timeout = if id >= 11U { self.to_number(self.arg(a, 3U)) } else { 0.0 }
  let span = match self.view_span(v) {
    Some(s) => s
    None => raise self.type_error("Invalid view")
  }
  if pos + width > span.bytes {
    raise self.range_error("Invalid index after resize")
  }
  let old = self.read_bits(span, pos, width, true)
  let mask = 0xFFFF_FFFF_FFFF_FFFFUL >> (64 - (width * 8UL).to_int())
  if id == 11U {
    raise self.type_error("Cannot block the page agent")
  }
  if id == 12U {
    let result = self.new_object()
    let same = (x & mask) == old
    let sleep = same && !(timeout <= 0.0)
    self.define_prop(result, sym_async, Value::bool(sleep))
    let status = if sleep {
      self.queue_waiter(self.shared_owner(buffer), span.off + pos, timeout)
    } else {
      self.str(if same { "timed-out" } else { "not-equal" })
    }
    self.define_prop(result, sym_value, status)
    return result
  }
  if id != 1U {
    let bits = match id {
      3U => old + x
      4U => old - x
      5U => old & x
      6U => old | x
      7U => old ^ x
      9U => if old == (x & mask) { y } else { old }
      _ => x
    }
    self.write_bits(span, pos, width, true, bits)
  }
  if id == 2U { value } else { self.decode_element(kind, old) }
}

///|
/// Pending waits are traced through the shared buffer. Without a host
/// timer pump, finite timeouts are observed on the next notification.
fn Runtime::queue_waiter(
  self : Runtime,
  buffer : Value,
  pos : UInt64,
  timeout : Double,
) -> Value raise Throw {
  let mut queue = self.hidden(buffer, 3U)
  if queue.is_undefined() {
    queue = self.new_array([])
    self.set_hidden(buffer, 3U, queue)
  }
  let cur_len = self.array_len(queue.ix()).to_uint64()
  self.check_array_len(cur_len + 3UL)
  let promise = self.new_promise_checked()
  let deadline = if timeout.is_nan() {
    @num.inf
  } else {
    self.now_ms_val + timeout
  }
  self.array_push(queue, Value::uint(pos))
  self.array_push(queue, Value::num(deadline))
  self.array_push(queue, promise)
  promise
}

///|
fn Runtime::notify_waiters(
  self : Runtime,
  buffer : Value,
  pos : UInt64,
  count : UInt64,
) -> Value raise Throw {
  let queue = self.hidden(buffer, 3U)
  if queue.is_undefined() {
    return Value::int(0)
  }
  let pending = self.new_array([])
  self.set_hidden(buffer, 3U, pending)
  let now = self.now_ms_val
  let mut woken = 0UL
  let mut i = 0U
  let qlen = self.array_len(queue.ix())
  while i < qlen {
    let slot = self.get(queue, Key::index(i))
    let deadline = self.get(queue, Key::index(i + 1U))
    let promise = self.get(queue, Key::index(i + 2U))
    let expired = deadline.as_num() <= now
    if expired || (woken < count && slot.as_num() == pos.to_double()) {
      let text = self.str(if expired { "timed-out" } else { "ok" })
      self.resolve(promise, text)
      if !expired {
        woken = woken + 1UL
      }
    } else {
      self.array_push(pending, slot)
      self.array_push(pending, deadline)
      self.array_push(pending, promise)
    }
    i = i + 3U
  }
  Value::uint(woken)
}
