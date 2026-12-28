// Binding and assignment patterns.
// Ported from .upstream/blood-browser/pkg/engine/js/parser_pattern.blood.

// What a pattern's names are.

///|
const B_VAR : Int = 0

///|
const B_LET : Int = 1

///|
const B_CONST : Int = 2

///|
const B_PARAM : Int = 3

///|
const B_CATCH : Int = 4

///|
/// Names that exist: an assignment.
const B_ASSIGN : Int = 5

///|
/// Parameters of an arrow function whose scope isn't open yet: `to_pattern` declares them later.
const B_LATER : Int = 6

///|
/// Declares the name of the `Ident` node `e`.
fn bind_name(p : Parser, e : UInt32, kind : Int) -> Unit raise Bad {
  let n = p.nodes[e.reinterpret_as_int()]
  if n.a < N_SPECIAL_END {
    check_name(p, n.a, n.pos, true)
  }
  let r = n.b.reinterpret_as_int()
  p.refs[r].write = true
  if kind == B_ASSIGN || kind == B_LATER {
    return
  }
  p.refs[r].decl = true
  match kind {
    B_VAR => declare_var(p, n.a, n.b, n.pos)
    B_PARAM => declare_param(p, n.a, n.pos)
    B_CATCH => {
      let h = p.names.info[n.a.reinterpret_as_int()].bind
      if h != NIL && p.bindings[h.reinterpret_as_int()].scope == p.cx.scope {
        raise redeclared(p, n.a, n.pos)
      }
      ignore(
        add_binding(p, p.open.length() - 1, n.a, BindKind::CatchParam, 0U),
      )
    }
    _ => {
      if n.a == N_LET {
        raise fault(p, n.pos, "let is disallowed as a lexically bound name")
      }
      ignore(
        declare_lexical(
          p,
          n.a,
          if kind == B_LET { BindKind::Let } else { BindKind::Const },
          n.pos,
          false,
        ),
      )
    }
  }
}

///|
/// A name, `[...]` or `{...}`.
fn binding_target(p : Parser, kind : Int) -> UInt32 raise Bad {
  let tok = p.tok.kind
  let pos = p.tok.from
  if tok == T_NAME {
    let name = p.tok.val
    next_token(p)
    if name == N_YIELD && p.cx.is_generator {
      check_name(p, name, pos, true)
    }
    let r = add_ref(p, name)
    let e = add(p, Op::Ident, 0, name, r, 0U, pos)
    bind_name(p, e, kind)
    return e
  }
  if tok == T_LBRACK {
    return array_pattern(p, kind)
  }
  if tok == T_LBRACE {
    return object_pattern(p, kind)
  }
  raise unexpected(p)
}

///|
/// A binding target and its default.
fn binding_element(p : Parser, kind : Int) -> UInt32 raise Bad {
  let e = binding_target(p, kind)
  if p.tok.kind != T_ASSIGN {
    return e
  }
  with_default(p, e)
}

///|
fn with_default(p : Parser, e : UInt32) -> UInt32 raise Bad {
  let pos = p.tok.from
  next_token(p)
  let no_in = p.cx.no_in
  p.cx.no_in = false
  let init = assign(p)
  p.cx.no_in = no_in
  add(p, Op::PatDefault, 0, e, init, 0U, pos)
}

///|
fn rest_element(p : Parser, kind : Int, end : Int) -> UInt32 raise Bad {
  let pos = p.tok.from
  next_token(p)
  if end == T_RBRACE && p.tok.kind != T_NAME {
    raise fault(
      p,
      p.tok.from,
      "`...` must be followed by an identifier in declaration contexts",
    )
  }
  let e = binding_target(p, kind)
  if p.tok.kind != end {
    raise fault(p, p.tok.from, "Rest element must be last element")
  }
  add(p, Op::PatRest, 0, e, 0U, 0U, pos)
}

///|
fn array_pattern(p : Parser, kind : Int) -> UInt32 raise Bad {
  deeper(p)
  let pos = p.tok.from
  let base = p.tmp.length()
  next_token(p)
  while p.tok.kind != T_RBRACK {
    if p.tok.kind == T_COMMA {
      p.tmp.push(NIL)
      next_token(p)
      continue
    }
    let e = if p.tok.kind == T_ELLIPSIS {
      rest_element(p, kind, T_RBRACK)
    } else {
      binding_element(p, kind)
    }
    p.tmp.push(e)
    if p.tok.kind != T_COMMA {
      break
    }
    next_token(p)
  }
  expect(p, T_RBRACK)
  p.depth -= 1U
  let l = list_from(p, base)
  add(p, Op::PatArray, 0, l, 0U, 0U, pos)
}

///|
fn object_pattern(p : Parser, kind : Int) -> UInt32 raise Bad {
  deeper(p)
  let pos = p.tok.from
  let base = p.tmp.length()
  next_token(p)
  while p.tok.kind != T_RBRACE {
    let at = p.tok.from
    if p.tok.kind == T_ELLIPSIS {
      let e = rest_element(p, kind, T_RBRACE)
      p.tmp.push(e)
      break
    }
    let is_name = p.tok.kind == T_NAME
    let key = property_key(p)
    let mut target = 0U
    let mut flags : UInt16 = if key.computed { F_COMPUTED } else { 0 }
    if p.tok.kind == T_COLON {
      next_token(p)
      target = binding_element(p, kind)
    } else {
      if !is_name {
        raise unexpected(p)
      }
      flags = F_SHORTHAND
      if key.name == N_YIELD && p.cx.is_generator {
        check_name(p, key.name, at, true)
      }
      let r = add_ref(p, key.name)
      target = add(p, Op::Ident, 0, key.name, r, 0U, at)
      bind_name(p, target, kind)
      if p.tok.kind == T_ASSIGN {
        target = with_default(p, target)
      }
    }
    let prop = add(p, Op::PatProp, flags, key.node, target, 0U, at)
    p.tmp.push(prop)
    if p.tok.kind != T_COMMA {
      break
    }
    next_token(p)
  }
  expect(p, T_RBRACE)
  p.depth -= 1U
  let l = list_from(p, base)
  add(p, Op::PatObject, 0, l, 0U, 0U, pos)
}

///|
fn bad_target(p : Parser, pos : UInt32) -> Bad {
  fault(p, pos, "Invalid destructuring assignment target")
}

///|
/// Turns the expression `e` into a pattern, in place. Depth is bounded by the expression's.
fn to_pattern(p : Parser, e : UInt32, kind : Int) -> Unit raise Bad {
  let ei = e.reinterpret_as_int()
  let n = p.nodes[ei]
  let orig_op = n.op
  let parened = (n.flags & F_PAREN) != 0
  match orig_op {
    Ident => {
      if parened && kind != B_ASSIGN {
        raise bad_target(p, n.pos)
      }
      bind_name(p, e, kind)
    }
    Member | Index | Private =>
      if kind != B_ASSIGN {
        raise bad_target(p, n.pos)
      }
    Array | Object => {
      if parened {
        raise bad_target(p, n.pos)
      }
      p.nodes[ei].op = if orig_op == Op::Array {
        Op::PatArray
      } else {
        Op::PatObject
      }
      let li = n.a.reinterpret_as_int()
      let from = li + 1
      let count = p.lists[li].reinterpret_as_int()
      for i in from..<(from + count) {
        let x = p.lists[i]
        if x == NIL {
          continue
        }
        let xi = x.reinterpret_as_int()
        let item = p.nodes[xi]
        if item.op == Op::Prop {
          if (item.flags & (F_METHOD | F_GETTER | F_SETTER)) != 0 {
            raise bad_target(p, item.pos)
          }
          p.nodes[xi].op = Op::PatProp
          p.nodes[xi].flags = item.flags & (F_COMPUTED | F_SHORTHAND)
          to_pattern(p, item.b, kind)
        } else if item.op == Op::Spread {
          if (item.flags & F_COMMA) != 0 {
            raise fault(p, item.pos, "Rest element must be last element")
          }
          let target = p.nodes[item.a.reinterpret_as_int()].op
          if orig_op == Op::Object &&
            (target == Op::Array || target == Op::Object) {
            raise fault(
              p,
              item.pos,
              "`...` must be followed by an assignable reference in assignment contexts",
            )
          }
          if target == Op::Assign {
            raise bad_target(p, item.pos)
          }
          p.nodes[xi].op = Op::PatRest
          to_pattern(p, item.a, kind)
        } else {
          to_pattern(p, x, kind)
        }
      }
    }
    Assign => {
      if parened {
        raise bad_target(p, n.pos)
      }
      p.nodes[ei].op = Op::PatDefault
      let left = p.nodes[n.a.reinterpret_as_int()].op
      // An array or object on the left is a pattern already, but maybe not one that declares.
      // Reject Annex B call-expression targets inside destructuring defaults.
      if kind != B_ASSIGN || left == Op::Ident || left == Op::Call {
        to_pattern(p, n.a, kind)
      }
    }
    PatDefault => to_pattern(p, n.a, kind)
    PatArray | PatObject => {
      if kind == B_ASSIGN {
        return
      }
      let li = n.a.reinterpret_as_int()
      let from = li + 1
      let count = p.lists[li].reinterpret_as_int()
      for i in from..<(from + count) {
        let x = p.lists[i]
        if x != NIL {
          to_pattern(p, x, kind)
        }
      }
    }
    PatProp => to_pattern(p, n.b, kind)
    PatRest => to_pattern(p, n.a, kind)
    // The arguments of `async (...a) =>`.
    Spread => {
      if (n.flags & F_COMMA) != 0 {
        raise fault(p, n.pos, "Rest parameter must be last formal parameter")
      }
      if p.nodes[n.a.reinterpret_as_int()].op == Op::Assign {
        raise bad_target(p, n.pos)
      }
      p.nodes[ei].op = Op::PatRest
      to_pattern(p, n.a, kind)
    }
    _ => raise bad_target(p, n.pos)
  }
}
