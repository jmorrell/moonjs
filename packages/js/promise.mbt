// ECMAScript Promise, microtask job queue, and SandboxLimits.max_pending_promises enforcement.
// Ported from .upstream/blood-browser/pkg/engine/js/promise.blood.

///|
const JOB_THEN : Byte = b'\x01'

///|
const JOB_ASSIMILATE : Byte = b'\x02'

///|
const JOB_CALL : Byte = b'\x03'

///|
fn Runtime::check_job_capacity(self : Runtime, add : Int) -> Unit raise Throw {
  let lim = self.limits.max_pending_promises
  if lim <= 0 ||
    self.jobs.length() - self.next_job + self.pending_reactions + add > lim {
    raise self.range_error("Pending promise limit exceeded")
  }
}

///|
fn Runtime::check_pending_promises(self : Runtime) -> Unit raise Throw {
  let lim = self.limits.max_pending_promises
  if lim <= 0 ||
    self.pending_promises >= lim ||
    self.jobs.length() - self.next_job + self.pending_reactions >= lim {
    raise self.range_error("Pending promise limit exceeded")
  }
}

///|
fn Runtime::new_promise_checked(self : Runtime) -> Value raise Throw {
  self.check_pending_promises()
  let v = self.new_object_with(self.proto(P_PROMISE), CLASS_PROMISE, 7U)
  self.set_hidden(v, 0U, Value::raw(0UL))
  self.set_hidden(v, 6U, Value::raw(0UL))
  self.pending_promises = self.pending_promises + 1
  v
}

///|
fn Runtime::promise_of(self : Runtime, v : Value) -> Value raise Throw {
  if self.class_of(v) == CLASS_PROMISE &&
    self.get(v, sym_constructor) == self.proto(F_PROMISE) {
    return v
  }
  let p = self.new_promise_checked()
  self.resolve(p, v)
  p
}

///|
fn Runtime::resolve(self : Runtime, p : Value, v : Value) -> Unit {
  if self.class_of(p) != CLASS_PROMISE || self.hidden(p, 5U) == val_true {
    return
  }
  self.set_hidden(p, 5U, val_true)
  self.resolve_value(p, v)
}

///|
fn Runtime::resolve_value(self : Runtime, p : Value, value : Value) -> Unit {
  if p == value {
    let e = self.new_error(P_TYPE_ERROR, "Chaining cycle detected for promise")
    self.settle(p, e, true)
    return
  }
  if value.is_object() {
    let then = try {
      self.get(value, sym_then)
    } catch {
      Throw(v) => {
        self.settle(p, v, true)
        return
      }
    }
    if self.is_callable(then) {
      self.jobs.push({
        kind: JOB_ASSIMILATE,
        a: p,
        b: value,
        c: then,
        d: val_undefined,
        realm: self.realm,
      })
      return
    }
  }
  self.settle(p, value, false)
}

///|
fn Runtime::reject(self : Runtime, p : Value, v : Value) -> Unit {
  if self.class_of(p) != CLASS_PROMISE || self.hidden(p, 5U) == val_true {
    return
  }
  self.set_hidden(p, 5U, val_true)
  self.settle(p, v, true)
}

///|
fn Runtime::settle(
  self : Runtime,
  p : Value,
  v : Value,
  rejected : Bool,
) -> Unit {
  if self.hidden(p, 0U).bits != 0UL {
    return
  }
  if self.pending_promises > 0 {
    self.pending_promises = self.pending_promises - 1
  }
  self.set_hidden(p, 0U, Value::raw(if rejected { 2UL } else { 1UL }))
  self.set_hidden(p, 1U, v)
  if rejected && self.hidden(p, 4U) != val_true {
    let cap = if self.limits.max_pending_promises > 1024 {
      self.limits.max_pending_promises
    } else {
      1024
    }
    if self.unhandled.length() >= cap {
      let _ = self.unhandled.remove(0)
    }
    self.unhandled.push(p)
  }
  let rcnt = self.hidden(p, 6U).bits.to_int()
  if rcnt > 0 {
    self.pending_reactions = if rcnt >= self.pending_reactions {
      0
    } else {
      self.pending_reactions - rcnt
    }
    self.set_hidden(p, 6U, Value::raw(0UL))
  }
  let mut r = self.hidden(p, 2U)
  while r.is_cell() {
    let at = r.ix()
    let child = self.list_get(at, 0U)
    let handler = self.list_get(at, if rejected { 2U } else { 1U })
    self.enqueue_reaction(child, handler, v, rejected)
    r = self.list_get(at, 3U)
  }
  self.set_hidden(p, 2U, val_undefined)
  self.set_hidden(p, 3U, val_undefined)
}

///|
fn Runtime::enqueue_reaction(
  self : Runtime,
  child : Value,
  f : Value,
  x : Value,
  rejected : Bool,
) -> Unit {
  self.jobs.push({
    kind: JOB_THEN,
    a: child,
    b: f,
    c: x,
    d: Value::bool(rejected),
    realm: self.realm,
  })
}

///|
fn Runtime::then(
  self : Runtime,
  p : Value,
  ok : Value,
  err : Value,
) -> Value raise Throw {
  let child = self.new_promise_checked()
  if self.class_of(p) != CLASS_PROMISE {
    let e = self.new_error(P_TYPE_ERROR, "Not a promise")
    self.reject(child, e)
    return child
  }
  self.react(p, ok, err, child)
  child
}

///|
fn Runtime::mark_promise_handled(self : Runtime, p : Value) -> Unit {
  if self.class_of(p) == CLASS_PROMISE && self.hidden(p, 4U) != val_true {
    self.set_hidden(p, 4U, val_true)
    for i = 0; i < self.unhandled.length(); i = i + 1 {
      if self.unhandled[i] == p {
        let _ = self.unhandled.remove(i)
        break
      }
    }
  }
}

///|
fn Runtime::react(
  self : Runtime,
  p : Value,
  ok : Value,
  err : Value,
  child : Value,
) -> Unit {
  let state = self.hidden(p, 0U).bits
  self.mark_promise_handled(p)
  if state != 0UL {
    let x = self.hidden(p, 1U)
    self.enqueue_reaction(
      child,
      if state == 1UL { ok } else { err },
      x,
      state == 2UL,
    )
  } else {
    let r = self.new_list(4U)
    self.list_set(r, 0U, child)
    self.list_set(r, 1U, ok)
    self.list_set(r, 2U, err)
    let tail = self.hidden(p, 3U)
    if tail.is_cell() {
      self.list_set(tail.ix(), 3U, Value::cell(r))
    } else {
      self.set_hidden(p, 2U, Value::cell(r))
    }
    self.set_hidden(p, 3U, Value::cell(r))
    let rcnt = self.hidden(p, 6U).bits + 1UL
    self.set_hidden(p, 6U, Value::raw(rcnt))
    self.pending_reactions = self.pending_reactions + 1
  }
}

///|
pub fn Runtime::run_jobs(self : Runtime) -> Unit raise Throw {
  if self.running_jobs {
    raise self.type_error("Nested microtask drain is not allowed")
  }
  self.running_jobs = true
  errdefer {
    self.running_jobs = false
    if self.terminated {
      self.clear_jobs()
    }
  }
  while self.next_job < self.jobs.length() {
    self.safepoint()
    self.fuel = self.fuel - 1
    self.poll()
    if self.fuel <= 0 {
      self.refuel()
    }
    let i = self.next_job
    let j = self.jobs[i]
    self.next_job = i + 1
    let old = self.realm
    self.realm = j.realm
    let res : Result[Unit, Throw] = try {
      self.run_job(j)
      Ok(())
    } catch {
      e => Err(e)
    }
    self.realm = old
    self.jobs[i] = {
      kind: b'\x00',
      a: val_undefined,
      b: val_undefined,
      c: val_undefined,
      d: val_undefined,
      realm: 0U,
    }
    match res {
      Err(e) => raise e
      Ok(_) => ()
    }
    if self.next_job >= 128 && self.next_job >= self.jobs.length() - self.next_job {
      let count = self.jobs.length() - self.next_job
      for k = 0; k < count; k = k + 1 {
        self.jobs[k] = self.jobs[self.next_job + k]
      }
      self.jobs.truncate(count)
      self.next_job = 0
    }
  }
  self.next_job = 0
  self.jobs.clear()
  self.kept.clear()
  self.running_jobs = false
  if self.no_gc == 0U &&
    (self.gc_due || self.live_bytes + self.debt > self.heap_limit) {
    self.safepoint()
  }
  self.poll()
}

///|
fn Runtime::run_job(self : Runtime, j : Job) -> Unit raise Throw {
  if j.kind == JOB_CALL {
    let _ = self.call_open(j.a, val_undefined, [])
    return
  }
  if j.kind == JOB_ASSIMILATE {
    self.run_executor(j.a, j.c, j.b)
    return
  }
  if self.class_of(j.a) == CLASS_GENERATOR {
    self.resume_async(j.a, j.c, j.d == val_true)
    return
  }
  if self.is_state(j.a, STATE_CAPABILITY) {
    let mut v = j.c
    let mut rejected = j.d == val_true
    if self.is_callable(j.b) {
      rejected = false
      v = try {
        self.call_open(j.b, val_undefined, [j.c])
      } catch {
        Throw(err) => {
          if self.terminated {
            raise Throw(err)
          }
          rejected = true
          err
        }
      }
    }
    let fn_ = self.hidden(j.a, if rejected { 3U } else { 2U })
    let _ = self.call(fn_, val_undefined, [v])
    return
  }
  if !self.is_callable(j.b) {
    if j.d == val_true {
      self.reject(j.a, j.c)
    } else {
      self.resolve(j.a, j.c)
    }
    return
  }
  let result = try {
    self.call_open(j.b, val_undefined, [j.c])
  } catch {
    Throw(v) => {
      if self.terminated {
        raise Throw(v)
      }
      self.reject(j.a, v)
      return
    }
  }
  self.resolve(j.a, result)
}

///|
fn Runtime::run_executor(
  self : Runtime,
  p : Value,
  executor : Value,
  receiver : Value,
) -> Unit {
  let gate = self.new_list(1U)
  self.list_set(gate, 0U, p)
  let m = self.promise_mod
  let yes = self.new_native_with(m, 1U, "", 1U, [Value::cell(gate)])
  let no = self.new_native_with(m, 2U, "", 1U, [Value::cell(gate)])
  let _ = try {
    self.call(executor, receiver, [yes, no])
  } catch {
    Throw(v) => {
      if !self.terminated && self.list_get(gate, 0U) == p {
        self.list_set(gate, 0U, val_empty)
        self.settle(p, v, true)
      }
      val_undefined
    }
  }
}

///|
fn Runtime::promise_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let arg = self.arg(a, 0U)
  let this = self.this_val(a)
  match id {
    0U => {
      if self.new_target.is_undefined() || !self.is_callable(arg) {
        raise self.type_error("Invalid Promise constructor call")
      }
      let proto = self.proto_from_new_target(P_PROMISE)
      let p = self.new_promise_checked()
      if proto != self.proto(P_PROMISE) {
        self.change_proto(p.ix(), proto.ix())
      }
      self.set_hidden(p, 5U, val_true)
      self.run_executor(p, arg, val_undefined)
      p
    }
    1U | 2U => {
      let at = self.hidden(self.callee(a), 2U).ix()
      let p = self.list_get(at, 0U)
      if p.is_object() {
        self.list_set(at, 0U, val_empty)
        if id == 1U {
          self.resolve_value(p, arg)
        } else {
          self.settle(p, arg, true)
        }
      }
      val_undefined
    }
    3U => {
      if self.class_of(this) != CLASS_PROMISE {
        raise self.type_error("Invalid Promise receiver")
      }
      let ctor = self.promise_species(this)
      let err = self.arg(a, 1U)
      if ctor == self.proto(F_PROMISE) {
        return self.then(this, arg, err)
      }
      let cap = self.new_capability(ctor)
      self.check_job_capacity(1)
      self.react(this, arg, err, cap)
      self.hidden(cap, 1U)
    }
    4U => self.invoke(this, sym_then, [val_undefined, arg])
    5U => self.promise_resolve(this, arg)
    6U | 7U | 8U | 9U | 10U | 11U | 12U | 22U | 23U =>
      self.promise_static(this, id, a)
    13U => this
    14U => self.promise_finally(this, arg)
    15U => {
      let cap = self.hidden(self.callee(a), 2U)
      if !self.hidden(cap, 2U).is_undefined() ||
        !self.hidden(cap, 3U).is_undefined() {
        raise self.type_error("Promise executor already called")
      }
      self.set_hidden(cap, 2U, arg)
      self.set_hidden(cap, 3U, self.arg(a, 1U))
      val_undefined
    }
    16U | 17U => {
      let f = self.callee(a)
      let cb = self.hidden(f, 2U)
      let ctor = self.hidden(f, 3U)
      let value = self.call(cb, val_undefined, [])
      let p = self.promise_resolve(ctor, value)
      let done = self.new_native_with(self.promise_mod, id + 2U, "", 0U, [arg])
      self.invoke(p, sym_then, [done])
    }
    18U => self.hidden(self.callee(a), 2U)
    19U => raise Throw(self.hidden(self.callee(a), 2U))
    _ => self.promise_element(a, id == 21U)
  }
}

///|
fn promise_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let result = try {
    rt.promise_call(id, { base, argc })
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = result
  true
}

///|
fn Runtime::install_promise(self : Runtime) -> Unit {
  let m = self.add_mod({ f: promise_dispatch })
  self.promise_mod = m
  let p = self.proto(P_PROMISE)
  let ctor = self.new_ctor(m, 0U, "Promise", 1U, p)
  self.set_intrinsic(F_PROMISE, ctor)
  self.define_global("Promise", ctor)
  self.set_tag(p, "Promise")
  let then_fn = self.new_native(m, 3U, "then", 2U)
  let resolve_fn = self.new_native(m, 5U, "resolve", 1U)
  self.set_intrinsic(F_PROMISE_THEN, then_fn)
  self.set_intrinsic(F_PROMISE_RESOLVE, resolve_fn)
  self.define_flags(p, sym_then, then_fn, HIDDEN)
  self.define_flags(ctor, sym_resolve, resolve_fn, HIDDEN)
  self.install(p, m, [
    def_method("catch", 4U, len=1U),
    def_method("finally", 14U, len=1U),
  ])
  self.install(ctor, m, [
    def_method("reject", 6U, len=1U),
    def_method("all", 7U, len=1U),
    def_method("race", 8U, len=1U),
    def_method("any", 9U, len=1U),
    def_method("allSettled", 10U, len=1U),
    def_method("withResolvers", 11U),
    def_method("allKeyed", 22U, len=1U),
    def_method("allSettledKeyed", 23U, len=1U),
    def_method("try", 12U, len=1U),
    def_getter("@@species", 13U),
  ])
}

///|
fn Runtime::promise_species(
  self : Runtime,
  promise : Value,
) -> Value raise Throw {
  let c = self.get(promise, sym_constructor)
  if c.is_undefined() {
    return self.proto(F_PROMISE)
  }
  if !c.is_object() {
    raise self.type_error("Invalid Promise constructor")
  }
  let species = self.get(c, sym_at_species)
  if species.is_nullish() {
    return self.proto(F_PROMISE)
  }
  if !self.is_constructor(species) {
    raise self.type_error("Invalid Promise species")
  }
  species
}

///|
fn Runtime::new_capability(self : Runtime, ctor : Value) -> Value raise Throw {
  if !self.is_constructor(ctor) {
    raise self.type_error("Not a constructor")
  }
  let cap = self.new_state_object(val_null, STATE_CAPABILITY, [
    val_undefined, val_undefined, val_undefined,
  ])
  let executor = self.new_native_with(self.promise_mod, 15U, "", 2U, [cap])
  let p = self.construct(ctor, [executor])
  if !self.is_callable(self.hidden(cap, 2U)) ||
    !self.is_callable(self.hidden(cap, 3U)) {
    raise self.type_error("Promise executor did not provide resolving functions")
  }
  self.set_hidden(cap, 1U, p)
  cap
}

///|
fn Runtime::promise_resolve(
  self : Runtime,
  c : Value,
  v : Value,
) -> Value raise Throw {
  if !c.is_object() {
    raise self.type_error("Invalid Promise constructor")
  }
  if c == self.proto(F_PROMISE) {
    return self.promise_of(v)
  }
  if self.class_of(v) == CLASS_PROMISE && self.get(v, sym_constructor) == c {
    return v
  }
  let cap = self.new_capability(c)
  let resolve_fn = self.hidden(cap, 2U)
  let _ = self.call(resolve_fn, val_undefined, [v])
  self.hidden(cap, 1U)
}

///|
fn Runtime::promise_finally(
  self : Runtime,
  this : Value,
  cb : Value,
) -> Value raise Throw {
  if !this.is_object() {
    raise self.type_error("Invalid finally receiver")
  }
  let ctor = self.promise_species(this)
  if !self.is_callable(cb) {
    return self.invoke(this, sym_then, [cb, cb])
  }
  let m = self.promise_mod
  let yes = self.new_native_with(m, 16U, "", 1U, [cb, ctor])
  let no = self.new_native_with(m, 17U, "", 1U, [cb, ctor])
  self.invoke(this, sym_then, [yes, no])
}

///|
fn Runtime::promise_static(
  self : Runtime,
  c : Value,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let x = self.arg(a, 0U)
  if id == 12U {
    if !c.is_object() {
      raise self.type_error("Invalid Promise receiver")
    }
    let args : Array[Value] = []
    for i = 1U; i < a.argc; i = i + 1U {
      args.push(self.arg(a, i))
    }
    let v = try {
      self.call(x, val_undefined, args)
    } catch {
      Throw(err) => {
        if self.terminated {
          raise Throw(err)
        }
        let cap = self.new_capability(c)
        let no = self.hidden(cap, 3U)
        let _ = self.call(no, val_undefined, [err])
        return self.hidden(cap, 1U)
      }
    }
    return self.promise_resolve(c, v)
  }
  let cap = self.new_capability(c)
  let p = self.hidden(cap, 1U)
  let yes = self.hidden(cap, 2U)
  let no = self.hidden(cap, 3U)
  if id == 11U {
    let o = self.new_object()
    self.define_prop(o, sym_promise, p)
    self.define_prop(o, sym_resolve, yes)
    self.define_prop(o, sym_reject, no)
    return o
  }
  if id == 6U {
    let _ = self.call(no, val_undefined, [x])
  } else {
    try {
      self.combine(c, id, cap, x)
    } catch {
      Throw(v) => {
        if self.terminated {
          raise Throw(v)
        }
        let _ = self.call(no, val_undefined, [v])
      }
    }
  }
  p
}

///|
fn Runtime::combine(
  self : Runtime,
  ctor : Value,
  id : UInt32,
  cap : Value,
  src : Value,
) -> Unit raise Throw {
  let resolve_fn = self.get(ctor, sym_resolve)
  if !self.is_callable(resolve_fn) {
    raise self.type_error("Promise resolve is not callable")
  }
  let keyed = id == 22U || id == 23U
  let shared = self.new_list(4U)
  let values = if keyed {
    self.new_object_with(val_null, CLASS_OBJECT, 0U)
  } else {
    self.new_array([])
  }
  self.list_set(shared, 0U, cap)
  self.list_set(shared, 1U, values)
  self.list_set(shared, 2U, Value::raw(1UL))
  let mode = if id == 22U { 7U } else if id == 23U { 10U } else { id }
  self.list_set(shared, 3U, Value::raw(mode.to_uint64()))
  if keyed {
    if !src.is_object() {
      raise self.type_error("Expected promise dictionary")
    }
    let keys = self.own_keys(src.ix())
    for i = 0; i < keys.length(); i = i + 1 {
      let k = keys[i]
      match self.get_own(src.ix(), k) {
        Some(d) =>
          if (d.flags & ENUMERABLE) != 0U {
            let v = self.get(src, k)
            self.combine_one(shared, resolve_fn, ctor, v, k)
          }
        None => ()
      }
    }
  } else {
    let it = self.iterate(src)
    while true {
      match self.step(it) {
        None => break
        Some(x) => {
          let index = self.array_len(values.ix())
          try {
            self.combine_one(shared, resolve_fn, ctor, x, Key::index(index))
          } catch {
            Throw(v) => {
              let _ = try {
                self.close_iter(it)
              } catch {
                _ => ()
              }
              raise Throw(v)
            }
          }
        }
      }
    }
  }
  if id != 8U {
    let _ = self.element_done(shared)
  }
}

///|
fn Runtime::combine_one(
  self : Runtime,
  shared : UInt32,
  resolve_fn : Value,
  ctor : Value,
  x : Value,
  key : Key,
) -> Unit raise Throw {
  let cap = self.list_get(shared, 0U)
  let id = self.list_get(shared, 3U).ix()
  let p = self.call(resolve_fn, ctor, [x])
  let mut ok = self.hidden(cap, 2U)
  let mut err = self.hidden(cap, 3U)
  if id != 8U {
    let values = self.list_get(shared, 1U)
    self.define_prop(values, key, val_undefined)
    let gate = self.new_list(1U)
    self.list_set(gate, 0U, Value::cell(shared))
    let state : Array[Value] = [Value::cell(gate), { bits: key.bits }]
    let m = self.promise_mod
    if id != 9U {
      ok = self.new_native_with(m, 20U, "", 1U, state)
    }
    if id != 7U {
      err = self.new_native_with(m, 21U, "", 1U, state)
    }
    self.list_set(shared, 2U, Value::raw(self.list_get(shared, 2U).bits + 1UL))
  }
  let _ = self.invoke(p, sym_then, [ok, err])
}

///|
fn Runtime::promise_element(
  self : Runtime,
  a : Args,
  rejected : Bool,
) -> Value raise Throw {
  let f = self.callee(a)
  let gate = self.hidden(f, 2U).ix()
  let record = self.list_get(gate, 0U)
  if !record.is_cell() {
    return val_undefined
  }
  self.list_set(gate, 0U, val_empty)
  let shared = record.ix()
  let key : Key = { bits: self.hidden(f, 3U).bits }
  let values = self.list_get(shared, 1U)
  let mut item = self.arg(a, 0U)
  if self.list_get(shared, 3U).ix() == 10U {
    let o = self.new_object()
    let status = self.str(if rejected { "rejected" } else { "fulfilled" })
    self.define_prop(o, sym_status, status)
    self.define_prop(o, if rejected { sym_reason } else { sym_value }, item)
    item = o
  }
  self.define_prop(values, key, item)
  self.element_done(shared)
}

///|
fn Runtime::element_done(self : Runtime, shared : UInt32) -> Value raise Throw {
  let remaining = self.list_get(shared, 2U).bits - 1UL
  self.list_set(shared, 2U, Value::raw(remaining))
  if remaining != 0UL {
    return val_undefined
  }
  let cap = self.list_get(shared, 0U)
  let values = self.list_get(shared, 1U)
  if self.list_get(shared, 3U).ix() == 9U {
    let e = self.new_error(P_AGGREGATE_ERROR, "All promises were rejected")
    self.define_flags(e, sym_errors, values, HIDDEN)
    let reject_fn = self.hidden(cap, 3U)
    return self.call(reject_fn, val_undefined, [e])
  }
  let resolve_fn = self.hidden(cap, 2U)
  self.call(resolve_fn, val_undefined, [values])
}
