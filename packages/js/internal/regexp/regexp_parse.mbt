// From pattern text to a syntax tree: the grammar of ES2026 with Annex B.
//
// Everything that depends on flags is settled here. A character that ignores case becomes the set
// of characters it matches, classes become plain sets, and `^`, `$`, `\b` carry their flag, so
// code generation and matching never ask which modifiers were in force.
// Ported from .upstream/blood-browser/pkg/engine/js/regexp_parse.blood.

///|
/// One `(?<name>...)`. The same name can stand for several groups in different alternatives.
#derive(Eq, Debug)
pub(all) struct GroupName {
  name : String
  group : UInt32
}

///|
/// `peek` past the end.
const EOF : UInt32 = 0xFFFF_FFFFU

///|
/// No upper bound on a quantifier.
const INF : UInt32 = 0xFFFF_FFFFU

///|
/// Nesting beyond this is refused, because the parser and the code generator recurse.
/// Capped at 500 so WasmGC debug builds (with smaller host stacks) refuse cleanly before trapping.
const MAX_DEPTH : UInt32 = 500U

///|
#derive(Eq)
priv enum Kind {
  Empty
  /// a: code point (a code unit without `u` or `v`)
  Char
  /// a, b: either of two characters
  Pair
  /// a: index into `sets`
  Set
  /// a: index into `strings`, none of them empty; tried longest first
  Strings
  /// a: first index in `kids`, b: count
  Seq
  Alt
  /// a: group number, b: node
  Group
  /// a: group number
  BackRef
  /// a: index into `names`
  NameRef
  /// a: node, b, c: the groups inside, `b..c`; flags
  Look
  /// a: node, b: least, c: most, d, e: the groups inside, `d..e`; flags
  Repeat
  Bol
  Eol
  EolFinal
  Word
  NotWord
}

///|
/// Ignore case (BackRef, NameRef, Strings, Word) or multiline (Bol, Eol).
const F_ON : Byte = b'\x01'

///|
/// Lazy (Repeat).
const F_LAZY : Byte = b'\x02'

///|
/// Lookbehind, or a negative one (Look).
const F_BEHIND : Byte = b'\x04'

///|
const F_NOT : Byte = b'\x08'

///|
priv struct Node {
  kind : Kind
  flags : Byte
  a : UInt32
  b : UInt32
  c : UInt32
  d : UInt32
  e : UInt32
}

///|
fn mk_node(
  kind : Kind,
  flags? : Byte = b'\x00',
  a? : UInt32 = 0U,
  b? : UInt32 = 0U,
  c? : UInt32 = 0U,
  d? : UInt32 = 0U,
  e? : UInt32 = 0U,
) -> Node {
  { kind, flags, a, b, c, d, e }
}

///|
priv struct Tree {
  // Limit expansion and repeated set operations independently of the source length.
  mut work : UInt64
  max_nodes : Int
  mut at : Int
  unicode : Bool
  sets_mode : Bool
  mut icase : Bool
  mut multiline : Bool
  mut dotall : Bool
  /// Whether the pattern names any group, which makes `\k` special without `u`.
  named : Bool
  /// Groups in the whole pattern, counted before parsing because `\2` may come first.
  total : UInt32
  mut groups : UInt32
  nodes : Array[Node]
  kids : Array[UInt32]
  sets : Array[Array[UInt32]]
  strings : Array[Array[Array[UInt32]]]
  /// Distinct names, and which groups have them.
  names : Array[String]
  named_groups : Array[GroupName]
  /// Names that could take part in the same match as the term being read.
  visible : Array[UInt32]
  mut backrefs : Bool
  mut has_cases : Bool
  mut cases : CaseMap
}

///|
fn spend(p : Tree, n : UInt64) -> Unit raise RegExpError {
  if n > p.work {
    p.work = 0UL
    refuse("Regular expression too large", p.at)
  }
  p.work -= n
}

///|
fn[T] refuse(message : String, pos : Int) -> T raise RegExpError {
  raise RegExpError(message~, pos=pos.reinterpret_as_uint())
}

///|
fn peek(src : ArrayView[UInt16], at : Int) -> UInt32 {
  if at < src.length() {
    src[at].to_uint()
  } else {
    EOF
  }
}

///|
fn is_digit(c : UInt32) -> Bool {
  c >= '0'.to_uint() && c <= '9'.to_uint()
}

///|
fn hex_value(c : UInt32) -> UInt32 {
  if c >= '0'.to_uint() && c <= '9'.to_uint() {
    return c - '0'.to_uint()
  }
  let l = c | 32U
  if l >= 'a'.to_uint() && l <= 'f'.to_uint() {
    return l - 'a'.to_uint() + 10U
  }
  16U
}

///|
/// A code point at `at`, joining a surrogate pair when `pairs`.
fn point(src : ArrayView[UInt16], at : Int, pairs : Bool) -> UInt32 {
  let c = peek(src, at)
  if pairs && c >= 0xD800U && c < 0xDC00U {
    let d = peek(src, at + 1)
    if d >= 0xDC00U && d < 0xE000U {
      return 0x10000U + ((c - 0xD800U) << 10) + (d - 0xDC00U)
    }
  }
  c
}

///|
fn width(c : UInt32) -> Int {
  if c >= 0x10000U && c != EOF {
    2
  } else {
    1
  }
}

///|
priv struct Counted {
  groups : UInt32
  named : Bool
}

///|
/// How many capture groups the pattern has, and whether any is named.
fn count_groups(src : ArrayView[UInt16], nested : Bool) -> Counted {
  let mut n = 0U
  let mut named = false
  let mut depth = 0
  let mut i = 0
  let slen = src.length()
  while i < slen {
    let c = src[i].to_uint()
    if c == '\\'.to_uint() {
      i += 1
    } else if c == '['.to_uint() {
      if depth == 0 || nested {
        depth += 1
      }
    } else if c == ']'.to_uint() {
      if depth > 0 {
        depth -= 1
      }
    } else if c == '('.to_uint() && depth == 0 {
      if peek(src, i + 1) != '?'.to_uint() {
        n += 1U
      } else if peek(src, i + 2) == '<'.to_uint() {
        let d = peek(src, i + 3)
        if d != '='.to_uint() && d != '!'.to_uint() {
          n += 1U
          named = true
        }
      }
    }
    i += 1
  }
  { groups: n, named }
}

///|
fn parse(
  src : ArrayView[UInt16],
  unicode : Bool,
  sets_mode : Bool,
  icase : Bool,
  multiline : Bool,
  dotall : Bool,
  work_budget? : UInt64 = 32_000_000UL,
  max_nodes? : Int = MAX_CODE,
  work_out? : FixedArray[UInt64]? = None,
) -> Tree raise RegExpError {
  if src.length() > 1_048_576 || src.length().to_uint64() > work_budget {
    match work_out {
      Some(w) => w[0] = w[0] + work_budget
      None => ()
    }
    refuse("Regular expression too large", 0)
  }
  let k = count_groups(src, sets_mode)
  let p : Tree = {
    work: work_budget,
    max_nodes,
    at: 0,
    unicode,
    sets_mode,
    icase,
    multiline,
    dotall,
    named: k.named,
    total: k.groups,
    groups: 0U,
    nodes: [],
    kids: [],
    sets: [],
    strings: [],
    names: [],
    named_groups: [],
    visible: [],
    backrefs: false,
    has_cases: false,
    cases: { from: [], to: [] },
  }
  errdefer {
    match work_out {
      Some(w) => {
        let used = if work_budget > p.work { work_budget - p.work } else { 0UL }
        w[0] = w[0] + used
      }
      None => ()
    }
  }
  if k.groups > 0xFFFFU {
    refuse("Too many captures", 0)
  }
  let _ = disjunction(p, src, 0U)
  if p.at < src.length() {
    refuse("Unmatched ')'", p.at)
  }
  let mut bad = false
  for i in 0..<p.nodes.length() {
    let n = p.nodes[i]
    if n.kind == NameRef {
      // Code generation also visits every matching name to build refs.
      spend(p, 4UL * p.named_groups.length().to_uint64())
      let target = p.names[n.a.reinterpret_as_int()]
      let mut found = false
      for g in p.named_groups {
        if g.name == target {
          found = true
          break
        }
      }
      if !found {
        bad = true
      }
    }
  }
  if bad {
    refuse("Invalid named capture referenced", src.length())
  }
  match work_out {
    Some(w) => {
      let used = if work_budget > p.work { work_budget - p.work } else { 0UL }
      w[0] = w[0] + used
    }
    None => ()
  }
  p
}

///|
fn add(p : Tree, n : Node) -> UInt32 {
  p.nodes.push(n)
  (p.nodes.length() - 1).reinterpret_as_uint()
}

///|
fn list(p : Tree, kind : Kind, items : Array[UInt32]) -> UInt32 {
  if items.length() == 1 {
    return items[0]
  }
  if items.is_empty() {
    return add(p, mk_node(Empty))
  }
  let a = p.kids.length().reinterpret_as_uint()
  for x in items {
    p.kids.push(x)
  }
  add(p, mk_node(kind, a~, b=items.length().reinterpret_as_uint()))
}

///|
fn disjunction(
  p : Tree,
  src : ArrayView[UInt16],
  depth : UInt32,
) -> UInt32 raise RegExpError {
  if depth > MAX_DEPTH {
    refuse("Regular expression too large", p.at)
  }
  let first = p.visible.length()
  let done : Array[UInt32] = []
  let alts : Array[UInt32] = []
  while true {
    let items : Array[UInt32] = []
    while true {
      let c = peek(src, p.at)
      if c == EOF || c == '|'.to_uint() || c == ')'.to_uint() {
        break
      }
      items.push(term(p, src, depth))
    }
    alts.push(list(p, Seq, items))
    // Names of one alternative don't clash with those of the next.
    for i in first..<p.visible.length() {
      done.push(p.visible[i])
    }
    while p.visible.length() > first {
      let _ = p.visible.pop()
    }
    if peek(src, p.at) != '|'.to_uint() {
      break
    }
    p.at += 1
  }
  for n in done {
    p.visible.push(n)
  }
  list(p, Alt, alts)
}

///|
fn term(
  p : Tree,
  src : ArrayView[UInt16],
  depth : UInt32,
) -> UInt32 raise RegExpError {
  spend(p, 1UL)
  if p.nodes.length() >= p.max_nodes {
    refuse("Regular expression too large", p.at)
  }
  let from = p.at
  let before = p.groups
  let c = point(src, p.at, p.unicode)
  let mut node = 0U
  if c == '^'.to_uint() || c == '$'.to_uint() {
    p.at += 1
    let kind : Kind = if c == '^'.to_uint() { Kind::Bol } else { Kind::Eol }
    return add(p, mk_node(kind, flags=if p.multiline { F_ON } else { b'\x00' }))
  } else if c == '('.to_uint() {
    let look = if peek(src, p.at + 1) == '?'.to_uint() {
      peek(src, p.at + 2)
    } else {
      0U
    }
    let next = peek(src, p.at + 3)
    let behind = look == '<'.to_uint() &&
      (next == '='.to_uint() || next == '!'.to_uint())
    if look == '='.to_uint() || look == '!'.to_uint() || behind {
      p.at += if behind { 4 } else { 3 }
      let not = if behind {
        next == '!'.to_uint()
      } else {
        look == '!'.to_uint()
      }
      let body = disjunction(p, src, depth + 1U)
      close(p, src)
      let flags = (if behind { F_BEHIND } else { b'\x00' }) |
        (if not { F_NOT } else { b'\x00' })
      node = add(
        p,
        mk_node(Look, flags~, a=body, b=before + 1U, c=p.groups + 1U),
      )
      if behind || p.unicode {
        let q = peek(src, p.at)
        if q == '*'.to_uint() ||
          q == '+'.to_uint() ||
          q == '?'.to_uint() ||
          (q == '{'.to_uint() && interval(src, p.at).ok) {
          refuse("Invalid quantifier", p.at)
        }
        return node
      }
    } else {
      node = group(p, src, depth)
    }
  } else if c == '.'.to_uint() {
    p.at += 1
    node = if p.dotall {
      set_node(p, [0U, END])
    } else {
      set_node(p, [0U, 10U, 11U, 13U, 14U, 0x2028U, 0x202AU, END])
    }
  } else if c == '['.to_uint() {
    p.at += 1
    node = class(p, src)
  } else if c == '\\'.to_uint() {
    let d = peek(src, p.at + 1)
    if d == 'b'.to_uint() || d == 'B'.to_uint() {
      p.at += 2
      let kind : Kind = if d == 'b'.to_uint() {
        Kind::Word
      } else {
        Kind::NotWord
      }
      return add(
        p,
        mk_node(kind, flags=if p.icase && p.unicode { F_ON } else { b'\x00' }),
      )
    }
    if p.unicode &&
      (d == 'A'.to_uint() || d == 'z'.to_uint() || d == 'Z'.to_uint()) {
      p.at += 2
      // Buffer assertions never inherit multiline, even in a modifier group.
      let kind : Kind = if d == 'A'.to_uint() {
        Kind::Bol
      } else if d == 'z'.to_uint() {
        Kind::Eol
      } else {
        Kind::EolFinal
      }
      return add(p, mk_node(kind))
    }
    node = atom_escape(p, src)
  } else if c == '*'.to_uint() || c == '+'.to_uint() || c == '?'.to_uint() {
    refuse("Nothing to repeat", from)
  } else if c == '{'.to_uint() && interval(src, p.at).ok {
    refuse("Nothing to repeat", from)
  } else if p.unicode &&
    (c == '{'.to_uint() || c == '}'.to_uint() || c == ']'.to_uint()) {
    refuse("Lone quantifier brackets", from)
  } else {
    p.at += width(c)
    node = char_node(p, c)
  }
  quantifier(p, src, node, before)
}

///|
priv struct Interval {
  ok : Bool
  least : UInt64
  most : UInt64
  end : Int
}

///|
priv struct Number {
  n : UInt64
  at : Int
}

///|
fn decimal(src : ArrayView[UInt16], from : Int) -> Number {
  let mut n = 0UL
  let mut at = from
  let limit = 1UL << 53
  while is_digit(peek(src, at)) {
    n = n * 10UL + (src[at].to_uint() - '0'.to_uint()).to_uint64()
    if n > limit {
      n = limit
    }
    at += 1
  }
  { n, at }
}

///|
/// `{n}`, `{n,}` or `{n,m}` at `at`.
fn interval(src : ArrayView[UInt16], at : Int) -> Interval {
  let none : Interval = { ok: false, least: 0UL, most: 0UL, end: at }
  if peek(src, at) != '{'.to_uint() {
    return none
  }
  let a = decimal(src, at + 1)
  if a.at == at + 1 {
    return none
  }
  let c = peek(src, a.at)
  if c == '}'.to_uint() {
    return { ok: true, least: a.n, most: a.n, end: a.at + 1 }
  }
  if c != ','.to_uint() {
    return none
  }
  let b = decimal(src, a.at + 1)
  if peek(src, b.at) != '}'.to_uint() {
    return none
  }
  let most = if b.at == a.at + 1 { 0xFFFF_FFFF_FFFF_FFFFUL } else { b.n }
  { ok: true, least: a.n, most, end: b.at + 1 }
}

///|
fn quantifier(
  p : Tree,
  src : ArrayView[UInt16],
  node : UInt32,
  before : UInt32,
) -> UInt32 raise RegExpError {
  let c = peek(src, p.at)
  let mut least = 0UL
  let mut most = 0xFFFF_FFFF_FFFF_FFFFUL
  if c == '*'.to_uint() {
    p.at += 1
  } else if c == '+'.to_uint() {
    p.at += 1
    least = 1UL
  } else if c == '?'.to_uint() {
    p.at += 1
    most = 1UL
  } else if c == '{'.to_uint() {
    let i = interval(src, p.at)
    if !i.ok {
      if p.unicode {
        refuse("Incomplete quantifier", p.at)
      }
      return node
    }
    if i.least > i.most {
      refuse("numbers out of order in {} quantifier", p.at)
    }
    p.at = i.end
    least = i.least
    most = i.most
  } else {
    return node
  }
  let is_lazy = peek(src, p.at) == '?'.to_uint()
  if is_lazy {
    p.at += 1
  }
  // No text is long enough to tell a bound past 2^31 from none.
  let huge = 0x7FFF_FFFFUL
  let b = (if least < huge { least } else { huge }).to_uint()
  let cc = if most >= huge { INF } else { most.to_uint() }
  add(
    p,
    mk_node(
      Repeat,
      flags=if is_lazy { F_LAZY } else { b'\x00' },
      a=node,
      b~,
      c=cc,
      d=before + 1U,
      e=p.groups + 1U,
    ),
  )
}

///|
fn close(p : Tree, src : ArrayView[UInt16]) -> Unit raise RegExpError {
  if peek(src, p.at) != ')'.to_uint() {
    refuse("Unterminated group", p.at)
  }
  p.at += 1
}

///|
/// Every other `(`: captures, `(?:` and modifiers.
fn group(
  p : Tree,
  src : ArrayView[UInt16],
  depth : UInt32,
) -> UInt32 raise RegExpError {
  p.at += 1
  if peek(src, p.at) != '?'.to_uint() {
    p.groups += 1U
    let index = p.groups
    let body = disjunction(p, src, depth + 1U)
    close(p, src)
    return add(p, mk_node(Group, a=index, b=body))
  }
  p.at += 1
  if peek(src, p.at) == '<'.to_uint() {
    p.at += 1
    p.groups += 1U
    let index = p.groups
    let from = p.at
    let name = group_name(p, src)
    spend(p, (p.names.length() + p.visible.length()).to_uint64())
    let id = name_id(p, name)
    if p.visible.contains(id) {
      refuse("Duplicate capture group name", from)
    }
    p.visible.push(id)
    p.named_groups.push({ name, group: index })
    let body = disjunction(p, src, depth + 1U)
    close(p, src)
    return add(p, mk_node(Group, a=index, b=body))
  }
  // Modifiers: letters to turn on, then `-` and letters to turn off.
  let mut seen = 0U
  let mut any = false
  let mut off = false
  let mut icase = p.icase
  let mut multiline = p.multiline
  let mut dotall = p.dotall
  while true {
    let c = peek(src, p.at)
    if c == ':'.to_uint() {
      break
    }
    if c == '-'.to_uint() {
      if off {
        refuse("Multiple dashes in flag group", p.at)
      }
      off = true
    } else if c == 'i'.to_uint() || c == 'm'.to_uint() || c == 's'.to_uint() {
      let bit = 1U << (c - 'a'.to_uint()).reinterpret_as_int()
      if (seen & bit) != 0U {
        refuse("Repeated flag in flag group", p.at)
      }
      seen = seen | bit
      any = true
      if c == 'i'.to_uint() {
        icase = !off
      } else if c == 'm'.to_uint() {
        multiline = !off
      } else {
        dotall = !off
      }
    } else {
      refuse("Invalid group", p.at)
    }
    p.at += 1
  }
  if off && !any {
    refuse("Invalid flag group", p.at)
  }
  p.at += 1
  let old_i = p.icase
  let old_m = p.multiline
  let old_s = p.dotall
  p.icase = icase
  p.multiline = multiline
  p.dotall = dotall
  let body = disjunction(p, src, depth + 1U)
  p.icase = old_i
  p.multiline = old_m
  p.dotall = old_s
  close(p, src)
  // A sequence inside a sequence stays its own node, so that a quantifier takes all of it.
  body
}

///|
fn name_id(p : Tree, name : String) -> UInt32 {
  for i in 0..<p.names.length() {
    if p.names[i] == name {
      return i.reinterpret_as_uint()
    }
  }
  p.names.push(name)
  (p.names.length() - 1).reinterpret_as_uint()
}

///|
/// A name up to and including its `>`, with `at` just after the `<`.
fn group_name(p : Tree, src : ArrayView[UInt16]) -> String raise RegExpError {
  let from = p.at
  let name = StringBuilder()
  let mut empty = true
  let mut starts : Array[UInt32] = []
  let mut parts : Array[UInt32] = []
  while true {
    let mut c = point(src, p.at, true)
    p.at += width(c)
    if c == '>'.to_uint() && !empty {
      return name.to_string()
    }
    if c == '\\'.to_uint() {
      if peek(src, p.at) != 'u'.to_uint() {
        refuse("Invalid Unicode escape", p.at)
      }
      p.at += 1
      c = unicode_escape(p, src, true)
      if c == EOF {
        refuse("Invalid Unicode escape", p.at)
      }
    }
    let ok = if c == '$'.to_uint() ||
      c == '_'.to_uint() ||
      (c < 128U && is_letter(c)) {
      true
    } else if c < 128U {
      is_digit(c) && !empty
    } else if c == EOF || (c >= 0xD800U && c < 0xE000U) {
      false
    } else if empty {
      if starts.is_empty() {
        starts = property_set("ID_Start", "", false).unwrap_or([])
      }
      set_has(starts[:], c)
    } else {
      if parts.is_empty() {
        parts = property_set("ID_Continue", "", false).unwrap_or([])
      }
      c == 0x200CU || c == 0x200DU || set_has(parts[:], c)
    }
    if !ok {
      refuse("Invalid capture group name", from)
    }
    name.write_char(c.reinterpret_as_int().unsafe_to_char())
    empty = false
  }
  ""
}

///|
/// An ASCII letter.
fn is_letter(c : UInt32) -> Bool {
  let l = c | 32U
  l >= 'a'.to_uint() && l <= 'z'.to_uint()
}

// -- Escapes -----------------------------------------------------------------------------------

///|
/// After `\u`: the code point, or `EOF` with `at` where it was.
fn unicode_escape(p : Tree, src : ArrayView[UInt16], braces : Bool) -> UInt32 {
  let from = p.at
  if braces && peek(src, p.at) == '{'.to_uint() {
    let mut c = 0U
    let mut at = p.at + 1
    let mut digits = 0
    while hex_value(peek(src, at)) < 16U {
      c = c * 16U + hex_value(peek(src, at))
      if c >= END {
        return EOF
      }
      at += 1
      digits += 1
    }
    if digits == 0 || peek(src, at) != '}'.to_uint() {
      return EOF
    }
    p.at = at + 1
    return c
  }
  let c = hex_digits(src, p.at, 4)
  if c == EOF {
    return EOF
  }
  p.at += 4
  if braces &&
    c >= 0xD800U &&
    c < 0xDC00U &&
    peek(src, p.at) == '\\'.to_uint() &&
    peek(src, p.at + 1) == 'u'.to_uint() {
    let d = hex_digits(src, p.at + 2, 4)
    if d != EOF && d >= 0xDC00U && d < 0xE000U {
      p.at = from + 10
      return 0x10000U + ((c - 0xD800U) << 10) + (d - 0xDC00U)
    }
  }
  c
}

///|
fn hex_digits(src : ArrayView[UInt16], at : Int, n : Int) -> UInt32 {
  let mut c = 0U
  for i in 0..<n {
    let d = hex_value(peek(src, at + i))
    if d == 16U {
      return EOF
    }
    c = c * 16U + d
  }
  c
}

///|
/// Annex B's `\1` to `\377`, at the first digit.
fn octal(p : Tree, src : ArrayView[UInt16]) -> UInt32 {
  let mut c = 0U
  let mut n = 0
  while true {
    let d = peek(src, p.at)
    if n == 3 ||
      d < '0'.to_uint() ||
      d > '7'.to_uint() ||
      c * 8U + (d - '0'.to_uint()) > 255U {
      return c
    }
    c = c * 8U + (d - '0'.to_uint())
    p.at += 1
    n += 1
  }
  c
}

///|
/// The escapes that stand for one character, with `at` after the backslash.
fn character_escape(
  p : Tree,
  src : ArrayView[UInt16],
  in_class : Bool,
) -> UInt32 raise RegExpError {
  let c = point(src, p.at, p.unicode)
  if c == EOF {
    refuse("\\ at end of pattern", p.at)
  }
  let from = p.at
  p.at += width(c)
  if c == 't'.to_uint() {
    return 9U
  }
  if c == 'n'.to_uint() {
    return 10U
  }
  if c == 'v'.to_uint() {
    return 11U
  }
  if c == 'f'.to_uint() {
    return 12U
  }
  if c == 'r'.to_uint() {
    return 13U
  }
  if c == 'c'.to_uint() {
    let d = peek(src, p.at)
    if d != EOF &&
      (
        is_letter(d) ||
        (in_class && !p.unicode && (is_digit(d) || d == '_'.to_uint()))
      ) {
      p.at += 1
      return d & 31U
    }
    if p.unicode {
      refuse("Invalid Unicode escape", from)
    }
    // The backslash stands for itself, and the `c` is read next.
    p.at = from
    return '\\'.to_uint()
  }
  if c == 'x'.to_uint() {
    let d = hex_digits(src, p.at, 2)
    if d != EOF {
      p.at += 2
      return d
    }
    if p.unicode {
      refuse("Invalid escape", from)
    }
    return c
  }
  if c == 'u'.to_uint() {
    let d = unicode_escape(p, src, p.unicode)
    if d != EOF {
      return d
    }
    if p.unicode {
      refuse("Invalid Unicode escape", from)
    }
    return c
  }
  if is_digit(c) {
    if p.unicode {
      if c != '0'.to_uint() || is_digit(peek(src, p.at)) {
        refuse(
          if in_class || c == '0'.to_uint() {
            "Invalid decimal escape"
          } else {
            "Invalid escape"
          },
          from,
        )
      }
      return 0U
    }
    if c >= '8'.to_uint() {
      return c
    }
    p.at = from
    return octal(p, src)
  }
  if p.unicode {
    if is_syntax(c) || c == '/'.to_uint() || (in_class && c == '-'.to_uint()) {
      return c
    }
    refuse("Invalid escape", from)
  }
  if c == 'k'.to_uint() && p.named {
    refuse("Invalid escape", from)
  }
  c
}

///|
fn is_syntax(c : UInt32) -> Bool {
  match c {
    0x5EU // ^
    | 0x24U // $
    | 0x5CU // \
    | 0x2EU // .
    | 0x2AU // *
    | 0x2BU // +
    | 0x3FU // ?
    | 0x28U // (
    | 0x29U // )
    | 0x5BU // [
    | 0x5DU // ]
    | 0x7BU // {
    | 0x7DU // }
    | 0x7CU => true // |
    _ => false
  }
}

///|
fn atom_escape(p : Tree, src : ArrayView[UInt16]) -> UInt32 raise RegExpError {
  p.at += 1
  let from = p.at
  let c = peek(src, p.at)
  if class_letter(p, c) {
    let set = class_escape(p, src, false)
    return class_node(p, set)
  }
  if c >= '1'.to_uint() && c <= '9'.to_uint() {
    let n = decimal(src, p.at)
    if n.n <= p.total.to_uint64() {
      p.at = n.at
      p.backrefs = true
      return add(
        p,
        mk_node(
          BackRef,
          flags=if p.icase { F_ON } else { b'\x00' },
          a=n.n.to_uint(),
        ),
      )
    }
  }
  if c == 'k'.to_uint() && (p.unicode || p.named) {
    p.at += 1
    if peek(src, p.at) != '<'.to_uint() {
      refuse("Invalid named reference", from)
    }
    p.at += 1
    let name = group_name(p, src) catch { _ => "" }
    if name.is_empty() {
      refuse("Invalid named reference", from)
    }
    spend(p, (p.names.length() + p.visible.length()).to_uint64())
    let id = name_id(p, name)
    p.backrefs = true
    return add(
      p,
      mk_node(NameRef, flags=if p.icase { F_ON } else { b'\x00' }, a=id),
    )
  }
  let d = character_escape(p, src, false)
  char_node(p, d)
}

// -- Sets --------------------------------------------------------------------------------------

///|
fn set_node(p : Tree, s : Array[UInt32]) -> UInt32 {
  if s.length() == 2 && s[1] == s[0] + 1U {
    return add(p, mk_node(Char, a=s[0]))
  }
  // The same few classes come again and again in one pattern.
  let n = p.sets.length()
  let limit = if n < 32 { n } else { 32 }
  for i in 0..<limit {
    if p.sets[i] == s {
      return add(p, mk_node(Set, a=i.reinterpret_as_uint()))
    }
  }
  p.sets.push(s)
  add(p, mk_node(Set, a=n.reinterpret_as_uint()))
}

///|
fn load_cases(p : Tree) -> Unit {
  if !p.has_cases {
    p.has_cases = true
    p.cases = load_case_map(p.unicode)
  }
}

///|
/// One literal character, or everything that equals it when case is ignored.
fn char_node(p : Tree, c : UInt32) -> UInt32 {
  if !p.icase {
    return add(p, mk_node(Char, a=c))
  }
  if c < 128U {
    if !is_letter(c) {
      return add(p, mk_node(Char, a=c))
    }
    let l = c | 32U
    if !p.unicode || (l != 'k'.to_uint() && l != 's'.to_uint()) {
      return add(p, mk_node(Pair, a=l - 32U, b=l))
    }
    let one : FixedArray[UInt32] = [c, c + 1U]
    return set_node(p, case_closure_ascii(one[:], true))
  }
  load_cases(p)
  let to = canon(p.cases.from[:], p.cases.to[:], c)
  let same : Array[UInt32] = [c, to]
  let scan_cost = 1UL + p.cases.to.length().to_uint64() / 8UL
  p.work = if scan_cost >= p.work { 0UL } else { p.work - scan_cost }
  for i in 0..<p.cases.to.length() {
    if p.cases.to[i] == to {
      same.push(p.cases.from[i])
    }
  }
  let s = set_of_points(same)
  if s.length() == 4 &&
    s[1] == s[0] + 1U &&
    s[3] == s[2] + 1U &&
    s[2] < 0xD800U {
    return add(p, mk_node(Pair, a=s[0], b=s[2]))
  }
  set_node(p, s)
}

///|
/// Everything that matches a member of `s` under the flags in force.
fn closed(p : Tree, s : Array[UInt32]) -> Array[UInt32] {
  if !p.icase || s.is_empty() {
    return s
  }
  if s[s.length() - 1] <= 128U {
    return case_closure_ascii(s[:], p.unicode)
  }
  load_cases(p)
  case_closure(p.cases, s)
}

///|
/// A finished class: its strings of two or more characters, then its characters, then nothing.
fn class_node(p : Tree, c : ClassSet) -> UInt32 {
  if c.strs.is_empty() {
    return set_node(p, closed(p, c.set))
  }
  let longer : Array[Array[UInt32]] = []
  let mut empty = false
  let mut last : Array[UInt32] = []
  let strs = c.strs
  sort_strings(strs)
  for s in strs {
    if s.is_empty() {
      empty = true
    } else if last != s {
      longer.push(s.copy())
      last = s.copy()
    }
  }
  let alts : Array[UInt32] = []
  if !longer.is_empty() {
    let a = p.strings.length().reinterpret_as_uint()
    p.strings.push(longer)
    if p.icase {
      load_cases(p)
    }
    alts.push(
      add(p, mk_node(Strings, a~, flags=if p.icase { F_ON } else { b'\x00' })),
    )
  }
  if !c.set.is_empty() {
    let set = closed(p, c.set)
    alts.push(set_node(p, set))
  }
  if empty {
    alts.push(add(p, mk_node(Empty)))
  }
  list(p, Alt, alts)
}

///|
fn cmp_u32_array(a : Array[UInt32], b : Array[UInt32]) -> Int {
  let alen = a.length()
  let blen = b.length()
  let n = if alen < blen { alen } else { blen }
  for i in 0..<n {
    if a[i] < b[i] {
      return -1
    }
    if a[i] > b[i] {
      return 1
    }
  }
  if alen < blen {
    -1
  } else if alen > blen {
    1
  } else {
    0
  }
}

///|
fn sort_strings(v : Array[Array[UInt32]]) -> Unit {
  v.sort_by(cmp_u32_array)
}

///|
fn digits() -> Array[UInt32] {
  ['0'.to_uint(), '9'.to_uint() + 1U]
}

///|
fn spaces() -> Array[UInt32] {
  [
    9U, 14U, 32U, 33U, 0xA0U, 0xA1U, 0x1680U, 0x1681U, 0x2000U, 0x200BU, 0x2028U,
    0x202AU, 0x202FU, 0x2030U, 0x205FU, 0x2060U, 0x3000U, 0x3001U, 0xFEFFU, 0xFF00U,
  ]
}

///|
fn words(extra : Bool) -> Array[UInt32] {
  if extra {
    return [
      '0'.to_uint(),
      '9'.to_uint() + 1U,
      'A'.to_uint(),
      'Z'.to_uint() + 1U,
      '_'.to_uint(),
      '_'.to_uint() + 1U,
      'a'.to_uint(),
      'z'.to_uint() + 1U,
      0x17FU,
      0x180U,
      0x212AU,
      0x212BU,
    ]
  }
  [
    '0'.to_uint(),
    '9'.to_uint() + 1U,
    'A'.to_uint(),
    'Z'.to_uint() + 1U,
    '_'.to_uint(),
    '_'.to_uint() + 1U,
    'a'.to_uint(),
    'z'.to_uint() + 1U,
  ]
}

///|
/// Whether `\c` names a class.
fn class_letter(p : Tree, c : UInt32) -> Bool {
  match c {
    0x64U // d
    | 0x44U // D
    | 0x73U // s
    | 0x53U // S
    | 0x77U // w
    | 0x57U => true // W
    0x70U | 0x50U => p.unicode // p | P
    _ => false
  }
}

///|
/// `\d`, `\s`, `\w`, `\p{..}` and their opposites, at the letter. With `v` and `i` the answer holds
/// canonical characters only, so that set operations compare what would match.
fn class_escape(
  p : Tree,
  src : ArrayView[UInt16],
  in_class : Bool,
) -> ClassSet raise RegExpError {
  let c = peek(src, p.at)
  p.at += 1
  let out : ClassSet = { set: [], strs: [], may: false }
  let not = c < 'a'.to_uint()
  let lower = c | 32U
  if lower == 'd'.to_uint() {
    out.set = digits()
  } else if lower == 's'.to_uint() {
    out.set = spaces()
  } else if lower == 'w'.to_uint() {
    out.set = words(p.icase && p.unicode)
  } else {
    property(p, src, not, in_class, out)
  }
  if p.sets_mode && p.icase {
    fold_class(p, out)
  }
  if not {
    out.set = complement(p, out.set)
  }
  out
}

///|
/// Everything but `s`; with `v` and `i`, every canonical character but those.
fn complement(p : Tree, s : Array[UInt32]) -> Array[UInt32] {
  let out = set_not(s[:])
  if !p.sets_mode || !p.icase {
    return out
  }
  load_cases(p)
  let gone = p.cases.from.copy()
  set_op(out[:], set_of_points(gone)[:], Minus)
}

///|
fn fold_class(p : Tree, c : ClassSet) -> Unit {
  load_cases(p)
  c.set = canon_set(p.cases, c.set[:])
  for s in c.strs {
    for i in 0..<s.length() {
      s[i] = canon(p.cases.from[:], p.cases.to[:], s[i])
    }
  }
}

///|
fn property(
  p : Tree,
  src : ArrayView[UInt16],
  not : Bool,
  in_class : Bool,
  out : ClassSet,
) -> Unit raise RegExpError {
  let bad = if in_class {
    "Invalid property name in character class"
  } else {
    "Invalid property name"
  }
  let from = p.at
  if peek(src, p.at) != '{'.to_uint() {
    refuse(bad, from)
  }
  p.at += 1
  let name = StringBuilder()
  let value = StringBuilder()
  let mut has_value = false
  while true {
    let c = peek(src, p.at)
    p.at += 1
    if c == '}'.to_uint() {
      break
    }
    if c == '='.to_uint() && !has_value {
      has_value = true
    } else if c < 128U && (is_letter(c) || is_digit(c) || c == '_'.to_uint()) {
      let ch = c.reinterpret_as_int().unsafe_to_char()
      if has_value {
        value.write_char(ch)
      } else {
        name.write_char(ch)
      }
    } else {
      refuse(bad, from)
    }
  }
  spend(p, 8192UL)
  let n = name.to_string()
  match property_set(n, value.to_string(), has_value) {
    Some(s) => {
      out.set = s
      return
    }
    None => ()
  }
  if !p.sets_mode || not || has_value || !property_strings(n, out) {
    refuse(bad, from)
  }
  spend(p, out.strs.length().to_uint64() * 128UL)
}

// -- Classes -----------------------------------------------------------------------------------

///|
/// After `[`, to the node of the whole class.
fn class(p : Tree, src : ArrayView[UInt16]) -> UInt32 raise RegExpError {
  if p.sets_mode {
    let c = class_v(p, src, 0U)
    return class_node(p, c)
  }
  let not = peek(src, p.at) == '^'.to_uint()
  if not {
    p.at += 1
  }
  let mut s : Array[UInt32] = []
  while true {
    let c = peek(src, p.at)
    if c == EOF {
      refuse("Unterminated character class", p.at)
    }
    if c == ']'.to_uint() {
      break
    }
    let from = p.at
    spend(p, s.length().to_uint64())
    let a = class_atom(p, src)
    if peek(src, p.at) != '-'.to_uint() {
      s = add_atom(s, a)
      continue
    }
    p.at += 1
    let after = peek(src, p.at)
    if after == EOF {
      refuse("Unterminated character class", p.at)
    }
    if after == ']'.to_uint() {
      s = add_atom(s, a)
      s = set_add(s, '-'.to_uint(), '-'.to_uint())
      break
    }
    let b = class_atom(p, src)
    if a.is_set || b.is_set {
      if p.unicode {
        refuse("Invalid character class", from)
      }
      s = add_atom(s, a)
      s = set_add(s, '-'.to_uint(), '-'.to_uint())
      s = add_atom(s, b)
    } else {
      if a.c > b.c {
        refuse("Range out of order in character class", from)
      }
      s = set_add(s, a.c, b.c)
    }
  }
  p.at += 1
  s = closed(p, s)
  set_node(p, if not { set_not(s[:]) } else { s })
}

///|
priv struct Atom {
  is_set : Bool
  c : UInt32
  set : Array[UInt32]
}

///|
fn add_atom(s : Array[UInt32], a : Atom) -> Array[UInt32] {
  if a.is_set {
    set_op(s[:], a.set[:], Or)
  } else {
    set_add(s, a.c, a.c)
  }
}

///|
fn class_atom(p : Tree, src : ArrayView[UInt16]) -> Atom raise RegExpError {
  let c = point(src, p.at, p.unicode)
  p.at += width(c)
  if c != '\\'.to_uint() {
    return { is_set: false, c, set: [] }
  }
  let d = peek(src, p.at)
  if class_letter(p, d) {
    let s = class_escape(p, src, true)
    return { is_set: true, c: 0U, set: s.set }
  }
  if d == 'b'.to_uint() {
    p.at += 1
    return { is_set: false, c: 8U, set: [] }
  }
  { is_set: false, c: character_escape(p, src, true), set: [] }
}

///|
/// The characters that need a backslash in a `v` class.
fn is_class_syntax(c : UInt32) -> Bool {
  match c {
    0x28U // (
    | 0x29U // )
    | 0x5BU // [
    | 0x5DU // ]
    | 0x7BU // {
    | 0x7DU // }
    | 0x2FU // /
    | 0x2DU // -
    | 0x5CU // \
    | 0x7CU => true // |
    _ => false
  }
}

///|
/// The characters that `v` classes reserve in pairs.
fn is_class_double(c : UInt32) -> Bool {
  match c {
    0x26U // &
    | 0x21U // !
    | 0x23U // #
    | 0x24U // $
    | 0x25U // %
    | 0x2AU // *
    | 0x2BU // +
    | 0x2CU // ,
    | 0x2EU // .
    | 0x3AU // :
    | 0x3BU // ;
    | 0x3CU // <
    | 0x3DU // =
    | 0x3EU // >
    | 0x3FU // ?
    | 0x40U // @
    | 0x5EU // ^
    | 0x60U // `
    | 0x7EU => true // ~
    _ => false
  }
}

///|
/// The punctuation that a backslash may stand before in a `v` class only.
fn is_class_punctuator(c : UInt32) -> Bool {
  match c {
    0x26U // &
    | 0x2DU // -
    | 0x21U // !
    | 0x23U // #
    | 0x25U // %
    | 0x2CU // ,
    | 0x3AU // :
    | 0x3BU // ;
    | 0x3CU // <
    | 0x3DU // =
    | 0x3EU // >
    | 0x40U // @
    | 0x60U // `
    | 0x7EU => true // ~
    _ => false
  }
}

///|
/// One character of a `v` class.
fn class_char(p : Tree, src : ArrayView[UInt16]) -> UInt32 raise RegExpError {
  let from = p.at
  let c = point(src, p.at, true)
  if c == EOF {
    refuse("Unterminated character class", from)
  }
  if c == '\\'.to_uint() {
    p.at += 1
    let d = peek(src, p.at)
    if d == 'b'.to_uint() {
      p.at += 1
      return 8U
    }
    if d != EOF && is_class_punctuator(d) {
      p.at += 1
      return d
    }
    return character_escape(p, src, true)
  }
  if is_class_double(c) && peek(src, p.at + 1) == c {
    refuse("Invalid set operation in character class", from)
  }
  if is_class_syntax(c) {
    refuse("Invalid character in character class", from)
  }
  p.at += width(c)
  c
}

///|
/// A `v` class operand: a character, which can begin a range, or a set.
priv struct Operand {
  is_char : Bool
  c : UInt32
  class_set : ClassSet
}

///|
fn class_operand(
  p : Tree,
  src : ArrayView[UInt16],
  depth : UInt32,
) -> Operand raise RegExpError {
  let c = peek(src, p.at)
  if c == '['.to_uint() {
    p.at += 1
    return { is_char: false, c: 0U, class_set: class_v(p, src, depth + 1U) }
  }
  if c == '\\'.to_uint() {
    let d = peek(src, p.at + 1)
    if class_letter(p, d) {
      p.at += 1
      return { is_char: false, c: 0U, class_set: class_escape(p, src, true) }
    }
    if d == 'q'.to_uint() && peek(src, p.at + 2) == '{'.to_uint() {
      p.at += 3
      return { is_char: false, c: 0U, class_set: class_strings(p, src) }
    }
  }
  let k = class_char(p, src)
  { is_char: true, c: k, class_set: { set: [], strs: [], may: false } }
}

///|
/// After `\q{`.
fn class_strings(
  p : Tree,
  src : ArrayView[UInt16],
) -> ClassSet raise RegExpError {
  let out : ClassSet = { set: [], strs: [], may: false }
  let now : Array[UInt32] = []
  while true {
    let c = peek(src, p.at)
    if c == '|'.to_uint() || c == '}'.to_uint() {
      p.at += 1
      if now.length() == 1 {
        spend(p, out.set.length().to_uint64())
        out.set = set_add(out.set, now[0], now[0])
      } else {
        out.may = true
        out.strs.push(now.copy())
      }
      now.clear()
      if c == '}'.to_uint() {
        break
      }
    } else {
      now.push(class_char(p, src))
    }
  }
  if p.icase {
    fold_class(p, out)
  }
  out
}

///|
/// After the `[` of a `v` class, through its `]`.
fn class_v(
  p : Tree,
  src : ArrayView[UInt16],
  depth : UInt32,
) -> ClassSet raise RegExpError {
  if depth > MAX_DEPTH {
    refuse("Regular expression too large", p.at)
  }
  let from = p.at
  let not = peek(src, p.at) == '^'.to_uint()
  if not {
    p.at += 1
  }
  let out : ClassSet = { set: [], strs: [], may: false }
  let mut first = true
  // 0 for a union, else the character that is doubled between operands.
  let mut mode = 0U
  while true {
    let c = peek(src, p.at)
    if c == EOF {
      refuse("Unterminated character class", p.at)
    }
    if c == ']'.to_uint() {
      break
    }
    spend(p, (out.set.length() + out.strs.length()).to_uint64())
    let next = peek(src, p.at + 1)
    if mode != 0U {
      if c != mode || next != mode {
        refuse("Invalid set operation in character class", p.at)
      }
      p.at += 2
      if peek(src, p.at) == '&'.to_uint() && mode == '&'.to_uint() {
        refuse("Invalid character in character class", p.at)
      }
      if peek(src, p.at) == ']'.to_uint() {
        refuse("Invalid character in character class", p.at)
      }
      let b = class_operand(p, src, depth)
      combine(p, out, b, if mode == '&'.to_uint() { And } else { Minus })
      continue
    }
    let a = class_operand(p, src, depth)
    let d = peek(src, p.at)
    let e = peek(src, p.at + 1)
    if d == e && (d == '-'.to_uint() || d == '&'.to_uint()) {
      if !first {
        refuse("Invalid set operation in character class", p.at)
      }
      mode = d
    } else if d == '-'.to_uint() {
      if !a.is_char {
        refuse("Invalid character class", p.at)
      }
      p.at += 1
      let b = class_operand(p, src, depth)
      if !b.is_char {
        refuse("Invalid character class", p.at)
      }
      if a.c > b.c {
        refuse("Range out of order in character class", p.at)
      }
      let range : ClassSet = { set: [a.c, b.c + 1U], strs: [], may: false }
      if p.icase {
        fold_class(p, range)
      }
      out.set = set_op(out.set[:], range.set[:], Or)
      first = false
      continue
    }
    combine(p, out, a, Or)
    first = false
  }
  p.at += 1
  if not {
    if out.may {
      refuse("Negated character class may contain strings", from)
    }
    out.set = complement(p, out.set)
    out.strs.clear()
  }
  out
}

///|
fn lower_bound_strings(
  strs : Array[Array[UInt32]],
  target : Array[UInt32],
) -> Int {
  let mut lo = 0
  let mut hi = strs.length()
  while lo < hi {
    let mid = (lo + hi) >> 1
    if cmp_u32_array(strs[mid], target) < 0 {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
fn combine(p : Tree, a : ClassSet, o : Operand, op : SetOp) -> Unit {
  let b = o.class_set
  if o.is_char {
    b.set = [o.c, o.c + 1U]
    if p.icase {
      fold_class(p, b)
    }
  }
  a.set = set_op(a.set[:], b.set[:], op)
  if op == Or {
    a.may = a.may || b.may
    for s in b.strs {
      a.strs.push(s.copy())
    }
    return
  }
  if op == And {
    a.may = a.may && b.may
  }
  if a.strs.is_empty() {
    return
  }
  sort_strings(b.strs)
  let keep : Array[Array[UInt32]] = []
  for s in a.strs {
    let lo = lower_bound_strings(b.strs, s)
    let found = lo < b.strs.length() && b.strs[lo] == s
    if found == (op == And) {
      keep.push(s.copy())
    }
  }
  a.strs = keep
}
