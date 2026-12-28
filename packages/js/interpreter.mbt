// Bytecode VM entrypoints, frame management, dispatch loop, and slow_op execution.
// Ported from .upstream/blood-browser/pkg/engine/js/interpreter.blood.

///|
const UNMADE : UInt64 = 0xFFFA_8000_0000_0000UL

///|
fn is_unmade(bits : UInt64) -> Bool {
  (bits >> 32) == 0xFFFA_8000UL
}

///|
/// Evaluate a JavaScript script string and return its completion `Value`.
pub fn Runtime::eval_script(
  self : Runtime,
  source : String,
  name : String,
  strip_types? : Bool = self.strip_types,
) -> Value raise Throw {
  self.poll()
  let bytes = string_to_wtf8_bytes(source)
  let tree = self.parse_source(
    bytes,
    @parse.Goal::Script,
    @parse.Options::new(strip_types~),
    name,
    with_source_error=true,
  )
  self.eval_program(tree, name)
}

///|
fn Runtime::eval_program(
  self : Runtime,
  tree : @parse.Program,
  name : String,
) -> Value raise Throw {
  if tree.is_module {
    return self.run_module_program(tree, name)
  }
  let first = self.link_unit(tree, name)
  let index = self.funcs[u32i(first)].unit
  self.check_global_declarations(index)
  let env = self.realms[u32i(self.realm)].lexical
  let f = self.closure(first, env)
  self.call_open(f, self.global(), [])
}

///|
fn Runtime::link_unit(
  self : Runtime,
  tree : @parse.Program,
  name0 : String,
) -> UInt32 raise Throw {
  let syntax_bytes = 384UL +
    tree.nodes.length().to_uint64() * 24UL +
    tree.source.length().to_uint64() +
    tree.lists.length().to_uint64() * 4UL +
    tree.refs.length().to_uint64() * 20UL +
    tree.nums.length().to_uint64() * 8UL +
    tree.strs.length().to_uint64() * 40UL +
    tree.funcs.length().to_uint64() * 116UL +
    tree.bindings.length().to_uint64() * 20UL +
    tree.scopes.length().to_uint64() * 24UL +
    tree.classes.length().to_uint64() * 44UL +
    tree.members.length().to_uint64() * 16UL
  if self.live_bytes + self.debt + syntax_bytes > self.heap_limit {
    if self.no_gc == 0U {
      self.collect()
    }
    if self.live_bytes + self.debt + syntax_bytes > self.heap_limit {
      self.terminated = true
      self.termination_reason = "JavaScript heap limit exceeded"
      raise self.range_error("JavaScript heap limit exceeded")
    }
  }
  let first = i2u32(self.funcs.length())
  let unit = i2u32(self.units.length())
  let given = source_url(tree.text())
  let name = if given == "" { name0 } else { given }
  if (name0 == "<eval>" || name0 == "<Function>") && !self.frames.is_empty() {
    let caller = self.funcs[u32i(self.frames[self.frames.length() - 1].func)].unit
    let referrer = match self.modules.referrers.get(caller) {
      Some(r) => r
      None => caller
    }
    self.modules.referrers.set(unit, referrer)
  }
  let nstrs = tree.strs.length()
  let names : Array[Value] = Array(capacity=nstrs)
  let keys : Array[Key] = Array(capacity=nstrs)
  let bindings : Array[NameIC] = Array(capacity=nstrs)
  for i = 0; i < nstrs; i = i + 1 {
    let iu = i.to_uint64()
    names.push({ bits: UNMADE | iu })
    keys.push({ bits: UNMADE | iu })
    bindings.push(NameIC::empty())
  }
  for i = 0; i < tree.funcs.length(); i = i + 1 {
    let f = tree.funcs[i]
    let ctor = i != 0 &&
      !f.is_async &&
      !f.is_generator &&
      (
        f.kind == @parse.FuncKind::Normal ||
        f.kind == @parse.FuncKind::ClassConstructor ||
        f.kind == @parse.FuncKind::DerivedConstructor
      )
    self.funcs.push({
      unit,
      index: i2u32(i),
      start: NIL,
      regs: 0U,
      ctor,
      strict: f.strict,
      kind: f.kind,
      generator: f.is_generator,
      async_fn: f.is_async,
      prefix: b'\x00',
      leaf: 0U,
      first_site: 0U,
      names_value: false,
      this_name: NIL,
    })
  }
  self.charge_syntax(syntax_bytes)
  let origin = if name0 == "<eval>" || name0 == "<Function>" {
    self.eval_origin()
  } else {
    ""
  }
  let actual = if name == name0 { None } else { Some(name0) }
  self.units.push({
    shared_params: Map([]),
    realm: self.realm,
    tree,
    precompiled: None,
    name,
    referrer: actual,
    first,
    names,
    keys,
    bindings,
    lines: [],
    loc_cache: Map([]),
    origin,
  })
  first
}

///|
fn Runtime::unit_name(self : Runtime, unit : UInt32, id : UInt32) -> Value {
  let u = self.units[u32i(unit)]
  let v = u.names[u32i(id)]
  if is_unmade(v.bits) {
    self.make_name(unit, id)
    return u.names[u32i(id)]
  }
  v
}

///|
fn Runtime::unit_key(self : Runtime, unit : UInt32, id : UInt32) -> Key {
  let u = self.units[u32i(unit)]
  let k = u.keys[u32i(id)]
  if is_unmade(k.bits) {
    self.make_name(unit, id)
    return u.keys[u32i(id)]
  }
  k
}

///|
fn Runtime::make_name(self : Runtime, unit : UInt32, id : UInt32) -> Unit {
  let u = self.units[u32i(unit)]
  let text = u.tree.str(id)
  let v = self.str_wtf8(text)
  let k = self.key_of(v)
  u.keys[u32i(id)] = k
  u.names[u32i(id)] = if k.is_index() { v } else { { bits: k.bits } }
}

///|
fn function_proto(f : @parse.Func) -> UInt32 {
  if f.is_generator {
    if f.is_async { P_ASYNC_GENERATOR_FUNCTION } else { P_GENERATOR_FUNCTION }
  } else if f.is_async {
    P_ASYNC_FUNCTION
  } else {
    P_FUNCTION
  }
}

///|
fn Runtime::closure(self : Runtime, number : UInt32, env : Value) -> Value {
  let info = self.funcs[u32i(number)]
  let ast = self.units[u32i(info.unit)].tree.funcs[u32i(info.index)]
  let id = ast.name
  let name = if id == NIL { empty_string } else { self.unit_name(info.unit, id) }
  let f = self.new_object_with(
    self.proto(function_proto(ast)),
    CLASS_FUNCTION,
    6U,
  )
  self.set_hidden(f, 0U, Value::raw(number.to_uint64()))
  self.set_hidden(f, 1U, env)
  self.set_hidden(f, 4U, name)
  self.heap[u32i(f.ix())] = self.heap[u32i(f.ix())] | HF_LAZY
  f
}

///|
fn Runtime::push_frame(
  self : Runtime,
  args : UInt32,
  argc : UInt32,
  target : Value,
  dst : UInt32,
) -> Unit raise Throw {
  let f = self.stack[u32i(args)]
  let caller_realm = self.realm
  let number = self.heap[u32i(f.ix() + 2U)].to_uint()
  if self.funcs[u32i(number)].start == NIL {
    self.compile(number)
  }
  let info = self.funcs[u32i(number)]
  self.realm = self.units[u32i(info.unit)].realm
  let base = self.top
  if self.frames.length() >= 16384 ||
    base.to_uint64() + info.regs.to_uint64() > self.max_stack.to_uint64() {
    raise self.range_error("Maximum call stack size exceeded")
  }
  let mut this = self.stack[u32i(args + 1U)]
  let kind = info.kind
  if (
      kind == @parse.FuncKind::ClassConstructor ||
      kind == @parse.FuncKind::DerivedConstructor
    ) &&
    !target.is_object() {
    raise self.type_error("Class constructor requires new")
  }
  if kind == @parse.FuncKind::DerivedConstructor {
    this = val_empty
  } else if target.is_object() {
    if !info.ctor {
      raise self.type_error("Not a constructor")
    }
    let mut p = self.get(target, sym_prototype)
    if !p.is_object() {
      p = self.default_prototype(target, P_OBJECT)
    }
    this = self.new_object_with(p, CLASS_OBJECT, 0U)
  } else if kind == @parse.FuncKind::Arrow {
    this = if self.units[u32i(info.unit)].tree.is_module {
      val_undefined
    } else {
      self.global()
    }
  } else if !info.strict && info.index != 0U {
    if this.is_nullish() {
      this = self.intrinsics[u32i(self.realm * INTRINSICS + P_GLOBAL)]
    } else if !this.is_object() {
      this = self.to_object(this)
    }
  }
  self.top = base + info.regs
  self.reserve_stack(self.top)
  if info.generator || info.async_fn {
    for i = base + 5U; i < self.top; i = i + 1U {
      self.stack[u32i(i)] = val_undefined
    }
  }
  self.stack[u32i(base)] = val_undefined
  self.stack[u32i(base + 1U)] = { bits: self.heap[u32i(f.ix() + 3U)] }
  self.stack[u32i(base + 2U)] = this
  self.stack[u32i(base + 3U)] = f
  self.stack[u32i(base + 4U)] = target
  if kind == @parse.FuncKind::ClassConstructor {
    let fields = self.hidden(f, 3U)
    self.init_fields(this, fields)
  }
  let pfx = info.prefix.to_uint()
  let copied = if pfx < argc { pfx } else { argc }
  for i = 0U; i < copied; i = i + 1U {
    self.stack[u32i(base + 5U + i)] = self.stack[u32i(args + 2U + i)]
  }
  let is_async = info.async_fn && !info.generator
  let owner = if is_async {
    let g = self.start_async()
    if info.index == 0U && self.units[u32i(info.unit)].tree.is_module {
      match self.modules.by_unit.get(info.unit) {
        Some(mid) => {
          self.set_hidden(g, 8U, Value::raw(mid.to_uint64() + 1UL))
          self.set_hidden(
            g,
            9U,
            Value::raw(self.modules.entries[u32i(mid)].eval_gen),
          )
        }
        None => ()
      }
    }
    g
  } else {
    target
  }
  let flags = if is_async {
    FRAME_RESUMED
  } else if target.is_object() {
    FRAME_CONSTRUCT
  } else {
    0U
  }
  self.frames.push({
    window: NIL,
    pc: info.start + copied,
    base,
    first_site: info.first_site,
    func: number,
    dst,
    argc,
    args: args + 2U,
    handler: i2u32(self.handlers.length()),
    flags,
    realm: self.realm,
    new_target: owner,
    caller_realm: if target.is_object() { caller_realm } else { 0U },
  })
}

///|
fn Runtime::execute(
  self : Runtime,
  args : UInt32,
  argc : UInt32,
  target : Value,
) -> Value raise Throw {
  let depth = self.frames.length()
  let previous = self.realm
  let handler = self.handlers.length()
  let top = self.top
  let result = {
    errdefer {
      self.frames.truncate(depth)
      self.handlers.truncate(handler)
      self.top = top
      self.realm = previous
    }
    self.push_frame(args, argc, target, 0U)
    let r = self.run_frames(depth, handler)
    self.tick()
    r
  }
  self.frames.truncate(depth)
  self.handlers.truncate(handler)
  self.top = top
  self.realm = previous
  result
}

///|
fn Runtime::run_frames(
  self : Runtime,
  depth : Int,
  handler : Int,
) -> Value raise Throw {
  if self.no_gc == self.entry.level {
    return self.unwind_frames(depth, handler)
  }
  let before = self.enter_gc_scope()
  let res : Result[Value, Throw] = try {
    Ok(self.unwind_frames(depth, handler))
  } catch {
    e => Err(e)
  }
  match res {
    Ok(v) => {
      self.last_chance(v)
      self.leave_gc_scope(before)
      v
    }
    Err(Throw(v)) => {
      self.last_chance(v)
      self.leave_gc_scope(before)
      raise Throw(v)
    }
  }
}

///|
fn Runtime::unwind_frames(
  self : Runtime,
  depth : Int,
  handler : Int,
) -> Value raise Throw {
  while true {
    let res : Result[Value, Throw] = try {
      Ok(self.dispatch(depth))
    } catch {
      e => Err(e)
    }
    match res {
      Ok(v) => return v
      Err(Throw(ev)) => {
        if self.fuel <= 0 {
          self.poll()
        }
        if self.terminated || self.handlers.length() <= handler {
          raise Throw(ev)
        }
        let last = self.handlers.length() - 1
        let h = self.handlers[last]
        self.handlers.truncate(last)
        self.frames.truncate(u32i(h.frame) + 1)
        let frame = self.frames[u32i(h.frame)]
        frame.pc = h.pc
        self.realm = frame.realm
        self.top = frame.base + self.funcs[u32i(frame.func)].regs
        self.stack[u32i(frame.base + 1U)] = h.env
        self.stack[u32i(h.dst)] = ev
        if h.cleanup {
          self.stack[u32i(h.dst + 1U)] = val_false
        }
      }
    }
  }
  val_undefined
}

///|
fn Runtime::dispatch(self : Runtime, entry : Int) -> Value raise Throw {
  let mut fi = self.frames.length() - 1
  let mut frame = self.frames[fi]
  let mut base = frame.base
  let mut pc = frame.pc
  let mut block_pc = pc
  let mut debt_ops = 0U
  errdefer {
    let steps = debt_ops + (if pc >= block_pc { pc - block_pc } else { 0U })
    if steps > 0U {
      self.fuel = self.fuel - steps.reinterpret_as_int()
    }
  }
  if self.fuel <= 0 {
    self.frames[fi].pc = pc
    self.safepoint()
    self.poll()
    self.refuel()
  }
  while true {
    if pc - block_pc + debt_ops >= 256U {
      let steps = debt_ops + (pc - block_pc)
      debt_ops = 0U
      block_pc = pc
      self.fuel = self.fuel - steps.reinterpret_as_int()
      if self.fuel <= 0 {
        self.frames[fi].pc = pc
        self.safepoint()
        self.poll()
        self.refuel()
      }
    }
    let ins = self.code[u32i(pc)]
    pc = pc + 1U
    let op = ins & 127U
    let mut a = (ins >> 8) & 255U
    let mut b = (ins >> 16) & 255U
    let mut c = ins >> 24
    if (ins & 128U) != 0U {
      a = self.code[u32i(pc)]
      b = self.code[u32i(pc + 1U)]
      c = self.code[u32i(pc + 2U)]
      pc = pc + 3U
      block_pc = block_pc + 3U
    }
    let dst = base + a
    if (op >= OP_BIN && op < OP_UN) || op == OP_JFCMP {
      let branch = op == OP_JFCMP
      let k = if branch { ins >> 24 } else { op - OP_BIN }
      let x = self.stack[u32i(if branch { dst } else { base + b })]
      if branch && c == NIL {
        let equal = if k >= 14U {
          x.is_null()
        } else {
          x.is_nullish() ||
          (
            x.is_object() &&
            (self.heap[u32i(x.ix())] >> 32).to_byte() == CLASS_HOST_ALL
          )
        }
        if equal == ((k & 1U) != 0U) {
          debt_ops = debt_ops + (pc - block_pc)
          if b < pc {
            self.fuel = self.fuel - debt_ops.reinterpret_as_int()
            debt_ops = 0U
            pc = b
            block_pc = b
            if self.fuel <= 0 {
              self.frames[fi].pc = pc
              self.safepoint()
              self.poll()
              self.refuel()
            }
          } else {
            pc = b
            block_pc = b
          }
        }
        continue
      }
      let y = if c < 128U {
        self.stack[u32i(base + c)]
      } else if c < RHS_CONST {
        Value::int((c - 128U).reinterpret_as_int())
      } else if c < 0x8000_0000U {
        self.consts[u32i(c & RHS_CONST.lnot())]
      } else {
        self.stack[u32i(base + (c & 0x7FFF_FFFFU))]
      }
      let mut result = val_empty
      if x.is_int() && y.is_int() {
        let left = x.as_int()
        let right = y.as_int()
        result = match k {
          0U | 1U | 2U => {
            let l = left.to_int64()
            let r = right.to_int64()
            let n = if k == 0U { l + r } else if k == 1U { l - r } else { l * r }
            if k == 2U && n == 0L && (left | right) < 0 {
              Value::double(-0.0)
            } else if n.to_int().to_int64() == n {
              Value::int(n.to_int())
            } else {
              Value::double(n.to_double())
            }
          }
          3U => Value::num(left.to_double() / right.to_double())
          4U =>
            if right == 0 {
              val_nan
            } else {
              let r = left.to_int64() % right.to_int64()
              if left < 0 && r == 0L {
                Value::double(-0.0)
              } else {
                Value::int(r.to_int())
              }
            }
          6U =>
            Value::int(
              (left.reinterpret_as_uint() << (right & 31)).reinterpret_as_int(),
            )
          7U => Value::int(left >> (right & 31))
          8U =>
            Value::uint(
              (left.reinterpret_as_uint() >> (right & 31)).to_uint64(),
            )
          9U => Value::int(left & right)
          10U => Value::int(left | right)
          11U => Value::int(left ^ right)
          12U | 14U => Value::bool(left == right)
          13U | 15U => Value::bool(left != right)
          16U => Value::bool(left < right)
          17U => Value::bool(left <= right)
          18U => Value::bool(left > right)
          19U => Value::bool(left >= right)
          _ => val_empty
        }
      } else if x.is_number() && y.is_number() {
        let left = x.as_num()
        let right = y.as_num()
        result = match k {
          0U => Value::num(left + right)
          1U => Value::num(left - right)
          2U => Value::num(left * right)
          3U => Value::num(left / right)
          12U | 14U => Value::bool(left == right)
          13U | 15U => Value::bool(left != right)
          16U => Value::bool(left < right)
          17U => Value::bool(left <= right)
          18U => Value::bool(left > right)
          19U => Value::bool(left >= right)
          _ => val_empty
        }
      } else if k >= 12U && k < 16U {
        result = self.quick_equal(k, x, y)
      }
      let mut slow_bin = false
      if result.is_empty() {
        self.frames[fi].pc = pc
        result = self.binary(k, x, y)
        slow_bin = true
      }
      if !branch {
        self.stack[u32i(dst)] = result
        if slow_bin && self.fuel <= 0 {
          let steps = debt_ops + (pc - block_pc)
          debt_ops = 0U
          block_pc = pc
          self.fuel = self.fuel - steps.reinterpret_as_int()
          self.frames[fi].pc = pc
          self.safepoint()
          self.poll()
          self.refuel()
        }
      } else {
        if slow_bin && self.fuel <= 0 {
          let steps = debt_ops + (pc - block_pc)
          debt_ops = 0U
          block_pc = pc
          self.fuel = self.fuel - steps.reinterpret_as_int()
          self.frames[fi].pc = pc
          self.safepoint()
          self.poll()
          self.refuel()
        }
        if result == val_false {
          debt_ops = debt_ops + (pc - block_pc)
          if b < pc {
            self.fuel = self.fuel - debt_ops.reinterpret_as_int()
            debt_ops = 0U
            pc = b
            block_pc = b
            if self.fuel <= 0 {
              self.frames[fi].pc = pc
              self.safepoint()
              self.poll()
              self.refuel()
            }
          } else {
            pc = b
            block_pc = b
          }
        }
      }
      continue
    }
    match op {
      OP_LOOP_LT => {
        let x = self.stack[u32i(dst)]
        if x.is_int() && x.as_int() != 2147483647 {
          self.stack[u32i(dst)] = Value::int(x.as_int() + 1)
        } else {
          self.frames[fi].pc = pc
          let v = self.step_slow(x, 0U)
          self.stack[u32i(dst)] = v
        }
        let left = self.stack[u32i(dst)]
        let right = if c < 128U {
          self.stack[u32i(base + c)]
        } else if c < RHS_CONST {
          Value::int((c - 128U).reinterpret_as_int())
        } else {
          self.operand(base, c)
        }
        let take = if left.is_int() && right.is_int() {
          left.as_int() < right.as_int()
        } else {
          self.frames[fi].pc = pc
          self.binary(16U, left, right) == val_true
        }
        if take {
          let steps = debt_ops + (pc - block_pc)
          debt_ops = 0U
          pc = b
          block_pc = b
          self.fuel = self.fuel - steps.reinterpret_as_int()
          if self.fuel <= 0 {
            self.frames[fi].pc = pc
            self.safepoint()
            self.poll()
            self.refuel()
          }
        }
      }
      OP_STEP_LOCAL => {
        let x = self.stack[u32i(dst)]
        if x.is_int() {
          let n = x.as_int().to_int64() + (if c == 0U { 1L } else { -1L })
          if n.to_int().to_int64() == n {
            self.stack[u32i(dst)] = Value::int(n.to_int())
            continue
          }
        }
        self.frames[fi].pc = pc
        let v = self.step_slow(x, c)
        self.stack[u32i(dst)] = v
      }
      OP_AWAIT_VALUE => {
        let info = self.funcs[u32i(frame.func)]
        if (frame.flags & FRAME_RESUMED) == 0U ||
          !info.async_fn ||
          self.class_of(frame.new_target) != CLASS_GENERATOR ||
          !self.has_valid_frame_callee(base, frame.func) ||
          !is_valid_resume_regs(a, b, info.regs) ||
          (
            self.hidden(frame.new_target, G_ASYNC).is_undefined() &&
            self.class_of(self.hidden(frame.new_target, G_PROMISE)) !=
            CLASS_PROMISE
          ) {
          raise self.syntax_error("Invalid await")
        }
        let steps = debt_ops + (pc - block_pc)
        debt_ops = 0U
        block_pc = pc
        self.fuel = self.fuel - steps.reinterpret_as_int()
        self.frames[fi].pc = pc
        let g = frame.new_target
        let x = self.stack[u32i(dst)]
        self.await_input(g, x)
        self.save_frame(frame, g, G_AWAIT, pc, a, b, c)
        self.handlers.truncate(u32i(frame.handler))
        self.top = if frame.window == NIL { base } else { frame.window }
        self.frames.truncate(fi)
        let p = self.hidden(g, G_PROMISE)
        if fi == entry {
          if self.fuel <= 0 {
            self.poll()
            self.refuel()
          }
          return p
        }
        self.stack[u32i(frame.dst)] = p
        fi = fi - 1
        frame = self.frames[fi]
        self.realm = frame.realm
        base = frame.base
        pc = frame.pc
        block_pc = pc
      }
      OP_REJECT_ASYNC => {
        let g = frame.new_target
        if (frame.flags & FRAME_RESUMED) == 0U ||
          self.class_of(g) != CLASS_GENERATOR ||
          self.class_of(self.hidden(g, G_PROMISE)) != CLASS_PROMISE {
          raise self.syntax_error("Invalid async rejection")
        }
        let p = self.hidden(g, G_PROMISE)
        self.reject(p, self.stack[u32i(dst)])
        self.finish_generator(g)
        self.stack[u32i(dst)] = p
      }
      OP_PAUSE | OP_PAUSE_DELEGATE => {
        let info = self.funcs[u32i(frame.func)]
        if (frame.flags & FRAME_RESUMED) == 0U ||
          !info.generator ||
          self.class_of(frame.new_target) != CLASS_GENERATOR ||
          !self.has_valid_frame_callee(base, frame.func) ||
          !is_valid_resume_regs(a, b, info.regs) {
          raise self.syntax_error("Invalid suspension")
        }
        let steps = debt_ops + (pc - block_pc)
        debt_ops = 0U
        block_pc = pc
        self.fuel = self.fuel - steps.reinterpret_as_int()
        self.save_frame(
          frame,
          frame.new_target,
          if op == OP_PAUSE { G_YIELD } else { G_DELEGATE },
          pc,
          a,
          b,
          c,
        )
        if self.fuel <= 0 {
          self.poll()
          self.refuel()
        }
        return self.stack[u32i(dst)]
      }
      OP_MOV => self.stack[u32i(dst)] = self.stack[u32i(base + b)]
      OP_LOAD => self.stack[u32i(dst)] = self.consts[u32i(b | (c << 8))]
      OP_ARG =>
        self.stack[u32i(dst)] = if b < frame.argc {
          self.stack[u32i(frame.args + b)]
        } else {
          val_undefined
        }
      OP_JMP | OP_JF | OP_JT | OP_JNULL | OP_JDEF | OP_JEMPTY => {
        let v = self.stack[u32i(dst)]
        let take = if op == OP_JMP {
          true
        } else if op == OP_JF {
          v == val_false || (v != val_true && !self.truthy(v))
        } else if op == OP_JT {
          v == val_true || (v != val_false && self.truthy(v))
        } else if op == OP_JNULL {
          v.is_nullish()
        } else if op == OP_JEMPTY {
          v.is_empty()
        } else {
          !v.is_undefined()
        }
        if take {
          debt_ops = debt_ops + (pc - block_pc)
          if b < pc {
            self.fuel = self.fuel - debt_ops.reinterpret_as_int()
            debt_ops = 0U
            pc = b
            block_pc = b
            if self.fuel <= 0 {
              self.frames[fi].pc = pc
              self.safepoint()
              self.poll()
              self.refuel()
            }
          } else {
            pc = b
            block_pc = b
          }
        }
      }
      OP_SCOPED => {
        let slot_addr = self.env_slot_checked(
          self.scope_out(self.stack[u32i(base + 1U)], b),
          c,
        )
        if slot_addr == 0U {
          self.frames[fi].pc = pc
          raise self.type_error("Invalid lexical environment")
        }
        let v : Value = { bits: self.heap[u32i(slot_addr)] }
        if v.is_empty() {
          self.frames[fi].pc = pc
          raise self.reference_error("Cannot access before initialization")
        }
        self.stack[u32i(dst)] = v
      }
      OP_SET_SCOPED => {
        let at = self.env_slot_checked(
          self.scope_out(self.stack[u32i(base + 1U)], b >> 1),
          c,
        )
        if at == 0U {
          self.frames[fi].pc = pc
          raise self.type_error("Invalid lexical environment")
        }
        if (b & 1U) == 0U && ({ bits: self.heap[u32i(at)] } : Value).is_empty() {
          self.frames[fi].pc = pc
          raise self.reference_error("Cannot access before initialization")
        }
        self.heap[u32i(at)] = self.stack[u32i(dst)].bits
      }
      OP_TOP | OP_SET_TOP => {
        let unit = self.funcs[u32i(frame.func)].unit
        let at = self.top_slot(unit, self.stack[u32i(base + 1U)], b, c)
        let ic = self.units[u32i(unit)].bindings[u32i(b)]
        if at != 0U &&
          (if op == OP_TOP { !ic.accessor } else { ic.writable }) {
          let v : Value = { bits: self.heap[u32i(at)] }
          if !v.is_empty() {
            if op == OP_TOP {
              self.stack[u32i(dst)] = v
            } else {
              self.heap[u32i(at)] = self.stack[u32i(dst)].bits
            }
            continue
          }
        }
        self.frames[fi].pc = pc
        self.top_slow(frame, op, dst, b, c)
      }
      OP_ENV => {
        let parent = self.stack[u32i(dst)]
        if !parent.is_nullish() && self.class_of(parent) != CLASS_ENV {
          self.frames[fi].pc = pc
          raise self.type_error("Invalid lexical environment")
        }
        self.stack[u32i(dst)] = self.new_env_scope(parent, b, c)
        if self.fuel <= 0 {
          let steps = debt_ops + (pc - block_pc)
          debt_ops = 0U
          block_pc = pc
          self.fuel = self.fuel - steps.reinterpret_as_int()
          self.frames[fi].pc = pc
          self.safepoint()
          self.poll()
          self.refuel()
        }
      }
      OP_LEAVE => {
        let cur = self.stack[u32i(dst)]
        if self.class_of(cur) != CLASS_ENV {
          self.frames[fi].pc = pc
          raise self.type_error("Invalid lexical environment")
        }
        self.stack[u32i(dst)] = { bits: self.heap[u32i(cur.ix() + 2U)] }
      }
      OP_CLEAR => {
        let fill = if c == 0U { val_undefined } else { val_empty }
        for i = 0U; i < b; i = i + 1U {
          self.stack[u32i(dst + i)] = fill
        }
      }
      OP_COERCIBLE =>
        if self.stack[u32i(dst)].is_nullish() {
          self.frames[fi].pc = pc
          raise self.type_error("Cannot destructure null or undefined")
        }
      OP_RARE => {
        self.frames[fi].pc = pc
        self.slow_op(frame, (ins >> 8) & 255U, dst, b, c)
        if self.fuel <= 0 {
          let steps = debt_ops + (pc - block_pc)
          debt_ops = 0U
          block_pc = pc
          self.fuel = self.fuel - steps.reinterpret_as_int()
          self.frames[fi].pc = pc
          self.safepoint()
          self.poll()
          self.refuel()
        }
      }
      OP_UN => {
        let x = self.stack[u32i(base + b)]
        let v = if c == 2U && x.is_bool() {
          Value::bool(x == val_false)
        } else {
          self.quick_unary(c, x)
        }
        if !v.is_empty() {
          self.stack[u32i(dst)] = v
          continue
        }
        self.frames[fi].pc = pc
        self.slow_op(frame, op, dst, b, c)
      }
      OP_AS_NUM | OP_TO_KEY => {
        let v = self.stack[u32i(base + b)]
        let ok = if op == OP_AS_NUM {
          v.is_number()
        } else {
          v.is_string() && (self.heap[u32i(v.ix())] & HF_ATOM) != 0UL
        }
        if ok {
          self.stack[u32i(dst)] = v
          continue
        }
        self.frames[fi].pc = pc
        self.slow_op(frame, op, dst, b, c)
      }
      OP_UPDATE => {
        let v = self.stack[u32i(base + b)]
        if v.is_int() {
          let n = v.as_int().to_int64() + (if c == 0U { 1L } else { -1L })
          if n.to_int().to_int64() == n {
            self.stack[u32i(dst)] = Value::int(n.to_int())
            continue
          }
        }
        self.frames[fi].pc = pc
        self.slow_op(frame, op, dst, b, c)
      }
      OP_APPEND => {
        let arr = self.stack[u32i(dst)]
        if self.class_of(arr) != CLASS_ARRAY {
          self.frames[fi].pc = pc
          raise self.type_error("Invalid array literal target")
        }
        let v = self.stack[u32i(base + b)]
        self.frames[fi].pc = pc
        self.array_push_checked(arr, v)
        if self.fuel <= 0 {
          let steps = debt_ops + (pc - block_pc)
          debt_ops = 0U
          block_pc = pc
          self.fuel = self.fuel - steps.reinterpret_as_int()
          self.frames[fi].pc = pc
          self.safepoint()
          self.poll()
          self.refuel()
        }
      }
      OP_ARRAY => {
        self.frames[fi].pc = pc
        let v = self.new_array_sized(b)
        let list = self.elems(v.ix())
        for i = 0U; i < b; i = i + 1U {
          self.heap[u32i(list + 1U + i)] = self.stack[u32i(base + c + i)].bits
        }
        self.stack[u32i(dst)] = v
        if self.fuel <= 0 {
          let steps = debt_ops + (pc - block_pc)
          debt_ops = 0U
          block_pc = pc
          self.fuel = self.fuel - steps.reinterpret_as_int()
          self.frames[fi].pc = pc
          self.safepoint()
          self.poll()
          self.refuel()
        }
      }
      OP_CLOSURE => {
        let env = self.stack[u32i(base + 1U)]
        if !env.is_nullish() && self.class_of(env) != CLASS_ENV {
          self.frames[fi].pc = pc
          raise self.type_error("Invalid lexical environment")
        }
        self.stack[u32i(dst)] = self.closure(b, env)
        if self.fuel <= 0 {
          let steps = debt_ops + (pc - block_pc)
          debt_ops = 0U
          block_pc = pc
          self.fuel = self.fuel - steps.reinterpret_as_int()
          self.frames[fi].pc = pc
          self.safepoint()
          self.poll()
          self.refuel()
        }
      }
      OP_RECORD => {
        let o = self.new_cell(b)
        let cnt = self.shapes[u32i(b)].count
        for i = 0U; i < cnt; i = i + 1U {
          self.heap[u32i(o + 2U + i)] = self.stack[u32i(base + c + i)].bits
        }
        self.stack[u32i(dst)] = Value::object(o)
        if self.fuel <= 0 {
          let steps = debt_ops + (pc - block_pc)
          debt_ops = 0U
          block_pc = pc
          self.fuel = self.fuel - steps.reinterpret_as_int()
          self.frames[fi].pc = pc
          self.safepoint()
          self.poll()
          self.refuel()
        }
      }
      OP_ENUM_NEXT => {
        let cursor = base + c
        let state = self.stack[u32i(cursor)]
        if state.is_object() {
          self.frames[fi].pc = pc
          self.slow_op(frame, op, cursor - 1U, c, 0U)
          let v = self.stack[u32i(cursor - 1U)]
          if v.is_empty() {
            debt_ops = debt_ops + (pc - block_pc)
            let back = b < pc
            pc = b
            block_pc = b
            if back || self.fuel <= 0 {
              self.fuel = self.fuel - debt_ops.reinterpret_as_int()
              debt_ops = 0U
              if self.fuel <= 0 {
                self.frames[fi].pc = pc
                self.safepoint()
                self.poll()
                self.refuel()
              }
            }
          } else {
            self.stack[u32i(dst)] = v
          }
          continue
        }
        let src = self.stack[u32i(cursor + 1U)]
        if !src.is_object() ||
          state.bits > 0xFFFF_FFFF_FFFFUL ||
          state.ix() >= i2u32(self.shapes.length()) {
          self.frames[fi].pc = pc
          raise self.type_error("Invalid enumeration state")
        }
        let s = self.shapes[u32i(state.ix())]
        if s.count > i2u32(self.tables[u32i(s.table)].props.length()) {
          self.frames[fi].pc = pc
          raise self.type_error("Invalid enumeration shape")
        }
        let mut i = (state.bits >> 32).to_uint()
        if i < s.count && self.heap[u32i(src.ix())].to_uint() == state.ix() {
          let p = self.tables[u32i(s.table)].props[u32i(i)]
          self.stack[u32i(dst)] = { bits: p.key }
          self.stack[u32i(cursor)] = Value::raw(state.bits + (1UL << 32))
          continue
        }
        let mut done = true
        let mut skips = 0U
        while i < s.count {
          let key : Key = { bits: self.tables[u32i(s.table)].props[u32i(i)].key }
          i = i + 1U
          skips = skips + 1U
          if (skips & 63U) == 0U {
            self.frames[fi].pc = pc
            self.poll_work(64UL)
          }
          self.frames[fi].pc = pc
          if !self.has(src, key) {
            continue
          }
          self.stack[u32i(dst)] = { bits: key.bits }
          self.stack[u32i(cursor)] = Value::raw(
            (i.to_uint64() << 32) | state.ix().to_uint64(),
          )
          done = false
          break
        }
        if done {
          debt_ops = debt_ops + (pc - block_pc)
          let back = b < pc
          pc = b
          block_pc = b
          if back || self.fuel <= 0 {
            self.fuel = self.fuel - debt_ops.reinterpret_as_int()
            debt_ops = 0U
            if self.fuel <= 0 {
              self.frames[fi].pc = pc
              self.safepoint()
              self.poll()
              self.refuel()
            }
          }
        }
      }
      OP_NEXT => {
        let state = self.stack[u32i(base + b)]
        if self.is_state_slots(state, 4U) &&
          (c == 0U || (c == 1U && self.heap[u32i(state.ix() + 5U)] != val_true.bits)) &&
          self.heap[u32i(state.ix() + 4U)] ==
          self.intrinsics[u32i(self.realm * INTRINSICS + F_ARRAY_ITERATOR_NEXT)].bits {
          let it : Value = { bits: self.heap[u32i(state.ix() + 3U)] }
          if self.is_state(it, STATE_ARRAY_ITERATOR) &&
            self.heap[u32i(it.ix() + 5U)] == 3UL {
            let obj : Value = { bits: self.heap[u32i(it.ix() + 3U)] }
            if obj.is_object() &&
              (self.heap[u32i(obj.ix())] >> 32).to_byte() == CLASS_ARRAY {
              let index : Value = { bits: self.heap[u32i(it.ix() + 4U)] }
              let i = index.ix()
              let list = self.heap[u32i(obj.ix() + 1U)].to_uint()
              if index.is_int() && i < self.heap[u32i(list)].to_uint() {
                let v : Value = { bits: self.heap[u32i(list + 1U + i)] }
                if !v.is_empty() {
                  self.heap[u32i(it.ix() + 4U)] = Value::uint(
                    i.to_uint64() + 1UL,
                  ).bits
                  self.stack[u32i(dst)] = v
                  continue
                }
              }
            }
          }
        }
        self.frames[fi].pc = pc
        self.slow_op(frame, op, dst, b, c)
      }
      OP_INDEX | OP_SETINDEX => {
        let key = self.stack[u32i(base + c)]
        let obj = self.stack[u32i(base + b)]
        if key.is_int() &&
          obj.is_object() &&
          (self.heap[u32i(obj.ix())] >> 32).to_byte() == CLASS_ARRAY {
          let o = obj.ix()
          let list = self.heap[u32i(o + 1U)].to_uint()
          let i = key.ix()
          if i < self.heap[u32i(list)].to_uint() {
            let at = list + 1U + i
            let v : Value = { bits: self.heap[u32i(at)] }
            if !v.is_empty() {
              if op == OP_INDEX {
                self.stack[u32i(dst)] = v
                continue
              }
              if (self.heap[u32i(o)] & HF_FROZEN_ELEMS) == 0UL {
                self.heap[u32i(at)] = self.stack[u32i(dst)].bits
                continue
              }
            }
          }
        }
        if op == OP_INDEX {
          let v = self.index_fast(obj, key)
          if !v.is_empty() {
            self.stack[u32i(dst)] = v
            continue
          }
        } else if self.set_index_fast(obj, key, self.stack[u32i(dst)]) {
          continue
        }
        self.frames[fi].pc = pc
        self.slow_op(frame, op, dst, b, c)
      }
      OP_GET | OP_PUT => {
        c = c + frame.first_site
        let o = self.stack[u32i(base + b)]
        let st = self.sites[u32i(c)]
        if o.is_object() &&
          st.inline_offset != 0U &&
          st.shapes[0] == self.heap[u32i(o.ix())].to_uint() {
          let at = o.ix() + st.inline_offset
          if op == OP_GET {
            self.stack[u32i(dst)] = { bits: self.heap[u32i(at)] }
          } else {
            self.heap[u32i(at)] = self.stack[u32i(dst)].bits
          }
          continue
        }
        let slot = if o.is_object() &&
          st.holder != 0U &&
          st.inherited == self.heap[u32i(o.ix())].to_uint() &&
          st.epoch == self.epoch {
          if st.slot >= ACCESS_SLOT {
            NIL
          } else if op == OP_GET {
            st.holder
          } else {
            0U
          }
        } else {
          self.cached_slot(c, o, op == OP_GET)
        }
        if slot == NIL {
          self.frames[fi].pc = pc
          let v = self.accessor_hit(
            c,
            o,
            self.stack[u32i(dst)],
            op == OP_GET,
            self.funcs[u32i(frame.func)].strict,
          )
          if op == OP_GET {
            self.stack[u32i(dst)] = v
          }
        } else if slot != 0U {
          if op == OP_GET {
            self.stack[u32i(dst)] = { bits: self.heap[u32i(slot)] }
          } else {
            self.heap[u32i(slot)] = self.stack[u32i(dst)].bits
          }
        } else if o.is_string() && op == OP_GET && st.key == sym_length {
          self.stack[u32i(dst)] = Value::uint(self.str_len(o).to_uint64())
        } else {
          self.frames[fi].pc = pc
          let k = st.key
          if op == OP_GET {
            let v = self.get(o, k)
            self.stack[u32i(dst)] = v
          } else {
            let v = self.stack[u32i(dst)]
            let before = if self.class_of(o) == CLASS_OBJECT {
              self.shape_of(o.ix())
            } else {
              0U
            }
            self.assign_property(o, k, v, self.funcs[u32i(frame.func)].strict)
            if before != 0U && before != self.shape_of(o.ix()) {
              self.cache_transition(c, before, self.shape_of(o.ix()), k)
            }
          }
          self.fill_site(c, o)
        }
      }
      OP_CALL | OP_NEW | OP_DIRECT | OP_BARE_CALL | OP_INVOKE => {
        self.frames[fi].pc = pc
        if op == OP_INVOKE {
          c = c + frame.first_site
          let o = self.stack[u32i(base + b)]
          let st = self.sites[u32i(c)]
          let param = st.parameter.to_uint()
          b = st.scratch.to_uint()
          let function = if o.is_object() &&
            st.slot == DATA_SLOT &&
            st.holder != 0U &&
            st.inherited == self.heap[u32i(o.ix())].to_uint() &&
            st.epoch == self.epoch {
            Value::{ bits: self.heap[u32i(st.holder)] }
          } else {
            self.method_lookup(c, o)
          }
          self.stack[u32i(base + b)] = function
          self.stack[u32i(base + b + 1U)] = o
          c = if param == 0U { 0U } else { 1U }
          if param != 0U {
            self.stack[u32i(base + b + 2U)] = self.stack[u32i(
              base + param - 1U,
            )]
          }
        } else if op == OP_BARE_CALL {
          self.stack[u32i(base + b + 1U)] = val_undefined
        }
        let call_steps = debt_ops + (pc - block_pc)
        debt_ops = 0U
        block_pc = pc
        self.fuel = self.fuel -
          (if call_steps > 0U { call_steps.reinterpret_as_int() } else { 1 })
        if self.fuel <= 0 {
          self.safepoint()
          self.poll()
          self.refuel()
        }
        let f = self.stack[u32i(base + b)]
        if op == OP_DIRECT && f == self.proto(F_EVAL) {
          let arg = if c > 0U {
            self.stack[u32i(base + b + 2U)]
          } else {
            val_undefined
          }
          let result = self.direct_eval(arg, frame)
          self.stack[u32i(dst)] = result
          continue
        }
        let target = if op == OP_NEW { f } else { val_undefined }
        let kind = if f.is_object() {
          (self.heap[u32i(f.ix())] >> 32).to_byte()
        } else {
          b'\x00'
        }
        if kind == CLASS_FUNCTION {
          let n = self.heap[u32i(f.ix() + 2U)].to_uint()
          let fn_info = self.funcs[u32i(n)]
          if op != OP_NEW &&
            self.units[u32i(fn_info.unit)].realm == self.realm &&
            fn_info.leaf != 0U &&
            fi < 16383 &&
            self.top.to_uint64() + fn_info.regs.to_uint64() <=
            self.max_stack.to_uint64() {
            let from = u32i(base + b + 2U)
            let v = leaf_value(fn_info.leaf, self.stack[from:from + u32i(c)])
            if !v.is_empty() {
              self.stack[u32i(dst)] = v
              continue
            }
          }
          if op != OP_NEW &&
            frame.flags == 0U &&
            self.handlers.length() == u32i(frame.handler) &&
            self.funcs[u32i(frame.func)].strict &&
            tail_return(self.code, pc, a) {
            let start = if frame.window == NIL { base } else { frame.window }
            for i = 0U; i < c + 2U; i = i + 1U {
              self.stack[u32i(start + i)] = self.stack[u32i(base + b + i)]
            }
            self.frames.truncate(fi)
            self.top = start + c + 2U
            self.push_frame(start, c, val_undefined, frame.dst)
            self.frames[fi].window = start
          } else {
            self.push_frame(base + b, c, target, dst)
            fi = fi + 1
          }
          frame = self.frames[fi]
          base = frame.base
          pc = frame.pc
          block_pc = pc
        } else if kind == CLASS_NATIVE {
          if op != OP_NEW {
            let q = self.quick_number(f)
            if q != b'\x00' {
              let v = self.quick_native(q, base + b, c)
              if !v.is_empty() {
                self.stack[u32i(dst)] = v
                continue
              }
            }
          }
          let result = self.native_window(f, base + b + 2U, c, target, true)
          self.stack[u32i(dst)] = result
        } else {
          let this = self.stack[u32i(base + b + 1U)]
          let from = u32i(base + b + 2U)
          let args : Array[Value] = Array(capacity=u32i(c))
          for i = 0; i < u32i(c); i = i + 1 {
            args.push(self.stack[from + i])
          }
          if op == OP_NEW && !self.is_constructor(f) {
            raise self.type_error("\{self.callee_text(true)} is not a constructor")
          }
          if op != OP_NEW && kind != CLASS_HOST_ALL && !self.is_callable(f) {
            raise self.type_error("\{self.callee_text(false)} is not a function")
          }
          let result = if op == OP_NEW {
            self.construct(f, args)
          } else {
            self.call_open(f, this, args)
          }
          self.stack[u32i(dst)] = result
        }
      }
      OP_RET | OP_EXIT | OP_RESUME => {
        let mut v = self.stack[u32i(dst)]
        if op == OP_RET &&
          frame.flags == 0U &&
          frame.window == NIL &&
          fi > entry &&
          self.handlers.length() == u32i(frame.handler) {
          debt_ops = debt_ops + (pc - block_pc)
          self.top = base
          self.frames.truncate(fi)
          self.stack[u32i(frame.dst)] = v
          fi = fi - 1
          frame = self.frames[fi]
          self.realm = frame.realm
          base = frame.base
          pc = frame.pc
          block_pc = pc
          continue
        }
        let mode = if op == OP_RESUME {
          self.stack[u32i(dst + 1U)]
        } else if op == OP_EXIT {
          val_null
        } else {
          val_true
        }
        if mode == val_false {
          raise Throw(v)
        }
        if mode.is_undefined() {
          self.stack[u32i(base)] = v
          continue
        }
        if op == OP_RESUME && mode.is_null() {
          let pc_raw = self.stack[u32i(dst + 2U)].bits
          if (pc_raw >> 47) != 1UL {
            self.frames[fi].pc = pc
            raise self.type_error("Invalid resume target")
          }
          b = pc_raw.to_uint()
          let fn_start = self.funcs[u32i(frame.func)].start
          if b < fn_start || b >= i2u32(self.code.length()) {
            self.frames[fi].pc = pc
            raise self.type_error("Invalid resume target")
          }
          c = self.stack[u32i(dst + 3U)].ix()
          if c > 65535U {
            self.frames[fi].pc = pc
            raise self.type_error("Invalid resume handler depth")
          }
        }
        let to = u32i(frame.handler + (if mode.is_null() { c } else { 0U }))
        let mut diverted = false
        while self.handlers.length() > to {
          let last = self.handlers.length() - 1
          let h = self.handlers[last]
          self.handlers.truncate(last)
          if !h.cleanup {
            continue
          }
          self.stack[u32i(h.dst)] = v
          self.stack[u32i(h.dst + 1U)] = mode
          // Tag saved code target PCs with bit 47 so MJSN snapshots can
          // relocate `break`/`continue` targets across `finally { await ... }`.
          let pc_raw = if mode.is_null() {
            b.to_uint64() | 0x8000_0000_0000UL
          } else {
            b.to_uint64()
          }
          self.stack[u32i(h.dst + 2U)] = Value::raw(pc_raw)
          self.stack[u32i(h.dst + 3U)] = Value::raw(c.to_uint64())
          self.stack[u32i(h.dst + 4U)] = self.stack[u32i(base)]
          self.stack[u32i(base + 1U)] = h.env
          debt_ops = debt_ops + (pc - block_pc)
          pc = h.pc
          block_pc = pc
          diverted = true
          break
        }
        if diverted {
          continue
        }
        if mode.is_null() {
          if !v.is_nullish() && self.class_of(v) != CLASS_ENV {
            self.frames[fi].pc = pc
            raise self.type_error("Invalid lexical environment")
          }
          if op == OP_RESUME {
            self.stack[u32i(base)] = self.stack[u32i(dst + 4U)]
          }
          self.stack[u32i(base + 1U)] = v
          debt_ops = debt_ops + (pc - block_pc)
          let back = b < pc
          pc = b
          block_pc = pc
          if back {
            self.fuel = self.fuel - debt_ops.reinterpret_as_int()
            debt_ops = 0U
            if self.fuel <= 0 {
              self.frames[fi].pc = pc
              self.safepoint()
              self.poll()
              self.refuel()
            }
          }
          continue
        }
        if (frame.flags & FRAME_CONSTRUCT) != 0U && !v.is_object() {
          let saved = self.realm
          self.realm = frame.caller_realm
          let info = self.funcs[u32i(frame.func)]
          let derived = self.units[u32i(info.unit)].tree.funcs[u32i(info.index)].kind ==
            @parse.FuncKind::DerivedConstructor
          if !v.is_undefined() && derived {
            let err = self.type_error("Derived constructor returned a primitive")
            self.realm = saved
            raise err
          }
          v = self.stack[u32i(base + 2U)]
          if v.is_empty() {
            let slot = self.shared_this_slot(frame)
            if slot != 0U {
              v = self.val(slot)
            }
          }
          if v.is_empty() {
            let err = self.reference_error("super() has not been called")
            self.realm = saved
            raise err
          }
          self.realm = saved
        }
        if (frame.flags & FRAME_RESUMED) != 0U &&
          self.hidden(frame.new_target, G_ASYNC).is_undefined() {
          let g = frame.new_target
          let p = self.hidden(g, G_PROMISE)
          if self.hidden(g, G_STATE).ix() == G_RUNNING {
            self.finish_generator(g)
            self.resolve(p, v)
          }
          v = p
        }
        self.handlers.truncate(u32i(frame.handler))
        self.top = if frame.window == NIL { base } else { frame.window }
        self.frames.truncate(fi)
        if fi == entry {
          let steps = debt_ops + (pc - block_pc)
          debt_ops = 0U
          block_pc = pc
          self.fuel = self.fuel - steps.reinterpret_as_int()
          if self.fuel <= 0 {
            self.poll()
            self.refuel()
          }
          return v
        }
        debt_ops = debt_ops + (pc - block_pc)
        self.stack[u32i(frame.dst)] = v
        fi = fi - 1
        frame = self.frames[fi]
        self.realm = frame.realm
        base = frame.base
        pc = frame.pc
        block_pc = pc
      }
      OP_RAISE => {
        if b == 1U {
          raise self.reference_error("Invalid left-hand side in assignment")
        }
        let v = self.stack[u32i(dst)]
        raise Throw(v)
      }
      OP_TRY | OP_FINALLY => {
        if self.handlers.length() >= 65536 {
          self.frames[fi].pc = pc
          raise self.range_error("Maximum exception handler depth exceeded")
        }
        let env = self.stack[u32i(base + 1U)]
        self.handlers.push({
          frame: i2u32(fi),
          pc: b,
          env,
          dst,
          cleanup: op == OP_FINALLY,
        })
      }
      OP_END_TRY =>
        if self.handlers.length() > u32i(frame.handler) {
          self.handlers.truncate(self.handlers.length() - 1)
        }
      _ => {
        self.frames[fi].pc = pc
        self.slow_op(frame, op, dst, b, c)
        if self.fuel <= 0 {
          let steps = debt_ops + (pc - block_pc)
          debt_ops = 0U
          block_pc = pc
          self.fuel = self.fuel - steps.reinterpret_as_int()
          self.frames[fi].pc = pc
          self.safepoint()
          self.poll()
          self.refuel()
        }
      }
    }
  }
  val_undefined
}

///|
fn Runtime::assign_property(
  self : Runtime,
  o : Value,
  k : Key,
  x : Value,
  strict : Bool,
) -> Unit raise Throw {
  if strict {
    self.set(o, k, x)
  } else {
    let _ = self.try_set(o, k, x)
  }
}

///|
fn Runtime::slow_op(
  self : Runtime,
  frame : Frame,
  op : UInt32,
  dst : UInt32,
  b : UInt32,
  c : UInt32,
) -> Unit raise Throw {
  let base = frame.base
  let env = self.stack[u32i(base + 1U)]
  let info = self.funcs[u32i(frame.func)]
  let unit = info.unit
  let x = self.stack[u32i(dst)]
  let mut out = val_undefined
  match op {
    OP_CLASS_NEW => {
      if !env.is_nullish() && self.class_of(env) != CLASS_ENV {
        raise self.type_error("Invalid lexical environment")
      }
      let parent = self.stack[u32i(base + b)]
      out = self.make_class(unit, c, parent, env)
    }
    OP_CLASS_MEMBER => {
      let name = self.stack[u32i(base + b)]
      self.add_member(unit, c, x, name, env)
      return
    }
    OP_CLASS_INIT => {
      let list = self.static_list(x)
      self.init_fields(x, list)
      return
    }
    OP_NAME_VALUE => {
      let v = if c == 0U {
        self.unit_name(unit, b)
      } else {
        self.stack[u32i(base + b)]
      }
      let key = self.to_key(v)
      self.name_value(x, key)
      return
    }
    OP_HOME => {
      let v = self.stack[u32i(base + c)]
      let k = self.to_key(v)
      let home = self.stack[u32i(base + b)]
      self.set_home(x, home, k)
      return
    }
    OP_PRIVATE_KEY => {
      let name = self.unit_name(unit, b)
      out = { bits: self.new_private_name(name).bits }
    }
    OP_BRAND => {
      let key : Key = { bits: self.stack[u32i(base + b)].bits }
      if !x.is_object() {
        raise self.type_error("Invalid private field receiver")
      }
      let has = match self.private_slots.get(x.ix()) {
        Some(record) => self.find_prop(self.shape_of(record.ix()), key) != NIL
        None => false
      }
      if c == 0U {
        if !has {
          raise self.type_error("Private member not present")
        }
        return
      }
      out = Value::bool(has)
    }
    OP_SUPER_CALL => {
      let f = self.stack[u32i(base + b)]
      let target = self.stack[u32i(base + b + 1U)]
      let list = self.stack[u32i(base + c)]
      let args = self.elements(list)
      if !f.is_object() {
        raise self.type_error("Invalid super")
      }
      let parent = self.proto_of(f.ix())
      if !self.is_constructor(parent) {
        raise self.type_error("Invalid superclass")
      }
      out = self.apply(parent, val_undefined, args, target)
      self.bind_super_this(frame, out)
    }
    OP_INIT_INSTANCE => {
      let f = self.stack[u32i(base + b)]
      if self.class_of(f) != CLASS_FUNCTION {
        raise self.type_error("Invalid super")
      }
      let fields = self.hidden(f, 3U)
      self.init_fields(x, fields)
      return
    }
    OP_SUPER_BASE => {
      if b != 0U {
        raise self.reference_error("Cannot delete super property")
      }
      if self.class_of(x) != CLASS_FUNCTION {
        raise self.type_error("Invalid super")
      }
      let home = self.hidden(x, 2U)
      if !home.is_object() {
        raise self.type_error("Missing home object")
      }
      out = self.proto_of(home.ix())
    }
    OP_SUPER_GET | OP_SUPER_SET => {
      let receiver = self.stack[u32i(base + b)]
      let parent = self.stack[u32i(base + b + 1U)]
      if !parent.is_object() {
        raise self.type_error("No superclass")
      }
      let name = self.stack[u32i(base + c)]
      let key = self.to_key(name)
      if op == OP_SUPER_GET {
        out = self.get_prop(parent.ix(), key, receiver)
      } else {
        if !self.set_prop(parent.ix(), key, x, receiver) && info.strict {
          raise self.type_error("Cannot set property")
        }
        return
      }
    }
    OP_REGEXP_LITERAL => {
      let source = self.unit_name(unit, b)
      let flags = self.unit_name(unit, c)
      out = self.regexp_literal(source, flags)
    }
    OP_BIG => {
      let lit = self.units[u32i(unit)].tree.str(b)
      match self.parse_big_literal(lit) {
        Some(n) => out = self.store_big(n)
        None => raise self.range_error("BigInt too large")
      }
    }
    OP_OBJECT => out = self.new_object()
    OP_SPREAD => {
      if self.class_of(x) != CLASS_ARRAY {
        raise self.type_error("Invalid spread target")
      }
      let v = self.stack[u32i(base + b)]
      let it = self.iterate(v)
      while true {
        self.poll()
        match self.step(it) {
          None => break
          Some(item) => self.array_push_checked(x, item)
        }
      }
      return
    }
    OP_COPY | OP_UNPACK => {
      if op == OP_COPY && !x.is_object() {
        raise self.type_error("Invalid copy target")
      }
      let src = self.stack[u32i(base + b)]
      out = if op == OP_COPY { x } else { self.new_object() }
      let omit = if op == OP_COPY {
        val_undefined
      } else {
        self.stack[u32i(base + c)]
      }
      self.copy_properties(out, src, omit)
    }
    OP_DEFINE | OP_PROTO | OP_ACCESS | OP_METHOD => {
      if !x.is_object() {
        raise self.type_error("Invalid object literal target")
      }
      let value = self.stack[u32i(base + c)]
      if op == OP_PROTO {
        if value.is_object() || value.is_null() {
          let _ = self.set_proto_of(x.ix(), value)
        }
      } else {
        let key = self.stack[u32i(base + b)]
        let k = self.to_key(key)
        if op == OP_DEFINE {
          self.define_prop(x, k, value)
        } else {
          let d : Desc = {
            get: if op == OP_ACCESS { value } else { val_undefined },
            set: if op == OP_METHOD { value } else { val_undefined },
            value: val_undefined,
            flags: ENUMERABLE |
            CONFIGURABLE |
            HAS_ENUMERABLE |
            HAS_CONFIGURABLE |
            (if op == OP_ACCESS { HAS_GET } else { HAS_SET }),
          }
          let _ = self.define_own(x.ix(), k, d)
        }
      }
      return
    }
    OP_UN | OP_AS_NUM | OP_UPDATE | OP_TO_TEXT | OP_TO_KEY => {
      let v = self.stack[u32i(base + b)]
      out = if op == OP_UN {
        self.unary(c, v)
      } else if op == OP_AS_NUM {
        self.to_numeric(v)
      } else if op == OP_UPDATE {
        let one = if v.is_bigint() {
          self.new_bigint(false, [1UL])
        } else {
          Value::int(1)
        }
        self.binary(c, v, one)
      } else if op == OP_TO_TEXT {
        self.to_string(v)
      } else {
        let k = self.to_key(v)
        self.key_value(k)
      }
    }
    OP_INDEX | OP_SETINDEX | OP_DEL => {
      let obj = self.stack[u32i(base + b)]
      let key = self.stack[u32i(base + c)]
      if obj.is_nullish() {
        let what = if obj.is_null() { "null" } else { "undefined" }
        if op == OP_DEL {
          raise self.type_error("Cannot convert undefined or null to object")
        }
        let name = self.value_text(key)
        if op == OP_INDEX {
          raise self.type_error(
            "Cannot read properties of \{what} (reading '\{name}')",
          )
        } else {
          raise self.type_error(
            "Cannot set properties of \{what} (setting '\{name}')",
          )
        }
      }
      let k = self.to_key(key)
      if self.is_private(k) {
        let result = self.private_access(obj, k, op == OP_SETINDEX, x)
        if op == OP_INDEX {
          self.stack[u32i(dst)] = result
        }
        return
      }
      if op == OP_INDEX {
        out = self.get(obj, k)
      } else if op == OP_SETINDEX {
        self.assign_property(obj, k, x, info.strict)
        return
      } else {
        let o = self.to_object(obj)
        let ok = self.delete(o, k)
        if !ok && info.strict {
          raise self.type_error("Cannot delete property")
        }
        out = Value::bool(ok)
      }
    }
    OP_TO_ARGS => out = self.arguments_object(frame, env)
    OP_REST => {
      let count = if frame.argc > b { frame.argc - b } else { 0U }
      self.check_array_len(count.to_uint64())
      out = self.new_array([])
      for i = b; i < frame.argc; i = i + 1U {
        self.array_push(out, self.stack[u32i(frame.args + i)])
      }
    }
    OP_CALL_LIST | OP_NEW_LIST | OP_DIRECT_LIST => {
      let f = self.stack[u32i(base + b)]
      let this = self.stack[u32i(base + b + 1U)]
      let list = self.stack[u32i(base + c)]
      let args = self.elements(list)
      if op == OP_DIRECT_LIST && f == self.proto(F_EVAL) {
        out = self.direct_eval(
          if args.is_empty() { val_undefined } else { args[0] },
          frame,
        )
      } else {
        out = if op == OP_NEW_LIST {
          self.construct(f, args)
        } else {
          self.call_open(f, this, args)
        }
      }
    }
    OP_REENV => out = self.copy_scope(env)
    OP_SCOPE | OP_DYNAMIC => {
      if !env.is_nullish() && self.class_of(env) != CLASS_ENV {
        raise self.type_error("Invalid lexical environment")
      }
      out = self.new_object_with(val_null, CLASS_ENV, 3U)
      self.set_hidden(out, 0U, env)
      if op == OP_SCOPE {
        self.set_hidden(out, 2U, Value::raw(b.to_uint64()))
      }
      if op == OP_DYNAMIC {
        let value = self.stack[u32i(base + b)]
        let o = self.to_object(value)
        self.set_hidden(out, 1U, o)
      }
    }
    OP_PARAMETERS_DONE => {
      if self.class_of(env) == CLASS_ENV {
        self.set_hidden(env, 2U, Value::raw(2UL))
      }
      return
    }
    OP_DECLARE => {
      if self.class_of(env) != CLASS_ENV {
        raise self.type_error("Invalid lexical environment")
      }
      let k = self.unit_key(unit, b)
      if c == 1U {
        let global = self.global()
        if self.get_own(env.ix(), k) is Some(_) {
          raise self.redeclared(k)
        }
        if self.get_own(global.ix(), k) is None {
          self.define_flags(global, k, x, WRITABLE | ENUMERABLE)
        }
      } else {
        if self.get_own(env.ix(), k) is Some(_) {
          raise self.redeclared(k)
        }
        let flags = match c {
          2U => CONFIGURABLE
          3U => WRITABLE | ENUMERABLE
          4U => ENUMERABLE
          _ => HIDDEN
        }
        if env == self.realms[u32i(self.realm)].lexical {
          let global = self.global()
          match self.get_own(global.ix(), k) {
            Some(d) =>
              if (d.flags & CONFIGURABLE) == 0U {
                raise self.redeclared(k)
              }
            None => ()
          }
        }
        self.define_flags(env, k, x, flags)
      }
      return
    }
    OP_CHECK => {
      if x.is_empty() {
        raise self.reference_error("Cannot access before initialization")
      }
      return
    }
    OP_CONST_ERR => {
      if c == 1U && !info.strict {
        return
      }
      raise self.type_error("Assignment to constant variable")
    }
    OP_RESOLVE => {
      let key = self.unit_key(unit, b)
      let (owner, _) = self.resolve_name(env, key)
      out = owner
    }
    OP_WITH_THIS => {
      let receiver = self.stack[u32i(base + b)]
      if receiver != self.global() && self.class_of(receiver) != CLASS_ENV {
        out = receiver
      }
    }
    OP_READ | OP_WRITE | OP_DEL_NAME | OP_READ_AT | OP_WRITE_AT => {
      let bound = op == OP_READ_AT || op == OP_WRITE_AT
      let key = self.unit_key(unit, if bound { c } else { b })
      let start = if op == OP_WRITE && c == 3U {
        if self.class_of(env) != CLASS_ENV {
          raise self.type_error("Invalid lexical environment")
        }
        self.hidden(env, 0U)
      } else {
        env
      }
      let obj = if bound {
        let v = self.stack[u32i(base + b)]
        if !v.is_undefined() && !v.is_object() {
          raise self.type_error("Invalid binding target")
        }
        v
      } else {
        self.resolve_name(start, key).0
      }
      let init = !bound && c != 0U
      let global = self.global()
      let lexical = self.class_of(obj) == CLASS_ENV
      if op == OP_READ || op == OP_READ_AT {
        if obj.is_undefined() {
          if !init {
            let t = self.key_text(key)
            raise self.reference_error("\{t} is not defined")
          }
        } else {
          if !lexical && obj != global && !self.has(obj, key) {
            if info.strict {
              raise self.reference_error("Binding has been deleted")
            }
          } else {
            out = self.get(obj, key)
          }
          if out.is_empty() {
            raise self.reference_error("Cannot access before initialization")
          }
        }
      } else if op == OP_DEL_NAME {
        if lexical {
          let can_delete = match self.get_own(obj.ix(), key) {
            Some(d) => (d.flags & 7U) == PLAIN
            None => false
          }
          out = Value::bool(can_delete && self.delete(obj, key))
        } else {
          out = Value::bool(obj.is_undefined() || self.delete(obj, key))
        }
      } else {
        if lexical {
          match self.get_own(obj.ix(), key) {
            Some(d) => {
              if !init && d.value.is_empty() {
                raise self.reference_error(
                  "Cannot access before initialization",
                )
              }
              if !init && !info.strict && (d.flags & 7U) == ENUMERABLE {
                return
              }
              if !init && (d.flags & WRITABLE) == 0U {
                raise self.type_error("Assignment to constant variable")
              }
              self.define_flags(obj, key, x, d.flags & 7U)
            }
            None => ()
          }
        } else {
          if bound &&
            obj.is_object() &&
            (info.strict || obj != global) &&
            !self.has(obj, key) &&
            info.strict {
            raise self.reference_error("Binding has been deleted")
          }
          if obj.is_undefined() && info.strict {
            raise self.reference_error("\{self.key_text(key)} is not defined")
          }
          self.assign_property(
            if obj.is_undefined() { global } else { obj },
            key,
            x,
            info.strict,
          )
        }
        return
      }
    }
    OP_ACQUIRE =>
      out = self.acquire_resource(x, self.stack[u32i(base + b)], c == 4U)
    OP_DISPOSE_NEXT => out = self.dispose_next(base + b)
    OP_SUPPRESS => {
      let previous = if self.stack[u32i(dst + 1U)] == val_false {
        x
      } else {
        val_empty
      }
      out = self.suppress_disposal(self.stack[u32i(base + b)], previous)
      self.stack[u32i(dst + 1U)] = val_false
    }
    OP_IMPORT_CALL =>
      out = self.dynamic_import(unit, x, self.stack[u32i(base + b)], c)
    OP_IMPORT_META => out = self.module_meta(unit)
    OP_ASYNC_ITER => {
      let it = self.async_iterate(self.stack[u32i(base + b)])
      out = self.new_state_object(val_null, 0U, [it.object, it.next])
    }
    OP_ASYNC_NEXT | OP_ASYNC_CLOSE => {
      let state = self.stack[u32i(base + b)]
      if !self.is_state_slots(state, 3U) {
        raise self.type_error("Invalid async iterator state")
      }
      let obj = self.hidden(state, 1U)
      let f = if op == OP_ASYNC_NEXT {
        self.hidden(state, 2U)
      } else {
        self.get_method(obj, sym_return)
      }
      if op == OP_ASYNC_CLOSE && f.is_undefined() {
        out = val_empty
      } else {
        out = self.call(f, obj, [])
      }
    }
    OP_ASYNC_DELEGATE =>
      out = self.async_delegate(self.stack[u32i(base + b)], x, base + c)
    OP_NO_THROW => raise self.type_error("Missing throw method")
    OP_CHECK_RESULT => {
      if !x.is_object() {
        raise self.type_error("Iterator result is not an object")
      }
      return
    }
    OP_START_GEN => out = self.start_generator(frame, b, c)
    OP_DELEGATE => {
      let state = self.stack[u32i(base + b)]
      let mode = self.stack[u32i(base + c)]
      out = self.delegate_step(state, x, mode)
    }
    OP_UNWRAP_ITER => {
      if !x.is_object() {
        raise self.type_error("Iterator result is not an object")
      }
      let done = self.get(x, sym_done)
      let finished = self.truthy(done)
      self.stack[u32i(base + b)] = Value::bool(finished)
      if !finished && c == 0U {
        return
      }
      if finished && c == 2U {
        return
      }
      out = self.get(x, sym_value)
    }
    OP_FOR_KEYS => {
      let src = self.stack[u32i(base + b)]
      let shape = self.enumeration_shape(src)
      if shape != 0U {
        self.stack[u32i(dst)] = Value::raw(shape.to_uint64())
        return
      }
      let keys = self.enumerate(src)
      out = self.new_state_object(val_null, 0U, [keys, src, Value::raw(0UL)])
    }
    OP_ENUM_NEXT => {
      let state = self.stack[u32i(base + b)]
      if !self.is_state_slots(state, 4U) {
        raise self.type_error("Invalid enumeration state")
      }
      let keys = self.hidden(state, 1U)
      if self.class_of(keys) != CLASS_ARRAY {
        raise self.type_error("Invalid enumeration keys")
      }
      let src = self.hidden(state, 2U)
      let mut i = self.hidden(state, 3U).ix()
      out = val_empty
      let klen = self.array_len(keys.ix())
      let klist = self.elems(keys.ix())
      if klen > 0U && (klist == 0U || klen > self.list_cap(klist)) {
        raise self.type_error("Invalid enumeration keys")
      }
      while i < klen {
        let key = self.list_get(klist, i)
        i = i + 1U
        let k = self.to_key(key)
        if !src.is_object() || self.has(src, k) {
          out = key
          break
        }
      }
      self.set_hidden(state, 3U, Value::raw(i.to_uint64()))
    }
    OP_ITER => {
      let src = self.stack[u32i(base + b)]
      let it = self.iterate(src)
      out = self.new_state_object(val_null, 0U, [it.object, it.next, val_false])
    }
    OP_NEXT | OP_CLOSE_ITER => {
      let state = if op == OP_NEXT { self.stack[u32i(base + b)] } else { x }
      if !self.is_state_slots(state, 4U) {
        if op == OP_CLOSE_ITER && !state.is_object() {
          return
        }
        raise self.type_error("Invalid iterator state")
      }
      let it : Iter = {
        object: self.hidden(state, 1U),
        next: self.hidden(state, 2U),
      }
      if op == OP_CLOSE_ITER {
        if self.hidden(state, 3U) != val_true {
          if c != 0U && self.stack[u32i(base + b)] == val_false {
            let _ = try {
              self.close_iter(it)
            } catch {
              _ => ()
            }
          } else {
            self.close_iter(it)
          }
        }
        return
      }
      if c == 2U {
        out = self.new_array([])
      }
      if self.hidden(state, 3U) != val_true {
        self.set_hidden(state, 3U, val_true)
        if c == 2U {
          let root = self.push(out)
          {
            errdefer {
              self.top = root
            }
            while true {
              match self.step(it) {
                None => break
                Some(v) => self.array_push_checked(out, v)
              }
            }
          }
          self.top = root
        } else if c == 3U {
          let result = self.call(it.next, it.object, [])
          if !result.is_object() {
            raise self.type_error("Iterator result must be an object")
          }
          let done = self.get(result, sym_done)
          if !self.truthy(done) {
            self.set_hidden(state, 3U, val_false)
          }
        } else {
          match self.step(it) {
            Some(v) => {
              out = v
              self.set_hidden(state, 3U, val_false)
            }
            None => ()
          }
        }
      }
      if c == 0U && self.hidden(state, 3U) == val_true {
        out = val_empty
      }
    }
    _ => raise self.syntax_error("Unknown instruction")
  }
  self.stack[u32i(dst)] = out
}

///|
fn Runtime::is_state_slots(
  self : Runtime,
  v : Value,
  min_hidden : UInt32,
) -> Bool {
  self.class_of(v) == CLASS_STATE &&
  self.shapes[u32i(self.shape_of(v.ix()))].hidden.to_uint() >= min_hidden
}

///|
fn Runtime::resolve_name(
  self : Runtime,
  env : Value,
  key : Key,
) -> (Value, UInt32) raise Throw {
  let mut e = env
  while self.class_of(e) == CLASS_ENV {
    let obj = self.hidden(e, 1U)
    if obj.is_object() && self.has(obj, key) {
      let mask = self.get(obj, sym_at_unscopables)
      if !mask.is_object() {
        return (obj, NIL)
      }
      let skip = self.get(mask, key)
      if !self.truthy(skip) {
        return (obj, NIL)
      }
    }
    let pos = self.find_prop(self.shape_of(e.ix()), key)
    if pos != NIL {
      return (e, if key.is_index() { NIL } else { pos })
    }
    e = self.hidden(e, 0U)
  }
  let global = self.global()
  if !key.is_index() &&
    self.class_of(global) == CLASS_GLOBAL &&
    (self.heap[u32i(global.ix())] & HF_LAZY) == 0UL {
    let shape = self.shape_of(global.ix())
    let pos = self.find_prop(shape, key)
    if pos != NIL {
      return (global, pos)
    }
    let proto = self.shapes[u32i(shape)].proto
    if proto != 0U && self.has_prop(proto, key) {
      return (global, NIL)
    }
    return (val_undefined, NIL)
  }
  (if self.has(global, key) { global } else { val_undefined }, NIL)
}

///|
fn Runtime::elements(
  self : Runtime,
  list : Value,
) -> Array[Value] raise Throw {
  let n = self.length_of(list)
  if n > self.max_stack.to_uint64() {
    raise self.range_error("Too many arguments")
  }
  let cnt = n.to_int()
  let args : Array[Value] = Array(capacity=cnt)
  for i = 0; i < cnt; i = i + 1 {
    let v = self.index_fast(list, Value::int(i))
    args.push(
      if v.is_empty() { self.get(list, Key::index(i2u32(i))) } else { v },
    )
  }
  args
}

///|
fn Runtime::copy_properties(
  self : Runtime,
  dst : Value,
  src : Value,
  omit : Value,
) -> Unit raise Throw {
  if src.is_nullish() && omit.is_undefined() {
    return
  }
  let o = self.to_object(src)
  let keys = self.own_keys(o.ix())
  for i = 0; i < keys.length(); i = i + 1 {
    let k = keys[i]
    let mut skip = false
    if self.class_of(omit) == CLASS_ARRAY {
      let olen = self.array_len(omit.ix())
      let olist = self.elems(omit.ix())
      if olen > 0U && olist != 0U {
        let ocap = self.list_cap(olist)
        let lim = if olen < ocap { olen } else { ocap }
        for j = 0U; j < lim; j = j + 1U {
          let v = self.list_get(olist, j)
          if self.to_key(v) == k {
            skip = true
            break
          }
        }
      }
    }
    if skip {
      continue
    }
    match self.get_own(o.ix(), k) {
      Some(d) =>
        if (d.flags & ENUMERABLE) != 0U {
          let val = self.get(o, k)
          self.create(dst, k, val)
        }
      None => ()
    }
  }
}

///|
fn Runtime::enumerate(self : Runtime, src : Value) -> Value raise Throw {
  let result = self.new_array([])
  if src.is_nullish() {
    return result
  }
  self.no_gc = self.no_gc + 1U
  errdefer {
    self.no_gc = self.no_gc - 1U
  }
  let mut o = self.to_object(src)
  let seen : Set[UInt64] = Set([])
  let mut hops = 0
  let mut visited = 0UL
  while o.is_object() {
    hops = hops + 1
    if hops > 4096 {
      raise self.range_error("Prototype chain limit exceeded")
    }
    if hops >= 8 && (hops & 7) == 0 {
      self.poll_work(8UL)
    }
    let at = o.ix()
    let shape = self.shape_of(at)
    let s = self.shapes[u32i(shape)]
    if s.class == CLASS_OBJECT &&
      (self.heap[u32i(at)] & HF_LAZY) == 0UL &&
      (s.flags & SF_INDEXES) == b'\x00' &&
      self.elems(at) == 0U {
      let props = self.tables[u32i(s.table)].props
      for i = 0U; i < s.count; i = i + 1U {
        visited = visited + 1UL
        if (visited & 63UL) == 0UL {
          self.poll_work(64UL)
        }
        let p = props[u32i(i)]
        let k : Key = { bits: p.key }
        if k.is_string() && !seen.contains(p.key) {
          seen.insert(p.key)
          if (p.flags & ENUMERABLE) != 0U {
            self.array_push_checked(result, { bits: p.key })
          }
        }
      }
      if s.proto == 0U {
        break
      }
      o = Value::object(s.proto)
      continue
    }
    let keys = self.own_keys(at)
    let klen = keys.length().to_uint64()
    if klen >= 64UL {
      self.check_heap_admission(klen * 32UL)
      self.poll_work(klen / 4UL)
    }
    for i = 0; i < keys.length(); i = i + 1 {
      visited = visited + 1UL
      if (visited & 63UL) == 0UL {
        self.poll_work(64UL)
      }
      let k = keys[i]
      if k.is_symbol() || seen.contains(k.bits) {
        continue
      }
      seen.insert(k.bits)
      match self.get_own(o.ix(), k) {
        Some(d) =>
          if (d.flags & ENUMERABLE) != 0U {
            let name = self.key_value(k)
            self.array_push_checked(result, name)
          }
        None => ()
      }
    }
    o = self.proto_of(o.ix())
  }
  let rem = visited & 63UL
  if rem >= 16UL {
    self.poll_work(rem)
  }
  self.no_gc = self.no_gc - 1U
  result
}

///|
fn tail_return(code : Array[UInt32], at : UInt32, result : UInt32) -> Bool {
  let mut pc = at
  let clen = i2u32(code.length())
  for _i = 0; _i < 16; _i = _i + 1 {
    if pc >= clen {
      break
    }
    let w = code[u32i(pc)]
    if (w & 127U) == OP_RET {
      let reg = if (w & 128U) != 0U {
        code[u32i(pc + 1U)]
      } else {
        (w >> 8) & 255U
      }
      return reg == result
    }
    if (w & 127U) != OP_JMP {
      break
    }
    let next = if (w & 128U) != 0U {
      code[u32i(pc + 2U)]
    } else {
      (w >> 16) & 255U
    }
    if next <= pc {
      break
    }
    pc = next
  }
  false
}
