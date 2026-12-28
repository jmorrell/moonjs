// Syntax only while it's needed.
// Ported from .upstream/blood-browser/pkg/engine/js/parser_lazy.blood.

///|
#derive(Eq, Debug)
pub(all) struct Counts {
  refs : UInt32
  scopes : UInt32
  funcs : UInt32
  classes : UInt32
  members : UInt32
  bindings : UInt32
}

///|
#derive(Eq, Debug)
pub(all) struct Span {
  /// Where to begin reading: the `(` of the parameters, an arrow function's first token,
  /// a field's value, the `{` of a static block.
  mut open : UInt32
  mut first : Counts
  mut end : Counts
  /// Its nodes aren't there.
  mut absent : Bool
}

///|
/// Shorter functions keep their nodes, unless one around them goes.
const KEEP_BELOW : UInt32 = 120U

///|
fn set_cur(p : Parser, c : Counts) -> Unit {
  p.cur_refs = c.refs
  p.cur_scopes = c.scopes
  p.cur_funcs = c.funcs
  p.cur_classes = c.classes
  p.cur_members = c.members
  p.cur_bindings = c.bindings
}

///|
fn counts(p : Parser) -> Counts {
  if p.replay {
    return {
      refs: p.cur_refs,
      scopes: p.cur_scopes,
      funcs: p.cur_funcs,
      classes: p.cur_classes,
      members: p.cur_members,
      bindings: p.cur_bindings,
    }
  }
  {
    refs: p.refs.length().reinterpret_as_uint(),
    scopes: p.scopes.length().reinterpret_as_uint(),
    funcs: p.funcs.length().reinterpret_as_uint(),
    classes: p.classes.length().reinterpret_as_uint(),
    members: p.members.length().reinterpret_as_uint(),
    bindings: p.bindings.length().reinterpret_as_uint(),
  }
}

///|
fn scope_count(p : Parser) -> Int {
  if p.replay {
    p.cur_scopes.reinterpret_as_int()
  } else {
    p.scopes.length()
  }
}

///|
fn func_count(p : Parser) -> Int {
  if p.replay {
    p.cur_funcs.reinterpret_as_int()
  } else {
    p.funcs.length()
  }
}

///|
/// Where an arrow function began, before what is now known to be its parameters.
fn arrow_start(
  p : Parser,
  from : UInt32,
  refs : UInt32,
  scopes : Int,
  funcs : Int,
) -> Counts {
  let c = counts(p)
  let mut classes = c.classes
  let mut members = c.members
  while classes > 0U && p.classes[classes.reinterpret_as_int() - 1].from >= from {
    classes -= 1U
    let fm = p.classes[classes.reinterpret_as_int()].first_member
    if fm < members {
      members = fm
    }
  }
  {
    refs,
    scopes: scopes.reinterpret_as_uint(),
    funcs: funcs.reinterpret_as_uint(),
    classes,
    members,
    bindings: c.bindings,
  }
}

///|
/// Whether the function that comes next is only stepped over.
fn skipping(p : Parser) -> Bool {
  p.replay && p.cur_funcs != p.target
}

///|
/// Step over function `cur_funcs`, or over the arrow function `f`. Leaves the token after it.
fn step_over(p : Parser, f : UInt32) -> Unit raise Bad {
  let fi = f.reinterpret_as_int()
  set_cur(p, p.spans[fi].end)
  let to = p.funcs[fi].to
  p.at = to.reinterpret_as_int()
  p.tok.to = to
  next_token(p)
}

///|
priv struct Marks {
  nodes : Int
  lists : Int
  nums : Int
}

///|
fn marks(p : Parser) -> Marks {
  { nodes: p.nodes.length(), lists: p.lists.length(), nums: p.nums.length() }
}

///|
/// Function `f` is over, and the token after it is at hand. Let its syntax go, unless it's called
/// on the spot or too short to matter.
fn settle(p : Parser, f : UInt32, before : Marks) -> Unit {
  if p.replay {
    return
  }
  let fi = f.reinterpret_as_int()
  let end = counts(p)
  p.spans[fi].end = end
  if !p.options.lazy_parse || p.funcs[fi].to - p.funcs[fi].from < KEEP_BELOW {
    return
  }
  // `(function(){})()`, `(function(){}.call(this))`, and the last argument of a call.
  if p.tok.kind == T_LPAREN || p.tok.kind == T_RPAREN || p.tok.kind == T_DOT {
    return
  }
  p.nodes.truncate(before.nodes)
  p.lists.truncate(before.lists)
  p.nums.truncate(before.nums)
  let first = p.spans[fi].first
  for g in first.funcs.reinterpret_as_int()..<p.spans.length() {
    p.spans[g].absent = true
  }
  part_with(p.funcs, p.scopes, p.classes, p.members, first)
}

///|
/// Whatever was counted since `from` leads to no list or node any more.
fn part_with(
  funcs : Array[Func],
  scopes : Array[Scope],
  classes : Array[Class],
  members : Array[Member],
  from : Counts,
) -> Unit {
  for i in from.funcs.reinterpret_as_int()..<funcs.length() {
    if funcs[i].params != 0U {
      funcs[i].params = GONE
    }
    funcs[i].body = GONE
  }
  for i in from.scopes.reinterpret_as_int()..<scopes.length() {
    if scopes[i].bindings != 0U {
      scopes[i].bindings = GONE
    }
    if scopes[i].hoisted != 0U {
      scopes[i].hoisted = GONE
    }
  }
  for i in from.classes.reinterpret_as_int()..<classes.length() {
    if classes[i].heritage != NIL {
      classes[i].heritage = GONE
    }
  }
  // A private name is a string, not a node.
  for i in from.members.reinterpret_as_int()..<members.length() {
    if !members[i].private && members[i].key != NIL {
      members[i].key = GONE
    }
  }
}

///|
/// `close_scope` while replaying: what the scope declares is known. Its list follows in `relist`.
fn reclose_scope(p : Parser) -> Bool {
  let top = p.open.length() - 1
  let sid = p.open[top].scope.reinterpret_as_int()
  let hoisted = p.open[top].hoisted.reinterpret_as_int()
  p.scopes[sid].hoisted = 0U
  if hoisted < p.hoisted.length() {
    p.scopes[sid].hoisted = p.lists.length().reinterpret_as_uint()
    p.lists.push((p.hoisted.length() - hoisted).reinterpret_as_uint())
    for i in hoisted..<p.hoisted.length() {
      p.lists.push(p.hoisted[i])
    }
    p.hoisted.truncate(hoisted)
  }
  p.open.truncate(top)
  p.cx.scope = p.scopes[sid].parent
  p.scopes[sid].bindings != 0U
}

///|
/// Lists of the bindings of the scopes that were opened, in the order they were declared.
fn relist(p : Parser, first : UInt32, end : UInt32) -> Unit {
  let nscopes = p.undo.scopes.length()
  let at = Array::make(nscopes, 0U)
  let count = (end - first).reinterpret_as_int()
  let find : Array[UInt32] = Array(capacity=count)
  let first_i = first.reinterpret_as_int()
  let end_i = end.reinterpret_as_int()
  for b in first_i..<end_i {
    let sid = p.bindings[b].scope
    // They were opened in the order of their numbers.
    let mut lo = 0
    let mut hi = nscopes
    while lo < hi {
      let mid = (lo + hi) / 2
      if p.undo.scopes[mid].0 < sid {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    if lo < nscopes && p.undo.scopes[lo].0 == sid {
      at[lo] += 1U
      find.push(lo.reinterpret_as_uint())
    } else {
      find.push(NIL)
    }
  }
  for k in 0..<nscopes {
    let n = at[k]
    if n == 0U {
      continue
    }
    let list = p.lists.length().reinterpret_as_uint()
    p.scopes[p.undo.scopes[k].0.reinterpret_as_int()].bindings = list
    p.lists.push(n)
    for _ in 0..<n.reinterpret_as_int() {
      p.lists.push(0U)
    }
    at[k] = list + 1U
  }
  for i in 0..<find.length() {
    let k = find[i]
    if k == NIL {
      continue
    }
    let ki = k.reinterpret_as_int()
    p.lists[at[ki].reinterpret_as_int()] = first + i.reinterpret_as_uint()
    at[ki] += 1U
  }
}

///|
/// The number in `copies` for the declaration with ref `r`, or NIL.
fn copy_ref(p : Parser, r : UInt32) -> UInt32 {
  let mut lo = 0
  let mut hi = p.copies.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    if p.copies[mid].0 < r {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  if lo < p.copies.length() && p.copies[lo].0 == r {
    p.copies[lo].1
  } else {
    NIL
  }
}

///|
/// What `reparse` changed besides adding nodes at the end.
pub(all) struct Undo {
  func : UInt32
  params : UInt32
  body : UInt32
  mut nodes : Int
  mut lists : Int
  mut nums : Int
  /// Number, list of bindings, list of functions.
  scopes : Array[(UInt32, UInt32, UInt32)]
  classes : Array[(UInt32, UInt32)]
  members : Array[(UInt32, UInt32)]
}

///|
fn Undo::empty() -> Undo {
  {
    func: 0U,
    params: 0U,
    body: 0U,
    nodes: 0,
    lists: 0,
    nums: 0,
    scopes: [],
    classes: [],
    members: [],
  }
}

///|
/// Whether `reparse` is needed before function `f` of `t` can be compiled.
pub fn is_absent(t : Program, f : UInt32) -> Bool {
  let fi = f.reinterpret_as_int()
  fi < t.spans.length() && t.spans[fi].absent
}

///|
/// Bring back the syntax of function `f`. None can only mean a fault in here: the text was parsed before.
pub fn reparse(t : Program, f : UInt32) -> Undo? {
  let fi = f.reinterpret_as_int()
  let span = t.spans[fi]
  // Copy `func` before replay mutates `t.funcs[fi]` in place.
  let func = t.funcs[fi].copy()
  let orig_names_strs = t.names.strs
  t.names.strs = t.strs
  let undo : Undo = {
    func: f,
    params: func.params,
    body: func.body,
    nodes: t.nodes.length(),
    lists: t.lists.length(),
    nums: t.nums.length(),
    scopes: [],
    classes: [],
    members: [],
  }
  let p : Parser = {
    src: t.source,
    end: t.source.length() - PADDING,
    at: span.open.reinterpret_as_int(),
    tok: {
      kind: T_EOF,
      nl: false,
      esc: false,
      from: span.open,
      to: span.open,
      val: 0U,
      prev_to: span.open,
      num: 0.0,
    },
    // Whatever the surroundings allowed was used rightly.
    cx: {
      strict: func.strict,
      is_async: false,
      is_generator: false,
      in_params: false,
      can_return: true,
      new_target: true,
      super_property: true,
      super_call: true,
      no_arguments: false,
      static_block: false,
      in_loop: false,
      in_switch: false,
      no_in: false,
      labels: 0U,
      func: func.parent,
      scope: t.scopes[func.scope.reinterpret_as_int()].parent,
      var_open: 0U,
      body_ref: 0U,
    },
    is_module: t.is_module,
    goal: if t.is_module {
      Goal::Module
    } else {
      Goal::Script
    },
    options: Options::new(
      web_compat=true,
      strip_types=t.strip_types,
      regex_budget=32_000_000UL,
    ),
    depth: 0U,
    cover_err: NIL,
    cover_proto: false,
    last_yield: 0U,
    last_await: 0U,
    last_await_name: 0U,
    last_eval: NIL,
    sloppy_evals: [],
    strict_bad: NIL,
    octal_at: NIL,
    dup_param: NIL,
    share_params: false,
    has_top_await: false,
    err_msg: "",
    err_pos: 0U,
    names: t.names,
    one: FixedArray::make(128, 0U),
    extra: t.extra,
    buf: [],
    raw: [],
    check_nodes: NIL,
    nodes: t.nodes,
    lists: t.lists,
    nums: t.nums,
    funcs: t.funcs,
    classes: t.classes,
    members: t.members,
    scopes: t.scopes,
    bindings: t.bindings,
    binds: [],
    refs: t.refs,
    requests: [],
    imports: [],
    exports: [],
    local_exports: [],
    tmp: [],
    tmp_members: [],
    open: [],
    hoisted: [],
    annex: [],
    labels: [],
    spans: t.spans,
    copies: t.copies,
    replay: true,
    target: f,
    cur_refs: span.first.refs,
    cur_scopes: span.first.scopes,
    cur_funcs: span.first.funcs,
    cur_classes: span.first.classes,
    cur_members: span.first.members,
    cur_bindings: span.first.bindings,
    undo,
    astray: false,
    cond_yes: NIL,
    ts_no_gt_before: 0,
    ts_no_arrow_before: 0,
  }
  let done_pos = try {
    scan(p)
    match func.kind {
      Arrow => ignore(assign_inner(p))
      FieldInit => ignore(initializer(p, func.from, false))
      StaticBlock => ignore(initializer(p, func.from, true))
      _ =>
        ignore(
          function_rest(
            p,
            func.kind,
            func.name,
            func.from,
            func.is_async,
            func.is_generator,
            func.is_expr,
            func.from,
          ),
        )
    }
    p.funcs[fi].to
  } catch {
    Bad => NIL
  }
  // What it does itself is all it may have stepped through.
  let right = done_pos == func.to && p.open.is_empty() && !p.astray
  if right {
    relist(p, span.first.bindings, span.end.bindings)
  }
  t.strs = p.names.strs
  p.names.strs = orig_names_strs
  t.nodes = p.nodes
  t.lists = p.lists
  t.nums = p.nums
  t.extra = p.extra
  if !right {
    forget(t, undo)
    return None
  }
  Some(undo)
}

///|
/// Undo `reparse`.
pub fn forget(t : Program, u : Undo) -> Unit {
  let fi = u.func.reinterpret_as_int()
  t.funcs[fi].params = u.params
  t.funcs[fi].body = u.body
  for i in 0..<u.scopes.length() {
    let s = u.scopes[i]
    let si = s.0.reinterpret_as_int()
    t.scopes[si].bindings = s.1
    t.scopes[si].hoisted = s.2
  }
  for i in 0..<u.classes.length() {
    let c = u.classes[i]
    t.classes[c.0.reinterpret_as_int()].heritage = c.1
  }
  for i in 0..<u.members.length() {
    let m = u.members[i]
    t.members[m.0.reinterpret_as_int()].key = m.1
  }
  t.nodes.truncate(u.nodes)
  t.lists.truncate(u.lists)
  t.nums.truncate(u.nums)
}

///|
/// Let all nodes of a program go whose top level has been compiled. Returns the freed bytes.
pub fn shed(t : Program) -> UInt64 {
  if t.spans.length() != t.funcs.length() || t.nodes.is_empty() {
    return 0UL
  }
  let freed = t.nodes.length().to_uint64() * 24UL +
    t.lists.length().to_uint64() * 4UL +
    t.nums.length().to_uint64() * 8UL
  t.nodes = []
  // List 0 is the empty one of every scope without bindings.
  t.lists = [0U]
  t.nums = []
  for i in 1..<t.spans.length() {
    t.spans[i].absent = true
  }
  part_with(t.funcs, t.scopes, t.classes, t.members, {
    refs: 0U,
    scopes: 0U,
    funcs: 0U,
    classes: 0U,
    members: 0U,
    bindings: 0U,
  })
  for i in 0..<t.requests.length() {
    if t.requests[i].attributes != 0U {
      t.requests[i].attributes = GONE
    }
  }
  t.body = GONE
  freed
}
