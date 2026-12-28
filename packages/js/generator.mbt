// Generators, GeneratorFunction / AsyncFunction / AsyncGeneratorFunction constructors,
// frame suspension/resumption, and yield* delegation.
// Ported from .upstream/blood-browser/pkg/engine/js/generator.blood.

///|
const G_STATE : UInt32 = 0U

///|
const G_DATA : UInt32 = 1U

///|
const G_COUNT : UInt32 = 2U

///|
const G_PC : UInt32 = 3U

///|
const G_INPUT : UInt32 = 4U

///|
const G_MODE : UInt32 = 5U

///|
const G_ASYNC : UInt32 = 6U

///|
const G_PROMISE : UInt32 = 7U

///|
const G_START : UInt32 = 1U

///|
const G_RUNNING : UInt32 = 2U

///|
const G_YIELD : UInt32 = 3U

///|
const G_DELEGATE : UInt32 = 4U

///|
const G_DONE : UInt32 = 5U

///|
const G_AWAIT : UInt32 = 6U

///|
fn Runtime::install_generators(self : Runtime) -> Unit {
  let m = self.add_mod({ f: generator_dispatch })
  let ctor = try {
    self.get(self.proto(P_FUNCTION), sym_constructor)
  } catch {
    _ => val_undefined
  }
  for i = P_GENERATOR_FUNCTION; i <= P_ASYNC_GENERATOR_FUNCTION; i = i + 1U {
    let p = self.proto(i)
    let name = if i == P_GENERATOR_FUNCTION {
      "GeneratorFunction"
    } else if i == P_ASYNC_FUNCTION {
      "AsyncFunction"
    } else {
      "AsyncGeneratorFunction"
    }
    let c = self.new_ctor(m, i, name, 1U, p)
    if ctor.is_object() {
      self.change_proto(c.ix(), ctor.ix())
    }
    self.change_proto(p.ix(), self.proto(P_FUNCTION).ix())
    self.define_flags(p, sym_constructor, c, CONFIGURABLE)
    self.set_tag(p, name)
    if i == P_ASYNC_FUNCTION {
      continue
    }
    let is_async = i == P_ASYNC_GENERATOR_FUNCTION
    let g = self.proto(if is_async { P_ASYNC_GENERATOR } else { P_GENERATOR })
    if is_async {
      self.change_proto(g.ix(), self.proto(P_ASYNC_ITERATOR).ix())
    }
    self.define_flags(p, sym_prototype, g, CONFIGURABLE)
    self.define_flags(g, sym_constructor, p, CONFIGURABLE)
    self.set_tag(g, if is_async { "AsyncGenerator" } else { "Generator" })
    let first = if is_async { 3U } else { 0U }
    self.install(g, m, [
      def_method("next", first, len=1U),
      def_method("return", first + 1U, len=1U),
      def_method("throw", first + 2U, len=1U),
    ])
  }
}

///|
fn generator_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let a : Args = { base, argc }
  let g = rt.this_val(a)
  let x = rt.arg(a, 0U)
  let v = try {
    if id >= P_GENERATOR_FUNCTION {
      rt.dynamic_function(id, a)
    } else if id >= 3U {
      rt.enqueue_generator(g, id - 3U, x)
    } else {
      rt.generator_step(g, id, x)
    }
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = v
  true
}

///|
fn gen_push_ascii(out : Array[Byte], s : String) -> Unit {
  for i = 0; i < s.length(); i = i + 1 {
    out.push(s.code_unit_at(i).to_byte())
  }
}

///|
fn gen_push_bytes(out : Array[Byte], src : Array[Byte]) -> Unit {
  for i = 0; i < src.length(); i = i + 1 {
    out.push(src[i])
  }
}

///|
fn Runtime::dynamic_function(
  self : Runtime,
  proto : UInt32,
  a : Args,
) -> Value raise Throw {
  let bytes : Array[Byte] = []
  let prefix = if proto == P_FUNCTION {
    "(function "
  } else if proto == P_GENERATOR_FUNCTION {
    "(function* "
  } else if proto == P_ASYNC_FUNCTION {
    "(async function "
  } else {
    "(async function* "
  }
  gen_push_ascii(bytes, prefix)
  gen_push_ascii(bytes, "anonymous(")
  if a.argc > 1U {
    for i = 1U; i < a.argc; i = i + 1U {
      self.poll()
      if i > 1U {
        bytes.push(b',')
      }
      let arg = self.arg(a, i - 1U)
      let s = self.to_string(arg)
      gen_push_bytes(bytes, self.to_wtf8(s))
      if bytes.length().to_uint64() > self.heap_limit {
        self.terminated = true
        self.termination_reason = "JavaScript source exceeds heap limit"
        raise self.range_error("JavaScript source exceeds heap limit")
      }
    }
  }
  let params_end = bytes.length() + 1
  gen_push_ascii(bytes, "\n) {\n")
  if a.argc > 0U {
    let body = self.arg(a, a.argc - 1U)
    let s = self.to_string(body)
    gen_push_bytes(bytes, self.to_wtf8(s))
  }
  gen_push_ascii(bytes, "\n})")
  self.poll()
  if bytes.length().to_uint64() > self.heap_limit {
    self.terminated = true
    self.termination_reason = "JavaScript source exceeds heap limit"
    raise self.range_error("JavaScript source exceeds heap limit")
  }
  // Parse before consulting newTarget.prototype. Require the generated
  // delimiters to close the parameters and function respectively.
  let options = @parse.Options::new(
    dynamic_params_end=params_end,
    strip_types=self.strip_types,
  )
  let tree = self.parse_source(bytes, @parse.Goal::Script, options, "<Function>")
  if tree.funcs.length() < 2 ||
    function_proto(tree.funcs[1]) != proto ||
    tree.funcs[1].to.to_uint64() + 1UL != bytes.length().to_uint64() {
    raise self.syntax_error("Invalid function source")
  }
  let target_proto = self.proto_from_new_target(proto)
  let saved_top = self.top
  let _ = self.push(target_proto)
  let f = {
    errdefer {
      self.top = saved_top
    }
    self.eval_program(tree, "<Function>")
  }
  self.top = saved_top
  if target_proto != self.proto(proto) {
    self.change_proto(f.ix(), target_proto.ix())
  }
  f
}

///|
fn Runtime::has_valid_frame_callee(
  self : Runtime,
  base : UInt32,
  func : UInt32,
) -> Bool {
  let f = self.stack[u32i(base + 3U)]
  self.class_of(f) == CLASS_FUNCTION && self.hidden(f, 0U).ix() == func
}

///|
fn is_valid_resume_regs(in_reg : UInt32, mode_reg : UInt32, regs : UInt32) -> Bool {
  (in_reg == 0U || (in_reg >= 5U && in_reg < regs)) &&
  mode_reg >= 5U &&
  mode_reg < regs &&
  in_reg != mode_reg
}

///|
fn generator_kind_matches(g_async : Value, info : Func) -> Bool {
  if g_async.is_undefined() {
    info.async_fn && !info.generator
  } else if g_async == val_true {
    info.async_fn && info.generator
  } else if g_async == val_false {
    !info.async_fn && info.generator
  } else {
    false
  }
}

///|
fn Runtime::start_generator(
  self : Runtime,
  frame : Frame,
  pc : UInt32,
  regs : UInt32,
) -> Value raise Throw {
  let info = self.funcs[u32i(frame.func)]
  if !info.generator || !self.has_valid_frame_callee(frame.base, frame.func) {
    raise self.type_error("Invalid generator frame")
  }
  let f = self.stack[u32i(frame.base + 3U)]
  let is_async = info.async_fn
  let p = self.get(f, sym_prototype)
  let proto = if p.is_object() {
    p
  } else {
    self.proto(if is_async { P_ASYNC_GENERATOR } else { P_GENERATOR })
  }
  let g = self.new_object_with(proto, CLASS_GENERATOR, 11U)
  self.set_hidden(g, G_ASYNC, Value::bool(is_async))
  self.save_frame(frame, g, G_START, pc, 0U, 0U, regs)
  g
}

///|
fn Runtime::save_frame(
  self : Runtime,
  frame : Frame,
  g : Value,
  state : UInt32,
  pc : UInt32,
  a : UInt32,
  b : UInt32,
  c : UInt32,
) -> Unit raise Throw {
  // At a pause c bounds the live prefix. A wide call in an unrelated branch
  // must not enlarge every suspended instance.
  let count = i2u32(self.handlers.length()) - frame.handler
  if count > 65535U {
    raise self.range_error("Maximum exception handler depth exceeded")
  }
  let n = c + 3U * count
  let mut data = self.hidden(g, G_DATA)
  if !data.is_cell() || self.list_cap(data.ix()) < n {
    data = Value::cell(self.new_list(n))
    self.set_hidden(g, G_DATA, data)
  }
  let list = data.ix()
  for i = 0U; i < c; i = i + 1U {
    self.list_set(list, i, self.stack[u32i(frame.base + i)])
  }
  for i = 0U; i < count; i = i + 1U {
    let h = self.handlers[u32i(frame.handler + i)]
    let at = c + i * 3U
    self.list_set(list, at, Value::raw(h.pc.to_uint64()))
    let rel = (h.dst - frame.base).to_uint64() * 2UL +
      (if h.cleanup { 1UL } else { 0UL })
    self.list_set(list, at + 1U, Value::raw(rel))
    self.list_set(list, at + 2U, h.env)
  }
  // Clear only the old live tail, not all spare capacity each time.
  let old_v = self.hidden(g, G_COUNT)
  let used = if old_v.is_undefined() {
    0U
  } else {
    let old = old_v.bits
    (old >> 16).to_uint() + 3U * (old & 65535UL).to_uint()
  }
  let cap = self.list_cap(list)
  let clear_end = if used < cap { used } else { cap }
  for i = n; i < clear_end; i = i + 1U {
    self.list_set(list, i, val_empty)
  }
  self.set_hidden(g, G_STATE, Value::raw(state.to_uint64()))
  self.set_hidden(
    g,
    G_COUNT,
    Value::raw((c.to_uint64() << 16) | count.to_uint64()),
  )
  self.set_hidden(g, G_PC, Value::raw(pc.to_uint64()))
  self.set_hidden(g, G_INPUT, Value::raw(a.to_uint64()))
  self.set_hidden(g, G_MODE, Value::raw(b.to_uint64()))
}

///|
fn Runtime::finish_generator(self : Runtime, g : Value) -> Unit {
  self.set_hidden(g, G_STATE, Value::raw(G_DONE.to_uint64()))
  self.set_hidden(g, G_DATA, val_undefined)
}

///|
fn Runtime::resume_frame(
  self : Runtime,
  g : Value,
  mode : Value,
  input : Value,
) -> Value raise Throw {
  let depth = self.frames.length()
  let handler = self.handlers.length()
  let base = self.top
  let prev_realm = self.realm
  let data = self.hidden(g, G_DATA)
  if !data.is_cell() || self.kind_of(data.ix()) != KIND_LIST {
    raise self.type_error("Invalid generator frame")
  }
  let list = data.ix()
  let saved = self.hidden(g, G_COUNT).bits
  let live = (saved >> 16).to_uint()
  let count = (saved & 65535UL).to_uint()
  let cap = self.list_cap(list)
  if live < 5U ||
    live.to_uint64() + 3UL * count.to_uint64() > cap.to_uint64() {
    raise self.type_error("Invalid generator frame")
  }
  let f = self.list_get(list, 3U)
  if self.class_of(f) != CLASS_FUNCTION {
    raise self.type_error("Invalid generator frame")
  }
  let func = self.hidden(f, 0U).ix()
  if func >= i2u32(self.funcs.length()) {
    raise self.type_error("Invalid generator frame")
  }
  let info = self.funcs[u32i(func)]
  if !generator_kind_matches(self.hidden(g, G_ASYNC), info) {
    raise self.type_error("Invalid generator frame")
  }
  let regs = info.regs
  let code_len = i2u32(self.code.length())
  let pc = self.hidden(g, G_PC).ix()
  let is_resume = self.hidden(g, G_STATE).ix() != G_START
  let in_reg = self.hidden(g, G_INPUT).ix()
  let mode_reg = self.hidden(g, G_MODE).ix()
  if live > regs ||
    pc < info.start ||
    pc >= code_len ||
    (is_resume && !is_valid_resume_regs(in_reg, mode_reg, regs)) {
    raise self.type_error("Invalid generator frame")
  }
  for i = 0U; i < count; i = i + 1U {
    let at = live + i * 3U
    let h_pc = self.list_get(list, at).ix()
    let h_rel = self.list_get(list, at + 1U).bits
    let h_dst = h_rel >> 1
    let h_need = if (h_rel & 1UL) != 0UL { 5UL } else { 1UL }
    if h_pc < info.start ||
      h_pc >= code_len ||
      h_dst + h_need > regs.to_uint64() {
      raise self.type_error("Invalid generator frame")
    }
  }
  if handler + u32i(count) > 65536 {
    raise self.range_error("Maximum exception handler depth exceeded")
  }
  if depth >= 16384 ||
    self.depth >= self.max_depth ||
    base.to_uint64() + regs.to_uint64() > self.max_stack.to_uint64() {
    raise self.range_error("Maximum call stack size exceeded")
  }
  self.depth = self.depth + 1U
  self.top = base + regs
  self.reserve_stack(self.top)
  for i = 0U; i < live; i = i + 1U {
    self.stack[u32i(base + i)] = self.list_get(list, i)
  }
  for i = live; i < regs; i = i + 1U {
    self.stack[u32i(base + i)] = val_undefined
  }
  for i = 0U; i < count; i = i + 1U {
    let at = live + i * 3U
    let reg = self.list_get(list, at + 1U).bits
    self.handlers.push({
      frame: i2u32(depth),
      pc: self.list_get(list, at).ix(),
      env: self.list_get(list, at + 2U),
      dst: base + (reg >> 1).to_uint(),
      cleanup: (reg & 1UL) != 0UL,
    })
  }
  if is_resume {
    self.stack[u32i(base + in_reg)] = input
    self.stack[u32i(base + mode_reg)] = mode
  }
  let fn_realm = self.units[u32i(info.unit)].realm
  self.realm = fn_realm
  self.frames.push({
    window: NIL,
    pc,
    base,
    func,
    dst: 0U,
    args: base,
    argc: 0U,
    handler: i2u32(handler),
    flags: FRAME_RESUMED,
    realm: fn_realm,
    new_target: g,
    caller_realm: 0U,
    first_site: info.first_site,
  })
  self.set_hidden(g, G_STATE, Value::raw(G_RUNNING.to_uint64()))
  let res : Result[Value, Throw] = try {
    Ok(self.run_frames(depth, handler))
  } catch {
    Throw(v) => {
      self.finish_generator(g)
      Err(Throw(v))
    }
  }
  self.depth = self.depth - 1U
  self.frames.truncate(depth)
  self.handlers.truncate(handler)
  self.top = base
  self.realm = prev_realm
  match res {
    Ok(v) => {
      if self.hidden(g, G_STATE).ix() == G_RUNNING {
        self.finish_generator(g)
      }
      v
    }
    Err(e) => raise e
  }
}

///|
fn Runtime::generator_step(
  self : Runtime,
  g : Value,
  id : UInt32,
  x : Value,
) -> Value raise Throw {
  if self.class_of(g) != CLASS_GENERATOR ||
    self.hidden(g, G_ASYNC) != val_false {
    raise self.type_error("Not a Generator")
  }
  let state = self.hidden(g, G_STATE).ix()
  if state == G_RUNNING {
    raise self.type_error("Generator is already running")
  }
  if state == G_DONE || (state == G_START && id != 0U) {
    self.finish_generator(g)
    if id == 2U {
      raise Throw(x)
    }
    return self.iter_result(if id == 1U { x } else { val_undefined }, true)
  }
  let mode = if id == 0U { val_undefined } else { Value::bool(id == 1U) }
  let result = self.resume_frame(g, mode, x)
  let after = self.hidden(g, G_STATE).ix()
  if after == G_DELEGATE {
    return result
  }
  self.iter_result(result, after == G_DONE)
}

///|
fn Runtime::delegate_step(
  self : Runtime,
  state : Value,
  x : Value,
  mode : Value,
) -> Value raise Throw {
  if !self.is_state_slots(state, 3U) {
    raise self.type_error("Invalid generator delegation state")
  }
  let obj = self.hidden(state, 1U)
  let next = self.hidden(state, 2U)
  if mode.is_undefined() {
    return self.call(next, obj, [x])
  }
  let f = self.get_method(
    obj,
    if mode == val_true { sym_return } else { sym_throw },
  )
  if !f.is_undefined() {
    return self.call(f, obj, [x])
  }
  if mode == val_true {
    return self.iter_result(x, true)
  }
  self.close_iter({ object: obj, next })
  raise self.type_error("No throw method on delegated iterator")
}
