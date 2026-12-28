// Names: which binding each use means, decided in one pass without walking scopes.
// Ported from .upstream/blood-browser/pkg/engine/js/scope.blood.

///|
priv struct Open {
  scope : UInt32
  first_ref : UInt32
  mut first_bind : UInt32
  mut last_bind : UInt32
  hoisted : UInt32
  annex : UInt32
}

///|
priv struct BindExtra {
  /// Next binding of the same scope.
  mut next : UInt32
  /// The binding of the same name this one hides.
  mut shadow : UInt32
  /// It can't be what a ref before this one means.
  mut lo : UInt32
  /// Refs before this one may run before it's initialized.
  mut init : UInt32
  /// Most recent var declaration, even if it redeclares a parameter or function.
  mut last_var : UInt32
  /// Of a `CatchParam`: 1 in a pattern. Of a `PrivateName`: P_ bits.
  mut mark : UInt32
}

///|
const P_GETTER : UInt32 = 1U

///|
const P_SETTER : UInt32 = 2U

///|
const P_OTHER : UInt32 = 4U

///|
const P_STATIC : UInt32 = 8U

///|
/// Set in `Ref.scope` while no scope has claimed the ref.
const UNCLAIMED : UInt32 = 0x8000_0000U

///|
/// A function declared in a sloppy block, looking for a way out to its function (Annex B).
priv struct Annex {
  node : UInt32
  name : UInt32
  scope : UInt32
}

///|
fn ref_count(p : Parser) -> UInt32 {
  if p.replay {
    p.cur_refs
  } else {
    p.refs.length().reinterpret_as_uint()
  }
}

///|
fn open_scope(p : Parser, kind : ScopeKind) -> UInt32 {
  let first = ref_count(p)
  open_scope_from(p, kind, first)
}

///|
fn open_scope_from(p : Parser, kind : ScopeKind, first_ref : UInt32) -> UInt32 {
  if p.replay {
    let ix = p.cur_scopes
    p.cur_scopes += 1U
    let old = p.scopes[ix.reinterpret_as_int()]
    p.undo.scopes.push((ix, old.bindings, old.hoisted))
    p.open.push({
      scope: ix,
      first_ref,
      first_bind: NIL,
      last_bind: NIL,
      hoisted: p.hoisted.length().reinterpret_as_uint(),
      annex: 0U,
    })
    p.cx.scope = ix
    return ix
  }
  let ix = p.scopes.length().reinterpret_as_uint()
  p.scopes.push({
    kind,
    heap: false,
    has_eval: false,
    by_name: false,
    parent: p.cx.scope,
    func: p.cx.func,
    bindings: 0U,
    hoisted: 0U,
  })
  p.open.push({
    scope: ix,
    first_ref,
    first_bind: NIL,
    last_bind: NIL,
    hoisted: p.hoisted.length().reinterpret_as_uint(),
    annex: p.annex.length().reinterpret_as_uint(),
  })
  p.cx.scope = ix
  ix
}

///|
fn add_ref(p : Parser, name : UInt32) -> UInt32 {
  if p.replay {
    let ix = p.cur_refs
    p.cur_refs += 1U
    return ix
  }
  let ix = p.refs.length().reinterpret_as_uint()
  let ni = name.reinterpret_as_int()
  let prev = p.names.info[ni].pending
  p.refs.push({
    name,
    binding: prev,
    scope: p.cx.scope | UNCLAIMED,
    dynamic: false,
    tdz: false,
    write: false,
    decl: false,
  })
  p.names.info[ni].pending = ix
  ix
}

///|
/// Adds a binding to the open scope at `at` in `p.open`.
fn add_binding(
  p : Parser,
  at : Int,
  name : UInt32,
  kind : BindKind,
  lo : UInt32,
) -> UInt32 {
  if p.replay {
    return NIL
  }
  let ix = p.bindings.length().reinterpret_as_uint()
  let scope = p.open[at].scope
  p.bindings.push({
    name,
    kind,
    scope,
    captured: false,
    tdz: false,
    assigned: false,
    slot: 0U,
  })
  let ni = name.reinterpret_as_int()
  let head = p.names.info[ni].bind
  let mut shadow = head
  if head != NIL && p.bindings[head.reinterpret_as_int()].scope == scope {
    p.scopes[scope.reinterpret_as_int()].by_name = true
  }
  if head != NIL && p.bindings[head.reinterpret_as_int()].scope > scope {
    // A `var` under a catch parameter of the same name.
    let mut above = head
    while true {
      shadow = p.binds[above.reinterpret_as_int()].shadow
      if shadow == NIL || p.bindings[shadow.reinterpret_as_int()].scope <= scope {
        break
      }
      above = shadow
    }
    p.binds[above.reinterpret_as_int()].shadow = ix
  } else {
    p.names.info[ni].bind = ix
  }
  p.binds.push({ next: NIL, shadow, lo, init: NIL, last_var: NIL, mark: 0U })
  let last = p.open[at].last_bind
  if last == NIL {
    p.open[at].first_bind = ix
  } else {
    p.binds[last.reinterpret_as_int()].next = ix
  }
  p.open[at].last_bind = ix
  ix
}

///|
fn redeclared(p : Parser, name : UInt32, pos : UInt32) -> Bad {
  let text = name_text(p, name)
  fault(p, pos, "Identifier '\{text}' has already been declared")
}

///|
fn name_text(p : Parser, name : UInt32) -> String {
  let r = p.names.strs[name.reinterpret_as_int()]
  let at = (r.from & 0x7FFF_FFFFU).reinterpret_as_int()
  let to = at + r.len.reinterpret_as_int()
  if r.from >= IN_EXTRA {
    return utf8_lossy_to_string(p.extra[at:to])
  }
  utf8_lossy_to_string(p.src[at:to])
}

///|
fn is_lexical(k : BindKind) -> Bool {
  k == BindKind::Let ||
  k == BindKind::Const ||
  k == BindKind::Class ||
  k == BindKind::Import
}

///|
/// Whether functions declared in this scope are like `var`s and may repeat.
fn var_functions(p : Parser, scope : UInt32) -> Bool {
  match p.scopes[scope.reinterpret_as_int()].kind {
    Script | Function | FunctionBody | Eval => true
    _ => false
  }
}

///|
/// `let`, `const`, `class`, an import, or a function in a block or module, in the innermost scope.
fn declare_lexical(
  p : Parser,
  name : UInt32,
  kind : BindKind,
  pos : UInt32,
  plain_function : Bool,
) -> UInt32 raise Bad {
  if p.replay {
    return NIL
  }
  let at = p.open.length() - 1
  let cur = p.open[at].scope
  let first_ref = p.open[at].first_ref
  let floor = p.open[p.cx.var_open.reinterpret_as_int()].scope
  let mut h = p.names.info[name.reinterpret_as_int()].bind
  let nested = cur != floor
  while h != NIL {
    let hi = h.reinterpret_as_int()
    let b = p.bindings[hi]
    if b.scope == cur {
      if plain_function &&
        b.kind == BindKind::Function &&
        p.binds[hi].mark == 1U &&
        !p.cx.strict {
        return h
      }
      raise redeclared(p, name, pos)
    }
    let parent = p.scopes[cur.reinterpret_as_int()].parent
    if b.scope == parent {
      if b.kind == BindKind::CatchParam &&
        p.scopes[cur.reinterpret_as_int()].kind == ScopeKind::Block {
        raise redeclared(p, name, pos)
      }
      if b.kind == BindKind::Param &&
        p.scopes[cur.reinterpret_as_int()].kind == ScopeKind::FunctionBody {
        raise redeclared(p, name, pos)
      }
    }
    if b.scope < floor {
      break
    }
    if nested &&
      p.binds[hi].last_var != NIL &&
      p.binds[hi].last_var >= first_ref {
      raise redeclared(p, name, pos)
    }
    h = p.binds[hi].shadow
  }
  let b = add_binding(p, at, name, kind, p.cx.body_ref)
  if plain_function {
    p.binds[b.reinterpret_as_int()].mark = 1U
  }
  b
}

///|
/// `var name`, whose identifier is ref `r`.
fn declare_var(
  p : Parser,
  name : UInt32,
  r : UInt32,
  pos : UInt32,
) -> Unit raise Bad {
  if p.replay {
    return
  }
  let at = p.cx.var_open.reinterpret_as_int()
  let floor = p.open[at].scope
  let mut h = p.names.info[name.reinterpret_as_int()].bind
  while h != NIL {
    let hi = h.reinterpret_as_int()
    let b = p.bindings[hi]
    if b.scope < floor {
      break
    }
    if b.scope == floor {
      if is_lexical(b.kind) {
        raise redeclared(p, name, pos)
      }
      p.binds[hi].last_var = r
      // A module's functions are lexical.
      if b.kind == BindKind::Function && !var_functions(p, floor) {
        raise redeclared(p, name, pos)
      }
      return
    }
    if !(b.kind == BindKind::CatchParam && p.binds[hi].mark == 0U) {
      raise redeclared(p, name, pos)
    }
    h = p.binds[hi].shadow
  }
  let b = add_binding(p, at, name, BindKind::Var, p.cx.body_ref)
  p.binds[b.reinterpret_as_int()].last_var = r
}

///|
/// A function declaration's name. `plain` for one that is neither async nor a generator.
fn declare_function(
  p : Parser,
  name : UInt32,
  pos : UInt32,
  plain : Bool,
) -> Unit raise Bad {
  if p.replay {
    return
  }
  let at = p.open.length() - 1
  let cur = p.open[at].scope
  if at.reinterpret_as_uint() != p.cx.var_open || !var_functions(p, cur) {
    ignore(declare_lexical(p, name, BindKind::Function, pos, plain))
    return
  }
  let h = p.names.info[name.reinterpret_as_int()].bind
  if h != NIL && p.bindings[h.reinterpret_as_int()].scope == cur {
    let hi = h.reinterpret_as_int()
    let kind = p.bindings[hi].kind
    if is_lexical(kind) {
      raise redeclared(p, name, pos)
    }
    if kind == BindKind::Var {
      p.bindings[hi].kind = BindKind::Function
    } else if kind == BindKind::Param {
      p.bindings[hi].assigned = true
    }
    return
  }
  ignore(add_binding(p, at, name, BindKind::Function, p.cx.body_ref))
}

///|
fn declare_param(p : Parser, name : UInt32, pos : UInt32) -> Unit {
  if p.replay {
    return
  }
  let at = p.open.length() - 1
  let h = p.names.info[name.reinterpret_as_int()].bind
  if h != NIL && p.bindings[h.reinterpret_as_int()].scope == p.open[at].scope {
    if p.dup_param == NIL {
      p.dup_param = pos
    }
    return
  }
  ignore(add_binding(p, at, name, BindKind::Param, 0U))
}

///|
/// Marks bindings `from..to` as initialized by the time what follows runs.
fn initialized(p : Parser, from : Int, to : Int) -> Unit {
  let r = ref_count(p)
  for b in from..<to {
    if p.bindings[b].scope == p.cx.scope {
      p.binds[b].init = r
    }
  }
}

///|
/// Whether a use in function `f` can only run once the code up to it, in function `outer`, has:
/// not so for a function declaration, which can be called before it's reached.
fn in_hoisted(p : Parser, f : UInt32, outer : UInt32) -> Bool {
  let mut g = f
  while true {
    let parent = p.funcs[g.reinterpret_as_int()].parent
    if parent == outer || parent == NIL {
      break
    }
    g = parent
  }
  let func = p.funcs[g.reinterpret_as_int()]
  func.kind == FuncKind::Normal && !func.is_expr
}

///|
/// Gives each binding of the innermost scope its uses and closes the scope. Answers whether it
/// declares anything.
fn close_scope(p : Parser) -> Bool {
  if p.replay {
    return reclose_scope(p)
  }
  let top = p.open.length() - 1
  let sid = p.open[top].scope
  let si = sid.reinterpret_as_int()
  let first_ref = p.open[top].first_ref
  let first_bind = p.open[top].first_bind
  let annex = p.open[top].annex.reinterpret_as_int()
  let hoisted = p.open[top].hoisted.reinterpret_as_int()
  let has_eval = p.last_eval != NIL && p.last_eval >= first_ref
  let share_params = p.share_params
  p.share_params = false
  let kind = p.scopes[si].kind
  let func = p.scopes[si].func
  if annex < p.annex.length() {
    filter_annex(p, annex, sid)
  }
  let mut heap = kind == ScopeKind::With
  if first_bind != NIL {
    let base = p.lists.length()
    p.lists.push(0U)
    let mut b = first_bind
    let mut slot = 0U
    while b != NIL {
      let bi = b.reinterpret_as_int()
      p.lists.push(b)
      let mut captured = claim(
        p,
        b,
        sid,
        func,
        first_ref,
        has_eval,
        kind == ScopeKind::Switch,
      )
      if share_params && p.bindings[bi].kind == BindKind::Param {
        p.bindings[bi].captured = true
        captured = true
      }
      if captured {
        heap = true
        p.bindings[bi].slot = slot
        slot += 1U
      }
      b = p.binds[bi].next
    }
    p.lists[base] = (p.lists.length() - base - 1).reinterpret_as_uint()
    p.scopes[si].bindings = base.reinterpret_as_uint()
  }
  if hoisted < p.hoisted.length() {
    let base = p.lists.length()
    p.lists.push((p.hoisted.length() - hoisted).reinterpret_as_uint())
    for i in hoisted..<p.hoisted.length() {
      p.lists.push(p.hoisted[i])
    }
    p.scopes[si].hoisted = base.reinterpret_as_uint()
    p.hoisted.truncate(hoisted)
  }
  // Claim eval calls only at scope close: an apparent parenthesized
  // expression containing one can still become an arrow parameter list.
  let mut dynamic = kind == ScopeKind::With
  if kind == ScopeKind::Function ||
    kind == ScopeKind::FunctionBody ||
    kind == ScopeKind::Eval {
    while !p.sloppy_evals.is_empty() {
      let at = p.sloppy_evals.length() - 1
      if p.sloppy_evals[at] < first_ref {
        break
      }
      dynamic = true
      p.sloppy_evals.truncate(at)
    }
  }
  if dynamic {
    // A with object or new var can hide identifiers, but never this,
    // new.target, super or private names.
    for r in first_ref.reinterpret_as_int()..<p.refs.length() {
      if p.refs[r].scope < UNCLAIMED {
        continue
      }
      let name = p.refs[r].name
      if name != N_THIS &&
        name != N_NEW_TARGET &&
        name != N_CALLEE &&
        !is_private_name(p, name) {
        p.refs[r].dynamic = true
      }
    }
  }
  p.scopes[si].heap = heap
  p.scopes[si].has_eval = has_eval
  p.open.truncate(top)
  p.cx.scope = p.scopes[si].parent
  first_bind != NIL
}

///|
/// Hands binding `b` its refs. Answers whether it's captured.
fn claim(
  p : Parser,
  b : UInt32,
  sid : UInt32,
  func : UInt32,
  first_ref : UInt32,
  has_eval : Bool,
  in_switch : Bool,
) -> Bool {
  let bi = b.reinterpret_as_int()
  let x = p.binds[bi]
  let bind = p.bindings[bi]
  let name = bind.name.reinterpret_as_int()
  let info = p.names.info[name]
  if info.bind == b {
    info.bind = x.shadow
  } else {
    let mut above = info.bind
    while p.binds[above.reinterpret_as_int()].shadow != b {
      above = p.binds[above.reinterpret_as_int()].shadow
    }
    p.binds[above.reinterpret_as_int()].shadow = x.shadow
  }
  let lo = if x.lo > first_ref { x.lo } else { first_ref }
  let checked = is_lexical(bind.kind)
  if has_eval {
    bind.captured = true
    bind.assigned = true
    bind.tdz = checked
  }
  let mut r = info.pending
  // Update in place: the pending link becomes the binding index.
  while r != NIL && r >= lo {
    let i = r.reinterpret_as_int()
    let next = p.refs[i].binding
    let scope = p.refs[i].scope & 0x7FFF_FFFFU
    let from = if scope == sid {
      func
    } else {
      p.scopes[scope.reinterpret_as_int()].func
    }
    p.refs[i].scope = scope
    if from != func || p.refs[i].dynamic {
      bind.captured = true
    }
    p.refs[i].binding = if p.refs[i].dynamic { NIL } else { b }
    if p.refs[i].write && (!p.refs[i].decl || bind.kind == BindKind::Var) {
      bind.assigned = true
    }
    if x.init != NIL && !p.refs[i].decl {
      if r < x.init ||
        (checked && (in_switch || (from != func && in_hoisted(p, from, func)))) {
        p.refs[i].tdz = true
        bind.tdz = true
      }
    }
    r = next
  }
  info.pending = r
  bind.captured
}

///|
/// Scope `sid` is closing: functions from blocks inside it can't pass if it declares their name
/// lexically.
fn filter_annex(p : Parser, from : Int, sid : UInt32) -> Unit {
  let mut to = from
  for i in from..<p.annex.length() {
    let a = p.annex[i]
    let mut ok = true
    if a.scope != sid {
      let mut h = p.names.info[a.name.reinterpret_as_int()].bind
      while h != NIL && p.bindings[h.reinterpret_as_int()].scope > sid {
        h = p.binds[h.reinterpret_as_int()].shadow
      }
      if h != NIL && p.bindings[h.reinterpret_as_int()].scope == sid {
        let hi = h.reinterpret_as_int()
        ok = p.bindings[hi].kind == BindKind::CatchParam &&
          p.binds[hi].mark == 0U
      }
    }
    if ok {
      p.annex[to] = a
      to += 1
    }
  }
  p.annex.truncate(to)
}

///|
/// The function scope on top is about to close: functions in its blocks that made it this far get
/// a `var` here (Annex B.3.2).
fn hoist_annex(p : Parser) -> Unit {
  let at = p.open.length() - 1
  let sid = p.open[at].scope
  let si = sid.reinterpret_as_int()
  let from = p.open[at].annex.reinterpret_as_int()
  for i in from..<p.annex.length() {
    let a = p.annex[i]
    if a.name == N_ARGUMENTS {
      continue
    }
    let h = p.names.info[a.name.reinterpret_as_int()].bind
    let mut b = NIL
    if h != NIL {
      let found = p.bindings[h.reinterpret_as_int()]
      if found.scope == sid {
        if found.kind != BindKind::Var && found.kind != BindKind::Function {
          continue
        }
        b = h
      } else if p.scopes[si].kind == ScopeKind::FunctionBody &&
        found.scope == p.scopes[si].parent {
        if found.kind == BindKind::Param {
          continue
        }
      }
    }
    if b == NIL {
      b = add_binding(p, at, a.name, BindKind::Var, p.cx.body_ref)
    }
    p.bindings[b.reinterpret_as_int()].assigned = true
    let rc = ref_count(p)
    let ni = a.node.reinterpret_as_int()
    p.nodes[ni].c = rc
    if p.options.lazy_parse {
      p.copies.push((p.nodes[ni].b, rc))
    }
    p.refs.push({
      name: a.name,
      binding: b,
      scope: sid,
      dynamic: false,
      tdz: false,
      write: true,
      decl: true,
    })
  }
  p.annex.truncate(from)
}

///|
/// Declares `this` and its like in the function scope on top if something in it uses them.
fn implicit(p : Parser, name : UInt32, kind : BindKind) -> Bool {
  let at = p.open.length() - 1
  let first = p.open[at].first_ref
  let ni = name.reinterpret_as_int()
  let used = p.names.info[ni].pending
  let evals = p.last_eval != NIL && p.last_eval >= first
  if !evals && (used == NIL || used < first) {
    return false
  }
  let h = p.names.info[ni].bind
  if h != NIL && p.bindings[h.reinterpret_as_int()].scope == p.open[at].scope {
    let hi = h.reinterpret_as_int()
    // A body binding can't shadow a parameter initializer's reference.
    if kind == BindKind::Arguments && p.bindings[hi].kind == BindKind::Var {
      p.bindings[hi].kind = kind
      p.binds[hi].lo = 0U
      return true
    }
    let lo = p.binds[hi].lo
    if lo <= first {
      return false
    }
    let mut r = used
    while r != NIL && r >= lo {
      r = p.refs[r.reinterpret_as_int()].binding
    }
    if r == NIL || r < first {
      return false
    }
    ignore(add_binding(p, at, name, kind, 0U))
    return true
  }
  ignore(add_binding(p, at, name, kind, 0U))
  true
}

///|
/// Everything still unclaimed belongs to no one here.
fn release_globals(p : Parser) -> Unit raise Bad {
  let dynamic = p.goal == Goal::Eval && p.options.direct
  for n in 0..<p.names.info.length() {
    let mut r = p.names.info[n].pending
    if r == NIL {
      continue
    }
    let nu = n.reinterpret_as_uint()
    if is_private_name(p, nu) {
      if !dynamic || !p.options.private_names.contains(name_text(p, nu)) {
        raise undeclared_private(p, nu, r)
      }
    }
    while r != NIL {
      let ri = r.reinterpret_as_int()
      let next = p.refs[ri].binding
      p.refs[ri].binding = NIL
      p.refs[ri].scope = p.refs[ri].scope & 0x7FFF_FFFFU
      r = next
    }
  }
}

///|
fn is_private_name(p : Parser, name : UInt32) -> Bool {
  (p.names.info[name.reinterpret_as_int()].word & 0xFFUL) == 35UL // '#'
}

///|
fn undeclared_private(p : Parser, name : UInt32, r : UInt32) -> Bad {
  let text = name_text(p, name)
  let mut oldest = r
  while p.refs[oldest.reinterpret_as_int()].binding != NIL {
    oldest = p.refs[oldest.reinterpret_as_int()].binding
  }
  let mut pos = 0U
  for i in 0..<p.nodes.length() {
    let n = p.nodes[i]
    if (n.op == Op::Private || n.op == Op::PrivateIn) && n.c == oldest {
      pos = n.pos
    }
  }
  fault(p, pos, "Private field '\{text}' must be declared in an enclosing class")
}
