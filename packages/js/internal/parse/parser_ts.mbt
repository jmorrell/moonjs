// Erasable TypeScript syntax skipping & disambiguation (opt-in via `Options.strip_types`).
// Erases type-only syntax directly during parsing with zero extra pass, zero AST/codegen
// changes, and exact original source byte offsets preserved for stack traces and errors.

///|
priv struct TsMark {
  at : Int
  tok : Token
  octal_at : UInt32
  err_msg : String
  err_pos : UInt32
  depth : UInt32
}

///|
fn ts_save(p : Parser) -> TsMark {
  {
    at: p.at,
    tok: p.tok.copy(),
    octal_at: p.octal_at,
    err_msg: p.err_msg,
    err_pos: p.err_pos,
    depth: p.depth,
  }
}

///|
fn ts_restore(p : Parser, m : TsMark) -> Unit {
  p.at = m.at
  p.tok = m.tok
  p.octal_at = m.octal_at
  p.err_msg = m.err_msg
  p.err_pos = m.err_pos
  p.depth = m.depth
}

///|
fn ts_is_fatal_err(msg : String) -> Bool {
  msg == "Execution step limit exceeded" ||
  msg == "Script exceeds memory limit"
}

///|
fn ts_charge(p : Parser, work : UInt64) -> Unit raise Bad {
  p.options.regex_work += work
  if p.options.regex_budget > 0UL &&
    p.options.regex_work >= p.options.regex_budget {
    raise fault(p, p.tok.from, "Execution step limit exceeded")
  }
}

///|
/// Charge speculative/type-skipping work proportional to bytes scanned so
/// rescanned large literals/strings cannot bypass `maxSteps`.
fn ts_tick(p : Parser) -> Unit raise Bad {
  let span = if p.tok.to > p.tok.prev_to {
    (p.tok.to - p.tok.prev_to).to_uint64()
  } else {
    0UL
  }
  ts_charge(p, 1UL + span / 8UL)
}

///|
/// Pure lookahead: runs `f`, always restores lexer state, and re-raises fatal budget errors.
fn ts_lookahead(p : Parser, f : (Parser) -> Bool raise Bad) -> Bool raise Bad {
  let m = ts_save(p)
  let ok = try {
    f(p)
  } catch {
    Bad =>
      if ts_is_fatal_err(p.err_msg) {
        p.depth = m.depth
        raise Bad
      } else {
        false
      }
  }
  ts_restore(p, m)
  ok
}

///|
fn tok_is_ts_word(p : Parser, tok : Token, lit : Bytes) -> Bool {
  tok.kind == T_NAME &&
  !tok.esc &&
  bytes_eq_lit(name_bytes(p, tok.val), lit)
}

///|
fn at_ts_word(p : Parser, lit : Bytes) -> Bool {
  tok_is_ts_word(p, p.tok, lit)
}

///|
fn ts_empty(p : Parser, pos : UInt32) -> UInt32 {
  add(p, Op::Empty, 0, 0U, 0U, 0U, pos)
}

///|
fn ts_at_gt(p : Parser) -> Bool {
  let k = p.tok.kind
  k == T_GT ||
  k == T_SHR ||
  k == T_USHR ||
  k == T_GE ||
  k == T_SHR_A ||
  k == T_USHR_A
}

///|
fn ts_at_lt(p : Parser) -> Bool {
  p.tok.kind == T_LT || p.tok.kind == T_SHL
}

///|
/// Consume one leading byte of a compound token (`>>`, `>>>`, `>=`, `>>=`, `>>>=`, `<<`)
/// by re-lexing from `from + 1` so follow-up tokens like `>===` or `<<T>` lex accurately.
fn ts_split_first_byte(p : Parser) -> Unit raise Bad {
  let next_at = p.tok.from.reinterpret_as_int() + 1
  p.tok.to = next_at.reinterpret_as_uint()
  p.at = next_at
  next_token(p)
}

///|
fn ts_consume_gt(p : Parser) -> Unit raise Bad {
  if p.tok.kind == T_GT {
    next_token(p)
  } else if ts_at_gt(p) {
    ts_split_first_byte(p)
  } else {
    raise unexpected(p)
  }
}

///|
fn ts_consume_lt(p : Parser) -> Unit raise Bad {
  if p.tok.kind == T_LT {
    next_token(p)
  } else if p.tok.kind == T_SHL {
    ts_split_first_byte(p)
  } else {
    raise unexpected(p)
  }
}

///|
/// Track TypeScript type-grammar recursion tightly (step 4 against MAX_DEPTH = 1200 -> 300
/// nested type levels max) so even unoptimized WasmGC debug stacks cannot overflow.
fn ts_deeper(p : Parser) -> Unit raise Bad {
  p.depth += 4U
  if p.depth > MAX_DEPTH {
    raise too_deep(p)
  }
}

///|
fn ts_shallower(p : Parser) -> Unit {
  p.depth -= 4U
}

// -- Balanced Token & Template Skipping -----------------------------------------------------------

///|
fn ts_prev_allows_regex(k : Int) -> Bool {
  !(k == T_NAME ||
  k == T_NUM ||
  k == T_BIGINT ||
  k == T_STR ||
  k == T_BACKTICK ||
  k == T_PRIVATE ||
  k == T_RPAREN ||
  k == T_RBRACK ||
  k == T_RBRACE ||
  k == T_INC ||
  k == T_DEC ||
  k == K_THIS ||
  k == K_TRUE ||
  k == K_FALSE ||
  k == K_NULL ||
  k == K_SUPER)
}

fn ts_unsupported(p : Parser, pos : UInt32, what : String) -> Bad {
  fault(p, pos, "TypeScript '\{what}' syntax is not supported in stripTypes mode")
}

///|
/// Skip a template literal starting at `T_BACKTICK` (accounting scanned bytes).
/// When `in_type` is true, `${...}` interpolations are parsed as TS types.
fn ts_skip_template(p : Parser, in_type : Bool) -> Unit raise Bad {
  ts_deeper(p)
  let mut at = p.tok.from.reinterpret_as_int() + 1
  while true {
    let t = template_part(p, at)
    let consumed = if p.at > at { (p.at - at).to_uint64() } else { 0UL }
    ts_charge(p, 1UL + consumed / 8UL)
    if t.last {
      break
    }
    next_token(p)
    if in_type {
      ts_skip_type(p)
    } else {
      ts_skip_group_inner(p, T_LBRACE, T_RBRACE, false)
    }
    if p.tok.kind != T_RBRACE {
      raise unexpected(p)
    }
    at = p.tok.from.reinterpret_as_int() + 1
  }
  ts_shallower(p)
  next_token(p)
}

///|
/// Skip one token inside a balanced scan, properly handling nested templates and regexes.
fn ts_skip_one_atom(p : Parser, prev : Int) -> Int raise Bad {
  let k = p.tok.kind
  if k == T_BACKTICK {
    ts_skip_template(p, false)
    return T_BACKTICK
  }
  if (k == T_DIV || k == T_DIV_A) && ts_prev_allows_regex(prev) {
    let start = p.tok.from
    ignore(regex_token(p))
    let rlen = if p.tok.to > start { (p.tok.to - start).to_uint64() } else { 0UL }
    ts_charge(p, 1UL + rlen / 8UL)
    next_token(p)
    return T_STR
  }
  next_token(p)
  k
}

///|
/// Skip balanced tokens inside an already-opened delimiter `(open, close)`.
/// When `consume_close` is true, consumes the matching `close` token.
fn ts_skip_group_inner(
  p : Parser,
  open : Int,
  close : Int,
  consume_close : Bool,
) -> Unit raise Bad {
  let mut depth : UInt32 = 1U
  let mut prev = open
  while p.tok.kind != T_EOF {
    ts_tick(p)
    let k = p.tok.kind
    if k == open {
      depth += 1U
      if p.depth + depth > MAX_DEPTH {
        raise too_deep(p)
      }
      prev = k
      next_token(p)
    } else if k == close {
      depth -= 1U
      if depth == 0U {
        if consume_close {
          next_token(p)
        }
        return
      }
      prev = k
      next_token(p)
    } else {
      prev = ts_skip_one_atom(p, prev)
    }
  }
  raise unexpected(p)
}

///|
fn ts_skip_group(p : Parser, open : Int, close : Int) -> Unit raise Bad {
  expect(p, open)
  ts_skip_group_inner(p, open, close, true)
}

// -- Full TypeScript Type Grammar -----------------------------------------------------------------

///|
fn ts_skip_type_annotation(p : Parser) -> Unit raise Bad {
  expect(p, T_COLON)
  ts_skip_type(p)
}

///|
/// Skip optional `?` and `: Type` on a function/arrow parameter when `strip_types` is on.
fn ts_opt_param_annotation(p : Parser) -> Unit raise Bad {
  if p.options.strip_types {
    ignore(eat(p, T_QUESTION))
    if p.tok.kind == T_COLON {
      ts_skip_type_annotation(p)
    }
  }
}

///|
fn ts_skip_return_type(p : Parser) -> Unit raise Bad {
  expect(p, T_COLON)
  ts_skip_return_type_body(p, true)
}

///|
/// Return type body after `:` or `=>`, including type predicates (`x is T`,
/// `this is T`, `asserts x`, `asserts x is T`, `asserts this is T`).
fn ts_skip_return_type_body(p : Parser, allow_cond : Bool) -> Unit raise Bad {
  if at_ts_word(p, b"asserts") {
    let next = peek(p)
    if !next.nl && (next.kind == K_THIS || next.kind == T_NAME) {
      next_token(p)
      next_token(p)
      if !p.tok.nl && at_ts_word(p, b"is") {
        next_token(p)
        ts_skip_type_impl(p, allow_cond)
      }
      return
    }
  }
  if p.tok.kind == K_THIS || p.tok.kind == T_NAME {
    let next = peek(p)
    if !next.nl && tok_is_ts_word(p, next, b"is") {
      next_token(p)
      next_token(p)
      ts_skip_type_impl(p, allow_cond)
      return
    }
  }
  ts_skip_type_impl(p, allow_cond)
}

///|
fn ts_skip_type(p : Parser) -> Unit raise Bad {
  ts_skip_type_impl(p, true)
}

///|
/// Bounded O(1)-style check matching TypeScript's `isStartOfFunctionType`:
/// after `(`, distinguishes function types `(...) => R` from parenthesized types
/// `(string | null)` without scanning the full paren group (eliminates cubic blowup
/// and supports parenthesized arrow return types like `(x: string): (string | null) => x`).
fn ts_is_func_type_paren(p : Parser) -> Bool raise Bad {
  ts_lookahead(p, (p) => {
    expect(p, T_LPAREN)
    let k = p.tok.kind
    if k == T_RPAREN {
      next_token(p)
      return p.tok.kind == T_ARROW
    }
    if k == T_ELLIPSIS {
      return true
    }
    if k == T_LBRACE {
      ts_skip_group(p, T_LBRACE, T_RBRACE)
    } else if k == T_LBRACK {
      ts_skip_group(p, T_LBRACK, T_RBRACK)
    } else if is_word(k) {
      next_token(p)
    } else {
      return false
    }
    let after = p.tok.kind
    if after == T_COLON ||
      after == T_COMMA ||
      after == T_QUESTION ||
      after == T_ASSIGN {
      return true
    }
    if after == T_RPAREN {
      next_token(p)
      return p.tok.kind == T_ARROW
    }
    false
  })
}

///|
fn ts_skip_type_impl(p : Parser, allow_cond : Bool) -> Unit raise Bad {
  ts_deeper(p)
  ts_tick(p)
  // Constructor or function type: `[abstract] new [<T>](...) => R`, `<T>(...) => R`, `(...) => R`
  let is_ctor = p.tok.kind == K_NEW ||
    (at_ts_word(p, b"abstract") && peek(p).kind == K_NEW)
  if is_ctor ||
    p.tok.kind == T_LT ||
    (p.tok.kind == T_LPAREN && ts_is_func_type_paren(p)) {
    if is_ctor {
      if p.tok.kind != K_NEW {
        next_token(p)
      }
      next_token(p)
    }
    if p.tok.kind == T_LT {
      ts_skip_type_params(p)
    }
    ts_skip_func_type_params(p)
    expect(p, T_ARROW)
    ts_skip_return_type_body(p, allow_cond)
    ts_shallower(p)
    return
  }
  // Inline union (`|`) / intersection (`&`) / prefix (`keyof`/`readonly`/`unique`/`infer`) /
  // postfix (`T[]`, `T[K]`) to keep Wasm call-stack depth to ~2 frames per nesting level.
  ignore(eat(p, T_BOR))
  while true {
    ignore(eat(p, T_BAND))
    while true {
      let mut infer_done = false
      while true {
        ts_tick(p)
        if at_ts_word(p, b"keyof") || at_ts_word(p, b"readonly") {
          let next = peek(p)
          if !next.nl &&
            !ts_ends_type_atom(next.kind) &&
            !ts_at_lt_kind(next.kind) &&
            next.kind != T_DOT {
            next_token(p)
            continue
          }
        } else if at_ts_word(p, b"unique") {
          let next = peek(p)
          if !next.nl && tok_is_ts_word(p, next, b"symbol") {
            next_token(p)
            continue
          }
        } else if at_ts_word(p, b"infer") {
          let next = peek(p)
          if !next.nl && next.kind == T_NAME {
            next_token(p)
            next_token(p)
            if eat(p, K_EXTENDS) {
              ts_skip_type_impl(p, false)
            }
            infer_done = true
            break
          }
        }
        break
      }
      if !infer_done {
        ts_skip_primary_type(p)
        // Do not cross a newline for `[` so ASI works between typed members/declarations and `[key]`.
        while p.tok.kind == T_LBRACK && !p.tok.nl {
          ts_tick(p)
          next_token(p)
          if !eat(p, T_RBRACK) {
            ts_skip_type_impl(p, true)
            expect(p, T_RBRACK)
          }
        }
      }
      if !eat(p, T_BAND) {
        break
      }
    }
    if !eat(p, T_BOR) {
      break
    }
  }
  if allow_cond && eat(p, K_EXTENDS) {
    ts_skip_type_impl(p, false)
    expect(p, T_QUESTION)
    ts_skip_type_impl(p, true)
    expect(p, T_COLON)
    ts_skip_type_impl(p, true)
  }
  ts_shallower(p)
}

///|
fn ts_ends_type_atom(k : Int) -> Bool {
  k == T_SEMI ||
  k == T_COMMA ||
  k == T_RPAREN ||
  k == T_RBRACK ||
  k == T_RBRACE ||
  k == T_BOR ||
  k == T_BAND ||
  k == T_ASSIGN ||
  k == T_COLON ||
  k == T_QUESTION ||
  k == T_EOF ||
  k == T_GT ||
  k == T_SHR ||
  k == T_USHR ||
  k == T_GE ||
  k == T_SHR_A ||
  k == T_USHR_A
}

///|
fn ts_at_lt_kind(k : Int) -> Bool {
  k == T_LT || k == T_SHL
}

///|
/// Skip `.b.c` and optional `<TypeArgs>` after an entity/import type root.
fn ts_skip_dotted_tail(p : Parser) -> Unit raise Bad {
  while eat(p, T_DOT) {
    if !is_word(p.tok.kind) {
      raise unexpected(p)
    }
    next_token(p)
  }
  if !p.tok.nl && ts_at_lt(p) {
    ts_skip_type_args(p)
  }
}

///|
fn ts_skip_import_type(p : Parser) -> Unit raise Bad {
  expect(p, K_IMPORT)
  expect(p, T_LPAREN)
  ts_skip_type(p)
  if eat(p, T_COMMA) && p.tok.kind != T_RPAREN {
    ts_skip_type(p)
    ignore(eat(p, T_COMMA))
  }
  expect(p, T_RPAREN)
  ts_skip_dotted_tail(p)
}

///|
fn ts_skip_primary_type(p : Parser) -> Unit raise Bad {
  let k = p.tok.kind
  if k == T_LPAREN {
    next_token(p)
    ts_skip_type(p)
    expect(p, T_RPAREN)
    return
  }
  if k == T_LBRACK {
    ts_skip_tuple_type(p)
    return
  }
  if k == T_LBRACE {
    ts_skip_object_type(p)
    return
  }
  if k == T_BACKTICK {
    ts_skip_template(p, true)
    return
  }
  if k == T_STR ||
    k == T_NUM ||
    k == T_BIGINT ||
    k == K_TRUE ||
    k == K_FALSE ||
    k == K_NULL ||
    k == K_VOID ||
    k == K_THIS {
    next_token(p)
    return
  }
  if k == T_SUB {
    next_token(p)
    if p.tok.kind != T_NUM && p.tok.kind != T_BIGINT {
      raise unexpected(p)
    }
    next_token(p)
    return
  }
  if k == K_TYPEOF {
    next_token(p)
    if p.tok.kind == K_IMPORT {
      ts_skip_import_type(p)
      return
    }
    if p.tok.kind != T_NAME && p.tok.kind != K_THIS {
      raise unexpected(p)
    }
    next_token(p)
    ts_skip_dotted_tail(p)
    return
  }
  if k == K_IMPORT {
    ts_skip_import_type(p)
    return
  }
  if k == T_NAME {
    next_token(p)
    ts_skip_dotted_tail(p)
    return
  }
  raise unexpected(p)
}

///|
fn ts_skip_tuple_type(p : Parser) -> Unit raise Bad {
  ts_deeper(p)
  expect(p, T_LBRACK)
  while p.tok.kind != T_RBRACK {
    ts_tick(p)
    let is_rest = eat(p, T_ELLIPSIS)
    let is_named = is_word(p.tok.kind) &&
      ts_lookahead(p, (p) => {
        next_token(p)
        ignore(eat(p, T_QUESTION))
        p.tok.kind == T_COLON
      })
    if is_named {
      next_token(p)
      ignore(eat(p, T_QUESTION))
      ts_skip_type_annotation(p)
    } else {
      ts_skip_type(p)
      if !is_rest {
        ignore(eat(p, T_QUESTION))
      }
    }
    if !eat(p, T_COMMA) {
      break
    }
  }
  expect(p, T_RBRACK)
  ts_shallower(p)
}

///|
fn ts_is_mapped_type_start(p : Parser) -> Bool raise Bad {
  ts_lookahead(p, (p) => {
    if p.tok.kind == T_ADD || p.tok.kind == T_SUB {
      next_token(p)
      if !at_ts_word(p, b"readonly") {
        return false
      }
      next_token(p)
    } else if at_ts_word(p, b"readonly") {
      next_token(p)
    }
    eat(p, T_LBRACK) && eat(p, T_NAME) && p.tok.kind == K_IN
  })
}

///|
/// True if `[` begins an index signature `[Ident : Type]`.
fn ts_is_index_signature(p : Parser) -> Bool raise Bad {
  p.tok.kind == T_LBRACK &&
  ts_lookahead(p, (p) => {
    eat(p, T_LBRACK) && eat(p, T_NAME) && p.tok.kind == T_COLON
  })
}

///|
/// Skip `[<T>](...)[: ReturnType]` for call/construct/method type signatures.
fn ts_skip_type_sig(p : Parser) -> Unit raise Bad {
  if p.tok.kind == T_LT {
    ts_skip_type_params(p)
  }
  ts_skip_func_type_params(p)
  if p.tok.kind == T_COLON {
    ts_skip_return_type(p)
  }
}

///|
fn ts_type_member_sep(p : Parser) -> Unit raise Bad {
  if !eat(p, T_SEMI) &&
    !eat(p, T_COMMA) &&
    p.tok.kind != T_RBRACE &&
    !p.tok.nl {
    raise unexpected(p)
  }
}

///|
fn ts_skip_object_type(p : Parser) -> Unit raise Bad {
  ts_deeper(p)
  expect(p, T_LBRACE)
  // Mapped type: `{ [+|-]readonly [K in keyof T as NewK][+|-]?: V; }`
  if ts_is_mapped_type_start(p) {
    if p.tok.kind == T_ADD || p.tok.kind == T_SUB {
      next_token(p)
    }
    if at_ts_word(p, b"readonly") {
      next_token(p)
    }
    expect(p, T_LBRACK)
    expect(p, T_NAME)
    expect(p, K_IN)
    ts_skip_type(p)
    if at_word(p, N_AS) {
      next_token(p)
      ts_skip_type(p)
    }
    expect(p, T_RBRACK)
    if p.tok.kind == T_ADD || p.tok.kind == T_SUB {
      next_token(p)
      expect(p, T_QUESTION)
    } else {
      ignore(eat(p, T_QUESTION))
    }
    if p.tok.kind == T_COLON {
      ts_skip_type_annotation(p)
    }
    ignore(eat(p, T_SEMI) || eat(p, T_COMMA))
    expect(p, T_RBRACE)
    ts_shallower(p)
    return
  }
  while p.tok.kind != T_RBRACE {
    ts_tick(p)
    if eat(p, T_SEMI) || eat(p, T_COMMA) {
      continue
    }
    // Construct signature `new [<T>](...): R` or call signature `[<T>](...): R`
    let is_new_sig = if p.tok.kind == K_NEW {
      let nk = peek(p).kind
      nk == T_LPAREN || nk == T_LT
    } else {
      false
    }
    if is_new_sig || p.tok.kind == T_LPAREN || p.tok.kind == T_LT {
      if is_new_sig {
        next_token(p)
      }
      ts_skip_type_sig(p)
      ts_type_member_sep(p)
      continue
    }
    // Optional `readonly` / `get` / `set` modifier
    if at_ts_word(p, b"readonly") || at_word(p, N_GET) || at_word(p, N_SET) {
      let next = peek(p)
      if next.kind != T_COLON &&
        next.kind != T_QUESTION &&
        next.kind != T_LPAREN &&
        next.kind != T_LT &&
        next.kind != T_SEMI &&
        next.kind != T_COMMA &&
        next.kind != T_RBRACE {
        next_token(p)
      }
    }
    // Index signature `[k: string]: V` vs computed/named property or method
    if ts_is_index_signature(p) {
      next_token(p)
      next_token(p)
      ts_skip_type_annotation(p)
      expect(p, T_RBRACK)
      if p.tok.kind == T_COLON {
        ts_skip_type_annotation(p)
      }
    } else {
      if p.tok.kind == T_LBRACK {
        ts_skip_group(p, T_LBRACK, T_RBRACK)
      } else if is_word(p.tok.kind) ||
        p.tok.kind == T_STR ||
        p.tok.kind == T_NUM ||
        p.tok.kind == T_BIGINT {
        next_token(p)
      } else {
        raise unexpected(p)
      }
      ignore(eat(p, T_QUESTION))
      if p.tok.kind == T_LT || p.tok.kind == T_LPAREN {
        ts_skip_type_sig(p)
      } else if p.tok.kind == T_COLON {
        ts_skip_type_annotation(p)
      }
    }
    ts_type_member_sep(p)
  }
  expect(p, T_RBRACE)
  ts_shallower(p)
}

///|
fn ts_skip_func_type_params(p : Parser) -> Unit raise Bad {
  ts_deeper(p)
  expect(p, T_LPAREN)
  while p.tok.kind != T_RPAREN {
    ts_tick(p)
    ignore(eat(p, T_ELLIPSIS))
    if p.tok.kind == T_LBRACE {
      ts_skip_group(p, T_LBRACE, T_RBRACE)
    } else if p.tok.kind == T_LBRACK {
      ts_skip_group(p, T_LBRACK, T_RBRACK)
    } else if is_word(p.tok.kind) {
      next_token(p)
    } else {
      raise unexpected(p)
    }
    ts_opt_param_annotation(p)
    if !eat(p, T_COMMA) {
      break
    }
  }
  expect(p, T_RPAREN)
  ts_shallower(p)
}

///|
/// Skip generic type parameter declaration: `<const in out T extends Foo = Bar, U,>`.
fn ts_skip_type_params(p : Parser) -> Unit raise Bad {
  ts_deeper(p)
  expect(p, T_LT)
  let mut count = 0
  while !ts_at_gt(p) {
    ts_tick(p)
    while p.tok.kind == K_CONST ||
      p.tok.kind == K_IN ||
      at_ts_word(p, b"out") {
      let next = peek(p)
      if next.kind == T_NAME || next.kind == K_CONST || next.kind == K_IN {
        next_token(p)
      } else {
        break
      }
    }
    expect(p, T_NAME)
    count += 1
    if eat(p, K_EXTENDS) {
      ts_skip_type(p)
    }
    if eat(p, T_ASSIGN) {
      ts_skip_type(p)
    }
    if !eat(p, T_COMMA) {
      break
    }
  }
  if count == 0 {
    raise unexpected(p)
  }
  ts_consume_gt(p)
  ts_shallower(p)
}

///|
/// Skip generic type argument list: `<T, U<V>>` (splitting leading `<<` and trailing `>>`/`>>>`).
fn ts_skip_type_args(p : Parser) -> Unit raise Bad {
  ts_deeper(p)
  ts_consume_lt(p)
  if ts_at_gt(p) {
    raise unexpected(p)
  }
  while true {
    ts_tick(p)
    ts_skip_type_impl(p, true)
    if !eat(p, T_COMMA) {
      break
    }
  }
  ts_consume_gt(p)
  ts_shallower(p)
}

// -- Type-Only Statements, Ambient Declarations & Overload Checks ---------------------------------

///|
fn ts_skip_type_list(p : Parser) -> Unit raise Bad {
  while true {
    ts_skip_type(p)
    if !eat(p, T_COMMA) {
      break
    }
  }
}

///|
fn ts_skip_type_alias(p : Parser) -> Unit raise Bad {
  next_token(p) // `type`
  expect(p, T_NAME)
  if p.tok.kind == T_LT {
    ts_skip_type_params(p)
  }
  expect(p, T_ASSIGN)
  ts_skip_type(p)
  semicolon(p)
}

///|
fn ts_skip_interface(p : Parser) -> Unit raise Bad {
  next_token(p) // `interface`
  expect(p, T_NAME)
  if p.tok.kind == T_LT {
    ts_skip_type_params(p)
  }
  if eat(p, K_EXTENDS) {
    ts_skip_type_list(p)
  }
  ts_skip_object_type(p)
}

///|
fn ts_is_declare_start(p : Parser) -> Bool raise Bad {
  if !at_ts_word(p, b"declare") {
    return false
  }
  let next = peek(p)
  if next.nl {
    return false
  }
  let k = next.kind
  k == K_VAR ||
  k == K_CONST ||
  k == K_FUNCTION ||
  k == K_CLASS ||
  k == K_ENUM ||
  (
    k == T_NAME &&
    !next.esc &&
    (
      next.val == N_LET ||
      next.val == N_INTERFACE ||
      next.val == N_ASYNC ||
      next.val == N_USING ||
      tok_is_ts_word(p, next, b"type") ||
      tok_is_ts_word(p, next, b"abstract") ||
      tok_is_ts_word(p, next, b"namespace") ||
      tok_is_ts_word(p, next, b"module") ||
      tok_is_ts_word(p, next, b"global")
    )
  )
}

///|
/// Skip an ambient `declare ...` statement completely (zero runtime emit).
fn ts_skip_declare(p : Parser) -> Unit raise Bad {
  next_token(p) // `declare`
  if at_ts_word(p, b"type") {
    ts_skip_type_alias(p)
    return
  }
  if at_word(p, N_INTERFACE) {
    ts_skip_interface(p)
    return
  }
  if p.tok.kind == K_ENUM ||
    (p.tok.kind == K_CONST && peek(p).kind == K_ENUM && !peek(p).nl) {
    if p.tok.kind == K_CONST {
      next_token(p)
    }
    next_token(p)
    expect(p, T_NAME)
    ts_skip_group(p, T_LBRACE, T_RBRACE)
    return
  }
  if at_ts_word(p, b"global") {
    next_token(p)
    ts_skip_group(p, T_LBRACE, T_RBRACE)
    return
  }
  if at_ts_word(p, b"namespace") || at_ts_word(p, b"module") {
    let is_mod = at_ts_word(p, b"module")
    next_token(p)
    if is_mod && p.tok.kind == T_STR {
      next_token(p)
      if p.tok.kind == T_LBRACE {
        ts_skip_group(p, T_LBRACE, T_RBRACE)
      } else {
        semicolon(p)
      }
      return
    }
    expect(p, T_NAME)
    while eat(p, T_DOT) {
      expect(p, T_NAME)
    }
    ts_skip_group(p, T_LBRACE, T_RBRACE)
    return
  }
  if at_ts_word(p, b"abstract") {
    next_token(p)
  }
  if p.tok.kind == K_CLASS {
    next_token(p)
    ignore(eat(p, T_NAME))
    if p.tok.kind == T_LT {
      ts_skip_type_params(p)
    }
    if eat(p, K_EXTENDS) {
      while p.tok.kind != T_LBRACE &&
        p.tok.kind != T_EOF &&
        !at_word(p, N_IMPLEMENTS) {
        ts_tick(p)
        if p.tok.kind == T_LPAREN {
          ts_skip_group(p, T_LPAREN, T_RPAREN)
        } else if p.tok.kind == T_LBRACK {
          ts_skip_group(p, T_LBRACK, T_RBRACK)
        } else if ts_at_lt(p) {
          ts_skip_type_args(p)
        } else {
          next_token(p)
        }
      }
    }
    if at_word(p, N_IMPLEMENTS) {
      next_token(p)
      ts_skip_type_list(p)
    }
    ts_skip_group(p, T_LBRACE, T_RBRACE)
    return
  }
  if at_word(p, N_ASYNC) && peek(p).kind == K_FUNCTION && !peek(p).nl {
    next_token(p)
  }
  if p.tok.kind == K_FUNCTION {
    next_token(p)
    ignore(eat(p, T_MUL))
    ignore(eat(p, T_NAME))
    ts_skip_bodyless_signature(p)
    return
  }
  if p.tok.kind == K_VAR ||
    p.tok.kind == K_CONST ||
    at_word(p, N_LET) ||
    at_word(p, N_USING) {
    next_token(p)
    while true {
      if p.tok.kind == T_LBRACE {
        ts_skip_group(p, T_LBRACE, T_RBRACE)
      } else if p.tok.kind == T_LBRACK {
        ts_skip_group(p, T_LBRACK, T_RBRACK)
      } else {
        expect(p, T_NAME)
      }
      ignore(eat(p, T_NOT))
      if p.tok.kind == T_COLON {
        ts_skip_type_annotation(p)
      }
      if eat(p, T_ASSIGN) {
        let mut prev = T_ASSIGN
        while p.tok.kind != T_COMMA &&
          p.tok.kind != T_SEMI &&
          p.tok.kind != T_RBRACE &&
          p.tok.kind != T_EOF &&
          !p.tok.nl {
          ts_tick(p)
          let k = p.tok.kind
          if k == T_LPAREN {
            ts_skip_group(p, T_LPAREN, T_RPAREN)
            prev = T_RPAREN
          } else if k == T_LBRACK {
            ts_skip_group(p, T_LBRACK, T_RBRACK)
            prev = T_RBRACK
          } else if k == T_LBRACE {
            ts_skip_group(p, T_LBRACE, T_RBRACE)
            prev = T_RBRACE
          } else {
            prev = ts_skip_one_atom(p, prev)
          }
        }
      }
      if !eat(p, T_COMMA) {
        break
      }
    }
    semicolon(p)
    return
  }
  raise unexpected(p)
}

///|
fn ts_is_unsupported_namespace(p : Parser) -> Bool raise Bad {
  let is_ns = at_ts_word(p, b"namespace")
  let is_mod = !is_ns && at_ts_word(p, b"module")
  if !is_ns && !is_mod {
    return false
  }
  ts_lookahead(p, (p) => {
    next_token(p)
    if p.tok.nl {
      return false
    }
    if is_mod && p.tok.kind == T_STR {
      next_token(p)
      return p.tok.kind == T_LBRACE
    }
    if !eat(p, T_NAME) {
      return false
    }
    while eat(p, T_DOT) {
      if !eat(p, T_NAME) {
        return false
      }
    }
    p.tok.kind == T_LBRACE
  })
}

///|
/// Try to handle a TypeScript type-only or unsupported statement at statement/module level.
fn ts_try_statement(p : Parser, decl : Bool) -> UInt32? raise Bad {
  let pos = p.tok.from
  let k = p.tok.kind
  if k == K_ENUM {
    raise ts_unsupported(p, pos, "enum")
  }
  if k == K_CONST && peek(p).kind == K_ENUM && !peek(p).nl {
    raise ts_unsupported(p, pos, "const enum")
  }
  if k == T_NAME && !p.tok.esc {
    if at_ts_word(p, b"type") {
      let next = peek(p)
      if !next.nl && next.kind == T_NAME {
        if !decl {
          raise unexpected(p)
        }
        ts_skip_type_alias(p)
        return Some(ts_empty(p, pos))
      }
    } else if at_word(p, N_INTERFACE) {
      let next = peek(p)
      if !next.nl && next.kind == T_NAME {
        if !decl {
          raise unexpected(p)
        }
        ts_skip_interface(p)
        return Some(ts_empty(p, pos))
      }
    } else if ts_is_declare_start(p) {
      if !decl {
        raise unexpected(p)
      }
      ts_skip_declare(p)
      return Some(ts_empty(p, pos))
    } else if at_ts_word(p, b"abstract") {
      let next = peek(p)
      if !next.nl && next.kind == K_CLASS {
        if !decl {
          raise unexpected(p)
        }
        next_token(p)
        return Some(class_decl(p, false))
      }
    } else if ts_is_unsupported_namespace(p) {
      let what = if at_ts_word(p, b"namespace") { "namespace" } else { "module" }
      raise ts_unsupported(p, pos, what)
    }
  }
  None
}

///|
/// Starting at `<TypeParams>` or `(` of a function/method signature, returns `true`
/// if it is a bodyless overload/abstract signature (NOT followed by `{`, even on next line!).
fn ts_is_bodyless_signature(p : Parser) -> Bool raise Bad {
  ts_lookahead(p, (p) => {
    if p.tok.kind == T_LT {
      ts_skip_type_params(p)
    }
    if p.tok.kind != T_LPAREN {
      return false
    }
    ts_skip_group(p, T_LPAREN, T_RPAREN)
    if p.tok.kind == T_COLON {
      ts_skip_return_type(p)
    }
    p.tok.kind != T_LBRACE &&
    (
      p.tok.kind == T_SEMI ||
      p.tok.kind == T_RBRACE ||
      p.tok.kind == T_EOF ||
      p.tok.nl
    )
  })
}

///|
/// Starting at a `#private` class member key, returns `true` if it is a bodyless overload.
fn ts_is_bodyless_private_member(p : Parser) -> Bool raise Bad {
  ts_lookahead(p, (p) => {
    next_token(p) // `#name`
    if !eat(p, T_QUESTION) && !p.tok.nl {
      ignore(eat(p, T_NOT))
    }
    ts_is_bodyless_signature(p)
  })
}

///|
/// Skip a bodyless function or method overload signature `[<T>](...)[: R];`.
fn ts_skip_bodyless_signature(p : Parser) -> Unit raise Bad {
  if p.tok.kind == T_LT {
    ts_skip_type_params(p)
  }
  ts_skip_group(p, T_LPAREN, T_RPAREN)
  if p.tok.kind == T_COLON {
    ts_skip_return_type(p)
  }
  semicolon(p)
}

// -- Class & Constructor Helpers ------------------------------------------------------------------

///|
fn ts_ends_member_name(k : Int) -> Bool {
  ends_name(k) || k == T_SEMI || k == T_QUESTION || k == T_NOT || k == T_LT
}

///|
fn ts_is_ctor_param_prop_modifier(p : Parser) -> Bool raise Bad {
  if p.tok.kind != T_NAME || p.tok.esc {
    return false
  }
  let is_mod = p.tok.val == N_PUBLIC ||
    p.tok.val == N_PRIVATE ||
    p.tok.val == N_PROTECTED ||
    at_ts_word(p, b"readonly") ||
    at_ts_word(p, b"override")
  if !is_mod {
    return false
  }
  let next = peek(p)
  next.kind != T_COLON &&
  next.kind != T_QUESTION &&
  next.kind != T_ASSIGN &&
  next.kind != T_COMMA &&
  next.kind != T_RPAREN
}

// -- Arrow Function Disambiguation & Parameter Parsing --------------------------------------------

///|
fn ts_is_stmt_boundary_at_depth0(p : Parser) -> Bool {
  let k = p.tok.kind
  if k == K_CONST ||
    k == K_VAR ||
    k == K_RETURN ||
    k == K_THROW ||
    k == K_IF ||
    k == K_FOR ||
    k == K_WHILE ||
    k == K_DO ||
    k == K_SWITCH ||
    k == K_TRY ||
    k == K_BREAK ||
    k == K_CONTINUE ||
    k == K_DEBUGGER ||
    k == K_WITH ||
    k == K_EXPORT ||
    k == K_IMPORT ||
    k == K_CASE ||
    k == K_DEFAULT ||
    k == K_ENUM {
    return true
  }
  if p.tok.nl {
    if k == K_FUNCTION ||
      k == K_CLASS ||
      at_word(p, N_LET) ||
      at_ts_word(p, b"type") ||
      at_word(p, N_INTERFACE) ||
      at_ts_word(p, b"declare") ||
      at_ts_word(p, b"abstract") {
      return true
    }
  }
  false
}

///|
/// Inside `cond ? <yes> : <no>`, starting right after `=>` of a candidate `(x): T => ...`,
/// check whether a matching top-level ternary `:` follows the arrow body (stopping at
/// statement boundaries so `cond ? (x) : y => y\nconst q: number = 1` does not cross statements).
fn ts_arrow_body_followed_by_colon(p : Parser) -> Bool raise Bad {
  if p.tok.kind == T_LBRACE {
    ts_skip_group(p, T_LBRACE, T_RBRACE)
    return p.tok.kind == T_COLON
  }
  let mut qdepth = 0
  let mut prev = T_ARROW
  while p.tok.kind != T_EOF {
    ts_tick(p)
    let k = p.tok.kind
    if k == T_COLON {
      if qdepth == 0 {
        return true
      }
      qdepth -= 1
      prev = k
      next_token(p)
    } else if k == T_QUESTION {
      qdepth += 1
      prev = k
      next_token(p)
    } else if k == T_SEMI ||
      k == T_COMMA ||
      k == T_RPAREN ||
      k == T_RBRACK ||
      k == T_RBRACE ||
      ts_is_stmt_boundary_at_depth0(p) {
      return false
    } else if k == T_LPAREN {
      ts_skip_group(p, T_LPAREN, T_RPAREN)
      prev = T_RPAREN
    } else if k == T_LBRACK {
      ts_skip_group(p, T_LBRACK, T_RBRACK)
      prev = T_RBRACK
    } else if k == T_LBRACE {
      ts_skip_group(p, T_LBRACE, T_RBRACE)
      prev = T_RBRACE
    } else {
      prev = ts_skip_one_atom(p, prev)
    }
  }
  false
}

///|
/// Starting at `(` or `<` (for `async <T>(...) =>`), check whether it begins a TS arrow.
/// Uses raw-byte `=>` scan before memoizing `p.ts_no_arrow_before` so arrows inside template
/// literals `${...}` are never hidden and non-arrow nested parens stay O(N).
fn ts_is_arrow_start(p : Parser, from : UInt32, generic : Bool) -> Bool raise Bad {
  let start = p.tok.from.reinterpret_as_int()
  if !generic && start < p.ts_no_arrow_before {
    return false
  }
  let mut rparen_end = start
  let ok = ts_lookahead(p, (p) => {
    if generic {
      ts_skip_type_params(p)
      if p.tok.kind != T_LPAREN {
        return false
      }
    }
    let next = peek(p)
    let forced = generic || next.kind == T_RPAREN || next.kind == T_ELLIPSIS
    ts_skip_group(p, T_LPAREN, T_RPAREN)
    rparen_end = p.tok.prev_to.reinterpret_as_int()
    if p.tok.kind == T_ARROW && !p.tok.nl {
      return true
    }
    if p.tok.kind == T_COLON {
      ts_skip_return_type(p)
      if p.tok.kind == T_ARROW && !p.tok.nl {
        if !forced && from == p.cond_yes {
          next_token(p)
          return ts_arrow_body_followed_by_colon(p)
        }
        return true
      }
    }
    false
  })
  if !ok && !generic && rparen_end > p.ts_no_arrow_before {
    let hi = if rparen_end < p.end { rparen_end } else { p.end }
    let mut has_arrow = false
    for i in start..<(hi - 1) {
      if p.src[i] == b'=' && p.src[i + 1] == b'>' {
        has_arrow = true
        break
      }
    }
    if !has_arrow {
      p.ts_no_arrow_before = hi
    }
  }
  ok
}

///|
/// Parse `[<TypeParams>](params)[: ReturnType] => body` and delegate to `arrow_rest`.
fn ts_arrow(
  p : Parser,
  is_async : Bool,
  generic : Bool,
  from : UInt32,
  first_ref : UInt32,
  first_scope : Int,
  first_func : Int,
) -> UInt32 raise Bad {
  if generic {
    ts_skip_type_params(p)
  }
  let base = p.tmp.length()
  let no_in = p.cx.no_in
  p.cx.no_in = false
  expect(p, T_LPAREN)
  while p.tok.kind != T_RPAREN {
    if p.tok.kind == T_ELLIPSIS {
      let pos = p.tok.from
      next_token(p)
      let target = binding_target(p, B_LATER)
      ts_opt_param_annotation(p)
      let rest = add(p, Op::PatRest, 0, target, 0U, 0U, pos)
      p.tmp.push(rest)
      if p.tok.kind != T_RPAREN {
        raise fault(p, p.tok.from, "Rest parameter must be last formal parameter")
      }
      break
    }
    let mut e = binding_target(p, B_LATER)
    ts_opt_param_annotation(p)
    if p.tok.kind == T_ASSIGN {
      e = with_default(p, e)
    }
    p.tmp.push(e)
    if p.tok.kind != T_COMMA {
      break
    }
    next_token(p)
  }
  p.cx.no_in = no_in
  expect(p, T_RPAREN)
  if p.tok.kind == T_COLON {
    ts_skip_return_type(p)
  }
  if p.tok.kind != T_ARROW || p.tok.nl {
    raise unexpected(p)
  }
  arrow_rest(p, is_async, from, first_ref, first_scope, first_func, base)
}

// -- Generic Call / Tagged-Template / Instantiation Expression Disambiguation ---------------------

///|
/// Tokens that can validly follow a TypeScript instantiation expression `fn<T>`.
/// Rejects binary operators with prec >= 8 (`+`, `-`, `*`, `/`, `%`, `**`, `<`, `>`,
/// `<<`, `>>`, `>>>`, `in`, `instanceof`) BEFORE the newline check so `a < b >\n -c`
/// remains a comparison expression.
fn ts_valid_after_type_args(p : Parser, calls : Bool) -> Bool {
  let k = p.tok.kind
  if k == T_LPAREN || k == T_BACKTICK {
    return true
  }
  if calls && k == T_OPTDOT {
    return true
  }
  if prec_table[k] >= 8 {
    return false
  }
  if p.tok.nl {
    return true
  }
  if k == T_SEMI ||
    k == T_COMMA ||
    k == T_RPAREN ||
    k == T_RBRACK ||
    k == T_RBRACE ||
    k == T_COLON ||
    k == T_EOF ||
    k == T_QUESTION ||
    (prec_table[k] >= 1 && prec_table[k] <= 7) ||
    (k >= T_ASSIGN && k <= T_NULLISH_A) {
    return true
  }
  at_word(p, N_AS) || at_ts_word(p, b"satisfies")
}

///|
/// Speculatively parse `<TypeArgs>` in `suffix()` (handling both `<` and leading `<<`).
/// Commits only if followed by `(`, `` ` ``, `?.`, or an instantiation terminator.
fn ts_try_suffix_type_args(p : Parser, calls : Bool) -> Bool raise Bad {
  let start = p.tok.from.reinterpret_as_int()
  if start < p.ts_no_gt_before {
    return false
  }
  let m = ts_save(p)
  let mut failed_at = start
  let mut saw_gt = false
  let ok = try {
    ts_skip_type_args(p)
    saw_gt = true
    ts_valid_after_type_args(p, calls)
  } catch {
    Bad =>
      if ts_is_fatal_err(p.err_msg) {
        p.depth = m.depth
        raise Bad
      } else {
        failed_at = p.at
        false
      }
  }
  if ok {
    return true
  }
  ts_restore(p, m)
  if !saw_gt && failed_at > p.ts_no_gt_before {
    let mut has_gt = false
    let hi = if failed_at < p.end { failed_at } else { p.end }
    for i in start..<hi {
      if p.src[i] == b'>' {
        has_gt = true
        break
      }
    }
    if !has_gt {
      p.ts_no_gt_before = hi
    }
  }
  false
}

// -- Module Type-Only Helpers ---------------------------------------------------------------------

///|
/// Inside `import { ... }` or `export { ... }`, returns `true` when `p.tok` is an
/// inline `type` modifier (e.g. `{ type A }`, `{ type A as B }`, `{ type as as X }`).
fn ts_is_inline_type_specifier(p : Parser) -> Bool raise Bad {
  at_ts_word(p, b"type") &&
  ts_lookahead(p, (p) => {
    next_token(p)
    if p.tok.kind == T_COMMA || p.tok.kind == T_RBRACE {
      return false
    }
    if at_word(p, N_AS) {
      next_token(p)
      return p.tok.kind == T_COMMA ||
        p.tok.kind == T_RBRACE ||
        at_word(p, N_AS)
    }
    is_word(p.tok.kind) || p.tok.kind == T_STR
  })
}

///|
/// Skip an inline `type X [as Y]` specifier inside `import { ... }` or `export { ... }`.
fn ts_skip_inline_type_specifier(p : Parser, import_alias : Bool) -> Unit raise Bad {
  next_token(p) // `type`
  ignore(module_name(p))
  if at_word(p, N_AS) {
    next_token(p)
    if import_alias {
      if p.tok.kind != T_NAME {
        raise fault(p, p.tok.from, "Expected local import name")
      }
      next_token(p)
    } else {
      ignore(module_name(p))
    }
  }
}

///|
/// Skip `from "specifier" [with { ... }]` + semicolon WITHOUT adding a runtime module request.
fn ts_skip_type_from_clause(p : Parser) -> Unit raise Bad {
  if !at_word(p, N_FROM) {
    raise unexpected(p)
  }
  next_token(p)
  expect(p, T_STR)
  if p.tok.kind == K_WITH {
    next_token(p)
    ts_skip_group(p, T_LBRACE, T_RBRACE)
  }
  semicolon(p)
}

///|
/// Returns `true` when `import type ...` is a type-only import (and NOT `import type from "..."`
/// or `import type, { a } from "..."`). Called right after consuming `import`.
fn ts_is_import_type_decl(p : Parser) -> Bool raise Bad {
  at_ts_word(p, b"type") &&
  ts_lookahead(p, (p) => {
    next_token(p)
    if p.tok.kind == T_LBRACE || p.tok.kind == T_MUL {
      return true
    }
    if p.tok.kind == T_NAME {
      if at_word(p, N_FROM) {
        next_token(p)
        return at_word(p, N_FROM)
      }
      return true
    }
    false
  })
}

///|
/// Skip `import type ... from "..."` completely (called with `p.tok` at `type`).
fn ts_skip_import_type_decl(p : Parser) -> Unit raise Bad {
  next_token(p) // `type`
  if p.tok.kind == T_LBRACE {
    ts_skip_group(p, T_LBRACE, T_RBRACE)
  } else if eat(p, T_MUL) {
    if !at_word(p, N_AS) {
      raise unexpected(p)
    }
    next_token(p)
    expect(p, T_NAME)
  } else if eat(p, T_NAME) {
    if eat(p, T_COMMA) {
      if eat(p, T_MUL) {
        if !at_word(p, N_AS) {
          raise unexpected(p)
        }
        next_token(p)
        expect(p, T_NAME)
      } else {
        ts_skip_group(p, T_LBRACE, T_RBRACE)
      }
    }
  } else {
    raise unexpected(p)
  }
  ts_skip_type_from_clause(p)
}
