// From the syntax tree to instructions, and what can be known about a match before trying one.
// Ported from .upstream/blood-browser/pkg/engine/js/regexp_compile.blood.

///|
#derive(Eq)
priv enum Op {
  /// a: code unit
  Char
  CharBack
  /// a, b: code units
  Pair
  /// a: class, over code units
  Set
  SetBack
  /// a: class, over code points
  Point
  PointBack
  /// a: index into `text`, b: length
  Text
  /// a: register to put the position in
  Save
  /// a, b: registers `a..b` to forget
  Clear
  /// a: register. Fails if nothing was consumed since it was saved
  Moved
  /// a: position register, b: counter register, c: least. `Moved`, once the least is reached
  MovedCount
  Jump
  /// a: tried first, b: tried second, c: index into `tables` or `EOF`
  Split
  /// a: register to set to 0
  Zero
  /// a: loop. At the head of a counted loop: falls through into the body or goes to its exit
  Count
  /// a: loop. Counts one more
  Enter
  /// a: loop. A greedy or lazy loop over one class
  Run
  RunLazy
  /// a: group, or a: index into `refs` and b: count
  BackRef
  NameRef
  Bol
  BolLine
  Eol
  EolLine
  EolFinal
  Word
  NotWord
  /// a: register for the stack height, b: for the position, c: what follows the assertion
  Look
  LookEnd
  /// a: register for the stack height, c: what follows
  Not
  NotEnd
  /// a: index into `tries`
  Strings
  Match
}

///|
priv struct Inst {
  mut op : Op
  flags : Byte
  mut a : UInt32
  mut b : UInt32
  mut c : UInt32
}

///|
fn mk_inst(
  op : Op,
  flags? : Byte = b'\x00',
  a? : UInt32 = 0U,
  b? : UInt32 = 0U,
  c? : UInt32 = 0U,
) -> Inst {
  { op, flags, a, b, c }
}

///|
/// `Count` uses `reg`, `least`, `most`, `exit` and `lazy`; `Run` and `RunLazy` the rest.
priv struct Loop {
  least : UInt32
  most : UInt32
  reg : UInt32
  mut exit : UInt32
  mut is_lazy : Bool
  class_id : UInt32
  /// Whether the class is over code points.
  points : Bool
  /// Whether what follows can't start with a member of the class, so only the whole run will do.
  mut whole : Bool
  /// The code unit that must follow, or `EOF`.
  mut next : UInt32
  /// The class without `next`.
  mut skip : UInt32
}

///|
fn mk_loop(
  least : UInt32,
  most : UInt32,
  reg? : UInt32 = 0U,
  is_lazy? : Bool = false,
  class_id? : UInt32 = 0U,
  points? : Bool = false,
) -> Loop {
  {
    least,
    most,
    reg,
    exit: 0U,
    is_lazy,
    class_id,
    points,
    whole: false,
    next: EOF,
    skip: 0U,
  }
}

///|
/// Characters past 255 of a class: none of them, all, or those in `ranges[from..to]`, a list of
/// boundaries like a set's.
priv struct Wide {
  kind : Byte
  from : UInt32
  to : UInt32
}

///|
/// Where matching may be asked to go on from a place it has failed from before. The place is
/// `base` plus what else its future depends on: `live[from..to]`.
priv struct Spot {
  base : UInt64
  from : UInt32
  to : UInt32
  checks : UInt32
}

///|
/// A register that matters: a position compared with the current one (`dim` 0) or a counter.
priv struct Live {
  reg : UInt32
  dim : UInt32
}

///|
#derive(Eq)
priv enum Seek {
  Every
  Start
  Unit
  Text
  Class
}

///|
/// Strings as a tree of characters, for classes such as `\p{RGI_Emoji}`.
priv struct Trie {
  nodes : Array[TrieNode]
  chars : Array[UInt32]
  to : Array[UInt32]
}

///|
/// Children are `from..to` of `chars` (sorted) and `to`.
priv struct TrieNode {
  from : UInt32
  to : UInt32
  end : Bool
}

///|
/// What code generation needs besides the result.
priv struct Gen {
  empty : Array[Bool]
  /// Registers that matter where code is being generated, outermost first.
  live : Array[Live]
  /// Whether states there may be remembered.
  mut memo : Bool
  unicode : Bool
  max_code : Int
}

///|
/// Instructions beyond this are refused.
const MAX_CODE : Int = 4_000_000

///|
fn generate(
  t : Tree,
  flags : Flags,
  max_code? : Int = MAX_CODE,
) -> (Regex, UInt64) raise RegExpError {
  let r : Regex = {
    flags,
    group_count: t.groups,
    group_names: t.named_groups,
    code: [],
    regs: (t.groups + 1U) * 2U,
    loops: [],
    text: [],
    refs: [],
    tries: [],
    bits: [],
    wide: [],
    ranges: [],
    tables: [],
    canon_from: [],
    canon_to: [],
    seek: Every,
    seek_from: 0U,
    seek_len: 0U,
    seek_class: 0U,
    seek_end: true,
    need: EOF,
    lead: 0U,
    memo: [],
    spots: [],
    live: [],
    slots: 0UL,
  }
  // Classes keep the numbers of the tree's sets.
  for s in t.sets {
    let _ = add_class(r, s[:])
  }
  let g : Gen = {
    empty: nullable(t),
    live: [],
    memo: !t.backrefs,
    unicode: t.unicode,
    max_code,
  }
  let root = (t.nodes.length() - 1).reinterpret_as_uint()
  gen(r, g, t, root, false)
  let _ = emit(r, mk_inst(Match))
  if r.code.length() > max_code {
    refuse("Regular expression too large", 0)
  }
  let plan_used = plan(r, t, root)
  let mut any_canon_inst = false
  let mut any_ref_icase = false
  for i in r.code {
    if (i.op == BackRef || i.op == NameRef || i.op == Strings) &&
      i.flags != b'\x00' {
      any_canon_inst = true
    }
    if (i.op == BackRef || i.op == NameRef) && (i.flags & F_ON) != b'\x00' {
      any_ref_icase = true
    }
  }
  if t.has_cases && any_canon_inst {
    r.canon_from = t.cases.from
    r.canon_to = t.cases.to
  } else if t.backrefs && !t.has_cases && any_ref_icase {
    let m = load_case_map(t.unicode)
    r.canon_from = m.from
    r.canon_to = m.to
  }
  (r, plan_used)
}

///|
fn emit(r : Regex, i : Inst) -> UInt32 {
  r.code.push(i)
  r.memo.push(0U)
  (r.code.length() - 1).reinterpret_as_uint()
}

///|
fn here(r : Regex) -> UInt32 {
  r.code.length().reinterpret_as_uint()
}

///|
fn new_reg(r : Regex) -> UInt32 {
  r.regs += 1U
  r.regs - 1U
}

///|
/// By node: whether it can match without consuming. Children come before their parents.
fn nullable(t : Tree) -> Array[Bool] {
  let out : Array[Bool] = Array(capacity=t.nodes.length())
  for n in t.nodes {
    let e = match n.kind {
      Char | Pair | Set | Strings => false
      Seq => {
        let mut all = true
        for k in 0U..<n.b {
          all = all &&
            out[t.kids[(n.a + k).reinterpret_as_int()].reinterpret_as_int()]
        }
        all
      }
      Alt => {
        let mut any = false
        for k in 0U..<n.b {
          any = any ||
            out[t.kids[(n.a + k).reinterpret_as_int()].reinterpret_as_int()]
        }
        any
      }
      Group => out[n.b.reinterpret_as_int()]
      Repeat => n.b == 0U || out[n.a.reinterpret_as_int()]
      _ => true
    }
    out.push(e)
  }
  out
}

///|
/// By node: whether every match starts at the start of the input.
fn anchored(t : Tree) -> Array[Bool] {
  let out : Array[Bool] = Array(capacity=t.nodes.length())
  for n in t.nodes {
    let e = match n.kind {
      Bol => (n.flags & F_ON) == b'\x00'
      Seq => out[t.kids[n.a.reinterpret_as_int()].reinterpret_as_int()]
      Alt => {
        let mut all = true
        for k in 0U..<n.b {
          all = all &&
            out[t.kids[(n.a + k).reinterpret_as_int()].reinterpret_as_int()]
        }
        all
      }
      Group => out[n.b.reinterpret_as_int()]
      Repeat => n.b > 0U && out[n.a.reinterpret_as_int()]
      _ => false
    }
    out.push(e)
  }
  out
}

// -- Classes -----------------------------------------------------------------------------------

///|
fn add_class(r : Regex, s : ArrayView[UInt32]) -> UInt32 {
  let bits : FixedArray[UInt64] = [0UL, 0UL, 0UL, 0UL]
  let mut i = 0
  let slen = s.length()
  while i + 1 < slen && s[i] < 256U {
    let hi = if s[i + 1] < 256U { s[i + 1] } else { 256U }
    let mut c = s[i]
    while c < hi {
      let ci = c.reinterpret_as_int()
      bits[ci >> 6] = bits[ci >> 6] | (1UL << (ci & 63))
      c += 1U
    }
    i += 2
  }
  let from = r.ranges.length().reinterpret_as_uint()
  let mut odd = false
  for b in s {
    if b <= 256U {
      odd = !odd
      continue
    }
    if odd && r.ranges.length().reinterpret_as_uint() == from {
      r.ranges.push(256U)
    }
    odd = false
    r.ranges.push(b)
  }
  let to = r.ranges.length().reinterpret_as_uint()
  let kind : Byte = if to == from {
    b'\x00'
  } else if to == from + 2U &&
    r.ranges[from.reinterpret_as_int()] == 256U &&
    r.ranges[from.reinterpret_as_int() + 1] == END {
    b'\x01'
  } else {
    b'\x02'
  }
  push_class(r, bits, { kind, from, to })
}

///|
fn push_class(r : Regex, bits : FixedArray[UInt64], wide : Wide) -> UInt32 {
  r.bits.push(bits[0])
  r.bits.push(bits[1])
  r.bits.push(bits[2])
  r.bits.push(bits[3])
  r.wide.push(wide)
  (r.wide.length() - 1).reinterpret_as_uint()
}

///|
/// Whether a set needs the text read as code points.
fn needs_points(g : Gen, s : ArrayView[UInt32]) -> Bool {
  if !g.unicode || s.is_empty() {
    return false
  }
  if s[s.length() - 1] > 0x10000U {
    return true
  }
  for i in 0..<s.length() {
    if s[i] >= 0xD800U && s[i] < 0xE000U {
      return true
    }
  }
  // Surrogates sit wholly inside a range or outside of all.
  set_has(s, 0xD800U)
}

// -- Code --------------------------------------------------------------------------------------

///|
priv struct OneClass {
  ok : Bool
  class_id : UInt32
  points : Bool
}

///|
/// The class of a node that matches exactly one character.
fn one_class(r : Regex, g : Gen, t : Tree, n : Node) -> OneClass {
  match n.kind {
    Set =>
      {
        ok: true,
        class_id: n.a,
        points: needs_points(g, t.sets[n.a.reinterpret_as_int()][:]),
      }
    Char => {
      let s : FixedArray[UInt32] = [n.a, n.a + 1U]
      {
        ok: true,
        class_id: add_class(r, s[:]),
        points: needs_points(g, s[:]),
      }
    }
    Pair => {
      let s : FixedArray[UInt32] = [n.a, n.a + 1U, n.b, n.b + 1U]
      {
        ok: true,
        class_id: add_class(r, s[:]),
        points: needs_points(g, s[:]),
      }
    }
    _ => { ok: false, class_id: 0U, points: false }
  }
}

///|
/// Whether a literal is matched as plain code units: a lone surrogate isn't, with `u`.
fn is_plain(g : Gen, c : UInt32) -> Bool {
  !g.unicode || c < 0xD800U || c >= 0xE000U
}

///|
fn push_units(v : Array[UInt16], c : UInt32) -> Unit {
  if c >= 0x10000U {
    v.push((0xD7C0U + (c >> 10)).to_uint16())
    v.push((0xDC00U + (c & 0x3FFU)).to_uint16())
  } else {
    v.push(c.to_uint16())
  }
}

///|
fn gen(r : Regex, g : Gen, t : Tree, id : UInt32, back : Bool) -> Unit {
  if r.code.length() > g.max_code {
    return
  }
  let n = t.nodes[id.reinterpret_as_int()]
  match n.kind {
    Empty => ()
    Char =>
      if !is_plain(g, n.a) {
        gen_one(r, g, t, n, back)
      } else {
        let units : Array[UInt16] = []
        push_units(units, n.a)
        gen_text(r, units[:], back)
      }
    Pair =>
      if back || !is_plain(g, n.a) || !is_plain(g, n.b) {
        gen_one(r, g, t, n, back)
      } else {
        let _ = emit(r, mk_inst(Pair, a=n.a, b=n.b))
      }
    Set => gen_one(r, g, t, n, back)
    Strings => {
      let a = r.tries.length().reinterpret_as_uint()
      r.tries.push(build_trie(t.strings[n.a.reinterpret_as_int()], back))
      let pc = emit(
        r,
        mk_inst(
          Strings,
          a~,
          flags=n.flags | (if back { F_BEHIND } else { b'\x00' }),
        ),
      )
      remember(r, g, pc)
    }
    Seq => {
      let run : Array[UInt16] = []
      for k in 0U..<n.b {
        let i = if back { n.a + n.b - 1U - k } else { n.a + k }
        let kid = t.kids[i.reinterpret_as_int()]
        let m = t.nodes[kid.reinterpret_as_int()]
        if !back && m.kind == Char && is_plain(g, m.a) {
          push_units(run, m.a)
          continue
        }
        gen_text(r, run[:], back)
        run.clear()
        gen(r, g, t, kid, back)
      }
      gen_text(r, run[:], back)
    }
    Alt => {
      let ends : Array[UInt32] = []
      for k in 0U..<n.b {
        let kid = t.kids[(n.a + k).reinterpret_as_int()]
        if k + 1U == n.b {
          gen(r, g, t, kid, back)
          break
        }
        let split = emit(r, mk_inst(Split, c=EOF))
        remember(r, g, split)
        gen(r, g, t, kid, back)
        ends.push(emit(r, mk_inst(Jump)))
        r.code[split.reinterpret_as_int()].a = split + 1U
        r.code[split.reinterpret_as_int()].b = here(r)
      }
      let target = here(r)
      for e in ends {
        r.code[e.reinterpret_as_int()].a = target
      }
    }
    Group => {
      let _ = emit(r, mk_inst(Save, a=n.a * 2U + (if back { 1U } else { 0U })))
      gen(r, g, t, n.b, back)
      let _ = emit(r, mk_inst(Save, a=n.a * 2U + (if back { 0U } else { 1U })))
    }
    BackRef => {
      let _ = emit(
        r,
        mk_inst(
          BackRef,
          a=n.a,
          flags=n.flags | (if back { F_BEHIND } else { b'\x00' }),
        ),
      )
    }
    NameRef => {
      let a = r.refs.length().reinterpret_as_uint()
      let target_name = t.names[n.a.reinterpret_as_int()]
      for x in t.named_groups {
        if x.name == target_name {
          r.refs.push(x.group)
        }
      }
      let _ = emit(
        r,
        mk_inst(
          NameRef,
          a~,
          b=r.refs.length().reinterpret_as_uint() - a,
          flags=n.flags | (if back { F_BEHIND } else { b'\x00' }),
        ),
      )
    }
    Look => {
      let not = (n.flags & F_NOT) != b'\x00'
      let height = new_reg(r)
      let place = if not { 0U } else { new_reg(r) }
      let at = emit(
        r,
        mk_inst(if not { Not } else { Look }, a=height, b=place),
      )
      // Reaching a place inside twice says nothing: the first time may have been a success.
      let memo = g.memo
      g.memo = false
      gen(r, g, t, n.a, (n.flags & F_BEHIND) != b'\x00')
      g.memo = memo
      let _ = emit(
        r,
        mk_inst(if not { NotEnd } else { LookEnd }, a=height, b=place),
      )
      r.code[at.reinterpret_as_int()].c = here(r)
    }
    Repeat => gen_repeat(r, g, t, n, back)
    Bol => {
      let _ = emit(
        r,
        mk_inst(if (n.flags & F_ON) != b'\x00' { BolLine } else { Bol }),
      )
    }
    Eol => {
      let _ = emit(
        r,
        mk_inst(if (n.flags & F_ON) != b'\x00' { EolLine } else { Eol }),
      )
    }
    EolFinal => {
      let _ = emit(r, mk_inst(EolFinal))
    }
    Word => {
      let _ = emit(r, mk_inst(Word, flags=n.flags))
    }
    NotWord => {
      let _ = emit(r, mk_inst(NotWord, flags=n.flags))
    }
  }
}

///|
fn gen_one(r : Regex, g : Gen, t : Tree, n : Node, back : Bool) -> Unit {
  let k = one_class(r, g, t, n)
  let op = if k.points {
    if back {
      PointBack
    } else {
      Point
    }
  } else if back {
    SetBack
  } else {
    Set
  }
  let _ = emit(r, mk_inst(op, a=k.class_id))
}

///|
fn gen_text(r : Regex, units : ArrayView[UInt16], back : Bool) -> Unit {
  if units.is_empty() {
    return
  }
  if back {
    let mut i = units.length()
    while i > 0 {
      i -= 1
      let _ = emit(r, mk_inst(CharBack, a=units[i].to_uint()))
    }
    return
  }
  if units.length() == 1 {
    let _ = emit(r, mk_inst(Char, a=units[0].to_uint()))
    return
  }
  let a = r.text.length().reinterpret_as_uint()
  for u in units {
    r.text.push(u)
  }
  let _ = emit(r, mk_inst(Text, a~, b=units.length().reinterpret_as_uint()))
}

///|
fn gen_repeat(r : Regex, g : Gen, t : Tree, n : Node, back : Bool) -> Unit {
  let least = n.b
  let most = n.c
  if most == 0U {
    return
  }
  if least == 1U && most == 1U {
    gen(r, g, t, n.a, back)
    return
  }
  let is_lazy = (n.flags & F_LAZY) != b'\x00'
  if !back {
    let k = one_class(r, g, t, t.nodes[n.a.reinterpret_as_int()])
    // Lazy loops over code points only know how to go on without counting.
    if k.ok && (!is_lazy || !k.points || (most == INF && least <= 1U)) {
      r.loops.push(
        mk_loop(least, most, class_id=k.class_id, points=k.points, is_lazy~),
      )
      let at = emit(
        r,
        mk_inst(
          if is_lazy {
            RunLazy
          } else {
            Run
          },
          a=(r.loops.length() - 1).reinterpret_as_uint(),
        ),
      )
      remember(r, g, at)
      return
    }
  }
  let empty = g.empty[n.a.reinterpret_as_int()]
  let groups = n.e > n.d
  let place = if empty { new_reg(r) } else { 0U }
  if least == 0U && most == 1U {
    let split = emit(r, mk_inst(Split, c=EOF))
    remember(r, g, split)
    gen_body(r, g, t, n, back, empty, place, false)
    if empty {
      let _ = emit(r, mk_inst(Moved, a=place))
    }
    aim(r, split, split + 1U, here(r), is_lazy)
    return
  }
  if most == INF && least == 0U {
    let split = emit(r, mk_inst(Split, c=EOF))
    remember(r, g, split)
    gen_body(r, g, t, n, back, empty, place, groups)
    if empty {
      let _ = emit(r, mk_inst(Moved, a=place))
    }
    let _ = emit(r, mk_inst(Jump, a=split))
    aim(r, split, split + 1U, here(r), is_lazy)
    return
  }
  if most == INF && least == 1U && !empty {
    let top = here(r)
    gen_body(r, g, t, n, back, false, 0U, groups)
    let split = emit(r, mk_inst(Split, c=EOF))
    remember(r, g, split)
    aim(r, split, top, here(r), is_lazy)
    return
  }
  let reg = new_reg(r)
  let id = r.loops.length().reinterpret_as_uint()
  r.loops.push(mk_loop(least, most, reg~, is_lazy~))
  let _ = emit(r, mk_inst(Zero, a=reg))
  let head = emit(r, mk_inst(Count, a=id))
  // The counter stops one past the least when there is no most.
  let dim = if most == INF { least + 2U } else { most + 1U }
  g.live.push({ reg, dim })
  remember(r, g, head)
  let _ = emit(r, mk_inst(Enter, a=id))
  gen_body(r, g, t, n, back, empty, place, groups)
  let _ = g.live.pop()
  if empty {
    let _ = emit(r, mk_inst(MovedCount, a=place, b=reg, c=least))
  }
  let _ = emit(r, mk_inst(Jump, a=head))
  r.loops[id.reinterpret_as_int()].exit = here(r)
}

///|
/// One turn of a loop: note the position if the turn must move, forget its captures, match.
fn gen_body(
  r : Regex,
  g : Gen,
  t : Tree,
  n : Node,
  back : Bool,
  empty : Bool,
  place : UInt32,
  groups : Bool,
) -> Unit {
  if empty {
    let _ = emit(r, mk_inst(Save, a=place))
    g.live.push({ reg: place, dim: 0U })
  }
  if groups {
    let _ = emit(r, mk_inst(Clear, a=n.d * 2U, b=n.e * 2U))
  }
  gen(r, g, t, n.a, back)
  if empty {
    let _ = g.live.pop()
  }
}

///|
fn aim(
  r : Regex,
  split : UInt32,
  body : UInt32,
  exit : UInt32,
  is_lazy : Bool,
) -> Unit {
  let idx = split.reinterpret_as_int()
  r.code[idx].a = if is_lazy { exit } else { body }
  r.code[idx].b = if is_lazy { body } else { exit }
}

///|
/// Gives instruction `at` room to remember where it has been.
fn remember(r : Regex, g : Gen, at : UInt32) -> Unit {
  if !g.memo || r.slots > MAX_SEEN {
    return
  }
  // Deeply nested nullable loops can otherwise need depth * code size metadata.
  if r.live.length() + g.live.length() > 2_000_000 {
    r.slots = MAX_SEEN + 1UL
    return
  }
  let from = r.live.length().reinterpret_as_uint()
  let mut checks = 0U
  let mut size = 1UL
  let cap = 1UL << 32
  for l in g.live {
    r.live.push(l)
    if l.dim == 0U {
      checks += 1U
    } else {
      size = size * l.dim.to_uint64()
    }
    if size > cap {
      size = cap
    }
  }
  r.spots.push({
    base: r.slots,
    from,
    to: r.live.length().reinterpret_as_uint(),
    checks,
  })
  r.slots += size * (checks + 1U).to_uint64()
  r.memo[at.reinterpret_as_int()] = r.spots.length().reinterpret_as_uint()
}

///|
fn reverse_u32(s : Array[UInt32]) -> Unit {
  let mut lo = 0
  let mut hi = s.length() - 1
  while lo < hi {
    let tmp = s[lo]
    s[lo] = s[hi]
    s[hi] = tmp
    lo += 1
    hi -= 1
  }
}

///|
/// `strs` is sorted and holds no string twice. With `back`, the tree reads them from the end.
fn build_trie(strs : Array[Array[UInt32]], back : Bool) -> Trie {
  let nodes : Array[TrieNode] = []
  let chars : Array[UInt32] = []
  let to_arr : Array[UInt32] = []
  let all : Array[Array[UInt32]] = Array(capacity=strs.length())
  for s in strs {
    let copy = s.copy()
    if back {
      reverse_u32(copy)
    }
    all.push(copy)
  }
  if back {
    sort_strings(all)
  }
  // A queue of (node, first string, last string, depth); `nodes` grows in the same order.
  let from_q : Array[Int] = [0]
  let to_q : Array[Int] = [all.length()]
  let deep_q : Array[Int] = [0]
  let mut i = 0
  while i < from_q.length() {
    let mut lo = from_q[i]
    let hi = to_q[i]
    let d = deep_q[i]
    let end = lo < hi && all[lo].length() == d
    if end {
      lo += 1
    }
    let first = chars.length().reinterpret_as_uint()
    while lo < hi {
      let c = all[lo][d]
      let mut k = lo
      while k < hi && all[k][d] == c {
        k += 1
      }
      chars.push(c)
      to_arr.push(from_q.length().reinterpret_as_uint())
      from_q.push(lo)
      to_q.push(k)
      deep_q.push(d + 1)
      lo = k
    }
    nodes.push({ from: first, to: chars.length().reinterpret_as_uint(), end })
    i += 1
  }
  { nodes, chars, to: to_arr }
}

// -- What a match can start with ---------------------------------------------------------------

///|
/// The code units that can come next where matching goes on and succeeds. `other` stands for every
/// unit past 255, `end` for the end of the input.
priv struct First {
  bits : FixedArray[UInt64]
  mut other : Bool
  mut end : Bool
  mut left : UInt32
}

///|
fn first_new(work : UInt32) -> First {
  { bits: [0UL, 0UL, 0UL, 0UL], other: false, end: false, left: work }
}

///|
fn first_unit(f : First, c : UInt32) -> Unit {
  if c < 256U {
    let ci = c.reinterpret_as_int()
    f.bits[ci >> 6] = f.bits[ci >> 6] | (1UL << (ci & 63))
  } else {
    f.other = true
  }
}

///|
fn first_all(f : First) -> Unit {
  let max = 0xFFFF_FFFF_FFFF_FFFFUL
  f.bits[0] = max
  f.bits[1] = max
  f.bits[2] = max
  f.bits[3] = max
  f.other = true
  f.end = true
}

///|
fn first_class(f : First, r : Regex, class_id : UInt32) -> Unit {
  let at = class_id.reinterpret_as_int() * 4
  for i in 0..<4 {
    f.bits[i] = f.bits[i] | r.bits[at + i]
  }
  if r.wide[class_id.reinterpret_as_int()].kind != b'\x00' {
    f.other = true
  }
}

///|
/// Adds what can come next from instruction `from`. Too much work ends in "anything".
fn first_from(f : First, r : Regex, from : UInt32) -> Unit {
  if f.left == 0U {
    first_all(f)
    return
  }
  let todo : Array[UInt32] = [from]
  let seen : Set[UInt32] = Set([])
  let mut k = 0
  while k < todo.length() {
    let pc = todo[k]
    k += 1
    if f.left == 0U {
      first_all(f)
      return
    }
    f.left -= 1U
    if seen.contains(pc) {
      continue
    }
    seen.insert(pc)
    let i = r.code[pc.reinterpret_as_int()]
    match i.op {
      Char => first_unit(f, i.a)
      Pair => {
        first_unit(f, i.a)
        first_unit(f, i.b)
      }
      Set | Point => first_class(f, r, i.a)
      Text => first_unit(f, r.text[i.a.reinterpret_as_int()].to_uint())
      Save
      | Clear
      | Moved
      | MovedCount
      | Zero
      | Enter
      | Bol
      | BolLine
      | Word
      | NotWord => todo.push(pc + 1U)
      Jump => todo.push(i.a)
      Split => {
        todo.push(i.a)
        todo.push(i.b)
      }
      Count => {
        todo.push(pc + 1U)
        todo.push(r.loops[i.a.reinterpret_as_int()].exit)
      }
      Run | RunLazy => {
        let l = r.loops[i.a.reinterpret_as_int()]
        first_class(f, r, l.class_id)
        if l.least == 0U {
          todo.push(pc + 1U)
        }
      }
      Eol => f.end = true
      EolLine | EolFinal => {
        first_unit(f, 10U)
        first_unit(f, 13U)
        f.other = true
        f.end = true
      }
      Look | Not => todo.push(i.c)
      _ => {
        first_all(f)
        return
      }
    }
  }
}

///|
/// Fills in what depends on the finished code: the loops that need no backtracking, the splits one
/// character settles, and how to search.
fn plan(r : Regex, t : Tree, root : UInt32) -> UInt64 {
  let behind = inside_behind(r)
  let init_budget = 65_536U
  let mut budget = init_budget
  for pc in 0..<r.code.length() {
    let i = r.code[pc]
    if i.op == Run || i.op == RunLazy {
      budget = plan_run(r, pc.reinterpret_as_uint(), i, budget)
    } else if i.op == Split &&
      !behind[pc] &&
      r.tables.length() < 258 * 256 &&
      budget > 0U {
      let allow_a = if budget < 64U { budget } else { 64U }
      let a = first_new(allow_a)
      first_from(a, r, i.a)
      budget -= allow_a - a.left
      let allow_b = if budget < 64U { budget } else { 64U }
      let b = first_new(allow_b)
      first_from(b, r, i.b)
      budget -= allow_b - b.left
      plan_split(r, pc, a, b)
    }
  }
  plan_seek(r)
  if anchored(t)[root.reinterpret_as_int()] {
    r.seek = Start
  }
  let mut has_branch = false
  for i in r.code {
    if i.op == Run || i.op == RunLazy || i.op == Split || i.op == Count {
      has_branch = true
      break
    }
  }
  if has_branch {
    let _ = plan_need(r, t, root, 0U, 0U)
  }
  if t.backrefs || r.slots > MAX_SEEN {
    r.slots = 0UL
  }
  (init_budget - budget).to_uint64()
}

///|
/// By instruction: whether it is in a lookbehind, where text is read backwards.
fn inside_behind(r : Regex) -> Array[Bool] {
  let out : Array[Bool] = Array(capacity=r.code.length())
  let mut until = 0U
  for pc in 0..<r.code.length() {
    // Only the assertions know, so ask what they contain: a backward step anywhere makes the
    // whole assertion count, which only costs speed.
    let i = r.code[pc]
    let pcu = pc.reinterpret_as_uint()
    if pcu >= until && (i.op == Look || i.op == Not) {
      let mut back = false
      let end = i.c.reinterpret_as_int()
      for k in pc..<end {
        let j = r.code[k]
        back = back ||
          j.op == CharBack ||
          j.op == SetBack ||
          j.op == PointBack ||
          (j.flags & F_BEHIND) != b'\x00'
      }
      if back {
        until = i.c
      }
    }
    out.push(pcu < until)
  }
  out
}

///|
fn plan_run(r : Regex, pc : UInt32, i : Inst, budget : UInt32) -> UInt32 {
  let id = i.a.reinterpret_as_int()
  let l = r.loops[id]
  let allow = if budget < 256U { budget } else { 256U }
  let after = first_new(allow)
  first_from(after, r, pc + 1U)
  let rem = budget - (allow - after.left)
  let at = l.class_id.reinterpret_as_int() * 4
  let mut meets = after.other &&
    r.wide[l.class_id.reinterpret_as_int()].kind != b'\x00'
  for k in 0..<4 {
    meets = meets || (after.bits[k] & r.bits[at + k]) != 0UL
  }
  let next = r.code[pc.reinterpret_as_int() + 1]
  let unit = if next.op == Char {
    next.a
  } else if next.op == Text {
    r.text[next.a.reinterpret_as_int()].to_uint()
  } else {
    EOF
  }
  l.whole = !meets || (!l.is_lazy && next.op == Match)
  if !meets {
    // The first place a lazy loop could stop is also the last.
    r.code[pc.reinterpret_as_int()].op = Run
    l.is_lazy = false
    return rem
  }
  if unit == EOF || (l.is_lazy && l.points) {
    return rem
  }
  l.next = unit
  if !l.is_lazy {
    return rem
  }
  let bits : FixedArray[UInt64] = [
    r.bits[at],
    r.bits[at + 1],
    r.bits[at + 2],
    r.bits[at + 3],
  ]
  let mut wide = r.wide[l.class_id.reinterpret_as_int()]
  if unit < 256U {
    let ui = unit.reinterpret_as_int()
    bits[ui >> 6] = bits[ui >> 6] & (1UL << (ui & 63)).lnot()
  } else {
    let from = wide.from.reinterpret_as_int()
    let to_idx = wide.to.reinterpret_as_int()
    let one : FixedArray[UInt32] = [unit, unit + 1U]
    let less = set_op(r.ranges[from:to_idx], one[:], Minus)
    let start = r.ranges.length().reinterpret_as_uint()
    for x in less {
      r.ranges.push(x)
    }
    let to = r.ranges.length().reinterpret_as_uint()
    wide = { kind: if to == start { b'\x00' } else { b'\x02' }, from: start, to }
  }
  l.skip = push_class(r, bits, wide)
  rem
}

///|
fn plan_split(r : Regex, pc : Int, a : First, b : First) -> Unit {
  let max = 0xFFFF_FFFF_FFFF_FFFFUL
  let mut useful = a.end != b.end || !a.end || a.other != b.other || !a.other
  for k in 0..<4 {
    useful = useful || a.bits[k] != max || b.bits[k] != max
  }
  if !useful {
    return
  }
  r.code[pc].c = r.tables.length().reinterpret_as_uint()
  for c in 0..<256 {
    let x = ((a.bits[c >> 6] >> (c & 63)) & 1UL).to_int()
    let y = ((b.bits[c >> 6] >> (c & 63)) & 1UL).to_int()
    r.tables.push((x + y * 2).to_byte())
  }
  r.tables.push(
    ((if a.other { 1 } else { 0 }) + (if b.other { 2 } else { 0 })).to_byte(),
  )
  r.tables.push(
    ((if a.end { 1 } else { 0 }) + (if b.end { 2 } else { 0 })).to_byte(),
  )
}

///|
fn plan_seek(r : Regex) -> Unit {
  // The start of the code runs straight until the first choice.
  let from = r.text.length().reinterpret_as_uint()
  let units : Array[UInt16] = []
  let mut pc = 0
  while true {
    let i = r.code[pc]
    pc += 1
    if i.op == Save {
      continue
    }
    if i.op == Char {
      units.push(i.a.to_uint16())
      continue
    }
    if i.op == Text {
      for k in 0U..<i.b {
        units.push(r.text[(i.a + k).reinterpret_as_int()])
      }
      continue
    }
    if units.is_empty() &&
      (i.op == Run || i.op == RunLazy) &&
      r.loops[i.a.reinterpret_as_int()].most == INF &&
      r.slots > 0UL {
      r.lead = i.a + 1U
    }
    break
  }
  // Limit the work per candidate when the prefix is very repetitive.
  while units.length() > 64 {
    let _ = units.pop()
  }
  if units.length() > 1 {
    for u in units {
      r.text.push(u)
    }
    r.seek = Text
    r.seek_from = from
    r.seek_len = units.length().reinterpret_as_uint()
    r.seek_end = false
    return
  }
  if units.length() == 1 {
    r.seek = Unit
    r.seek_from = units[0].to_uint()
    r.seek_end = false
    return
  }
  let f = first_new(2000U)
  first_from(f, r, 0U)
  r.seek_end = f.end
  let max = 0xFFFF_FFFF_FFFF_FFFFUL
  let mut all = f.other
  let mut count = 0
  for k in 0..<4 {
    all = all && f.bits[k] == max
    count += f.bits[k].popcnt()
  }
  if all || (count > 200 && f.other) {
    return
  }
  let bits : FixedArray[UInt64] = [
    f.bits[0].lnot(),
    f.bits[1].lnot(),
    f.bits[2].lnot(),
    f.bits[3].lnot(),
  ]
  let at = r.ranges.length().reinterpret_as_uint()
  r.ranges.push(256U)
  r.ranges.push(END)
  r.seek_class = push_class(
    r,
    bits,
    if f.other {
      { kind: b'\x00', from: at, to: at }
    } else {
      { kind: b'\x01', from: at, to: at + 2U }
    },
  )
  r.seek = Class
}

///|
/// Picks the character least likely to be in text among those every match has.
fn plan_need(
  r : Regex,
  t : Tree,
  id : UInt32,
  best : UInt32,
  depth : UInt32,
) -> UInt32 {
  if depth > 8U {
    return best
  }
  let mut best = best
  let n = t.nodes[id.reinterpret_as_int()]
  match n.kind {
    Char => {
      if n.a >= 0x10000U ||
        (
          (r.flags.unicode || r.flags.unicode_sets) &&
          n.a >= 0xD800U &&
          n.a < 0xE000U
        ) {
        return best
      }
      let c = n.a
      let score : UInt32 = if c == ' '.to_uint() ||
        c == 'e'.to_uint() ||
        c == 't'.to_uint() ||
        c == 'a'.to_uint() {
        1U
      } else if c >= 'a'.to_uint() && c <= 'z'.to_uint() {
        2U
      } else if is_letter(c) || is_digit(c) {
        3U
      } else if c < 128U {
        4U
      } else {
        5U
      }
      if score > best {
        best = score
        r.need = c
      }
    }
    Seq => {
      if n.b > 64U {
        return best
      }
      for i in 0U..<n.b {
        best = plan_need(
          r,
          t,
          t.kids[(n.a + i).reinterpret_as_int()],
          best,
          depth + 1U,
        )
      }
    }
    Group => best = plan_need(r, t, n.b, best, depth + 1U)
    Repeat =>
      if n.b > 0U {
        best = plan_need(r, t, n.a, best, depth + 1U)
      }
    _ => ()
  }
  best
}
