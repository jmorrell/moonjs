// The matcher: backtracking over an explicit stack, with an undo log instead of copied captures.
//
// Patterns whose backtracking explodes are caught by a step count. Then, if the pattern has no
// back reference, every state (a place in the code and in the text, and what the enclosing loops
// have done) that is entered is remembered, and entering one a second time fails at once, because
// the first time failed. That bounds the work by the number of states, linear in the text.
// Ported from .upstream/blood-browser/pkg/engine/js/regexp_exec.blood.

///|
/// Not a position: a register that holds nothing.
const NONE : UInt32 = 0xFFFF_FFFFU

///|
/// What to do when matching fails. `KEPT_UNDO` comes back to a register's old value, the others
/// are other ways to go on.
/// Register `pc` was `a`.
const KEPT_UNDO : Byte = b'\x00'

///|
/// Go on at `pc` from position `a`.
const KEPT_TRY : Byte = b'\x01'

///|
/// The greedy loop at `pc` can end anywhere in `a..b`.
const KEPT_SHORTER : Byte = b'\x02'

///|
/// The lazy loop at `pc` stands at `a` and may go on until `b`.
const KEPT_LONGER : Byte = b'\x03'

///|
/// Working memory of a search. Reuse one to save allocations; it holds nothing between searches.
pub struct Scratch {
  priv mut regs : Array[UInt32]
  priv mut stack_kind : Array[Byte]
  priv mut stack_pc : Array[UInt32]
  priv mut stack_a : Array[UInt32]
  priv mut stack_b : Array[UInt32]
  /// One bit for each state entered, when `memo`.
  priv mut seen : Array[UInt64]
  priv mut memo : Bool
  /// The start of the search, and positions from there on.
  priv mut base : UInt64
  priv mut span : UInt64
  /// Steps not yet given to `attempt`.
  priv mut left : UInt64
  priv mut fuel : Int64
  priv mut full : Bool
  priv mut max_stack : Int
  priv mut max_seen : UInt64
}

///|
pub fn Scratch::new() -> Scratch {
  {
    regs: [],
    stack_kind: [],
    stack_pc: [],
    stack_a: [],
    stack_b: [],
    seen: [],
    memo: false,
    base: 0UL,
    span: 0UL,
    left: 0UL,
    fuel: 0L,
    full: false,
    max_stack: MAX_STACK,
    max_seen: MAX_SEEN,
  }
}

///|
/// Cap backtracking stack frames and memo bitset bits to stay within a host heap budget.
pub fn Scratch::set_limits(
  self : Scratch,
  max_stack : Int,
  max_seen : UInt64,
) -> Unit {
  self.max_stack = if max_stack < 64 {
    64
  } else if max_stack > MAX_STACK {
    MAX_STACK
  } else {
    max_stack
  }
  self.max_seen = if max_seen > MAX_SEEN { MAX_SEEN } else { max_seen }
}

///|
/// Release large temporary backtrack/memo buffers back to the host allocator.
pub fn Scratch::shrink(self : Scratch) -> Unit {
  if self.stack_kind.length() > 4096 {
    self.stack_kind = []
    self.stack_pc = []
    self.stack_a = []
    self.stack_b = []
  }
  if self.seen.length() > 4096 {
    self.seen = []
  }
  if self.regs.length() > 1024 {
    self.regs = []
  }
}

///|
/// Backtracking may use this many frames.
const MAX_STACK : Int = 1 << 23

///|
/// And remember this many states (~2 MiB max bitset so memoization stays bounded).
const MAX_SEEN : UInt64 = 1UL << 24

///|
pub fn Scratch::steps_used(self : Scratch, budget : UInt64) -> UInt64 {
  let rem_fuel = if self.fuel > 0L {
    self.fuel.reinterpret_as_uint64()
  } else {
    0UL
  }
  let rem = self.left + rem_fuel
  if budget > rem { budget - rem } else { 0UL }
}

///|
/// Searches `input` from `start`, or only at `start` for a sticky pattern. On a match `caps` holds
/// the start and end of the match and of every group, -1 for a group that took no part. Never
/// traps, whatever the pattern and the input.
pub fn[T : TextInput] Regex::exec(
  self : Regex,
  input : T,
  start : UInt64,
  caps : Array[Int64],
  scratch : Scratch,
  budget : UInt64,
) -> Outcome {
  search(self, input, start, self.flags.sticky, caps, scratch, budget)
}

///|
/// `exec`, with stickiness chosen by the caller.
pub fn[T : TextInput] search(
  r : Regex,
  input : T,
  start : UInt64,
  sticky : Bool,
  caps : Array[Int64],
  s : Scratch,
  budget : UInt64,
) -> Outcome {
  let n = input.len()
  s.left = budget
  s.fuel = 0L
  if start > n.to_uint64() {
    return NoMatch
  }
  if n > 0x7FFF_FFF0 {
    return Budget
  }
  let points = input.pairs() && (r.flags.unicode || r.flags.unicode_sets)
  let mut at = start.to_int()
  // A search that begins inside a pair begins with the pair.
  if points && splits_pair(input, at) {
    at -= 1
  }
  // A literal search has no alternative, registers or backtracking stack.
  // Unicode lone surrogates compile to Point, never Char/Text.
  if r.code.length() == 2 && r.group_count == 0U && budget >= 6UL {
    let i = r.code[0]
    let from = at
    if i.op == Char {
      if !sticky {
        at = input.find(at, n, i.a)
      }
      let scanned = (if at > from { at - from } else { 1 }).to_uint64()
      let cost = 1UL + scanned / 16UL
      s.left = if cost >= s.left { 0UL } else { s.left - cost }
      if at == n || (sticky && input.at(at) != i.a) {
        return NoMatch
      }
      return literal_result(caps, at, 1)
    }
    if i.op == Text && i.b <= 64U {
      let a = i.a.reinterpret_as_int()
      let want = r.text[a:a + i.b.reinterpret_as_int()]
      if sticky {
        let cost = 1UL + want.length().to_uint64() / 16UL
        s.left = if cost >= s.left { 0UL } else { s.left - cost }
        if !same_text(input, at, want) {
          return NoMatch
        }
      } else {
        at = input.find_text(at, n, want)
        let scanned = (if at > from { at - from } else { 1 }).to_uint64()
        let cost = 1UL + scanned / 16UL
        s.left = if cost >= s.left { 0UL } else { s.left - cost }
        if at == n {
          return NoMatch
        }
      }
      return literal_result(caps, at, want.length())
    }
  }
  s.memo = false
  s.full = false
  s.base = at.to_uint64()
  s.span = (n - at + 1).to_uint64()
  // Remembering costs a pass over its memory, so let ordinary work finish without.
  let easy = 2000UL + 8UL * s.span
  let now = if budget < easy { budget } else { easy }
  s.fuel = now.reinterpret_as_int64()
  s.left = budget - now
  let regs = r.regs.reinterpret_as_int()
  if s.regs.length() < regs {
    s.regs = Array::make(regs, NONE)
  } else {
    for i in 0..<regs {
      s.regs[i] = NONE
    }
  }
  if s.stack_kind.is_empty() {
    s.stack_kind = Array::make(64, KEPT_UNDO)
    s.stack_pc = Array::make(64, 0U)
    s.stack_a = Array::make(64, 0U)
    s.stack_b = Array::make(64, 0U)
  }
  let mut need = 0
  let lead = r.lead
  while true {
    if !sticky {
      let prev_at = at
      at = candidate(r, input, at, points)
      let skipped = (if at > n { n } else { at }) - prev_at
      if skipped > 0 {
        let cost = 1L + (skipped >> 4).to_int64()
        s.fuel -= cost
        while s.fuel <= 0L {
          let more = refuel(s, r)
          if more == 0L {
            return Budget
          }
          s.fuel += more
        }
      }
      if at > n {
        return NoMatch
      }
      if r.need != EOF && at >= need {
        let prev_need = at
        need = input.find(at, n, r.need)
        let scanned = (if need > prev_need { need - prev_need } else { 0 })
        if scanned > 0 {
          let cost = 1L + (scanned >> 4).to_int64()
          s.fuel -= cost
          while s.fuel <= 0L {
            let more = refuel(s, r)
            if more == 0L {
              return Budget
            }
            s.fuel += more
          }
        }
        if need == n {
          return NoMatch
        }
        need += 1
      }
    }
    let end = attempt(r, input, at.reinterpret_as_uint(), s)
    if end == b'\x01' {
      fill(r, s, caps)
      return Match
    }
    if end == b'\x02' {
      return Budget
    }
    if sticky || at >= n {
      return NoMatch
    }
    if r.seek == Start {
      return NoMatch
    }
    if lead != 0U {
      let prev_at = at
      let l = r.loops[(lead - 1U).reinterpret_as_int()]
      at = if l.points && points {
        run_points(r, l.class_id, input, at, 0U, INF).end
      } else {
        input.run(r, l.class_id, at, n)
      }
      let skipped = if at > prev_at { at - prev_at } else { 0 }
      if skipped > 0 {
        let cost = 1L + (skipped >> 4).to_int64()
        s.fuel -= cost
        while s.fuel <= 0L {
          let more = refuel(s, r)
          if more == 0L {
            return Budget
          }
          s.fuel += more
        }
      }
      if at >= n {
        return NoMatch
      }
    }
    at += if points { width(point_at(input, at)) } else { 1 }
  }
  NoMatch
}

///|
fn literal_result(caps : Array[Int64], at : Int, len : Int) -> Outcome {
  caps.clear()
  caps.push(at.to_int64())
  caps.push((at + len).to_int64())
  Match
}

///|
fn fill(r : Regex, s : Scratch, caps : Array[Int64]) -> Unit {
  let n = (r.group_count.reinterpret_as_int() + 1) * 2
  caps.clear()
  for i in 0..<n {
    let v = s.regs[i]
    caps.push(if v == NONE { -1L } else { v.to_int64() })
  }
}

///|
/// The next position a match could start at, or one past the end of the input for none.
fn[T : TextInput] candidate(r : Regex, xs : T, from : Int, points : Bool) -> Int {
  let n = xs.len()
  let mut at = from
  match r.seek {
    Every => at
    Start => if at == 0 { 0 } else { n + 1 }
    Unit => {
      while true {
        at = xs.find(at, n, r.seek_from)
        if at >= n {
          return n + 1
        }
        if !points || !splits_pair(xs, at) {
          return at
        }
        at += 1
      }
      n + 1
    }
    Text => {
      let a = r.seek_from.reinterpret_as_int()
      let want = r.text[a:a + r.seek_len.reinterpret_as_int()]
      while true {
        at = xs.find_text(at, n, want)
        if at >= n {
          return n + 1
        }
        if !points || !splits_pair(xs, at) {
          return at
        }
        at += 1
      }
      n + 1
    }
    Class => {
      while true {
        at = xs.run(r, r.seek_class, at, n)
        if at >= n {
          return if r.seek_end { n } else { n + 1 }
        }
        if !points || !splits_pair(xs, at) {
          return at
        }
        at += 1
      }
      n + 1
    }
  }
}

///|
/// Room for `room` more frames above `sp`. `false` when the stack is as large as it may get.
fn grow(s : Scratch, sp : Int, room : Int) -> Bool {
  let limit = if s.max_stack < MAX_STACK { s.max_stack } else { MAX_STACK }
  if sp + room > limit {
    s.full = true
    return false
  }
  let mut n = s.stack_kind.length() * 2
  while n < sp + room {
    n = n * 2
  }
  if n > limit {
    n = limit
  }
  s.stack_kind.resize(n, KEPT_UNDO)
  s.stack_pc.resize(n, 0U)
  s.stack_a.resize(n, 0U)
  s.stack_b.resize(n, 0U)
  true
}

///|
/// More steps, or 0 when there are none. The first call turns remembering on if it can.
fn refuel(s : Scratch, r : Regex) -> Int64 {
  if s.full || s.left == 0UL {
    return 0L
  }
  let seen_cap = if s.max_seen < MAX_SEEN { s.max_seen } else { MAX_SEEN }
  if !s.memo && r.slots > 0UL && seen_cap > 0UL && r.slots <= seen_cap / s.span {
    s.memo = true
    let words = ((r.slots * s.span + 63UL) >> 6).to_int()
    if s.seen.length() < words {
      s.seen = Array::make(words, 0UL)
    } else {
      for i in 0..<words {
        s.seen[i] = 0UL
      }
    }
  }
  let cap = 1UL << 40
  let more = if s.left < cap { s.left } else { cap }
  s.left -= more
  more.reinterpret_as_int64()
}

///|
/// Marks the state of instruction `pc` at `at`; `true` if it was marked before. `fresh` says that
/// `at` is past every position the enclosing loops noted.
fn seen(r : Regex, s : Scratch, pc : UInt32, at : UInt64, fresh : Bool) -> Bool {
  let k = r.memo[pc.reinterpret_as_int()]
  if k == 0U {
    return false
  }
  let p = r.spots[(k - 1U).reinterpret_as_int()]
  let mut slot = 0UL
  let mut still = 0UL
  let mut i = p.from
  while i < p.to {
    let l = r.live[i.reinterpret_as_int()]
    let v = s.regs[l.reg.reinterpret_as_int()]
    if l.dim == 0U {
      if !fresh && v.to_uint64() == at {
        still += 1UL
      }
    } else {
      let clamped = if v < l.dim { v } else { l.dim - 1U }
      slot = slot * l.dim.to_uint64() + clamped.to_uint64()
    }
    i += 1U
  }
  slot = p.base + slot * (p.checks + 1U).to_uint64() + still
  let bit = slot * s.span + (at - s.base)
  let w = (bit >> 6).to_int()
  let m = 1UL << (bit & 63UL).to_int()
  let old = s.seen[w]
  if (old & m) != 0UL {
    return true
  }
  s.seen[w] = old | m
  false
}

///|
fn is_word(c : UInt32, folded : Bool) -> Bool {
  if c < 128U {
    is_letter(c) || is_digit(c) || c == '_'.to_uint()
  } else {
    folded && (c == 0x17FU || c == 0x212AU)
  }
}

///|
fn is_line_end(c : UInt32) -> Bool {
  c == 10U || c == 13U || c == 0x2028U || c == 0x2029U
}

///|
fn[T : TextInput] at_word_edge(xs : T, at : Int, folded : Bool) -> Bool {
  let a = at > 0 && is_word(xs.at(at - 1), folded)
  let b = at < xs.len() && is_word(xs.at(at), folded)
  a != b
}

///|
/// Where the text of group `g` ends when it is read again at `at`, or `NONE` if it isn't there.
fn[T : TextInput] again(
  r : Regex,
  xs : T,
  s : Scratch,
  g : UInt32,
  at : Int,
  flags : Byte,
  fuel : Int64,
) -> (UInt32, Int64) {
  let from = s.regs[(g * 2U).reinterpret_as_int()]
  let to = s.regs[(g * 2U + 1U).reinterpret_as_int()]
  if from == NONE || to == NONE || to <= from {
    return (at.reinterpret_as_uint(), fuel)
  }
  let n = (to - from).reinterpret_as_int()
  let back = (flags & F_BEHIND) != b'\x00'
  if (back && at < n) || (!back && at + n > xs.len()) {
    return (NONE, fuel)
  }
  let a = if back { at - n } else { at }
  let fuel = fuel -
    (if (flags & F_ON) == b'\x00' { (n >> 4).to_int64() } else { n.to_int64() })
  let b = from.reinterpret_as_int()
  let points = xs.pairs() && (r.flags.unicode || r.flags.unicode_sets)
  if (flags & F_ON) == b'\x00' {
    for i in 0..<n {
      if xs.at(a + i) != xs.at(b + i) {
        return (NONE, fuel)
      }
    }
  } else {
    let mut i = 0
    while i < n {
      let c = if points { point_at(xs, b + i) } else { xs.at(b + i) }
      let d = if points { point_at(xs, a + i) } else { xs.at(a + i) }
      if c != d &&
        canon(r.canon_from[:], r.canon_to[:], c) !=
        canon(r.canon_from[:], r.canon_to[:], d) {
        return (NONE, fuel)
      }
      i += if points { width(c) } else { 1 }
    }
  }
  let end = if back { a } else { a + n }
  if points && splits_pair(xs, end) {
    return (NONE, fuel)
  }
  (end.reinterpret_as_uint(), fuel)
}

///|
/// Pushes one way to go on for each string at `at`, the longest last.
fn[T : TextInput] strings(
  r : Regex,
  xs : T,
  s : Scratch,
  from : Int,
  i : Inst,
  pc : UInt32,
  start : UInt32,
  fuel : Int64,
) -> (Int, Int64) {
  let t = r.tries[i.a.reinterpret_as_int()]
  let back = (i.flags & F_BEHIND) != b'\x00'
  let fold = (i.flags & F_ON) != b'\x00'
  let mut sp = from
  let mut at = start.reinterpret_as_int()
  let mut fuel = fuel
  let mut node = t.nodes[0]
  let xlen = xs.len()
  while true {
    fuel -= 1L
    if node.end {
      if sp >= s.stack_kind.length() && !grow(s, sp, 1) {
        return (sp, fuel)
      }
      s.stack_kind[sp] = KEPT_TRY
      s.stack_pc[sp] = pc
      s.stack_a[sp] = at.reinterpret_as_uint()
      s.stack_b[sp] = 0U
      sp += 1
    }
    if (back && at == 0) || (!back && at >= xlen) {
      return (sp, fuel)
    }
    let mut c = if back { point_before(xs, at) } else { point_at(xs, at) }
    at = if back { at - width(c) } else { at + width(c) }
    if fold {
      c = canon(r.canon_from[:], r.canon_to[:], c)
    }
    let mut lo = node.from.reinterpret_as_int()
    let hi_end = node.to.reinterpret_as_int()
    let mut hi = hi_end
    while lo < hi {
      let mid = (lo + hi) >> 1
      if t.chars[mid] < c {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    if lo >= hi_end || t.chars[lo] != c {
      return (sp, fuel)
    }
    node = t.nodes[t.to[lo].reinterpret_as_int()]
  }
  (sp, fuel)
}

///|
/// Drops the ways to go on above `from` but keeps the undo log, for an assertion that held.
fn commit(s : Scratch, from : Int, sp : Int) -> Int {
  let mut out = from
  for i in from..<sp {
    if s.stack_kind[i] == KEPT_UNDO {
      s.stack_kind[out] = KEPT_UNDO
      s.stack_pc[out] = s.stack_pc[i]
      s.stack_a[out] = s.stack_a[i]
      s.stack_b[out] = s.stack_b[i]
      out += 1
    }
  }
  out
}

///|
/// The last `c` in `lo..hi`, or `NONE`.
fn[T : TextInput] last_of(xs : T, lo : UInt32, hi : UInt32, c : UInt32) -> UInt32 {
  let mut i = hi
  while i > lo {
    i -= 1U
    if xs.at(i.reinterpret_as_int()) == c {
      return i
    }
  }
  NONE
}

///|
/// Matches at `start` only: 0 no, 1 yes, 2 out of steps or memory.
fn[T : TextInput] attempt(r : Regex, xs : T, start : UInt32, s : Scratch) -> Byte {
  let code = r.code
  let n = xs.len().reinterpret_as_uint()
  let points = xs.pairs()
  let mut pc = 0U
  let mut at = start
  let mut sp = 0
  let mut fuel = s.fuel
  while true {
    if fuel <= 0L {
      let more = refuel(s, r)
      fuel += more
      if fuel <= 0L {
        return b'\x02'
      }
    }
    fuel -= 1L
    let i = code[pc.reinterpret_as_int()]
    // The most frames one instruction pushes, `Strings` apart.
    if sp + 3 > s.stack_kind.length() && !grow(s, sp, 3) {
      return b'\x02'
    }
    pc += 1U
    let ok = match i.op {
      Char => {
        let yes = at < n && xs.at(at.reinterpret_as_int()) == i.a
        at += 1U
        yes
      }
      Pair => {
        let mut yes = false
        if at < n {
          let c = xs.at(at.reinterpret_as_int())
          yes = c == i.a || c == i.b
        }
        at += 1U
        yes
      }
      Set => {
        let yes = at < n && in_class(r, i.a, xs.at(at.reinterpret_as_int()))
        at += 1U
        yes
      }
      Point => {
        let mut yes = false
        if at < n {
          let c = point_at(xs, at.reinterpret_as_int())
          yes = in_class(r, i.a, c)
          at += width(c).reinterpret_as_uint()
        }
        yes
      }
      Text => {
        fuel -= (i.b >> 4).to_int64()
        let a = i.a.reinterpret_as_int()
        let yes = same_text(
          xs,
          at.reinterpret_as_int(),
          r.text[a:a + i.b.reinterpret_as_int()],
        )
        at += i.b
        yes
      }
      CharBack => {
        let yes = at > 0U && xs.at((at - 1U).reinterpret_as_int()) == i.a
        at -= 1U
        yes
      }
      SetBack => {
        let yes = at > 0U &&
          in_class(r, i.a, xs.at((at - 1U).reinterpret_as_int()))
        at -= 1U
        yes
      }
      PointBack => {
        let mut yes = false
        if at > 0U {
          let c = point_before(xs, at.reinterpret_as_int())
          yes = in_class(r, i.a, c)
          at -= width(c).reinterpret_as_uint()
        }
        yes
      }
      Save => {
        let k = i.a.reinterpret_as_int()
        s.stack_kind[sp] = KEPT_UNDO
        s.stack_pc[sp] = i.a
        s.stack_a[sp] = s.regs[k]
        s.stack_b[sp] = 0U
        sp += 1
        s.regs[k] = at
        true
      }
      Clear => {
        let span = i.b - i.a
        fuel -= (span >> 4).to_int64()
        let span_i = span.reinterpret_as_int()
        if sp + span_i > s.stack_kind.length() && !grow(s, sp, span_i) {
          return b'\x02'
        }
        let mut k = i.a
        while k < i.b {
          let ki = k.reinterpret_as_int()
          let v = s.regs[ki]
          if v != NONE {
            s.stack_kind[sp] = KEPT_UNDO
            s.stack_pc[sp] = k
            s.stack_a[sp] = v
            s.stack_b[sp] = 0U
            sp += 1
            s.regs[ki] = NONE
          }
          k += 1U
        }
        true
      }
      Moved => s.regs[i.a.reinterpret_as_int()] != at
      MovedCount =>
        s.regs[i.a.reinterpret_as_int()] != at ||
        s.regs[i.b.reinterpret_as_int()] <= i.c
      Jump => {
        pc = i.a
        true
      }
      Split => {
        let mut way : Byte = b'\x03'
        if i.c != EOF {
          let k = if at < n {
            let u = xs.at(at.reinterpret_as_int())
            if u < 256U {
              u
            } else {
              256U
            }
          } else {
            257U
          }
          way = r.tables[(i.c + k).reinterpret_as_int()]
        }
        // Even a deterministic split can be reached from many search starts.
        if s.memo && seen(r, s, pc - 1U, at.to_uint64(), false) {
          false
        } else if way == b'\x03' {
          s.stack_kind[sp] = KEPT_TRY
          s.stack_pc[sp] = i.b
          s.stack_a[sp] = at
          s.stack_b[sp] = 0U
          sp += 1
          pc = i.a
          true
        } else {
          pc = if way == b'\x01' { i.a } else { i.b }
          way != b'\x00'
        }
      }
      Zero => {
        let k = i.a.reinterpret_as_int()
        s.stack_kind[sp] = KEPT_UNDO
        s.stack_pc[sp] = i.a
        s.stack_a[sp] = s.regs[k]
        s.stack_b[sp] = 0U
        sp += 1
        s.regs[k] = 0U
        true
      }
      Count => {
        let l = r.loops[i.a.reinterpret_as_int()]
        let k = s.regs[l.reg.reinterpret_as_int()]
        if s.memo && seen(r, s, pc - 1U, at.to_uint64(), false) {
          false
        } else {
          if k >= l.least {
            if k >= l.most {
              pc = l.exit
            } else {
              s.stack_kind[sp] = KEPT_TRY
              s.stack_pc[sp] = if l.is_lazy { pc } else { l.exit }
              s.stack_a[sp] = at
              s.stack_b[sp] = 0U
              sp += 1
              if l.is_lazy {
                pc = l.exit
              }
            }
          }
          true
        }
      }
      Enter => {
        let l = r.loops[i.a.reinterpret_as_int()]
        let k = l.reg.reinterpret_as_int()
        let v = s.regs[k]
        s.stack_kind[sp] = KEPT_UNDO
        s.stack_pc[sp] = l.reg
        s.stack_a[sp] = v
        s.stack_b[sp] = 0U
        sp += 1
        if l.most != INF || v <= l.least {
          s.regs[k] = v + 1U
        }
        true
      }
      Run => {
        let l = r.loops[i.a.reinterpret_as_int()]
        let mut floor = at + l.least
        let mut end = at
        let mut count = 0U
        // In memo mode scan only the mandatory part in bulk. Walking the rest
        // has to stop at the first visited position, not rescan to the end.
        let walk = s.memo && l.most == INF
        let limit = if walk { l.least } else { l.most }
        if points && l.points {
          let p = run_points(
            r,
            l.class_id,
            xs,
            at.reinterpret_as_int(),
            l.least,
            limit,
          )
          end = p.end.reinterpret_as_uint()
          floor = p.floor.reinterpret_as_uint()
          count = p.count
        } else {
          let to = if limit < n - at { at + limit } else { n }
          end = xs
            .run(
              r,
              l.class_id,
              at.reinterpret_as_int(),
              to.reinterpret_as_int(),
            )
            .reinterpret_as_uint()
          count = end - at
        }
        fuel -= 1L + (count >> 4).to_int64()
        if count < l.least {
          false
        } else {
          let mut yes = true
          if walk {
            while true {
              if seen(r, s, pc - 1U, end.to_uint64(), end != at) {
                if end == floor || l.whole {
                  yes = false
                } else {
                  end -= 1U
                  if points && l.points && splits_pair(xs, end.reinterpret_as_int()) {
                    end -= 1U
                  }
                }
                break
              }
              if end == n {
                break
              }
              let c = if points && l.points {
                point_at(xs, end.reinterpret_as_int())
              } else {
                xs.at(end.reinterpret_as_int())
              }
              if !in_class(r, l.class_id, c) {
                break
              }
              end += if points && l.points {
                width(c).reinterpret_as_uint()
              } else {
                1U
              }
              fuel -= 1L
            }
          } else if s.memo {
            yes = !seen(r, s, pc - 1U, at.to_uint64(), false)
          }
          if yes && !l.whole {
            if l.next != EOF &&
              (end >= n || xs.at(end.reinterpret_as_int()) != l.next) {
              fuel -= ((end - floor) >> 4).to_int64()
              end = last_of(xs, floor, end, l.next)
              yes = end != NONE
            }
            if yes && end > floor {
              s.stack_kind[sp] = KEPT_SHORTER
              s.stack_pc[sp] = pc
              s.stack_a[sp] = floor
              s.stack_b[sp] = end
              sp += 1
            }
          }
          at = end
          yes
        }
      }
      RunLazy => {
        let l = r.loops[i.a.reinterpret_as_int()]
        let mut floor = at.to_uint64()
        let rem = n - at
        let min_step = if rem < l.least { rem } else { l.least }
        fuel -= (min_step >> 4).to_int64()
        let to = if l.most < rem { at + l.most } else { n }
        let mut yes = true
        if points && l.points {
          let p = run_points(
            r,
            l.class_id,
            xs,
            floor.to_int(),
            l.least,
            l.least,
          )
          yes = p.count == l.least
          floor = p.floor.to_uint64()
        } else {
          let need = floor + l.least.to_uint64()
          if need > n.to_uint64() {
            yes = false
          } else {
            yes = xs.run(r, l.class_id, floor.to_int(), need.to_int()) ==
              need.to_int()
          }
          floor = need
        }
        if yes {
          // For a bounded loop the start determines how far it may go. Two
          // continuations at q can have different amounts left, so only memoize
          // its entry. An unbounded loop can memoize every continuation.
          let walk = s.memo && l.most == INF
          let q = if walk {
            floor.to_uint()
          } else {
            let (q_res, new_fuel) = lazy_stop(
              r,
              xs,
              l,
              floor.to_uint(),
              to,
              fuel,
            )
            fuel = new_fuel
            q_res
          }
          let key = if walk { q } else { at }
          if q == NONE ||
            (s.memo && seen(r, s, pc - 1U, key.to_uint64(), key != at)) {
            yes = false
          } else {
            s.stack_kind[sp] = KEPT_LONGER
            s.stack_pc[sp] = pc
            s.stack_a[sp] = q
            s.stack_b[sp] = to
            sp += 1
            at = q
          }
        }
        yes
      }
      BackRef => {
        let (res, new_fuel) = again(
          r,
          xs,
          s,
          i.a,
          at.reinterpret_as_int(),
          i.flags,
          fuel,
        )
        fuel = new_fuel
        at = res
        at != NONE
      }
      NameRef => {
        // At most one of the groups that share a name can hold anything.
        let mut g = r.refs[i.a.reinterpret_as_int()]
        fuel -= (i.b >> 4).to_int64()
        for k in 0U..<i.b {
          let h = r.refs[(i.a + k).reinterpret_as_int()]
          if s.regs[(h * 2U).reinterpret_as_int()] != NONE &&
            s.regs[(h * 2U + 1U).reinterpret_as_int()] != NONE {
            g = h
          }
        }
        let (res, new_fuel) = again(
          r,
          xs,
          s,
          g,
          at.reinterpret_as_int(),
          i.flags,
          fuel,
        )
        fuel = new_fuel
        at = res
        at != NONE
      }
      Bol => at == 0U
      BolLine =>
        at == 0U || is_line_end(xs.at((at - 1U).reinterpret_as_int()))
      Eol => at == n
      EolLine => at == n || is_line_end(xs.at(at.reinterpret_as_int()))
      // \Z can also match before a final line terminator or CRLF, without consuming it.
      EolFinal =>
        at == n ||
        (n - at == 1U && is_line_end(xs.at(at.reinterpret_as_int()))) ||
        (
          n - at == 2U &&
          xs.at(at.reinterpret_as_int()) == 13U &&
          xs.at(at.reinterpret_as_int() + 1) == 10U
        )
      Word => at_word_edge(xs, at.reinterpret_as_int(), (i.flags & F_ON) != b'\x00')
      NotWord =>
        !at_word_edge(xs, at.reinterpret_as_int(), (i.flags & F_ON) != b'\x00')
      Look => {
        let ia = i.a.reinterpret_as_int()
        let ib = i.b.reinterpret_as_int()
        s.stack_kind[sp] = KEPT_UNDO
        s.stack_pc[sp] = i.a
        s.stack_a[sp] = s.regs[ia]
        s.stack_b[sp] = 0U
        s.stack_kind[sp + 1] = KEPT_UNDO
        s.stack_pc[sp + 1] = i.b
        s.stack_a[sp + 1] = s.regs[ib]
        s.stack_b[sp + 1] = 0U
        sp += 2
        s.regs[ia] = sp.reinterpret_as_uint()
        s.regs[ib] = at
        true
      }
      LookEnd => {
        sp = commit(s, s.regs[i.a.reinterpret_as_int()].reinterpret_as_int(), sp)
        at = s.regs[i.b.reinterpret_as_int()]
        true
      }
      Not => {
        let ia = i.a.reinterpret_as_int()
        s.stack_kind[sp] = KEPT_UNDO
        s.stack_pc[sp] = i.a
        s.stack_a[sp] = s.regs[ia]
        s.stack_b[sp] = 0U
        s.regs[ia] = sp.reinterpret_as_uint()
        s.stack_kind[sp + 1] = KEPT_TRY
        s.stack_pc[sp + 1] = i.c
        s.stack_a[sp + 1] = at
        s.stack_b[sp + 1] = 0U
        sp += 2
        true
      }
      NotEnd => {
        // Matched, so the assertion fails: undo it all, and the way on past it too.
        let from = s.regs[i.a.reinterpret_as_int()].reinterpret_as_int()
        while sp > from {
          sp -= 1
          if s.stack_kind[sp] == KEPT_UNDO {
            s.regs[s.stack_pc[sp].reinterpret_as_int()] = s.stack_a[sp]
          }
        }
        false
      }
      Strings => {
        if !s.memo || !seen(r, s, pc - 1U, at.to_uint64(), false) {
          let (new_sp, new_fuel) = strings(r, xs, s, sp, i, pc, at, fuel)
          sp = new_sp
          fuel = new_fuel
        }
        false
      }
      Match => {
        if s.full {
          return b'\x02'
        }
        s.regs[0] = start
        s.regs[1] = at
        s.fuel = fuel
        return b'\x01'
      }
    }
    if ok {
      continue
    }
    // Back to the latest other way.
    while true {
      if sp == 0 {
        s.fuel = fuel
        return if s.full { b'\x02' } else { b'\x00' }
      }
      sp -= 1
      let f_kind = s.stack_kind[sp]
      let f_pc = s.stack_pc[sp]
      let f_a = s.stack_a[sp]
      let f_b = s.stack_b[sp]
      if f_kind == KEPT_UNDO {
        s.regs[f_pc.reinterpret_as_int()] = f_a
        continue
      }
      fuel -= 1L
      if f_kind == KEPT_TRY {
        pc = f_pc
        at = f_a
        break
      }
      let l = r.loops[code[(f_pc - 1U).reinterpret_as_int()].a.reinterpret_as_int()]
      if f_kind == KEPT_SHORTER {
        let mut q = f_b - 1U
        if l.next != EOF {
          q = last_of(xs, f_a, f_b, l.next)
          if q == NONE {
            fuel -= ((f_b - f_a) >> 4).to_int64()
            continue
          }
          fuel -= ((f_b - q) >> 4).to_int64()
        } else if points &&
          l.points &&
          q > f_a &&
          splits_pair(xs, q.reinterpret_as_int()) {
          q -= 1U
        }
        if q > f_a {
          s.stack_b[sp] = q
          sp += 1
        }
        pc = f_pc
        at = q
        break
      }
      // Longer: take one more, then stop where the rest could match.
      if f_a >= f_b {
        continue
      }
      let c = if points && l.points {
        point_at(xs, f_a.reinterpret_as_int())
      } else {
        xs.at(f_a.reinterpret_as_int())
      }
      if !in_class(r, l.class_id, c) {
        continue
      }
      let more = f_a +
        (if points && l.points { width(c).reinterpret_as_uint() } else { 1U })
      let walk = s.memo && l.most == INF
      let q = if walk {
        more
      } else {
        let (q_res, new_fuel) = lazy_stop(r, xs, l, more, f_b, fuel)
        fuel = new_fuel
        q_res
      }
      if q == NONE || (walk && seen(r, s, f_pc - 1U, q.to_uint64(), true)) {
        continue
      }
      s.stack_a[sp] = q
      sp += 1
      pc = f_pc
      at = q
      break
    }
  }
  b'\x00'
}

///|
/// The first place from `from` where a lazy loop may stop: where `next` stands, if it's known.
fn[T : TextInput] lazy_stop(
  r : Regex,
  xs : T,
  l : Loop,
  from : UInt32,
  to : UInt32,
  fuel : Int64,
) -> (UInt32, Int64) {
  if l.next == EOF {
    return (from, fuel)
  }
  let q = xs.run(
    r,
    l.skip,
    from.reinterpret_as_int(),
    to.reinterpret_as_int(),
  )
  let new_fuel = fuel - ((q - from.reinterpret_as_int()) >> 4).to_int64()
  if q < xs.len() && xs.at(q) == l.next {
    (q.reinterpret_as_uint(), new_fuel)
  } else {
    (NONE, new_fuel)
  }
}
