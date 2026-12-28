// Module declarations are mostly tables. Local exports are linked only at EOF,
// so they can refer to later declarations, including destructured bindings.
// Ported from .upstream/blood-browser/pkg/engine/js/parser_module.blood.

///|
fn module_item(p : Parser) -> UInt32 raise Bad {
  let pos = p.tok.from
  if p.tok.kind == K_IMPORT {
    let t = peek(p)
    if t.kind != T_LPAREN && t.kind != T_DOT {
      import_decl(p)
      return add(p, Op::Empty, 0, 0U, 0U, 0U, pos)
    }
  }
  if p.tok.kind != K_EXPORT {
    return statement(p, true)
  }
  next_token(p)
  if eat(p, K_DEFAULT) {
    if p.options.strip_types &&
      at_word(p, N_INTERFACE) &&
      !peek(p).nl &&
      peek(p).kind == T_NAME {
      ts_skip_interface(p)
      return ts_empty(p, pos)
    }
    let local_default = N_DEFAULT_BINDING
    let node = if p.tok.kind == K_CLASS {
      class_decl(p, true)
    } else if p.options.strip_types &&
      at_ts_word(p, b"abstract") &&
      !peek(p).nl &&
      peek(p).kind == K_CLASS {
      next_token(p)
      class_decl(p, true)
    } else if p.tok.kind == K_FUNCTION || async_function(p) {
      let at = p.tok.from
      let async_ = p.tok.kind != K_FUNCTION
      if async_ {
        next_token(p)
      }
      function_declaration(p, async_, at, true)
    } else {
      let b = declare_lexical(p, local_default, BindKind::Const, pos, false)
      let r = add_ref(p, local_default)
      let ri = r.reinterpret_as_int()
      p.refs[ri].decl = true
      p.refs[ri].write = true
      let e = assign(p)
      semicolon(p)
      p.binds[b.reinterpret_as_int()].init = ref_count(p)
      add(p, Op::ExportDefault, 0, e, r, 0U, pos)
    }
    // Erased `export default function foo(...): T;` overload signature.
    if p.options.strip_types &&
      p.nodes[node.reinterpret_as_int()].op == Op::Empty {
      return node
    }
    // The default name belongs to the function/class, not an extra
    // lexical binding. Install it before static initializers can run.
    let mut value = p.nodes[node.reinterpret_as_int()]
    if value.op == Op::ExportDefault {
      value = p.nodes[value.a.reinterpret_as_int()]
    }
    if (value.op == Op::Function || value.op == Op::Arrow) &&
      p.funcs[value.a.reinterpret_as_int()].name == NIL {
      p.funcs[value.a.reinterpret_as_int()].name = N_DEFAULT
    }
    if (value.op == Op::Class || value.op == Op::ClassDecl) &&
      p.classes[value.a.reinterpret_as_int()].name == NIL {
      p.classes[value.a.reinterpret_as_int()].name = N_DEFAULT
    }
    let local_name = p.refs[p.nodes[node.reinterpret_as_int()].b.reinterpret_as_int()].name
    local_export(p, local_name, N_DEFAULT, pos)
    return node
  }
  if p.options.strip_types && p.tok.kind == T_ASSIGN {
    raise ts_unsupported(p, pos, "export =")
  }
  if p.options.strip_types && at_ts_word(p, b"type") {
    let next = peek(p)
    if next.kind == T_LBRACE {
      next_token(p)
      ts_skip_group(p, T_LBRACE, T_RBRACE)
      if at_word(p, N_FROM) {
        ts_skip_type_from_clause(p)
      } else {
        semicolon(p)
      }
      return ts_empty(p, pos)
    }
    if next.kind == T_MUL {
      next_token(p)
      next_token(p)
      if at_word(p, N_AS) {
        next_token(p)
        ignore(module_name(p))
      }
      ts_skip_type_from_clause(p)
      return ts_empty(p, pos)
    }
  }
  if eat(p, T_MUL) {
    let mut name = NIL
    if at_word(p, N_AS) {
      next_token(p)
      name = module_name(p)
    }
    let req = request(p, true, 0)
    p.exports.push({
      name,
      binding: NIL,
      module_idx: req,
      import_name: NIL,
      whole: true,
      pos,
    })
    return add(p, Op::Empty, 0, 0U, 0U, 0U, pos)
  }
  if eat(p, T_LBRACE) {
    let first = p.exports.length()
    let mut invalid = NIL
    while p.tok.kind != T_RBRACE {
      if p.options.strip_types && ts_is_inline_type_specifier(p) {
        ts_skip_inline_type_specifier(p, false)
        if !eat(p, T_COMMA) {
          break
        }
        continue
      }
      let at = p.tok.from
      if p.tok.kind != T_NAME {
        invalid = at
      }
      let local_name = module_name(p)
      let mut name = local_name
      if at_word(p, N_AS) {
        next_token(p)
        name = module_name(p)
      }
      p.exports.push({
        name,
        binding: NIL,
        module_idx: NIL,
        import_name: local_name,
        whole: false,
        pos: at,
      })
      if !eat(p, T_COMMA) {
        break
      }
    }
    next_token(p)
    if at_word(p, N_FROM) {
      let req = request(p, true, 0)
      for i in first..<p.exports.length() {
        p.exports[i].module_idx = req
      }
    } else {
      if invalid != NIL {
        raise fault(p, invalid, "Expected a local binding name")
      }
      semicolon(p)
      for i in first..<p.exports.length() {
        let x = p.exports[i]
        p.local_exports.push({
          entry: i.reinterpret_as_uint(),
          local_name: x.import_name,
          pos: x.pos,
        })
      }
    }
    return add(p, Op::Empty, 0, 0U, 0U, 0U, pos)
  }
  let first = ref_count(p)
  if p.options.strip_types {
    match ts_try_statement(p, true) {
      Some(s) => {
        for i in first.reinterpret_as_int()..<p.refs.length() {
          let r = p.refs[i]
          if r.decl && r.scope == UNCLAIMED {
            local_export(p, r.name, r.name, pos)
          }
        }
        return s
      }
      None => ()
    }
  }
  if p.tok.kind != K_FUNCTION && p.tok.kind != K_CLASS && !async_function(p) {
    let d = decl_start(p, false)
    if d > 2U {
      raise unexpected(p)
    }
  }
  let s = statement(p, true)
  for i in first.reinterpret_as_int()..<p.refs.length() {
    let r = p.refs[i]
    if r.decl && r.scope == UNCLAIMED {
      local_export(p, r.name, r.name, pos)
    }
  }
  s
}

///|
fn async_function(p : Parser) -> Bool raise Bad {
  if !at_word(p, N_ASYNC) {
    return false
  }
  let t = peek(p)
  !t.nl && t.kind == K_FUNCTION
}

///|
fn local_export(p : Parser, local_name : UInt32, name : UInt32, pos : UInt32) -> Unit {
  p.local_exports.push({
    entry: p.exports.length().reinterpret_as_uint(),
    local_name,
    pos,
  })
  p.exports.push({
    name,
    binding: NIL,
    module_idx: NIL,
    import_name: NIL,
    whole: false,
    pos,
  })
}

///|
fn resolve_exports(p : Parser) -> Unit raise Bad {
  let seen : @hashset.HashSet[UInt32] = @hashset.HashSet::from_array([])
  for i in 0..<p.exports.length() {
    let e = p.exports[i]
    if e.name != NIL && !seen.insert_and_check(e.name) {
      raise fault(p, e.pos, "Duplicate export")
    }
  }
  let imports : Map[UInt32, UInt32] = Map([])
  for i in 0..<p.imports.length() {
    imports.set(p.imports[i].binding, i.reinterpret_as_uint())
  }
  for i in 0..<p.local_exports.length() {
    let x = p.local_exports[i]
    let b = p.names.info[x.local_name.reinterpret_as_int()].bind
    if b == NIL {
      raise fault(p, x.pos, "Exported binding is not declared")
    }
    let at = x.entry.reinterpret_as_int()
    match imports.get(b) {
      Some(j) => {
        let link = p.imports[j.reinterpret_as_int()]
        p.exports[at].module_idx = link.module_idx
        p.exports[at].import_name = link.name
        p.exports[at].whole = link.whole
      }
      None => {
        p.exports[at].binding = b
        p.exports[at].import_name = NIL
      }
    }
  }
}

///|
fn module_name(p : Parser) -> UInt32 raise Bad {
  if !is_word(p.tok.kind) && p.tok.kind != T_STR {
    raise unexpected(p)
  }
  let name = word(p)
  if p.tok.kind == T_STR && !is_valid_utf8(name_bytes(p, name)) {
    raise fault(p, p.tok.from, "Unpaired surrogate in module name")
  }
  next_token(p)
  name
}

///|
fn name_bytes(p : Parser, name : UInt32) -> ArrayView[Byte] {
  let r = p.names.strs[name.reinterpret_as_int()]
  let at = (r.from & 0x7FFF_FFFFU).reinterpret_as_int()
  let len = r.len.reinterpret_as_int()
  if r.from >= IN_EXTRA {
    return p.extra[at:at + len]
  }
  p.src[at:at + len]
}

///|
fn import_decl(p : Parser) -> Unit raise Bad {
  next_token(p)
  if p.options.strip_types && ts_is_import_type_decl(p) {
    ts_skip_import_type_decl(p)
    return
  }
  let first = p.imports.length()
  let bare = p.tok.kind == T_STR
  let mut more = !bare
  let mut phase : UInt16 = 0
  if p.tok.kind == T_NAME {
    let local_tok = p.tok.copy()
    let source = at_word(p, N_SOURCE)
    let deferred = at_word(p, N_DEFER)
    next_token(p)
    if deferred && p.tok.kind == T_MUL {
      phase = F_DEFER
    } else if source &&
      p.tok.kind == T_NAME &&
      (!at_word(p, N_FROM) || peek(p).kind == T_NAME) {
      phase = F_SOURCE
      import_binding(p, NIL, p.tok)
      next_token(p)
      more = false
    } else if p.options.strip_types && p.tok.kind == T_ASSIGN {
      raise ts_unsupported(p, p.tok.from, "import =")
    } else {
      import_binding(p, N_DEFAULT, local_tok)
      more = eat(p, T_COMMA)
    }
  }
  if more {
    if eat(p, T_MUL) {
      if !at_word(p, N_AS) {
        raise unexpected(p)
      }
      next_token(p)
      import_binding(p, NIL, p.tok)
      next_token(p)
    } else {
      expect(p, T_LBRACE)
      while p.tok.kind != T_RBRACE {
        if p.options.strip_types && ts_is_inline_type_specifier(p) {
          ts_skip_inline_type_specifier(p, true)
          if !eat(p, T_COMMA) {
            break
          }
          continue
        }
        let mut tok = p.tok.copy()
        let name = module_name(p)
        if at_word(p, N_AS) {
          next_token(p)
          tok = p.tok.copy()
          next_token(p)
        }
        import_binding(p, name, tok)
        if !eat(p, T_COMMA) {
          break
        }
      }
      next_token(p)
    }
  }
  let req = request(p, !bare, phase)
  for i in first..<p.imports.length() {
    p.imports[i].module_idx = req
  }
}

///|
fn import_binding(p : Parser, name : UInt32, tok : Token) -> Unit raise Bad {
  if tok.kind != T_NAME {
    raise fault(p, tok.from, "Expected local import name")
  }
  if tok.val < N_SPECIAL_END {
    check_name(p, tok.val, tok.from, true)
  }
  let binding = declare_lexical(p, tok.val, BindKind::Import, tok.from, false)
  p.binds[binding.reinterpret_as_int()].init = NIL - 1U
  p.imports.push({
    module_idx: NIL,
    name,
    binding,
    whole: name == NIL,
    pos: tok.from,
  })
}

///|
fn request(p : Parser, from : Bool, phase : UInt16) -> UInt32 raise Bad {
  if from {
    if !at_word(p, N_FROM) {
      raise unexpected(p)
    }
    next_token(p)
  }
  if p.tok.kind != T_STR {
    raise unexpected(p)
  }
  let specifier = p.tok.val
  next_token(p)
  let base = p.tmp.length()
  if p.tok.kind == K_WITH {
    next_token(p)
    expect(p, T_LBRACE)
    while p.tok.kind != T_RBRACE {
      if !is_word(p.tok.kind) && p.tok.kind != T_STR {
        raise unexpected(p)
      }
      let key = word(p)
      let pos = p.tok.from
      next_token(p)
      expect(p, T_COLON)
      if p.tok.kind != T_STR {
        raise unexpected(p)
      }
      let mut i = p.tmp.length()
      p.tmp.push(key)
      p.tmp.push(p.tok.val)
      while i > base {
        let prev = p.tmp[i - 2]
        if key == prev {
          raise fault(p, pos, "Duplicate import attribute")
        }
        if !before(name_bytes(p, key), name_bytes(p, prev)) {
          break
        }
        p.tmp[i] = prev
        p.tmp[i + 1] = p.tmp[i - 1]
        i -= 2
      }
      p.tmp[i] = key
      p.tmp[i + 1] = p.tok.val
      next_token(p)
      if !eat(p, T_COMMA) {
        break
      }
    }
    next_token(p)
  }
  semicolon(p)
  for i in 0..<p.requests.length() {
    let r = p.requests[i]
    if r.phase != phase || r.specifier != specifier {
      continue
    }
    let j = r.attributes.reinterpret_as_int()
    if p.lists[j].reinterpret_as_int() != p.tmp.length() - base {
      continue
    }
    let mut same = true
    for k in 0..<(p.tmp.length() - base) {
      if p.lists[j + 1 + k] != p.tmp[base + k] {
        same = false
      }
    }
    if same {
      p.tmp.truncate(base)
      return i.reinterpret_as_uint()
    }
  }
  let attributes = list_from(p, base)
  let id = p.requests.length().reinterpret_as_uint()
  p.requests.push({ specifier, attributes, phase })
  id
}

///|
fn before(a : ArrayView[Byte], b : ArrayView[Byte]) -> Bool {
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  for i in 0..<n {
    if a[i] != b[i] {
      return a[i] < b[i]
    }
  }
  a.length() < b.length()
}
