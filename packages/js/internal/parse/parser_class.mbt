// Classes.
// Ported from .upstream/blood-browser/pkg/engine/js/parser_class.blood.

///|
fn class_expression(p : Parser) -> UInt32 raise Bad {
  class_node(p, false, false)
}

///|
fn class_decl(p : Parser, anonymous : Bool) -> UInt32 raise Bad {
  class_node(p, true, anonymous)
}

///|
fn class_node(p : Parser, decl : Bool, anonymous : Bool) -> UInt32 raise Bad {
  deeper(p)
  let strict = p.cx.strict
  p.cx.strict = true
  let from = p.tok.from
  next_token(p)
  let pos = p.tok.from
  let mut name = NIL
  if p.tok.kind == T_NAME {
    name = p.tok.val
    if name < N_SPECIAL_END {
      check_name(p, name, pos, true)
    }
    next_token(p)
  } else if decl && !anonymous {
    raise unexpected(p)
  }
  let mut outer = NIL
  let mut r = NIL
  if decl {
    let local_name = if name == NIL { N_DEFAULT_BINDING } else { name }
    outer = declare_lexical(p, local_name, BindKind::Class, pos, false)
    r = add_ref(p, local_name)
    let ri = r.reinterpret_as_int()
    p.refs[ri].decl = true
    p.refs[ri].write = true
  }
  let sid = open_scope(p, ScopeKind::Class)
  let mut binding = NIL
  if name != NIL {
    binding = add_binding(p, p.open.length() - 1, name, BindKind::Class, 0U)
  }
  let mut heritage = NIL
  if eat(p, K_EXTENDS) {
    let e = primary(p)
    heritage = suffix(p, e, true)
    if p.cover_err != NIL {
      raise cover_fault(p)
    }
  }
  expect(p, T_LBRACE)
  let first_ref = ref_count(p)
  let base = p.tmp_members.length()
  let mut ctor = NIL
  while p.tok.kind != T_RBRACE {
    if eat(p, T_SEMI) {
      continue
    }
    let m = class_member(p, first_ref, heritage != NIL)
    if m.func != NIL &&
      (
        p.funcs[m.func.reinterpret_as_int()].kind == FuncKind::ClassConstructor ||
        p.funcs[m.func.reinterpret_as_int()].kind ==
          FuncKind::DerivedConstructor
      ) {
      if ctor != NIL {
        raise fault(
          p,
          p.funcs[m.func.reinterpret_as_int()].from,
          "Duplicate constructor",
        )
      }
      ctor = m.func
    } else {
      p.tmp_members.push(m)
    }
  }
  let to = p.tok.to
  let first_member = if p.replay {
    p.cur_members
  } else {
    p.members.length().reinterpret_as_uint()
  }
  let member_count = (p.tmp_members.length() - base).reinterpret_as_uint()
  for i in base..<p.tmp_members.length() {
    if p.replay {
      // Only its key is a node.
      let at = p.cur_members
      p.cur_members += 1U
      let ati = at.reinterpret_as_int()
      p.undo.members.push((at, p.members[ati].key))
      p.members[ati].key = p.tmp_members[i].key
    } else {
      p.members.push(p.tmp_members[i])
    }
  }
  p.tmp_members.truncate(base)
  // Heritage and computed keys execute before the inner name is initialized.
  if binding != NIL {
    p.binds[binding.reinterpret_as_int()].init = ref_count(p)
  }
  ignore(close_scope(p))
  if outer != NIL {
    p.binds[outer.reinterpret_as_int()].init = ref_count(p)
  }
  p.cx.strict = strict
  p.depth -= 1U
  next_token(p)
  let op = if decl { Op::ClassDecl } else { Op::Class }
  if p.replay {
    let ix = p.cur_classes
    p.cur_classes += 1U
    let ixi = ix.reinterpret_as_int()
    p.undo.classes.push((ix, p.classes[ixi].heritage))
    p.classes[ixi].heritage = heritage
    return add(p, op, 0, ix, r, 0U, from)
  }
  let ix = p.classes.length().reinterpret_as_uint()
  p.classes.push({
    name,
    heritage,
    ctor,
    first_member,
    member_count,
    scope: sid,
    binding,
    from,
    to,
  })
  add(p, op, 0, ix, r, 0U, from)
}

///|
fn modifier(p : Parser, name : UInt32) -> Bool raise Bad {
  if !at_word(p, name) {
    return false
  }
  let next = peek(p)
  if ends_name(next.kind) ||
    next.kind == T_SEMI ||
    (
      next.nl &&
      (name == N_ASYNC || (next.kind == T_MUL && name != N_STATIC))
    ) {
    return false
  }
  next_token(p)
  true
}

///|
fn bytes_eq_lit(a : ArrayView[Byte], lit : Bytes) -> Bool {
  if a.length() != lit.length() {
    return false
  }
  for i in 0..<lit.length() {
    if a[i] != lit[i] {
      return false
    }
  }
  true
}

///|
fn class_member(
  p : Parser,
  first : UInt32,
  derived : Bool,
) -> Member raise Bad {
  let pos = p.tok.from
  let stat = modifier(p, N_STATIC)
  let m : Member = {
    kind: MemberKind::Method,
    is_static: stat,
    computed: false,
    private: false,
    key: NIL,
    func: NIL,
    binding: NIL,
  }
  if stat && p.tok.kind == T_LBRACE {
    m.kind = MemberKind::StaticBlock
    m.func = initializer(p, pos, true)
    return m
  }
  // "accessor" remains a legal element name, including at an ASI
  // boundary. As a modifier it must precede the name on the same line.
  let mut accessor = false
  if p.tok.kind == T_NAME &&
    !p.tok.esc &&
    bytes_eq_lit(name_bytes(p, p.tok.val), b"accessor") {
    let next = peek(p)
    if !next.nl &&
      !ends_name(next.kind) &&
      next.kind != T_SEMI &&
      next.kind != T_MUL {
      accessor = true
      next_token(p)
    }
  }
  let at = p.tok.from
  let async_ = !accessor && modifier(p, N_ASYNC)
  let gen = !accessor && eat(p, T_MUL)
  let mut fk = FuncKind::Method
  let mut mark = P_OTHER
  if !accessor && !gen && !async_ {
    if modifier(p, N_GET) {
      fk = FuncKind::Getter
      m.kind = MemberKind::Getter
      mark = P_GETTER
    } else if modifier(p, N_SET) {
      fk = FuncKind::Setter
      m.kind = MemberKind::Setter
      mark = P_SETTER
    }
  }
  let mut name = NIL
  if p.tok.kind == T_PRIVATE {
    name = p.tok.val
    if name == N_PRIV_CONSTRUCTOR {
      raise fault(p, at, "Invalid private name #constructor")
    }
    m.private = true
    m.key = name
    let h = p.names.info[name.reinterpret_as_int()].bind
    if stat {
      mark = mark | P_STATIC
    }
    if h != NIL && p.bindings[h.reinterpret_as_int()].scope == p.cx.scope {
      let hi = h.reinterpret_as_int()
      let old = p.binds[hi].mark
      if (old ^ mark) != (P_GETTER | P_SETTER) || (old & P_OTHER) != 0U {
        raise redeclared(p, name, at)
      }
      m.binding = h
      p.binds[hi].mark = p.binds[hi].mark | mark
    } else {
      m.binding = add_binding(
        p,
        p.open.length() - 1,
        name,
        BindKind::PrivateName,
        first,
      )
      if !p.replay {
        p.binds[m.binding.reinterpret_as_int()].mark = mark
      }
    }
    next_token(p)
  } else {
    let key = property_key(p)
    name = key.name
    m.computed = key.computed
    m.key = key.node
  }
  if stat && name == N_PROTOTYPE {
    raise fault(p, at, "Static property named prototype")
  }
  if accessor && p.tok.kind == T_LPAREN {
    raise unexpected(p)
  }
  if p.tok.kind == T_LPAREN || gen || async_ || fk != FuncKind::Method {
    if !stat && name == N_CONSTRUCTOR {
      if gen || async_ || fk != FuncKind::Method {
        raise fault(p, at, "Invalid constructor method")
      }
      fk = if derived {
        FuncKind::DerivedConstructor
      } else {
        FuncKind::ClassConstructor
      }
    }
    m.func = function_rest(p, fk, name, at, async_, gen, true, at)
  } else {
    if name == N_CONSTRUCTOR {
      raise fault(p, at, "Field named constructor")
    }
    m.kind = if accessor { MemberKind::Accessor } else { MemberKind::Field }
    if eat(p, T_ASSIGN) {
      m.func = initializer(p, p.tok.from, false)
    }
    semicolon(p)
  }
  m
}

///|
/// A field or static block behaves like a strict method with no arguments object.
fn initializer(p : Parser, from : UInt32, block_ : Bool) -> UInt32 raise Bad {
  if skipping(p) {
    let f = p.cur_funcs
    step_over(p, f)
    return f
  }
  let before = marks(p)
  let saved = p.cx.copy()
  let kind = if block_ { FuncKind::StaticBlock } else { FuncKind::FieldInit }
  let f = push_func(p, kind, NIL, from)
  let fi = f.reinterpret_as_int()
  p.cx.func = f
  p.cx.is_async = false
  p.cx.is_generator = false
  p.cx.can_return = false
  p.cx.in_params = false
  p.cx.new_target = true
  p.cx.super_property = true
  p.cx.super_call = false
  p.cx.no_arguments = true
  p.cx.static_block = block_
  p.cx.no_in = false
  p.cx.in_loop = false
  p.cx.in_switch = false
  p.cx.labels = p.labels.length().reinterpret_as_uint()
  p.cx.body_ref = ref_count(p)
  let sid = open_scope(p, ScopeKind::Function)
  p.cx.var_open = (p.open.length() - 1).reinterpret_as_uint()
  let body = if block_ {
    next_token(p)
    let b = statements(p, false)
    next_token(p)
    b
  } else {
    assign(p)
  }
  finish_function(p, f, sid, { list: body, scope: sid })
  p.funcs[fi].to = p.tok.prev_to
  p.funcs[fi].strict = true
  p.funcs[fi].expr_body = !block_
  p.cx = saved
  settle(p, f, before)
  f
}
