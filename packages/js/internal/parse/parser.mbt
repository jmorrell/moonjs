// The parser: source text to the tree in `Program`, in one pass.
// Ported from .upstream/blood-browser/pkg/engine/js/parser.blood.
//
// Patterns and arrow parameters look like expressions until a `=` or `=>` says otherwise, so they
// are parsed as expressions and their nodes rewritten in place (`to_pattern`).

///|
pub(all) struct Options {
  /// Classic web scripts tolerate call() = value in dead branches. Standalone
  /// ECMAScript and module parsing retain the standard early error.
  mut web_compat : Bool
  /// For CreateDynamicFunction: the byte position of the generated
  /// closing parenthesis, not part of the caller's parameter text.
  mut dynamic_params_end : Int
  /// Keep no nodes of functions that aren't called on the spot: see parser_lazy.mbt.
  mut lazy_parse : Bool
  /// Start in strict code: a direct `eval` in strict code.
  mut strict : Bool
  /// The rest is for `Goal::Eval`. A direct `eval` sees the names around the call.
  mut direct : Bool
  /// The call stands in a function that isn't an arrow, or in a class field.
  mut new_target : Bool
  /// In a method: `super.x` is allowed.
  mut super_property : Bool
  /// In a derived constructor.
  mut super_call : Bool
  /// In a class field initializer, where `arguments` is not.
  mut no_arguments : Bool
  /// `#x` names that the classes around the call declare.
  mut private_names : Array[String]
  /// Optional AST node/list/string budget (0 = unlimited) derived from VM heap limit.
  mut max_nodes : Int
  /// Optional RegExp literal validation work budget (0 = default 32M).
  mut regex_budget : UInt64
  /// Accumulator for RegExp literal validation work consumed during parsing.
  mut regex_work : UInt64
  /// Opt-in erasable TypeScript syntax stripping directly during parsing.
  mut strip_types : Bool
}

///|
pub fn Options::new(
  web_compat? : Bool = false,
  dynamic_params_end? : Int = 0,
  lazy_parse? : Bool = false,
  strict? : Bool = false,
  direct? : Bool = false,
  new_target? : Bool = false,
  super_property? : Bool = false,
  super_call? : Bool = false,
  no_arguments? : Bool = false,
  private_names? : Array[String] = [],
  max_nodes? : Int = 0,
  regex_budget? : UInt64 = 0UL,
  regex_work? : UInt64 = 0UL,
  strip_types? : Bool = false,
) -> Options {
  {
    web_compat,
    dynamic_params_end,
    lazy_parse,
    strict,
    direct,
    new_target,
    super_property,
    super_call,
    no_arguments,
    private_names,
    max_nodes,
    regex_budget,
    regex_work,
    strip_types,
  }
}

///|
pub fn Options::default() -> Options {
  Options::new()
}

///|
/// What may be written where the parser is now.
priv struct Cx {
  mut strict : Bool
  mut is_async : Bool
  mut is_generator : Bool
  mut in_params : Bool
  mut can_return : Bool
  mut new_target : Bool
  mut super_property : Bool
  mut super_call : Bool
  mut no_arguments : Bool
  mut static_block : Bool
  mut in_loop : Bool
  mut in_switch : Bool
  /// `in` ends the expression: the head of a `for`.
  mut no_in : Bool
  /// Labels before this one belong to an outer function.
  mut labels : UInt32
  mut func : UInt32
  mut scope : UInt32
  /// Index in `Parser.open` of the scope `var` declares in.
  mut var_open : UInt32
  /// First ref of the function's body.
  mut body_ref : UInt32
}

///|
fn Cx::copy(self : Cx) -> Cx {
  {
    strict: self.strict,
    is_async: self.is_async,
    is_generator: self.is_generator,
    in_params: self.in_params,
    can_return: self.can_return,
    new_target: self.new_target,
    super_property: self.super_property,
    super_call: self.super_call,
    no_arguments: self.no_arguments,
    static_block: self.static_block,
    in_loop: self.in_loop,
    in_switch: self.in_switch,
    no_in: self.no_in,
    labels: self.labels,
    func: self.func,
    scope: self.scope,
    var_open: self.var_open,
    body_ref: self.body_ref,
  }
}

///|
priv struct Label {
  name : UInt32
  mut is_loop : Bool
}

///|
priv struct Parser {
  src : Array[Byte]
  end : Int
  /// Where the lexer reads next.
  mut at : Int
  mut tok : Token
  mut cx : Cx
  is_module : Bool
  goal : Goal
  options : Options
  mut depth : UInt32
  /// First `{a = 1}` or second `__proto__:` that is an error unless it turns out to be a pattern.
  mut cover_err : UInt32
  mut cover_proto : Bool
  /// Where the newest `yield` and `await` expressions were, and `await` as a name.
  mut last_yield : UInt32
  mut last_await : UInt32
  mut last_await_name : UInt32
  /// Refs of the newest direct `eval` calls.
  mut last_eval : UInt32
  sloppy_evals : Array[UInt32]
  /// First thing since the parameters or directives began that strict code forbids.
  mut strict_bad : UInt32
  mut octal_at : UInt32
  mut dup_param : UInt32
  /// For the scope that closes next: all of its parameters live in it.
  mut share_params : Bool
  mut has_top_await : Bool
  mut err_msg : String
  mut err_pos : UInt32
  names : Names
  one : FixedArray[UInt32]
  extra : Array[Byte]
  buf : Array[Byte]
  raw : Array[Byte]
  mut check_nodes : UInt32
  mut nodes : Array[Node]
  lists : Array[UInt32]
  nums : Array[Double]
  funcs : Array[Func]
  classes : Array[Class]
  members : Array[Member]
  scopes : Array[Scope]
  bindings : Array[Binding]
  binds : Array[BindExtra]
  refs : Array[Ref]
  requests : Array[Request]
  imports : Array[ImportEntry]
  exports : Array[ExportEntry]
  local_exports : Array[LocalExport]
  // Stacks: a construct pushes, then truncates to where it began.
  tmp : Array[UInt32]
  tmp_members : Array[Member]
  open : Array[Open]
  hoisted : Array[UInt32]
  annex : Array[Annex]
  labels : Array[Label]
  // parser_lazy.mbt
  spans : Array[Span]
  copies : Array[(UInt32, UInt32)]
  replay : Bool
  target : UInt32
  mut cur_refs : UInt32
  mut cur_scopes : UInt32
  mut cur_funcs : UInt32
  mut cur_classes : UInt32
  mut cur_members : UInt32
  mut cur_bindings : UInt32
  undo : Undo
  /// Replaying, a function ended with other numbers than the first time.
  mut astray : Bool
  // parser_ts.mbt
  mut cond_yes : UInt32
  mut ts_no_gt_before : Int
  mut ts_no_arrow_before : Int
}

///|
/// Set in `Node.flags` when the node was written in parentheses.
const F_PAREN : UInt16 = F_PARENED

///|
pub fn parse(
  source : ArrayView[Byte],
  goal : Goal,
  options : Options,
) -> Program raise SyntaxError {
  if source.length() > 0x4000_0000 {
    raise SyntaxError(message="Source is too long", pos=0U)
  }
  let src : Array[Byte] = Array(capacity=source.length() + PADDING)
  src.append(source)
  parse_owned(src, goal, options)
}

///|
/// Parses immutable `Bytes` / `BytesView` source.
pub fn parse_bytes(
  source : BytesView,
  goal : Goal,
  options : Options,
) -> Program raise SyntaxError {
  if source.length() > 0x4000_0000 {
    raise SyntaxError(message="Source is too long", pos=0U)
  }
  let len = source.length()
  let src : Array[Byte] = Array(capacity=len + PADDING)
  for i in 0..<len {
    src.push(source[i])
  }
  parse_owned(src, goal, options)
}

///|
/// Parses a UTF-16 MoonBit `String`, encoding it to WTF-8 (preserving lone surrogates).
pub fn parse_str(
  source : String,
  goal : Goal,
  options : Options,
) -> Program raise SyntaxError {
  let src = str_to_wtf8_with_slack(source, PADDING)
  parse_owned(src, goal, options)
}

///|
/// `parse` for a caller that has no further use for the text buffer, saving a copy.
pub fn parse_owned(
  source : Array[Byte],
  goal : Goal,
  options : Options,
) -> Program raise SyntaxError {
  let n = source.length()
  if n > 0x4000_0000 {
    raise SyntaxError(message="Source is too long", pos=0U)
  }
  for _ in 0..<PADDING {
    source.push(b'\x00')
  }
  let p = new_parser(source, goal, options)
  program(p) catch {
    Bad => raise SyntaxError(message=p.err_msg, pos=p.err_pos)
  }
  finish(p)
}

///|
/// Punctuation density predicts the node count much better than byte
/// length for both pretty-printed and minified code.
fn estimate(src : Array[Byte], end : Int) -> Int {
  if end < 4096 {
    return end / 3 + 16
  }
  let stride = end / 1024
  let mut marks = 0L
  for i in 0..<1024 {
    let c = src[i * stride].to_int()
    let kind = class_table[c]
    if c > 32 && (kind == 0 || kind >= 16) {
      marks += 1L
    }
  }
  let hint = if end < 12_582_912 { end.to_int64() } else { 12_582_912L }
  let est = (marks + 8L) * (hint / 1024L) * 5L / 4L
  if est > 2_097_152L {
    2_097_152
  } else {
    est.to_int()
  }
}

///|
fn new_parser(src : Array[Byte], goal : Goal, options : Options) -> Parser {
  let end = src.length() - PADDING
  let is_module = goal == Goal::Module
  let cx : Cx = {
    strict: is_module || options.strict,
    is_async: is_module,
    is_generator: false,
    in_params: false,
    can_return: false,
    new_target: options.new_target,
    super_property: options.super_property,
    super_call: options.super_call,
    no_arguments: options.no_arguments,
    static_block: false,
    in_loop: false,
    in_switch: false,
    no_in: false,
    labels: 0U,
    func: 0U,
    scope: NIL,
    var_open: 0U,
    body_ref: 0U,
  }
  let tok : Token = {
    kind: T_EOF,
    nl: false,
    esc: false,
    from: 0U,
    to: 0U,
    val: 0U,
    prev_to: 0U,
    num: 0.0,
  }
  let hint = if end < 4_194_304 { end } else { 4_194_304 }
  let raw_guess = estimate(src, end)
  let guess = if options.max_nodes > 0 && raw_guess > options.max_nodes {
    options.max_nodes
  } else {
    raw_guess
  }
  let nodes : Array[Node] = Array(capacity=guess)
  let check_nodes = if guess >= 16384 && guess <= 8388608 / 20 {
    nodes.capacity().reinterpret_as_uint()
  } else {
    NIL
  }
  let p : Parser = {
    src,
    end,
    at: 0,
    tok,
    cx,
    is_module,
    goal,
    options,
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
    names: names_new(hint / 32),
    one: FixedArray::make(128, 0U),
    extra: [],
    buf: [],
    raw: [],
    check_nodes,
    nodes,
    lists: Array(capacity=guess * 2 / 3),
    nums: Array(capacity=guess / 16),
    funcs: [],
    classes: [],
    members: [],
    scopes: [],
    bindings: [],
    binds: [],
    refs: Array(capacity=guess / 2),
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
    spans: [],
    copies: [],
    replay: false,
    target: NIL,
    cur_refs: 0U,
    cur_scopes: 0U,
    cur_funcs: 0U,
    cur_classes: 0U,
    cur_members: 0U,
    cur_bindings: 0U,
    undo: Undo::empty(),
    astray: false,
    cond_yes: NIL,
    ts_no_gt_before: 0,
    ts_no_arrow_before: 0,
  }
  seed(p)
  p.lists.push(0U)
  p
}

///|
/// Gives the names in `seeds_bytes` their fixed indexes.
fn seed(p : Parser) -> Unit {
  for i in 0..<seeds_bytes.length() {
    p.extra.push(seeds_bytes[i])
  }
  let mask_int = p.names.mask.to_int()
  for i in 0..<seed_hash.length() {
    let h = seed_hash[i]
    let mut at = (h & p.names.mask).to_int()
    while p.names.slots[at] != 0UL {
      at = (at + 1) & mask_int
    }
    p.names.slots[at] = ((h >> 32) << 32) | (i + 1).to_uint64()
    p.names.strs.push({ from: seed_from[i] | IN_EXTRA, len: seed_len[i] })
    p.names.info.push({ word: seed_word[i], pending: NIL, bind: NIL })
  }
}

///|
fn finish(p : Parser) -> Program {
  let strict = p.funcs[0].strict
  let body = p.funcs[0].body
  let has_top_await = p.has_top_await
  let is_module = p.is_module
  let lazy_mode = p.options.lazy_parse
  let strs = p.names.strs
  p.names.strs = []
  let mut nodes = p.nodes
  let mut lists = p.lists
  let mut nums = p.nums
  let mut names = p.names
  let mut spans = p.spans
  let mut copies = p.copies
  if lazy_mode {
    nodes = fitted(nodes)
    lists = fitted(lists)
    nums = fitted(nums)
    copies.sort_by(fn(a, b) { a.0.compare(b.0) })
  } else {
    names = Names::empty()
    spans = []
    copies = []
  }
  {
    nodes,
    lists,
    nums,
    strs,
    extra: p.extra,
    funcs: p.funcs,
    classes: p.classes,
    members: p.members,
    scopes: p.scopes,
    bindings: p.bindings,
    refs: p.refs,
    body,
    strict,
    is_module,
    strip_types: p.options.strip_types,
    has_top_await,
    requests: p.requests,
    imports: p.imports,
    exports: p.exports,
    source: p.src,
    spans,
    names,
    copies,
    in_function: false,
    outer_kind: FuncKind::Normal,
  }
}

///|
fn[T] fitted(v : Array[T]) -> Array[T] {
  if v.capacity() < v.length() * 2 + 1024 {
    return v
  }
  let out : Array[T] = Array(capacity=v.length() + v.length() / 8 + 8)
  out.append(v[:])
  out
}

///|
fn program(p : Parser) -> Unit raise Bad {
  let function = p.goal == Goal::FunctionBody
  if !function && p.src[0] == b'#' && p.src[1] == b'!' {
    p.at = line_end(p.src, 2, p.end)
  }
  let kind = match p.goal {
    Module => ScopeKind::Module
    Eval => ScopeKind::Eval
    FunctionBody => ScopeKind::Function
    _ => ScopeKind::Script
  }
  ignore(push_func(p, FuncKind::Normal, NIL, 0U))
  p.funcs[0].parent = NIL
  ignore(open_scope(p, kind))
  p.tok.nl = true
  scan(p)
  if function {
    p.cx.can_return = true
    p.cx.new_target = true
  }
  directives(p, false)
  while p.tok.kind != T_EOF {
    let s = if p.is_module { module_item(p) } else { statement(p, true) }
    p.tmp.push(s)
  }
  let body = list_from(p, 0)
  if p.is_module {
    resolve_exports(p)
  }
  let evals = p.last_eval != NIL
  if function {
    finish_function(p, 0U, 0U, { list: body, scope: 0U })
  } else {
    hoist_annex(p)
    ignore(close_scope(p))
  }
  release_globals(p)
  p.funcs[0].strict = p.cx.strict
  p.funcs[0].body = body
  p.funcs[0].has_direct_eval = evals
  p.funcs[0].to = p.end.reinterpret_as_uint()
}

///|
fn push_func(p : Parser, kind : FuncKind, name : UInt32, from : UInt32) -> UInt32 {
  if p.replay {
    let ix = p.cur_funcs
    p.cur_funcs += 1U
    return ix
  }
  let ix = p.funcs.length().reinterpret_as_uint()
  let first = counts(p)
  p.spans.push({ open: p.tok.from, first, end: first, absent: false })
  p.funcs.push({
    name,
    kind,
    is_async: false,
    is_generator: false,
    strict: false,
    is_expr: true,
    simple_params: true,
    expr_body: false,
    uses_this: false,
    uses_arguments: false,
    has_direct_eval: false,
    params: 0U,
    arity: 0U,
    body: 0U,
    scope: 0U,
    body_scope: 0U,
    parent: p.cx.func,
    from,
    to: from,
  })
  ix
}

// -- Small tools ----------------------------------------------------------------------------------

///|
fn grow_nodes(p : Parser) -> Unit {
  p.check_nodes = NIL
  if p.at == 0 || p.at * 3 < p.end * 2 {
    return
  }
  let used = p.nodes.length()
  let target = (used.to_int64() * p.end.to_int64() / p.at.to_int64()).to_int() +
    used / 8
  if target <= used {
    return
  }
  let nodes : Array[Node] = Array(capacity=target)
  nodes.append(p.nodes[:])
  p.nodes = nodes
}

///|
fn add(
  p : Parser,
  op : Op,
  flags : UInt16,
  a : UInt32,
  b : UInt32,
  c : UInt32,
  pos : UInt32,
) -> UInt32 {
  let ix = p.nodes.length().reinterpret_as_uint()
  if ix == p.check_nodes {
    grow_nodes(p)
  }
  p.nodes.push({ op, flags, a, b, c, pos })
  ix
}

///|
/// Moves what's on `p.tmp` from `base` on into a new list.
fn list_from(p : Parser, base : Int) -> UInt32 {
  let n = p.tmp.length()
  if n == base {
    return 0U
  }
  let at = p.lists.length().reinterpret_as_uint()
  p.lists.push((n - base).reinterpret_as_uint())
  for i in base..<n {
    p.lists.push(p.tmp[i])
  }
  p.tmp.truncate(base)
  at
}

///|
fn expect(p : Parser, kind : Int) -> Unit raise Bad {
  if p.tok.kind != kind {
    raise unexpected(p)
  }
  next_token(p)
}

///|
/// Moves past the token if it's a `kind`.
fn eat(p : Parser, kind : Int) -> Bool raise Bad {
  if p.tok.kind != kind {
    return false
  }
  next_token(p)
  true
}

///|
/// The word `name`, written without escapes, which matters for words that aren't reserved.
fn at_word(p : Parser, name : UInt32) -> Bool {
  p.tok.kind == T_NAME && p.tok.val == name && !p.tok.esc
}

///|
/// The token after the current one.
fn peek(p : Parser) -> Token raise Bad {
  let tok = p.tok.copy()
  let at = p.at
  let octal_at = p.octal_at
  next_token(p)
  let t = p.tok.copy()
  p.tok = tok
  p.at = at
  p.octal_at = octal_at
  t
}

///|
fn semicolon(p : Parser) -> Unit raise Bad {
  if p.tok.kind == T_SEMI {
    next_token(p)
    return
  }
  if p.tok.kind == T_RBRACE || p.tok.kind == T_EOF || p.tok.nl {
    return
  }
  raise unexpected(p)
}

///|
fn deeper(p : Parser) -> Unit raise Bad {
  p.depth += 1U
  if p.depth > MAX_DEPTH {
    raise too_deep(p)
  }
}

///|
fn too_deep(p : Parser) -> Bad {
  let pos = p.tok.from
  fault(p, pos, "Source is nested too deeply")
}

///|
/// Refuses a name from the special range (`name < N_SPECIAL_END`) where it can't be an identifier.
/// `binding` when it's being declared or assigned.
fn check_name(
  p : Parser,
  name : UInt32,
  pos : UInt32,
  binding : Bool,
) -> Unit raise Bad {
  if name == N_AWAIT {
    if p.cx.is_async || p.is_module || p.cx.static_block {
      raise fault(p, pos, "Unexpected reserved word")
    }
    p.last_await_name = pos + 1U
    return
  }
  if name == N_YIELD && p.cx.is_generator {
    raise fault(p, pos, "Unexpected identifier 'yield'")
  }
  if name == N_ARGUMENTS && p.cx.no_arguments && !binding {
    raise fault(
      p,
      pos,
      "'arguments' is not allowed in class field initializer or static initialization block",
    )
  }
  if name >= N_EVAL {
    if !binding {
      return
    }
    if p.cx.strict {
      raise fault(p, pos, "Unexpected eval or arguments in strict mode")
    }
  } else if p.cx.strict {
    if name == N_LET {
      raise fault(p, pos, "let is disallowed as a lexically bound name")
    }
    raise fault(p, pos, "Unexpected strict mode reserved word")
  }
  if p.strict_bad == NIL {
    p.strict_bad = pos
  }
}

///|
/// An `Ident` node with a ref for the name token.
fn ident(p : Parser, name : UInt32, pos : UInt32) -> UInt32 raise Bad {
  if name < N_SPECIAL_END {
    check_name(p, name, pos, false)
  }
  let r = add_ref(p, name)
  add(p, Op::Ident, 0, name, r, 0U, pos)
}

///|
/// Whether the token kind can be used as a property/module word (`a.if`, `{ class: 1 }`).
fn is_word(kind : Int) -> Bool {
  kind >= T_ESCKW
}

///|
/// The S of a word token: a keyword's is its kind.
fn word(p : Parser) -> UInt32 {
  if p.tok.kind >= T_KEYWORD {
    (p.tok.kind - T_KEYWORD).reinterpret_as_uint()
  } else {
    p.tok.val
  }
}

// -- Functions ------------------------------------------------------------------------------------

///|
/// A function from its `(` on. `from` is where its text begins. Leaves the token after the `}`.
fn function_rest(
  p : Parser,
  kind : FuncKind,
  name : UInt32,
  name_pos : UInt32,
  is_async : Bool,
  is_generator : Bool,
  is_expr : Bool,
  from : UInt32,
) -> UInt32 raise Bad {
  if skipping(p) {
    let f = p.cur_funcs
    step_over(p, f)
    return f
  }
  deeper(p)
  let before = marks(p)
  let saved = p.cx.copy()
  let last_yield = p.last_yield
  let last_await = p.last_await
  let last_await_name = p.last_await_name
  let strict_bad = p.strict_bad
  let dup_param = p.dup_param
  let f = push_func(p, kind, name, from)
  let fi = f.reinterpret_as_int()
  p.funcs[fi].is_expr = is_expr
  p.strict_bad = NIL
  p.dup_param = NIL
  if name != NIL &&
    name != N_AWAIT &&
    name < N_SPECIAL_END &&
    name >= N_RESERVED &&
    kind == FuncKind::Normal {
    p.strict_bad = name_pos
  }
  p.cx.func = f
  p.cx.is_async = is_async
  p.cx.is_generator = is_generator
  p.cx.can_return = true
  p.cx.new_target = true
  p.cx.super_property = kind != FuncKind::Normal
  p.cx.super_call = kind == FuncKind::DerivedConstructor
  p.cx.no_arguments = false
  p.cx.static_block = false
  p.cx.no_in = false
  p.cx.body_ref = 0U
  let scope = open_scope(p, ScopeKind::Function)
  p.cx.var_open = (p.open.length() - 1).reinterpret_as_uint()
  let first_bind = p.bindings.length()
  let first_scope = scope_count(p)
  let first_ref = ref_count(p)
  if p.tok.kind != T_LPAREN {
    raise unexpected(p)
  }
  p.cx.in_params = true
  let params_at = p.tok.from
  next_token(p)
  // TypeScript fake `this: Context` first parameter (erased completely from runtime params)
  if p.options.strip_types &&
    p.tok.kind == K_THIS &&
    kind != FuncKind::ClassConstructor &&
    kind != FuncKind::DerivedConstructor {
    next_token(p)
    if p.tok.kind == T_COLON {
      ts_skip_type_annotation(p)
    }
    if p.tok.kind == T_COMMA {
      next_token(p)
    } else if p.tok.kind != T_RPAREN {
      raise unexpected(p)
    }
  }
  let base = p.tmp.length()
  let mut simple = true
  let mut arity = 0U
  let is_ctor = kind == FuncKind::ClassConstructor ||
    kind == FuncKind::DerivedConstructor
  while p.tok.kind != T_RPAREN {
    if p.tok.kind == T_ELLIPSIS {
      let pos = p.tok.from
      next_token(p)
      let target = binding_target(p, B_PARAM)
      ts_opt_param_annotation(p)
      let rest = add(p, Op::PatRest, 0, target, 0U, 0U, pos)
      p.tmp.push(rest)
      simple = false
      if p.tok.kind != T_RPAREN {
        raise fault(p, p.tok.from, "Rest parameter must be last formal parameter")
      }
      break
    }
    if p.options.strip_types && is_ctor && ts_is_ctor_param_prop_modifier(p) {
      raise ts_unsupported(p, p.tok.from, "constructor parameter properties")
    }
    let mut e = binding_target(p, B_PARAM)
    ts_opt_param_annotation(p)
    if p.tok.kind == T_ASSIGN {
      e = with_default(p, e)
    }
    p.tmp.push(e)
    let op = p.nodes[e.reinterpret_as_int()].op
    if op != Op::Ident {
      simple = false
    }
    if op != Op::PatDefault && arity.reinterpret_as_int() == p.tmp.length() - base - 1 {
      arity += 1U
    }
    if p.tok.kind != T_COMMA {
      break
    }
    next_token(p)
  }
  if p.tok.kind != T_RPAREN {
    raise unexpected(p)
  }
  if f == 1U &&
    p.options.dynamic_params_end != 0 &&
    p.tok.from.reinterpret_as_int() != p.options.dynamic_params_end {
    raise fault(p, p.tok.from, "Invalid dynamic function parameter list")
  }
  let count = p.tmp.length() - base
  if kind == FuncKind::Getter && count != 0 {
    raise fault(p, params_at, "Getter must not have any formal parameters.")
  }
  if kind == FuncKind::Setter {
    if count != 1 {
      raise fault(p, params_at, "Setter must have exactly one formal parameter.")
    }
    if p.nodes[p.tmp[base].reinterpret_as_int()].op == Op::PatRest {
      raise fault(
        p,
        params_at,
        "Setter function argument must not be a rest parameter",
      )
    }
  }
  let params = list_from(p, base)
  p.cx.in_params = false
  next_token(p)
  if p.options.strip_types &&
    p.tok.kind == T_COLON &&
    !is_ctor &&
    kind != FuncKind::Setter {
    ts_skip_return_type(p)
  }
  if !simple {
    initialized(p, first_bind, p.bindings.length())
  }
  let unique = !simple || kind != FuncKind::Normal
  let body = function_body(p, scope, first_scope, first_ref, simple, unique)
  finish_function(p, f, scope, body)
  let to = p.tok.to
  let strict = p.cx.strict
  p.funcs[fi].is_async = is_async
  p.funcs[fi].is_generator = is_generator
  p.funcs[fi].is_expr = is_expr
  p.funcs[fi].strict = strict
  p.funcs[fi].simple_params = simple
  p.funcs[fi].arity = arity
  p.funcs[fi].params = params
  p.funcs[fi].to = to
  p.cx = saved
  p.last_yield = last_yield
  p.last_await = last_await
  p.last_await_name = last_await_name
  p.strict_bad = strict_bad
  p.dup_param = dup_param
  p.depth -= 1U
  next_token(p)
  settle(p, f, before)
  f
}

///|
priv struct Body {
  mut list : UInt32
  scope : UInt32
}

///|
/// `{ ... }` of a function whose parameters are done. Leaves the `}` as the token at hand.
fn function_body(
  p : Parser,
  scope : UInt32,
  first_scope : Int,
  first_ref : UInt32,
  simple : Bool,
  unique : Bool,
) -> Body raise Bad {
  if p.tok.kind != T_LBRACE {
    raise unexpected(p)
  }
  p.cx.body_ref = ref_count(p)
  p.cx.in_loop = false
  p.cx.in_switch = false
  p.cx.no_in = false
  p.cx.labels = p.labels.length().reinterpret_as_uint()
  let mut body_scope = scope
  // Closures among the parameters must not see the body's variables.
  let apart = if p.replay {
    p.funcs[p.cx.func.reinterpret_as_int()].body_scope != scope
  } else {
    p.scopes.length() != first_scope ||
    (p.last_eval != NIL && p.last_eval >= first_ref)
  }
  if apart {
    body_scope = open_scope(p, ScopeKind::FunctionBody)
    p.cx.var_open = (p.open.length() - 1).reinterpret_as_uint()
  }
  p.octal_at = NIL
  let base = p.tmp.length()
  next_token(p)
  directives(p, !simple)
  if p.dup_param != NIL && (unique || p.cx.strict) {
    raise fault(p, p.dup_param, "Duplicate parameter name not allowed in this context")
  }
  while p.tok.kind != T_RBRACE {
    let s = statement(p, true)
    p.tmp.push(s)
  }
  let list = list_from(p, base)
  { list, scope: body_scope }
}

///|
/// Closes the scopes of function `f`, whose body has been read.
fn finish_function(p : Parser, f : UInt32, scope : UInt32, body : Body) -> Unit {
  let fi = f.reinterpret_as_int()
  if p.replay {
    if body.scope != scope {
      ignore(reclose_scope(p))
    }
    ignore(reclose_scope(p))
    let end = p.spans[fi].end
    // The refs of `copies` were added after the body.
    if p.cur_scopes != end.scopes ||
      p.cur_funcs != end.funcs ||
      p.cur_classes != end.classes ||
      p.cur_members != end.members ||
      p.cur_refs > end.refs {
      p.astray = true
    }
    set_cur(p, end)
    p.funcs[fi].body = body.list
    return
  }
  let mut force_arguments = false
  hoist_annex(p)
  if body.scope != scope {
    let h = p.names.info[N_ARGUMENTS.reinterpret_as_int()].bind
    force_arguments = h != NIL &&
      p.bindings[h.reinterpret_as_int()].scope == body.scope &&
      p.bindings[h.reinterpret_as_int()].kind == BindKind::Var
    ignore(close_scope(p))
  }
  let func = p.funcs[fi]
  if func.kind != FuncKind::Arrow {
    func.uses_this = implicit(p, N_THIS, BindKind::This)
    if func.uses_this && func.kind == FuncKind::DerivedConstructor {
      // Uninitialized until `super()` returns, which no order of code can promise.
      let b = p.names.info[N_THIS.reinterpret_as_int()].bind
      p.binds[b.reinterpret_as_int()].init = NIL - 1U
    }
    ignore(implicit(p, N_NEW_TARGET, BindKind::NewTarget))
    ignore(implicit(p, N_CALLEE, BindKind::Callee))
    if func.kind != FuncKind::FieldInit && func.kind != FuncKind::StaticBlock {
      func.uses_arguments = implicit(p, N_ARGUMENTS, BindKind::Arguments)
      let existing = p.names.info[N_ARGUMENTS.reinterpret_as_int()].bind
      if force_arguments &&
        !func.uses_arguments &&
        (existing == NIL || p.bindings[existing.reinterpret_as_int()].scope != scope) {
        ignore(
          add_binding(
            p,
            p.open.length() - 1,
            N_ARGUMENTS,
            BindKind::Arguments,
            0U,
          ),
        )
        func.uses_arguments = true
      }
    }
    let dynamic = f == 1U && p.options.dynamic_params_end != 0
    if func.name != NIL &&
      func.kind == FuncKind::Normal &&
      func.is_expr &&
      !dynamic {
      ignore(implicit(p, func.name, BindKind::FunctionName))
    }
  }
  let first_ref = p.open[p.open.length() - 1].first_ref
  func.has_direct_eval = p.last_eval != NIL && p.last_eval >= first_ref
  // `arguments` of a sloppy function shares its variables with the parameters.
  p.share_params = func.uses_arguments && func.simple_params && !func.strict
  ignore(close_scope(p))
  func.scope = scope
  func.body_scope = body.scope
  func.body = body.list
}

///|
/// The string statements a function or program may begin with, pushed on `p.tmp`.
fn directives(p : Parser, complex_params : Bool) -> Unit raise Bad {
  while p.tok.kind == T_STR {
    let t = p.tok.copy()
    let s = statement(p, true)
    p.tmp.push(s)
    let e = p.nodes[s.reinterpret_as_int()].a
    if p.nodes[e.reinterpret_as_int()].op != Op::Str {
      return
    }
    // An escape or line continuation makes it another string.
    if t.val != N_USE_STRICT || t.esc {
      continue
    }
    if complex_params {
      raise fault(
        p,
        t.from,
        "Illegal 'use strict' directive in function with non-simple parameter list",
      )
    }
    if p.cx.strict {
      continue
    }
    p.cx.strict = true
    if p.strict_bad != NIL {
      raise fault(
        p,
        p.strict_bad,
        "Unexpected strict mode reserved word, eval or arguments",
      )
    }
    if p.octal_at != NIL {
      raise fault(p, p.octal_at, OCTAL_ESCAPE)
    }
  }
}

///|
/// An arrow function from its `=>` on. Its parameters are expressions on `p.tmp` from `base` on.
fn arrow_rest(
  p : Parser,
  is_async : Bool,
  from : UInt32,
  first_ref : UInt32,
  first_scope : Int,
  first_func : Int,
  base : Int,
) -> UInt32 raise Bad {
  if skipping(p) {
    let f = p.cur_funcs
    p.tmp.truncate(base)
    step_over(p, f)
    return add(p, Op::Arrow, 0, f, 0U, 0U, from)
  }
  if p.last_yield > from {
    raise fault(
      p,
      p.last_yield - 1U,
      "Yield expression not allowed in formal parameter",
    )
  }
  if p.last_await > from {
    raise fault(
      p,
      p.last_await - 1U,
      "Illegal await-expression in formal parameters of async function",
    )
  }
  if is_async && p.last_await_name > from {
    raise fault(p, p.last_await_name - 1U, "Unexpected reserved word")
  }
  deeper(p)
  let before = marks(p)
  let start = arrow_start(p, from, first_ref, first_scope, first_func)
  let saved = p.cx.copy()
  let strict_bad = p.strict_bad
  let dup_param = p.dup_param
  p.strict_bad = NIL
  p.dup_param = NIL
  let last_await = p.last_await
  let last_yield = p.last_yield
  let last_await_name = p.last_await_name
  let f = push_func(p, FuncKind::Arrow, NIL, from)
  let fi = f.reinterpret_as_int()
  if !p.replay {
    p.spans[fi].open = from
    let prev_first = p.spans[fi].first
    p.spans[fi].first = { ..start, bindings: prev_first.bindings }
  }
  p.cx.func = f
  let first_open = scope_count(p)
  let scope = open_scope_from(p, ScopeKind::Function, first_ref)
  p.cx.var_open = (p.open.length() - 1).reinterpret_as_uint()
  p.cx.body_ref = 0U
  // What the parameters contain was parsed as part of the code around the arrow.
  if !p.replay {
    for r in first_ref.reinterpret_as_int()..<p.refs.length() {
      if p.refs[r].scope == (saved.scope | UNCLAIMED) {
        p.refs[r].scope = scope | UNCLAIMED
      }
    }
    for s in first_scope..<first_open {
      if p.scopes[s].parent == saved.scope {
        p.scopes[s].parent = scope
      }
      if p.scopes[s].func == saved.func {
        p.scopes[s].func = f
      }
    }
    for g in first_func..<fi {
      if p.funcs[g].parent == saved.func {
        p.funcs[g].parent = f
      }
    }
  }
  let first_bind = p.bindings.length()
  let mut simple = true
  let mut arity = 0U
  for i in base..<p.tmp.length() {
    let e = p.tmp[i]
    let ei = e.reinterpret_as_int()
    if p.nodes[ei].op != Op::Ident {
      simple = false
    }
    to_pattern(p, e, B_PARAM)
    let op = p.nodes[ei].op
    if op != Op::PatDefault && op != Op::PatRest && arity.reinterpret_as_int() == i - base {
      arity += 1U
    }
  }
  if p.dup_param != NIL {
    raise fault(
      p,
      p.dup_param,
      "Duplicate parameter name not allowed in this context",
    )
  }
  let params = list_from(p, base)
  if !simple {
    initialized(p, first_bind, p.bindings.length())
  }
  p.cx.is_async = is_async
  p.cx.is_generator = false
  p.cx.static_block = false
  p.cx.in_params = false
  p.cx.can_return = true
  next_token(p)
  let mut body : Body = { list: 0U, scope }
  let expr = p.tok.kind != T_LBRACE
  if expr {
    p.cx.body_ref = ref_count(p)
    p.cx.in_loop = false
    p.cx.in_switch = false
    p.cx.labels = p.labels.length().reinterpret_as_uint()
    let prev_cond = p.cond_yes
    if p.options.strip_types && prev_cond == from {
      p.cond_yes = p.tok.from
    }
    body.list = assign(p)
    p.cond_yes = prev_cond
  } else {
    let fs = if scope_count(p) == first_open + 1 && first_open == first_scope {
      scope_count(p)
    } else {
      0
    }
    body = function_body(p, scope, fs, first_ref, simple, true)
  }
  finish_function(p, f, scope, body)
  let to = if expr { p.tok.prev_to } else { p.tok.to }
  let strict = p.cx.strict
  p.funcs[fi].is_async = is_async
  p.funcs[fi].expr_body = expr
  p.funcs[fi].strict = strict
  p.funcs[fi].simple_params = simple
  p.funcs[fi].arity = arity
  p.funcs[fi].params = params
  p.funcs[fi].to = to
  p.cx = saved
  p.strict_bad = strict_bad
  p.dup_param = dup_param
  p.depth -= 1U
  p.last_await = last_await
  p.last_yield = last_yield
  p.last_await_name = last_await_name
  if !expr {
    next_token(p)
  }
  settle(p, f, before)
  add(p, Op::Arrow, 0, f, 0U, 0U, from)
}

///|
/// `function` at hand, or after an `async` that began at `from`.
fn function_expression(p : Parser, is_async : Bool, from : UInt32) -> UInt32 raise Bad {
  next_token(p)
  let is_generator = eat(p, T_MUL)
  let mut name = NIL
  let name_pos = p.tok.from
  if p.tok.kind != T_LPAREN && !(p.options.strip_types && p.tok.kind == T_LT) {
    if p.tok.kind != T_NAME {
      raise unexpected(p)
    }
    name = p.tok.val
    if name < N_SPECIAL_END {
      // The name lives inside the function, so its kind decides.
      let saved = p.cx.copy()
      p.cx.is_async = is_async
      p.cx.is_generator = is_generator
      p.cx.static_block = false
      check_name(p, name, name_pos, true)
      p.cx = saved
    }
    next_token(p)
  }
  if p.options.strip_types && p.tok.kind == T_LT {
    ts_skip_type_params(p)
  }
  let f = function_rest(
    p,
    FuncKind::Normal,
    name,
    name_pos,
    is_async,
    is_generator,
    true,
    from,
  )
  add(p, Op::Function, 0, f, 0U, 0U, from)
}

///|
fn function_declaration(
  p : Parser,
  is_async : Bool,
  from : UInt32,
  is_default : Bool,
) -> UInt32 raise Bad {
  next_token(p)
  let is_generator = eat(p, T_MUL)
  let mut name = N_DEFAULT_BINDING
  let pos = p.tok.from
  if p.tok.kind == T_NAME {
    name = p.tok.val
    if name < N_SPECIAL_END {
      check_name(p, name, pos, true)
    }
    next_token(p)
  } else if !is_default ||
    (p.tok.kind != T_LPAREN && !(p.options.strip_types && p.tok.kind == T_LT)) {
    raise unexpected(p)
  }
  if p.options.strip_types && ts_is_bodyless_signature(p) {
    ts_skip_bodyless_signature(p)
    return ts_empty(p, from)
  }
  if p.options.strip_types && p.tok.kind == T_LT {
    ts_skip_type_params(p)
  }
  let r = add_ref(p, name)
  let ri = r.reinterpret_as_int()
  p.refs[ri].decl = true
  p.refs[ri].write = true
  declare_function(p, name, pos, !is_async && !is_generator)
  let written = if name == N_DEFAULT_BINDING { N_DEFAULT } else { name }
  let f = function_rest(
    p,
    FuncKind::Normal,
    written,
    pos,
    is_async,
    is_generator,
    false,
    from,
  )
  let node = add(p, Op::FunctionDecl, 0, f, r, NIL, from)
  p.hoisted.push(node)
  if p.replay {
    p.nodes[node.reinterpret_as_int()].c = copy_ref(p, r)
    return node
  }
  let top = p.open.length() - 1
  if !p.cx.strict &&
    !is_async &&
    !is_generator &&
    top.reinterpret_as_uint() != p.cx.var_open {
    p.annex.push({ node, name, scope: p.cx.scope })
  }
  node
}

///|
/// `export { x as y }` waiting for the end of the module, where `x` is known.
priv struct LocalExport {
  entry : UInt32
  local_name : UInt32
  pos : UInt32
}
