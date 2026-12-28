// Direct/indirect eval, eval binding checks, and script global declaration checks.
// Ported from .upstream/blood-browser/pkg/engine/js/evaluate.blood.

///|
fn Runtime::direct_eval(
  self : Runtime,
  arg : Value,
  frame : Frame,
) -> Value raise Throw {
  if !arg.is_string() {
    return arg
  }
  let source = self.to_wtf8(arg)
  let env = self.stack[u32i(frame.base + 1U)]
  let info = self.funcs[u32i(frame.func)]
  let tree = self.units[u32i(info.unit)].tree
  let mut index = info.index
  while index != 0U && tree.funcs[u32i(index)].kind == @parse.FuncKind::Arrow {
    let parent = tree.funcs[u32i(index)].parent
    if parent == NIL {
      index = 0U
      break
    }
    index = parent
  }
  let kind = if index == 0U {
    tree.outer_kind
  } else {
    tree.funcs[u32i(index)].kind
  }
  let in_function = index != 0U || tree.in_function
  let private_names : Array[String] = []
  let mut scope = env
  while self.class_of(scope) == CLASS_ENV {
    let shape = self.shape_of(scope.ix())
    let cnt = self.shapes[u32i(shape)].count
    for i = 0U; i < cnt; i = i + 1U {
      let prop = self.prop_at(shape, i)
      if prop.key == 0UL {
        continue
      }
      let v = self.val(self.slot_at(scope.ix(), shape, prop.slot))
      if v.is_symbol() && (self.heap[u32i(v.ix())] & HF_PRIVATE) != 0UL {
        private_names.push(self.key_text({ bits: prop.key }))
      }
    }
    scope = self.hidden(scope, 0U)
  }
  let options : @parse.Options = {
    ..@parse.Options::default(),
    direct: true,
    strict: info.strict,
    new_target: in_function,
    super_property: kind != @parse.FuncKind::Normal,
    super_call: kind == @parse.FuncKind::DerivedConstructor,
    no_arguments: kind == @parse.FuncKind::FieldInit ||
    kind == @parse.FuncKind::StaticBlock,
    private_names,
    strip_types: if tree.nodes.is_empty() {
      self.strip_types
    } else {
      tree.strip_types
    },
  }
  let receiver = self.stack[u32i(frame.base + 2U)]
  self.evaluate_string(
    source,
    env,
    receiver,
    options,
    if in_function { Some(kind) } else { None },
  )
}

///|
fn Runtime::evaluate_string(
  self : Runtime,
  source : ArrayView[Byte],
  env : Value,
  receiver : Value,
  options : @parse.Options,
  within : @parse.FuncKind?,
) -> Value raise Throw {
  let tree = self.parse_source(source, @parse.Goal::Eval, options, "<eval>")
  match within {
    Some(kind) => {
      tree.in_function = true
      tree.outer_kind = kind
    }
    None => ()
  }
  self.evaluate_tree(tree, env, receiver)
}

///|
fn Runtime::evaluate_tree(
  self : Runtime,
  tree : @parse.Program,
  env : Value,
  receiver : Value,
) -> Value raise Throw {
  let body = tree.list(tree.body)
  if body.is_empty() {
    return val_undefined
  }
  if body.length() == 1 {
    let stmt = tree.nodes[u32i(body[0])]
    if stmt.op == @parse.Op::ExprStmt {
      let item = tree.nodes[u32i(stmt.a)]
      if item.op == @parse.Op::Regex {
        let pattern = self.str_wtf8(tree.str(item.a))
        let flags = self.str_wtf8(tree.str(item.b))
        return self.regexp_literal(pattern, flags)
      }
    }
  }
  let first = self.link_unit(tree, "<eval>")
  let unit = self.funcs[u32i(first)].unit
  let strict = self.units[u32i(unit)].tree.strict
  if !strict {
    self.eval_bindings(env, unit)
  }
  let scope = self.new_object_with(val_null, CLASS_ENV, 3U)
  self.set_hidden(scope, 0U, env)
  if strict {
    self.set_hidden(scope, 2U, Value::raw(2UL))
  }
  let f = self.closure(first, scope)
  self.call_open(f, receiver, [])
}

///|
fn Runtime::eval_bindings(
  self : Runtime,
  env : Value,
  unit : UInt32,
) -> Unit raise Throw {
  let global = self.global()
  let mut vars = env
  while self.class_of(vars) == CLASS_ENV {
    let mode = self.hidden(vars, 2U).bits
    if mode == 1UL || mode == 2UL {
      break
    }
    vars = self.hidden(vars, 0U)
  }
  let on_global = !vars.is_object()
  let target = if on_global { global } else { vars }
  let declarations : Array[(Key, Bool)] = []
  let tree = self.units[u32i(unit)].tree
  let bindings = tree.list(tree.scopes[0].bindings)
  for i = 0; i < bindings.length(); i = i + 1 {
    let bind = tree.bindings[u32i(bindings[i])]
    if bind.kind != @parse.BindKind::Var &&
      bind.kind != @parse.BindKind::Function {
      continue
    }
    let key = self.unit_key(unit, bind.name)
    let func = bind.kind == @parse.BindKind::Function
    let mut outer = env
    while self.class_of(outer) == CLASS_ENV {
      if self.hidden(outer, 2U).bits != 3UL {
        match self.get_own(outer.ix(), key) {
          Some(d) =>
            if outer != vars ||
              self.hidden(outer, 2U).bits == 1UL ||
              (d.flags & ENUMERABLE) == 0U {
              raise self.redeclared(key)
            }
          None => ()
        }
      }
      if outer == vars {
        break
      }
      outer = self.hidden(outer, 0U)
    }
    match self.get_own(target.ix(), key) {
      Some(d) => {
        if !func || !on_global {
          continue
        }
        if (d.flags & CONFIGURABLE) == 0U {
          if (d.flags & (WRITABLE | ENUMERABLE)) != (WRITABLE | ENUMERABLE) {
            raise self.type_error("Cannot declare function")
          }
          continue
        }
      }
      None =>
        if !self.is_extensible(target.ix()) {
          raise self.type_error("Cannot declare variable")
        }
    }
    declarations.push((key, func))
  }
  for i = 0; i < declarations.length(); i = i + 1 {
    self.define_flags(target, declarations[i].0, val_undefined, PLAIN)
  }
}

///|
fn Runtime::redeclared(self : Runtime, key : Key) -> Throw {
  let name = self.key_text(key)
  self.syntax_error("Identifier '\{name}' has already been declared")
}

///|
fn Runtime::check_global_declarations(
  self : Runtime,
  unit : UInt32,
) -> Unit raise Throw {
  let tree = self.units[u32i(unit)].tree
  let scope = tree.scopes[0]
  if scope.kind != @parse.ScopeKind::Script {
    return
  }
  let global = self.global()
  let lexical = self.realms[u32i(self.realm)].lexical
  let functions : Set[UInt64] = Set([])
  let hoisted = tree.list(scope.hoisted)
  for i = 0; i < hoisted.length(); i = i + 1 {
    let node = tree.nodes[u32i(hoisted[i])]
    let name = tree.refs[u32i(node.b)].name
    functions.insert(self.unit_key(unit, name).bits)
  }
  let bindings = tree.list(scope.bindings)
  for i = 0; i < bindings.length(); i = i + 1 {
    let bind = tree.bindings[u32i(bindings[i])]
    let key = self.unit_key(unit, bind.name)
    if self.find_prop(self.shape_of(lexical.ix()), key) != NIL {
      raise self.redeclared(key)
    }
    let variable = bind.kind == @parse.BindKind::Var ||
      bind.kind == @parse.BindKind::Function
    match self.get_own(global.ix(), key) {
      Some(d) =>
        if (d.flags & CONFIGURABLE) == 0U {
          if !variable {
            raise self.redeclared(key)
          }
          if functions.contains(key.bits) &&
            (d.flags & (WRITABLE | ENUMERABLE)) != (WRITABLE | ENUMERABLE) {
            raise self.type_error("Cannot declare global function")
          }
        }
      None =>
        if variable && !self.is_extensible(global.ix()) {
          raise self.type_error("Global object is not extensible")
        }
    }
  }
  let fn_keys : Array[UInt64] = []
  functions.each(fn(bits) { fn_keys.push(bits) })
  for i = 0; i < fn_keys.length(); i = i + 1 {
    let k : Key = { bits: fn_keys[i] }
    match self.get_own(global.ix(), k) {
      Some(d) =>
        if (d.flags & CONFIGURABLE) != 0U {
          self.define_flags(global, k, val_undefined, WRITABLE | ENUMERABLE)
        }
      None => ()
    }
  }
}
