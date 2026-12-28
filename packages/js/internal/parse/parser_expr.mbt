// Expressions.
// Ported from .upstream/blood-browser/pkg/engine/js/parser_expr.blood.

///|
/// A comma expression.
fn expression(p : Parser) -> UInt32 raise Bad {
  let first = assign(p)
  if p.tok.kind != T_COMMA {
    return first
  }
  sequence(p, first)
}

///|
fn sequence(p : Parser, first : UInt32) -> UInt32 raise Bad {
  let base = p.tmp.length()
  let pos = p.nodes[first.reinterpret_as_int()].pos
  p.tmp.push(first)
  while p.tok.kind == T_COMMA {
    next_token(p)
    let e = assign(p)
    p.tmp.push(e)
  }
  let l = list_from(p, base)
  add(p, Op::Seq, 0, l, 0U, 0U, pos)
}

///|
/// An assignment expression that has to be one: `{a = 1}` in it is an error.
fn assign(p : Parser) -> UInt32 raise Bad {
  let e = assign_or_pattern(p)
  if p.cover_err != NIL {
    raise cover_fault(p)
  }
  e
}

///|
fn cover_fault(p : Parser) -> Bad {
  let pos = p.cover_err
  if p.cover_proto {
    return fault(
      p,
      pos,
      "Duplicate __proto__ fields are not allowed in object literals",
    )
  }
  fault(p, pos, "Invalid shorthand property initializer")
}

///|
/// An assignment expression that may yet turn out to be a pattern: then `p.cover_err` is where it
/// can't be anything else. It must be NIL before.
fn assign_or_pattern(p : Parser) -> UInt32 raise Bad {
  deeper(p)
  let e = assign_inner(p)
  p.depth -= 1U
  e
}

///|
fn assign_inner(p : Parser) -> UInt32 raise Bad {
  let from = p.tok.from
  let mut left = 0U
  if p.tok.kind == T_NAME {
    let name = p.tok.val
    let special = name < N_SPECIAL_END || name == N_ASYNC
    if special && name == N_YIELD && p.cx.is_generator {
      return yield_expression(p)
    }
    if special && name == N_AWAIT && p.cx.is_async {
      left = unary(p, 0)
    } else {
      let esc = p.tok.esc
      let first_ref = ref_count(p)
      let first_scope = scope_count(p)
      let first_func = func_count(p)
      next_token(p)
      if special && name == N_ASYNC && !esc && !p.tok.nl {
        if p.tok.kind == K_FUNCTION {
          left = function_expression(p, true, from)
        } else if p.tok.kind == T_NAME &&
          !(p.cx.no_in && at_word(p, N_OF) && peek(p).kind != T_ARROW) {
          // `async x =>`
          let x = p.tok.val
          let pos = p.tok.from
          next_token(p)
          if p.tok.kind != T_ARROW || p.tok.nl {
            raise unexpected(p)
          }
          if x == N_AWAIT {
            raise fault(p, pos, "Unexpected reserved word")
          }
          let base = p.tmp.length()
          let param = ident(p, x, pos)
          p.tmp.push(param)
          return arrow_rest(
            p,
            true,
            from,
            first_ref,
            first_scope,
            first_func,
            base,
          )
        } else if p.options.strip_types &&
          (p.tok.kind == T_LT || p.tok.kind == T_LPAREN) &&
          ts_is_arrow_start(p, from, p.tok.kind == T_LT) {
          return ts_arrow(
            p,
            true,
            p.tok.kind == T_LT,
            from,
            first_ref,
            first_scope,
            first_func,
          )
        } else if p.tok.kind == T_LPAREN {
          let base = p.tmp.length()
          arguments(p)
          if p.tok.kind == T_ARROW && !p.tok.nl {
            p.cover_err = NIL
            return arrow_rest(
              p,
              true,
              from,
              first_ref,
              first_scope,
              first_func,
              base,
            )
          }
          if p.cover_err != NIL {
            raise cover_fault(p)
          }
          // Only a call (not an async arrow) reads the name async.
          let callee = ident(p, name, from)
          let args = list_from(p, base)
          left = add(p, Op::Call, 0, callee, args, 0U, from)
        } else {
          left = ident(p, name, from)
        }
      } else {
        left = ident(p, name, from)
      }
      if p.tok.kind == T_ARROW &&
        !p.tok.nl &&
        p.nodes[left.reinterpret_as_int()].op == Op::Ident {
        let base = p.tmp.length()
        p.tmp.push(left)
        return arrow_rest(
          p,
          false,
          from,
          first_ref,
          first_scope,
          first_func,
          base,
        )
      }
      if p.tok.kind <= T_ARROW {
        return left
      }
      left = postfix(p, left)
    }
  } else if p.options.strip_types &&
    (p.tok.kind == T_LT ||
    (p.tok.kind == T_LPAREN && ts_is_arrow_start(p, from, false))) {
    let first_ref = ref_count(p)
    let first_scope = scope_count(p)
    let first_func = func_count(p)
    return ts_arrow(
      p,
      false,
      p.tok.kind == T_LT,
      from,
      first_ref,
      first_scope,
      first_func,
    )
  } else if p.tok.kind == T_LPAREN {
    left = paren(p, true)
    let ln = p.nodes[left.reinterpret_as_int()]
    if ln.op == Op::Arrow && ln.flags == 0 {
      return left
    }
    left = postfix(p, left)
  } else {
    left = unary(p, 0)
  }
  if p.tok.kind <= T_ARROW && p.cover_err == NIL {
    return left
  }
  let whole = left
  if binary_prec(p) != 0 {
    left = binary(p, left, 0)
  }
  if p.tok.kind == T_QUESTION {
    return conditional(p, left)
  }
  if p.tok.kind >= T_ASSIGN && p.tok.kind <= T_NULLISH_A {
    return assignment(p, left)
  }
  if p.cover_err != NIL {
    let op = p.nodes[left.reinterpret_as_int()].op
    if left != whole || (op != Op::Object && op != Op::Array) {
      raise cover_fault(p)
    }
  }
  left
}

///|
fn conditional(p : Parser, test_ : UInt32) -> UInt32 raise Bad {
  if p.cover_err != NIL {
    raise cover_fault(p)
  }
  let pos = p.tok.from
  next_token(p)
  let no_in = p.cx.no_in
  p.cx.no_in = false
  let prev_cond = p.cond_yes
  p.cond_yes = p.tok.from
  let yes = assign(p)
  p.cond_yes = prev_cond
  p.cx.no_in = no_in
  expect(p, T_COLON)
  let no = assign(p)
  add(p, Op::Cond, 0, test_, yes, no, pos)
}

///|
fn assignment(p : Parser, left : UInt32) -> UInt32 raise Bad {
  let kind = p.tok.kind
  let pos = p.tok.from
  let n = p.nodes[left.reinterpret_as_int()]
  if kind == T_ASSIGN && (n.op == Op::Array || n.op == Op::Object) {
    to_pattern(p, left, B_ASSIGN)
    p.cover_err = NIL
  } else {
    if p.cover_err != NIL {
      raise cover_fault(p)
    }
    // Browser compatibility for ordinary and arithmetic assignments only
    // in sloppy mode (Annex B.3.8). Optional chains, logical assignment,
    // strict mode, and patterns stay early errors.
    if !(is_web_compat_call(p, left) && kind < T_LAND_A) {
      simple_target(p, left, "Invalid left-hand side in assignment")
    }
  }
  next_token(p)
  let right = assign(p)
  let op = if kind == T_ASSIGN {
    Op::Assign
  } else if kind == T_LAND_A {
    Op::AssignAnd
  } else if kind == T_LOR_A {
    Op::AssignOr
  } else if kind == T_NULLISH_A {
    Op::AssignCoalesce
  } else {
    Op::AssignOp
  }
  add(p, op, binary_table[kind].to_uint16(), left, right, 0U, pos)
}

///|
/// Annex B.3.8: in non-strict mode, `CallExpression` (excluding optional chains,
/// tagged templates, `super()`, and `import()`) has AssignmentTargetType `web-compat`.
fn is_web_compat_call(p : Parser, e : UInt32) -> Bool {
  p.options.web_compat &&
  !p.cx.strict &&
  p.nodes[e.reinterpret_as_int()].op == Op::Call
}

///|
/// Refuses what can't be assigned to, and marks a name as written.
fn simple_target(p : Parser, e : UInt32, msg : String) -> Unit raise Bad {
  let n = p.nodes[e.reinterpret_as_int()]
  match n.op {
    Ident => {
      if n.a < N_SPECIAL_END {
        check_name(p, n.a, n.pos, true)
      }
      p.refs[n.b.reinterpret_as_int()].write = true
    }
    Member | Index | Private => ()
    _ => raise fault(p, n.pos, msg)
  }
}

///|
fn yield_expression(p : Parser) -> UInt32 raise Bad {
  let pos = p.tok.from
  if p.tok.esc {
    raise fault(p, pos, "Keyword must not contain escaped characters")
  }
  if p.cx.in_params {
    raise fault(p, pos, "Yield expression not allowed in formal parameter")
  }
  p.last_yield = pos + 1U
  next_token(p)
  if !p.tok.nl {
    if p.tok.kind == T_MUL {
      next_token(p)
      let e = assign(p)
      return add(p, Op::YieldStar, 0, e, 0U, 0U, pos)
    }
    if p.tok.kind > T_ARROW && p.tok.kind != K_IN && p.tok.kind != T_QUESTION {
      let e = assign(p)
      return add(p, Op::Yield, 0, e, 0U, 0U, pos)
    }
  }
  add(p, Op::Yield, 0, NIL, 0U, 0U, pos)
}

///|
fn binary_prec(p : Parser) -> Int {
  let prec = prec_table[p.tok.kind]
  if prec != 0 {
    return prec
  }
  if p.options.strip_types &&
    !p.tok.nl &&
    (at_word(p, N_AS) || at_ts_word(p, b"satisfies")) {
    return 8
  }
  0
}

///|
/// Binary operators that bind tighter than `min`, with `left` read already.
fn binary(p : Parser, first : UInt32, min : Int) -> UInt32 raise Bad {
  let mut left = first
  while true {
    let kind = p.tok.kind
    let prec = binary_prec(p)
    if prec <= min || (kind == K_IN && p.cx.no_in) {
      return left
    }
    if p.cover_err != NIL {
      raise cover_fault(p)
    }
    if p.options.strip_types && kind == T_NAME {
      let is_as = p.tok.val == N_AS
      next_token(p)
      if is_as && p.tok.kind == K_CONST {
        next_token(p)
      } else {
        ts_skip_type(p)
      }
      continue
    }
    let pos = p.tok.from
    next_token(p)
    let mut right = unary(p, prec)
    let next = binary_prec(p)
    if next > prec {
      deeper(p)
      right = binary(p, right, prec)
      p.depth -= 1U
    } else if kind == T_EXP && p.tok.kind == T_EXP {
      deeper(p)
      right = binary(p, right, prec - 1)
      p.depth -= 1U
    }
    if kind > T_LAND {
      left = add(
        p,
        Op::Binary,
        binary_table[kind].to_uint16(),
        left,
        right,
        0U,
        pos,
      )
    } else if kind == T_NULLISH {
      if is_logical(p, left) || is_logical(p, right) {
        raise mixed_coalesce(p, pos)
      }
      left = add(p, Op::Coalesce, 0, left, right, 0U, pos)
    } else {
      if kind == T_LOR && (is_coalesce(p, left) || is_coalesce(p, right)) {
        raise mixed_coalesce(p, pos)
      }
      left = add(
        p,
        if kind == T_LAND { Op::And } else { Op::Or },
        0,
        left,
        right,
        0U,
        pos,
      )
    }
  }
  left
}

///|
fn mixed_coalesce(p : Parser, pos : UInt32) -> Bad {
  fault(p, pos, "'??' can't be mixed with '||' or '&&' without parentheses")
}

///|
fn is_logical(p : Parser, e : UInt32) -> Bool {
  let n = p.nodes[e.reinterpret_as_int()]
  (n.op == Op::And || n.op == Op::Or) && (n.flags & F_PAREN) == 0
}

///|
fn is_coalesce(p : Parser, e : UInt32) -> Bool {
  let n = p.nodes[e.reinterpret_as_int()]
  n.op == Op::Coalesce && (n.flags & F_PAREN) == 0
}

///|
/// A unary expression, as the operand of an operator of binding power `prec`, or 0.
fn unary(p : Parser, prec : Int) -> UInt32 raise Bad {
  let kind = p.tok.kind
  let pos = p.tok.from
  let mut op = Unary::Neg
  if kind == T_NAME {
    if p.tok.val != N_AWAIT || !p.cx.is_async {
      let e = primary(p)
      return postfix(p, e)
    }
    return await_expression(p)
  } else if kind == T_NOT {
    op = Unary::Not
  } else if kind == T_SUB {
    op = Unary::Neg
  } else if kind == T_ADD {
    op = Unary::Plus
  } else if kind == T_TILDE {
    op = Unary::BitNot
  } else if kind == K_TYPEOF {
    op = Unary::Typeof
  } else if kind == K_VOID {
    op = Unary::Void
  } else if kind == K_DELETE {
    op = Unary::Delete
  } else if kind == T_INC || kind == T_DEC {
    next_token(p)
    deeper(p)
    let e = unary(p, 13)
    p.depth -= 1U
    if !is_web_compat_call(p, e) {
      simple_target(
        p,
        e,
        "Invalid left-hand side expression in prefix operation",
      )
    }
    let flags : UInt16 = if kind == T_DEC {
      F_PREFIX | F_DEC
    } else {
      F_PREFIX
    }
    return add(p, Op::Update, flags, e, 0U, 0U, pos)
  } else if kind == T_PRIVATE {
    // `#x in obj`
    let name = p.tok.val
    next_token(p)
    if p.tok.kind != K_IN || p.cx.no_in || prec >= 8 {
      raise unexpected(p)
    }
    let r = add_ref(p, name)
    next_token(p)
    deeper(p)
    let first = unary(p, 8)
    let right = binary(p, first, 8)
    p.depth -= 1U
    return add(p, Op::PrivateIn, 0, name, right, r, pos)
  } else {
    let e = primary(p)
    return postfix(p, e)
  }
  next_token(p)
  deeper(p)
  let e = unary(p, 13)
  p.depth -= 1U
  if p.tok.kind == T_EXP {
    raise fault(
      p,
      pos,
      "Unary operator used immediately before exponentiation expression. Parenthesis must be used to disambiguate operator precedence",
    )
  }
  if op == Unary::Delete {
    let n = p.nodes[e.reinterpret_as_int()]
    if p.cx.strict && n.op == Op::Ident {
      raise fault(
        p,
        n.pos,
        "Delete of an unqualified identifier in strict mode.",
      )
    }
    if ends_private(p, e) {
      raise fault(p, n.pos, "Private fields can not be deleted")
    }
  }
  add(p, Op::Unary, unary_code(op), e, 0U, 0U, pos)
}

///|
fn unary_code(op : Unary) -> UInt16 {
  match op {
    Neg => 0
    Plus => 1
    Not => 2
    BitNot => 3
    Typeof => 4
    Void => 5
    Delete => 6
  }
}

///|
fn ends_private(p : Parser, e : UInt32) -> Bool {
  let n = p.nodes[e.reinterpret_as_int()]
  if n.op == Op::Chain {
    return p.nodes[n.a.reinterpret_as_int()].op == Op::Private
  }
  n.op == Op::Private
}

///|
fn await_expression(p : Parser) -> UInt32 raise Bad {
  let pos = p.tok.from
  if p.tok.esc {
    raise fault(p, pos, "Keyword must not contain escaped characters")
  }
  if p.cx.in_params {
    raise fault(
      p,
      pos,
      "Illegal await-expression in formal parameters of async function",
    )
  }
  p.last_await = pos + 1U
  if p.cx.func == 0U {
    p.has_top_await = true
  }
  next_token(p)
  deeper(p)
  let e = unary(p, 13)
  p.depth -= 1U
  if p.tok.kind == T_EXP {
    raise fault(
      p,
      pos,
      "Unary operator used immediately before exponentiation expression. Parenthesis must be used to disambiguate operator precedence",
    )
  }
  add(p, Op::Await, 0, e, 0U, 0U, pos)
}

///|
/// All suffixes start in one short range of the token table.
fn postfix(p : Parser, e : UInt32) -> UInt32 raise Bad {
  if (p.tok.kind < T_LPAREN || p.tok.kind > T_BACKTICK) &&
    !(p.options.strip_types && ts_at_lt(p)) {
    return e
  }
  let s = suffix(p, e, true)
  update_suffix(p, s)
}

///|
/// `++` or `--` after `e`.
fn update_suffix(p : Parser, e : UInt32) -> UInt32 raise Bad {
  if (p.tok.kind != T_INC && p.tok.kind != T_DEC) || p.tok.nl {
    return e
  }
  let pos = p.tok.from
  if !is_web_compat_call(p, e) {
    simple_target(
      p,
      e,
      "Invalid left-hand side expression in postfix operation",
    )
  }
  let flags : UInt16 = if p.tok.kind == T_DEC { F_DEC } else { 0 }
  next_token(p)
  add(p, Op::Update, flags, e, 0U, 0U, pos)
}

///|
/// `.x`, `[x]`, `(x)`, `?.` and templates after `first`. Without `calls`, stops at a `(`.
fn suffix(p : Parser, first : UInt32, calls : Bool) -> UInt32 raise Bad {
  let mut e = first
  let mut chained = false
  while true {
    let kind = p.tok.kind
    if kind == T_DOT {
      next_token(p)
      e = member_expr(p, e, 0)
    } else if kind == T_LPAREN {
      if !calls {
        return e
      }
      e = call(p, e, 0)
    } else if kind == T_LBRACK {
      e = index_expr(p, e, 0)
    } else if kind == T_OPTDOT {
      if !calls {
        raise fault(p, p.tok.from, "Invalid optional chain from new expression")
      }
      chained = true
      next_token(p)
      if p.options.strip_types && ts_at_lt(p) {
        ts_skip_type_args(p)
        if p.tok.kind != T_LPAREN {
          raise unexpected(p)
        }
      }
      if p.tok.kind == T_LPAREN {
        e = call(p, e, F_OPTIONAL)
      } else if p.tok.kind == T_LBRACK {
        e = index_expr(p, e, F_OPTIONAL)
      } else {
        e = member_expr(p, e, F_OPTIONAL)
      }
    } else if kind == T_BACKTICK {
      if chained {
        raise fault(p, p.tok.from, "Invalid tagged template on optional chain")
      }
      let pos = p.nodes[e.reinterpret_as_int()].pos
      let t = template(p, true)
      e = add(p, Op::Tagged, 0, e, t, 0U, pos)
    } else if p.options.strip_types && kind == T_NOT && !p.tok.nl {
      next_token(p)
    } else if p.options.strip_types &&
      ts_at_lt(p) &&
      ts_try_suffix_type_args(p, calls) {
      continue
    } else {
      if !chained {
        return e
      }
      return add(p, Op::Chain, 0, e, 0U, 0U, p.nodes[e.reinterpret_as_int()].pos)
    }
  }
  e
}

///|
fn member_expr(p : Parser, e : UInt32, flags : UInt16) -> UInt32 raise Bad {
  let pos = p.tok.from
  if p.tok.kind == T_PRIVATE {
    if p.nodes[e.reinterpret_as_int()].op == Op::Super {
      raise fault(p, pos, "Unexpected private field")
    }
    let name = p.tok.val
    let r = add_ref(p, name)
    next_token(p)
    return add(p, Op::Private, flags, e, name, r, pos)
  }
  if !is_word(p.tok.kind) {
    raise unexpected(p)
  }
  let name = word(p)
  next_token(p)
  add(p, Op::Member, flags, e, name, 0U, pos)
}

///|
fn index_expr(p : Parser, e : UInt32, flags : UInt16) -> UInt32 raise Bad {
  let pos = p.tok.from
  let no_in = p.cx.no_in
  p.cx.no_in = false
  if p.cover_err != NIL {
    raise cover_fault(p)
  }
  next_token(p)
  let key = expression(p)
  p.cx.no_in = no_in
  expect(p, T_RBRACK)
  add(p, Op::Index, flags, e, key, 0U, pos)
}

///|
fn call(p : Parser, callee : UInt32, more : UInt16) -> UInt32 raise Bad {
  if p.cover_err != NIL {
    raise cover_fault(p)
  }
  let base = p.tmp.length()
  let n = p.nodes[callee.reinterpret_as_int()]
  let mut flags = more
  if n.op == Op::Ident && n.a == N_EVAL && flags == 0 {
    flags = flags | F_EVAL
    p.last_eval = n.b
    if !p.cx.strict {
      p.sloppy_evals.push(n.b)
    }
  }
  arguments(p)
  if p.cover_err != NIL {
    raise cover_fault(p)
  }
  let args = list_from(p, base)
  if n.op == Op::Super {
    return add(p, Op::SuperCall, 0, args, callee, 0U, n.pos)
  }
  add(p, Op::Call, flags, callee, args, 0U, n.pos)
}

///|
/// `(a, ...b)`, pushed on `p.tmp`. May leave `p.cover_err` set, for `async (...) =>`.
fn arguments(p : Parser) -> Unit raise Bad {
  let no_in = p.cx.no_in
  p.cx.no_in = false
  let mut cover = NIL
  next_token(p)
  while p.tok.kind != T_RPAREN {
    let spread = p.tok.kind == T_ELLIPSIS
    let pos = p.tok.from
    if spread {
      next_token(p)
    }
    let mut e = assign_or_pattern(p)
    if p.cover_err != NIL {
      if cover == NIL {
        cover = p.cover_err
      }
      p.cover_err = NIL
    }
    // A comma after a spread is fine in a call and not in parameters.
    if spread {
      let sp_flags : UInt16 = if p.tok.kind == T_COMMA { F_COMMA } else { 0 }
      e = add(p, Op::Spread, sp_flags, e, 0U, 0U, pos)
    }
    p.tmp.push(e)
    if p.tok.kind != T_COMMA {
      break
    }
    next_token(p)
  }
  p.cx.no_in = no_in
  if p.tok.kind != T_RPAREN {
    raise fault(p, p.tok.from, "missing ) after argument list")
  }
  p.cover_err = cover
  next_token(p)
}

///|
/// On a `Spread` while it may become a rest element: something follows it.
const F_COMMA : UInt16 = 0x4000

///|
fn new_expression(p : Parser) -> UInt32 raise Bad {
  let pos = p.tok.from
  next_token(p)
  if p.tok.kind == T_DOT {
    next_token(p)
    if !at_word(p, N_TARGET) {
      raise unexpected(p)
    }
    if !p.cx.new_target {
      raise fault(p, pos, "new.target expression is not allowed here")
    }
    next_token(p)
    let r = add_ref(p, N_NEW_TARGET)
    return add(p, Op::NewTarget, 0, 0U, r, 0U, pos)
  }
  deeper(p)
  let mut callee = if p.tok.kind == K_NEW {
    new_expression(p)
  } else {
    if p.tok.kind == K_SUPER && peek(p).kind == T_LPAREN {
      raise fault(p, p.tok.from, "Cannot construct super directly")
    }
    primary(p)
  }
  let cn = p.nodes[callee.reinterpret_as_int()]
  if cn.op == Op::ImportCall && (cn.flags & F_PAREN) == 0 {
    raise fault(p, pos, "Cannot use new with import")
  }
  callee = suffix(p, callee, false)
  if p.cover_err != NIL {
    raise cover_fault(p)
  }
  p.depth -= 1U
  let base = p.tmp.length()
  if p.tok.kind == T_LPAREN {
    arguments(p)
  }
  if p.cover_err != NIL {
    raise cover_fault(p)
  }
  let args = list_from(p, base)
  add(p, Op::New, 0, callee, args, 0U, pos)
}

///|
fn primary(p : Parser) -> UInt32 raise Bad {
  let kind = p.tok.kind
  let pos = p.tok.from
  if kind == T_NAME {
    let name = p.tok.val
    let esc = p.tok.esc
    next_token(p)
    if name == N_ASYNC && p.tok.kind == K_FUNCTION && !p.tok.nl && !esc {
      return function_expression(p, true, pos)
    }
    return ident(p, name, pos)
  }
  if kind == T_NUM {
    let ix = p.nums.length().reinterpret_as_uint()
    p.nums.push(p.tok.num)
    next_token(p)
    return add(p, Op::Num, 0, ix, 0U, 0U, pos)
  }
  if kind == T_STR || kind == T_BIGINT {
    let s = p.tok.val
    next_token(p)
    return add(
      p,
      if kind == T_STR { Op::Str } else { Op::BigInt },
      0,
      s,
      0U,
      0U,
      pos,
    )
  }
  if kind == T_LPAREN {
    return paren(p, false)
  }
  if kind == T_LBRACE {
    return object_literal(p)
  }
  if kind == T_LBRACK {
    return array_literal(p)
  }
  if kind == T_BACKTICK {
    return template(p, false)
  }
  if kind == T_DIV || kind == T_DIV_A {
    let r = regex_token(p)
    check_regex(p, r)
    next_token(p)
    return add(p, Op::Regex, 0, r.pattern, r.flags, 0U, pos)
  }
  match kind {
    K_FUNCTION => function_expression(p, false, pos)
    K_THIS => {
      next_token(p)
      this_expr(p, pos)
    }
    K_NULL => word_node(p, Op::Null, pos)
    K_TRUE => word_node(p, Op::True, pos)
    K_FALSE => word_node(p, Op::False, pos)
    K_NEW => new_expression(p)
    K_CLASS => class_expression(p)
    K_SUPER => super_expression(p)
    K_IMPORT => import_expression(p)
    _ => raise unexpected(p)
  }
}

///|
fn word_node(p : Parser, op : Op, pos : UInt32) -> UInt32 raise Bad {
  next_token(p)
  add(p, op, 0, 0U, 0U, 0U, pos)
}

///|
fn this_expr(p : Parser, pos : UInt32) -> UInt32 {
  let r = this_ref(p)
  add(p, Op::This, 0, 0U, r, 0U, pos)
}

///|
/// Don't share across a possible arrow parameter boundary.
fn this_ref(p : Parser) -> UInt32 {
  add_ref(p, N_THIS)
}

///|
fn super_expression(p : Parser) -> UInt32 raise Bad {
  let pos = p.tok.from
  next_token(p)
  let mut r = NIL
  if p.tok.kind == T_LPAREN {
    if !p.cx.super_call {
      raise fault(p, pos, "'super' keyword unexpected here")
    }
    r = add_ref(p, N_NEW_TARGET)
  } else if !p.cx.super_property ||
    (p.tok.kind != T_DOT && p.tok.kind != T_LBRACK) {
    raise fault(p, pos, "'super' keyword unexpected here")
  }
  let t = this_ref(p)
  let callee = add_ref(p, N_CALLEE)
  add(p, Op::Super, 0, t, callee, r, pos)
}

///|
/// `import(x)` or `import.meta`.
fn import_expression(p : Parser) -> UInt32 raise Bad {
  let pos = p.tok.from
  next_token(p)
  let mut phase : UInt16 = 0
  if p.tok.kind == T_DOT {
    next_token(p)
    if at_word(p, N_META) {
      if !p.is_module {
        raise fault(p, pos, "Cannot use 'import.meta' outside a module")
      }
      next_token(p)
      return add(p, Op::ImportMeta, 0, 0U, 0U, 0U, pos)
    }
    if at_word(p, N_SOURCE) {
      phase = F_SOURCE
    } else if at_word(p, N_DEFER) {
      phase = F_DEFER
    } else {
      raise unexpected(p)
    }
    next_token(p)
  }
  let no_in = p.cx.no_in
  p.cx.no_in = false
  expect(p, T_LPAREN)
  let specifier = assign(p)
  let mut options = NIL
  if eat(p, T_COMMA) && p.tok.kind != T_RPAREN {
    options = assign(p)
    ignore(eat(p, T_COMMA))
  }
  p.cx.no_in = no_in
  expect(p, T_RPAREN)
  add(p, Op::ImportCall, phase, specifier, options, 0U, pos)
}

///|
/// `( ... )`, or with `arrow` allowed, a whole arrow function.
fn paren(p : Parser, arrow : Bool) -> UInt32 raise Bad {
  let from = p.tok.from
  let first_ref = ref_count(p)
  let first_scope = scope_count(p)
  let first_func = func_count(p)
  let base = p.tmp.length()
  let no_in = p.cx.no_in
  p.cx.no_in = false
  let mut cover = NIL
  // Where only an arrow function's parameters may be: after a rest, a last comma, or in `()`.
  let mut only_params = NIL
  next_token(p)
  while true {
    if p.tok.kind == T_RPAREN {
      only_params = p.tok.from
      break
    }
    if p.tok.kind == T_ELLIPSIS {
      only_params = p.tok.from
      next_token(p)
      let target = binding_target(p, B_LATER)
      let rest = add(p, Op::PatRest, 0, target, 0U, 0U, only_params)
      p.tmp.push(rest)
      if p.tok.kind != T_RPAREN {
        raise unexpected(p)
      }
      break
    }
    let e = assign_or_pattern(p)
    if p.cover_err != NIL {
      if cover == NIL {
        cover = p.cover_err
      }
      p.cover_err = NIL
    }
    p.tmp.push(e)
    if p.tok.kind != T_COMMA {
      break
    }
    next_token(p)
  }
  p.cx.no_in = no_in
  expect(p, T_RPAREN)
  if p.tok.kind == T_ARROW && !p.tok.nl && arrow {
    return arrow_rest(p, false, from, first_ref, first_scope, first_func, base)
  }
  if only_params != NIL {
    if p.tok.kind == T_ARROW {
      raise unexpected(p)
    }
    raise fault(p, only_params, "Unexpected token in parentheses")
  }
  if cover != NIL {
    p.cover_err = cover
    raise cover_fault(p)
  }
  if p.tmp.length() == base + 1 {
    let e = p.tmp[base]
    p.tmp.truncate(base)
    let ei = e.reinterpret_as_int()
    let op = p.nodes[ei].op
    if op != Op::Binary && op != Op::Unary && op != Op::AssignOp {
      p.nodes[ei].flags = p.nodes[ei].flags | F_PAREN
    }
    return e
  }
  let l = list_from(p, base)
  add(p, Op::Seq, 0, l, 0U, 0U, from)
}

///|
fn array_literal(p : Parser) -> UInt32 raise Bad {
  let pos = p.tok.from
  let base = p.tmp.length()
  let no_in = p.cx.no_in
  p.cx.no_in = false
  let mut cover = NIL
  next_token(p)
  while p.tok.kind != T_RBRACK {
    if p.tok.kind == T_COMMA {
      p.tmp.push(NIL)
      next_token(p)
      continue
    }
    let spread = p.tok.kind == T_ELLIPSIS
    let at = p.tok.from
    if spread {
      next_token(p)
    }
    let mut e = assign_or_pattern(p)
    if p.cover_err != NIL {
      if cover == NIL {
        cover = p.cover_err
      }
      p.cover_err = NIL
    }
    if spread {
      let sp_flags : UInt16 = if p.tok.kind == T_COMMA { F_COMMA } else { 0 }
      e = add(p, Op::Spread, sp_flags, e, 0U, 0U, at)
    }
    p.tmp.push(e)
    if p.tok.kind != T_COMMA {
      break
    }
    next_token(p)
  }
  p.cx.no_in = no_in
  expect(p, T_RBRACK)
  p.cover_err = cover
  let l = list_from(p, base)
  add(p, Op::Array, 0, l, 0U, 0U, pos)
}

///|
/// The template whose backtick is the token at hand.
fn template(p : Parser, tagged : Bool) -> UInt32 raise Bad {
  let pos = p.tok.from
  let no_in = p.cx.no_in
  p.cx.no_in = false
  // Cooked, raw and expression take turns on the stack.
  let base = p.tmp.length()
  let mut at = pos.reinterpret_as_int() + 1
  while true {
    let t = template_part(p, at)
    if t.cooked == NIL && !tagged {
      raise fault(p, t.bad_at, "Invalid escape sequence in template")
    }
    p.tmp.push(t.cooked)
    p.tmp.push(t.raw)
    if t.last {
      break
    }
    next_token(p)
    let e = expression(p)
    p.tmp.push(e)
    if p.tok.kind != T_RBRACE {
      raise unexpected(p)
    }
    at = p.tok.from.reinterpret_as_int() + 1
  }
  p.cx.no_in = no_in
  next_token(p)
  let n = (p.tmp.length() - base + 1) / 3
  let cooked = p.lists.length().reinterpret_as_uint()
  p.lists.push(n.reinterpret_as_uint())
  for i in 0..<n {
    p.lists.push(p.tmp[base + i * 3])
  }
  let raw = p.lists.length().reinterpret_as_uint()
  p.lists.push(n.reinterpret_as_uint())
  for i in 0..<n {
    p.lists.push(p.tmp[base + i * 3 + 1])
  }
  let exprs = p.lists.length().reinterpret_as_uint()
  p.lists.push((n - 1).reinterpret_as_uint())
  for i in 1..<n {
    p.lists.push(p.tmp[base + i * 3 - 1])
  }
  p.tmp.truncate(base)
  add(p, Op::Template, 0, cooked, raw, exprs, pos)
}

// -- Objects --------------------------------------------------------------------------------------

///|
priv struct Key {
  mut node : UInt32
  computed : Bool
  /// S of a plain name or string, or NIL.
  mut name : UInt32
}

///|
/// A property name. Leaves the token after it.
fn property_key(p : Parser) -> Key raise Bad {
  let pos = p.tok.from
  let kind = p.tok.kind
  if is_word(kind) || kind == T_STR {
    let name = word(p)
    next_token(p)
    let node = add(p, Op::Str, 0, name, 0U, 0U, pos)
    return { node, computed: false, name }
  }
  if kind == T_NUM || kind == T_BIGINT {
    let node = primary(p)
    return { node, computed: false, name: NIL }
  }
  if kind == T_LBRACK {
    let no_in = p.cx.no_in
    p.cx.no_in = false
    next_token(p)
    let node = assign(p)
    p.cx.no_in = no_in
    expect(p, T_RBRACK)
    return { node, computed: true, name: NIL }
  }
  raise unexpected(p)
}

///|
/// Whether the token ends a property that is just a name, so a `get` before it was that name.
fn ends_name(kind : Int) -> Bool {
  kind == T_COMMA ||
  kind == T_COLON ||
  kind == T_LPAREN ||
  kind == T_RBRACE ||
  kind == T_ASSIGN
}

///|
fn object_literal(p : Parser) -> UInt32 raise Bad {
  let pos = p.tok.from
  let base = p.tmp.length()
  let no_in = p.cx.no_in
  p.cx.no_in = false
  let mut cover = NIL
  let mut has_proto = false
  let mut cover_proto = false
  next_token(p)
  while p.tok.kind != T_RBRACE {
    let at = p.tok.from
    let kind = p.tok.kind
    if kind == T_ELLIPSIS {
      next_token(p)
      let e = assign_or_pattern(p)
      if p.cover_err != NIL {
        if cover == NIL {
          cover = p.cover_err
        }
        p.cover_err = NIL
      }
      let sp_flags : UInt16 = if p.tok.kind == T_COMMA { F_COMMA } else { 0 }
      let s = add(p, Op::Spread, sp_flags, e, 0U, 0U, at)
      p.tmp.push(s)
    } else {
      let name = p.tok.val
      let esc = p.tok.esc
      let mut is_async = false
      let mut is_generator = false
      let mut accessor : UInt16 = 0
      let mut key : Key = { node: 0U, computed: false, name: NIL }
      if kind == T_NAME {
        next_token(p)
        if name >= N_ASYNC &&
          name <= N_SET &&
          name != N_OF &&
          !esc &&
          !ends_name(p.tok.kind) &&
          !(p.options.strip_types && p.tok.kind == T_LT) {
          if name == N_ASYNC {
            if p.tok.nl {
              raise unexpected(p)
            }
            is_async = true
          } else {
            accessor = if name == N_GET { F_GETTER } else { F_SETTER }
          }
        } else {
          key.name = name
          key.node = add(p, Op::Str, 0, name, 0U, 0U, at)
        }
      }
      if accessor == 0 && p.tok.kind == T_MUL && (is_async || kind == T_MUL) {
        is_generator = true
        next_token(p)
      }
      if kind != T_NAME || is_async || accessor != 0 {
        key = property_key(p)
      }
      let computed : UInt16 = if key.computed { F_COMPUTED } else { 0 }
      let prop = if p.tok.kind == T_LPAREN ||
        (p.options.strip_types && p.tok.kind == T_LT) ||
        is_async ||
        is_generator ||
        accessor != 0 {
        if p.options.strip_types && p.tok.kind == T_LT {
          ts_skip_type_params(p)
        }
        let fk = if accessor == F_GETTER {
          FuncKind::Getter
        } else if accessor == F_SETTER {
          FuncKind::Setter
        } else {
          FuncKind::Method
        }
        let f = function_rest(
          p,
          fk,
          key.name,
          at,
          is_async,
          is_generator,
          true,
          at,
        )
        let v = add(p, Op::Function, 0, f, 0U, 0U, at)
        let kind_flag : UInt16 = if accessor == 0 { F_METHOD } else { accessor }
        add(p, Op::Prop, computed | kind_flag, key.node, v, 0U, at)
      } else if p.tok.kind == T_COLON {
        next_token(p)
        let v = assign_or_pattern(p)
        if p.cover_err != NIL {
          if cover == NIL {
            cover = p.cover_err
          }
          p.cover_err = NIL
        }
        let mut flags = computed
        if key.name == N_PROTO {
          flags = flags | F_PROTO
          if has_proto && cover == NIL {
            cover = at
            cover_proto = true
          }
          has_proto = true
        }
        add(p, Op::Prop, flags, key.node, v, 0U, at)
      } else {
        // Shorthand: only an identifier can be one.
        if kind != T_NAME {
          raise unexpected(p)
        }
        let mut v = ident(p, name, at)
        if p.tok.kind == T_ASSIGN {
          if cover == NIL {
            cover = p.tok.from
          }
          let eq = p.tok.from
          next_token(p)
          let init = assign(p)
          v = add(p, Op::PatDefault, 0, v, init, 0U, eq)
        }
        add(p, Op::Prop, F_SHORTHAND, key.node, v, 0U, at)
      }
      p.tmp.push(prop)
    }
    if p.tok.kind != T_COMMA {
      break
    }
    next_token(p)
  }
  p.cx.no_in = no_in
  expect(p, T_RBRACE)
  p.cover_err = cover
  p.cover_proto = cover_proto
  let l = list_from(p, base)
  add(p, Op::Object, 0, l, 0U, 0U, pos)
}
