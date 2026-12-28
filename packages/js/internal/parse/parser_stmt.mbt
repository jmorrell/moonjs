// Statement lists allow declarations; single-statement positions do not.
// Ported from .upstream/blood-browser/pkg/engine/js/parser_stmt.blood.

///|
fn statement(p : Parser, decl : Bool) -> UInt32 raise Bad {
  deeper(p)
  let s = statement_inner(p, decl)
  p.depth -= 1U
  s
}

///|
fn statement_inner(p : Parser, decl : Bool) -> UInt32 raise Bad {
  let pos = p.tok.from
  let k = p.tok.kind
  if k == T_LBRACE {
    return block(p)
  }
  if k == K_IF {
    return if_stmt(p)
  }
  if k == K_FOR {
    return for_stmt(p)
  }
  if k == K_SWITCH {
    return switch_stmt(p)
  }
  if k == K_TRY {
    return try_stmt(p)
  }
  if k == K_FUNCTION || k == K_CLASS {
    if !decl {
      raise unexpected(p)
    }
    if k == K_FUNCTION {
      return function_declaration(p, false, pos, false)
    }
    return class_decl(p, false)
  }
  if p.options.strip_types {
    match ts_try_statement(p, decl) {
      Some(s) => return s
      None => ()
    }
  }
  if k == T_NAME {
    if at_word(p, N_ASYNC) {
      let t = peek(p)
      if t.kind == K_FUNCTION && !t.nl {
        if !decl {
          raise unexpected(p)
        }
        next_token(p)
        return function_declaration(p, true, pos, false)
      }
    }
    let c = p.src[p.at].to_int()
    if c == 58 ||
      ((c <= 32 || c >= 128 || c == 47 || c == 60) && peek(p).kind == T_COLON) {
      return labeled(p, decl)
    }
  }
  if k == K_VAR || k == K_CONST || k == T_NAME {
    let mut d = decl_start(p, false)
    if !decl && d == 1U && peek(p).kind != T_LBRACK {
      d = NIL
    }
    if d != NIL {
      if !decl && d != 0U {
        raise unexpected(p)
      }
      let node = variables(p, d, false)
      semicolon(p)
      return node
    }
  }
  if k == K_RETURN || k == K_THROW {
    if k == K_RETURN && !p.cx.can_return {
      raise fault(p, pos, "Illegal return statement")
    }
    next_token(p)
    let mut arg = NIL
    if k == K_THROW && p.tok.nl {
      raise fault(p, p.tok.from, "Line break after throw")
    }
    if k == K_THROW ||
      (
        !p.tok.nl &&
        p.tok.kind != T_SEMI &&
        p.tok.kind != T_EOF &&
        p.tok.kind != T_RBRACE
      ) {
      arg = expression(p)
    }
    semicolon(p)
    return add(
      p,
      if k == K_THROW { Op::Throw } else { Op::Return },
      0,
      arg,
      0U,
      0U,
      pos,
    )
  }
  if k == K_BREAK || k == K_CONTINUE {
    return jump(p)
  }
  if k == T_SEMI || k == K_DEBUGGER {
    next_token(p)
    if k == K_DEBUGGER {
      semicolon(p)
    }
    return add(
      p,
      if k == T_SEMI { Op::Empty } else { Op::Debugger },
      0,
      0U,
      0U,
      0U,
      pos,
    )
  }
  if k == K_WHILE || k == K_DO {
    next_token(p)
    if k == K_DO {
      let body = loop_body(p)
      expect(p, K_WHILE)
      let cond = condition(p)
      ignore(eat(p, T_SEMI))
      return add(p, Op::DoWhile, 0, body, cond, 0U, pos)
    }
    let cond = condition(p)
    let body = loop_body(p)
    return add(p, Op::While, 0, cond, body, 0U, pos)
  }
  if k == K_WITH {
    if p.cx.strict {
      raise fault(p, pos, "Strict mode code may not include a with statement")
    }
    next_token(p)
    let obj = condition(p)
    let sid = open_scope(p, ScopeKind::With)
    let body = statement(p, false)
    ignore(close_scope(p))
    return add(p, Op::With, 0, obj, body, sid, pos)
  }
  let e = expression(p)
  semicolon(p)
  add(p, Op::ExprStmt, 0, e, 0U, 0U, pos)
}

///|
fn condition(p : Parser) -> UInt32 raise Bad {
  expect(p, T_LPAREN)
  let test_ = expression(p)
  expect(p, T_RPAREN)
  test_
}

///|
fn block(p : Parser) -> UInt32 raise Bad {
  let pos = p.tok.from
  expect(p, T_LBRACE)
  let mut sid = open_scope(p, ScopeKind::Block)
  let list = statements(p, false)
  next_token(p)
  if !close_scope(p) {
    sid = NIL
  }
  add(p, Op::Block, 0, list, sid, 0U, pos)
}

///|
fn statements(p : Parser, cases : Bool) -> UInt32 raise Bad {
  let base = p.tmp.length()
  while p.tok.kind != T_RBRACE {
    if cases && (p.tok.kind == K_DEFAULT || p.tok.kind == K_CASE) {
      break
    }
    let s = statement(p, true)
    p.tmp.push(s)
  }
  list_from(p, base)
}

///|
/// Annex B: a function directly under an if behaves as if enclosed in braces.
fn branch(p : Parser) -> UInt32 raise Bad {
  if p.tok.kind != K_FUNCTION || p.cx.strict {
    return statement(p, false)
  }
  let pos = p.tok.from
  if peek(p).kind == T_MUL {
    raise unexpected(p)
  }
  let sid = open_scope(p, ScopeKind::Block)
  let s = function_declaration(p, false, pos, false)
  ignore(close_scope(p))
  let base = p.tmp.length()
  p.tmp.push(s)
  let list = list_from(p, base)
  add(p, Op::Block, 0, list, sid, 0U, pos)
}

///|
fn if_stmt(p : Parser) -> UInt32 raise Bad {
  let mut root = NIL
  let mut prev = NIL
  while true {
    let pos = p.tok.from
    next_token(p)
    let test_ = condition(p)
    let yes = branch(p)
    let node = add(p, Op::If, 0, test_, yes, NIL, pos)
    if prev == NIL {
      root = node
    } else {
      p.nodes[prev.reinterpret_as_int()].c = node
    }
    if !eat(p, K_ELSE) {
      break
    }
    if p.tok.kind != K_IF {
      let no = branch(p)
      p.nodes[node.reinterpret_as_int()].c = no
      break
    }
    prev = node
  }
  root
}

///|
fn labeled(p : Parser, decl : Bool) -> UInt32 raise Bad {
  let base = p.labels.length()
  let tmp = p.tmp.length()
  while true {
    deeper(p)
    let name = p.tok.val
    let pos = p.tok.from
    if name < N_EVAL {
      check_name(p, name, pos, false)
    }
    for i in p.cx.labels.reinterpret_as_int()..<p.labels.length() {
      if p.labels[i].name == name {
        raise fault(p, pos, "Duplicate label")
      }
    }
    p.labels.push({ name, is_loop: false })
    p.tmp.push(pos)
    next_token(p)
    next_token(p)
    if p.tok.kind != T_NAME || peek(p).kind != T_COLON {
      break
    }
  }
  if p.tok.kind == K_FOR || p.tok.kind == K_WHILE || p.tok.kind == K_DO {
    for i in base..<p.labels.length() {
      p.labels[i].is_loop = true
    }
  }
  let mut body = if decl &&
    p.tok.kind == K_FUNCTION &&
    !p.cx.strict &&
    peek(p).kind != T_MUL {
    function_declaration(p, false, p.tok.from, false)
  } else {
    statement(p, false)
  }
  while p.labels.length() > base {
    let i = p.labels.length() - 1
    let name = p.labels[i].name
    p.labels.truncate(i)
    body = add(p, Op::Labeled, 0, name, body, 0U, p.tmp[tmp + (i - base)])
    p.depth -= 1U
  }
  p.tmp.truncate(tmp)
  body
}

///|
fn jump(p : Parser) -> UInt32 raise Bad {
  let brk = p.tok.kind == K_BREAK
  let pos = p.tok.from
  next_token(p)
  let mut name = NIL
  if p.tok.kind == T_NAME && !p.tok.nl {
    name = p.tok.val
    if name < N_EVAL {
      check_name(p, name, p.tok.from, false)
    }
    let mut found = false
    for i in p.cx.labels.reinterpret_as_int()..<p.labels.length() {
      let label = p.labels[i]
      if label.name == name && (brk || label.is_loop) {
        found = true
      }
    }
    if !found {
      raise fault(p, p.tok.from, "Invalid jump label")
    }
    next_token(p)
  } else if !p.cx.in_loop && !(brk && p.cx.in_switch) {
    raise fault(p, pos, "Illegal break or continue statement")
  }
  semicolon(p)
  add(p, if brk { Op::Break } else { Op::Continue }, 0, name, 0U, 0U, pos)
}

///|
fn switch_stmt(p : Parser) -> UInt32 raise Bad {
  let pos = p.tok.from
  next_token(p)
  let value = condition(p)
  expect(p, T_LBRACE)
  let mut sid = open_scope(p, ScopeKind::Switch)
  let saved = p.cx.in_switch
  p.cx.in_switch = true
  let mut seen = false
  let base = p.tmp.length()
  while p.tok.kind != T_RBRACE {
    let at = p.tok.from
    let mut test_ = NIL
    if eat(p, K_DEFAULT) {
      if seen {
        raise fault(p, at, "Duplicate default clause")
      }
      seen = true
    } else {
      expect(p, K_CASE)
      test_ = expression(p)
    }
    expect(p, T_COLON)
    let body = statements(p, true)
    let arm = add(p, Op::Case, 0, test_, body, 0U, at)
    p.tmp.push(arm)
  }
  next_token(p)
  p.cx.in_switch = saved
  if !close_scope(p) {
    sid = NIL
  }
  let list = list_from(p, base)
  add(p, Op::Switch, 0, value, list, sid, pos)
}

///|
fn try_stmt(p : Parser) -> UInt32 raise Bad {
  let pos = p.tok.from
  next_token(p)
  let body = block(p)
  let mut handler = NIL
  let mut cleanup = NIL
  let at = p.tok.from
  if eat(p, K_CATCH) {
    let mut param = NIL
    let mut sid = NIL
    if eat(p, T_LPAREN) {
      sid = open_scope(p, ScopeKind::Catch)
      let first = p.bindings.length()
      param = binding_target(p, B_CATCH)
      if p.options.strip_types && p.tok.kind == T_COLON {
        ts_skip_type_annotation(p)
      }
      if p.nodes[param.reinterpret_as_int()].op != Op::Ident {
        for b in first..<p.bindings.length() {
          if p.bindings[b].scope == sid {
            p.binds[b].mark = 1U
          }
        }
        initialized(p, first, p.bindings.length())
      }
      expect(p, T_RPAREN)
    }
    let b = block(p)
    if sid != NIL {
      ignore(close_scope(p))
    }
    handler = add(p, Op::Catch, 0, param, b, sid, at)
  }
  if eat(p, K_FINALLY) {
    cleanup = block(p)
  }
  if handler == NIL && cleanup == NIL {
    raise fault(p, pos, "Missing catch or finally after try")
  }
  add(p, Op::Try, 0, body, handler, cleanup, pos)
}

///|
/// Returns the DeclKind tag, or NIL for an expression.
fn decl_start(p : Parser, head : Bool) -> UInt32 raise Bad {
  if p.tok.kind == K_VAR {
    return 0U
  }
  if p.tok.kind == K_CONST {
    return 2U
  }
  if at_word(p, N_LET) {
    let t = peek(p)
    if t.kind == T_NAME || t.kind == T_LBRACE || t.kind == T_LBRACK {
      return 1U
    }
  }
  let awaited = at_word(p, N_AWAIT) && p.cx.is_async
  if awaited || at_word(p, N_USING) {
    let save = p.tok.copy()
    let at = p.at
    let oct = p.octal_at
    if awaited {
      next_token(p)
    }
    let mut ok = false
    if at_word(p, N_USING) && (!awaited || !p.tok.nl) {
      next_token(p)
      ok = !p.tok.nl && p.tok.kind == T_NAME
      if ok && head && at_word(p, N_OF) {
        let t = peek(p)
        ok = t.kind == T_ASSIGN ||
          (awaited && t.kind == T_NAME && t.val == N_OF)
      }
    }
    p.tok = save
    p.at = at
    p.octal_at = oct
    if ok {
      return if awaited { 4U } else { 3U }
    }
  }
  NIL
}

///|
fn variables(p : Parser, d : UInt32, head : Bool) -> UInt32 raise Bad {
  let pos = p.tok.from
  if d >= 3U &&
    !head &&
    (
      (p.cx.scope == 0U && !p.is_module) ||
      p.scopes[p.cx.scope.reinterpret_as_int()].kind == ScopeKind::Switch
    ) {
    raise fault(p, pos, "using requires a block or module")
  }
  if d == 4U {
    if p.cx.func == 0U {
      p.has_top_await = true
    }
    next_token(p)
  }
  next_token(p)
  let base = p.tmp.length()
  let kind = if d == 0U { B_VAR } else if d == 1U { B_LET } else { B_CONST }
  while true {
    let at = p.tok.from
    let first = p.bindings.length()
    if d >= 3U && p.tok.kind != T_NAME {
      raise unexpected(p)
    }
    let pat = binding_target(p, kind)
    if p.options.strip_types {
      if p.nodes[pat.reinterpret_as_int()].op == Op::Ident &&
        !p.tok.nl &&
        p.tok.kind == T_NOT &&
        peek(p).kind == T_COLON {
        next_token(p)
      }
      if p.tok.kind == T_COLON {
        ts_skip_type_annotation(p)
      }
    }
    let mut init = NIL
    if eat(p, T_ASSIGN) {
      init = assign(p)
    } else if !head || (p.tok.kind != K_IN && !at_word(p, N_OF)) {
      if d >= 2U || p.nodes[pat.reinterpret_as_int()].op != Op::Ident {
        raise fault(p, at, "Missing initializer in declaration")
      }
      if d == 0U {
        p.refs[p.nodes[pat.reinterpret_as_int()].b.reinterpret_as_int()].write = false
      }
    }
    if d != 0U {
      initialized(p, first, p.bindings.length())
    }
    let item = add(p, Op::Declarator, 0, pat, init, 0U, at)
    p.tmp.push(item)
    if !eat(p, T_COMMA) {
      break
    }
  }
  let l = list_from(p, base)
  add(p, Op::VarDecl, d.to_uint16(), l, 0U, 0U, pos)
}

///|
fn loop_body(p : Parser) -> UInt32 raise Bad {
  let saved = p.cx.in_loop
  p.cx.in_loop = true
  let s = statement(p, false)
  p.cx.in_loop = saved
  s
}

///|
fn for_stmt(p : Parser) -> UInt32 raise Bad {
  let pos = p.tok.from
  next_token(p)
  let awaited = at_word(p, N_AWAIT) && p.cx.is_async
  if awaited {
    if p.cx.func == 0U {
      p.has_top_await = true
    }
    next_token(p)
  }
  expect(p, T_LPAREN)
  let at = p.tok.from
  let starts_let = at_word(p, N_LET)
  let starts_async = at_word(p, N_ASYNC)
  let d = decl_start(p, true)
  let first = p.bindings.length()
  let mut sid = NIL
  let mut init = NIL
  p.cx.no_in = true
  if d != NIL {
    if d != 0U {
      sid = open_scope(p, ScopeKind::For)
    }
    init = variables(p, d, true)
  } else if p.tok.kind != T_SEMI {
    init = assign_or_pattern(p)
    if p.tok.kind == T_COMMA {
      if p.cover_err != NIL {
        raise cover_fault(p)
      }
      init = sequence(p, init)
    }
  }
  p.cx.no_in = false
  let of = at_word(p, N_OF)
  if awaited && !of {
    raise unexpected(p)
  }
  let mut op = Op::For
  let mut h = NIL
  if of || p.tok.kind == K_IN {
    if init == NIL {
      raise unexpected(p)
    }
    op = if of { Op::ForOf } else { Op::ForIn }
    let n = p.nodes[init.reinterpret_as_int()]
    if d != NIL {
      let li = n.a.reinterpret_as_int()
      if p.lists[li] != 1U || (!of && d >= 3U) {
        raise unexpected(p)
      }
      let item = p.nodes[p.lists[li + 1].reinterpret_as_int()]
      if item.b != NIL &&
        (
          of ||
          d != 0U ||
          p.cx.strict ||
          p.nodes[item.a.reinterpret_as_int()].op != Op::Ident
        ) {
        raise fault(p, at, "Initializer not allowed in for-in/of declaration")
      }
    } else {
      if of &&
        (starts_let || (starts_async && !awaited && n.op == Op::Ident)) {
        raise unexpected(p)
      }
      if n.op == Op::Array || n.op == Op::Object {
        to_pattern(p, init, B_ASSIGN)
        p.cover_err = NIL
      } else {
        if p.cover_err != NIL {
          raise cover_fault(p)
        }
        if !is_web_compat_call(p, init) {
          simple_target(p, init, "Invalid for-in/of target")
        }
      }
    }
    next_token(p)
    let rhs = if of { assign(p) } else { expression(p) }
    if sid != NIL {
      initialized(p, first, p.bindings.length())
    }
    h = add(p, Op::ForInHead, 0, init, rhs, 0U, at)
  } else {
    if p.cover_err != NIL {
      raise cover_fault(p)
    }
    expect(p, T_SEMI)
    let mut test_ = NIL
    let mut step = NIL
    if p.tok.kind != T_SEMI {
      test_ = expression(p)
    }
    expect(p, T_SEMI)
    if p.tok.kind != T_RPAREN {
      step = expression(p)
    }
    h = add(p, Op::ForHead, 0, init, test_, step, at)
  }
  expect(p, T_RPAREN)
  let body = loop_body(p)
  if sid != NIL && !close_scope(p) {
    sid = NIL
  }
  add(p, op, if awaited { F_AWAIT } else { 0 }, h, body, sid, pos)
}
