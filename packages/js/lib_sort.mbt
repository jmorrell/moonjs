// Sorting with a comparator of the page's: TimSort (with Powersort merge policy),
// comparing the same pairs in the same order as V8.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_sort.blood.

///|
/// Runs of fewer than this many are lengthened; also how often one side has to
/// win for a merge to gallop.
const SORT_MIN_MERGE : Int = 64

///|
const SORT_MIN_GALLOP : Int = 7

///|
/// Fewer than this many aren't looked through for runs.
const SORT_SHORT : Int = 16

///|
priv struct Tim {
  f : Value
  mut gallop : Int
  /// Start and length of what is sorted and waits to be merged, and the depth
  /// of the border behind it.
  runs : Array[(Int, Int, Int)]
}

///|
/// Below zero when `x` goes before `y`.
fn Runtime::sort_order(
  self : Runtime,
  f : Value,
  x : Value,
  y : Value,
) -> Double raise Throw {
  let result = self.call_rooted(f, val_undefined, [x, y])
  let v = self.to_number(result)
  if v.is_nan() { 0.0 } else { v }
}

///|
/// Sort `a` in place. Its values must be held elsewhere: the comparator may run
/// a collection.
fn Runtime::tim_sort(
  self : Runtime,
  f : Value,
  a : Array[Value],
) -> Unit raise Throw {
  let n = a.length()
  if n < 2 {
    return
  }
  let t : Tim = { f, gallop: SORT_MIN_GALLOP, runs: [] }
  if n < SORT_SHORT {
    self.insert_sorted(f, a, 0, 0, n)
    return
  }
  // The shortest run is a share of the whole; what doesn't divide evenly is spread over the runs.
  let mut shift = 0
  while (n >> shift) >= SORT_MIN_MERGE {
    shift = shift + 1
  }
  let mut rest = 0
  let mut low = 0
  while low < n {
    self.poll()
    rest = rest + n
    let least = rest >> shift
    rest = rest - (least << shift)
    let mut len = self.count_run(f, a, low, n)
    if len < least {
      let rem = n - low
      let force = if least < rem { least } else { rem }
      self.insert_sorted(f, a, low, low + len, low + force)
      len = force
    }
    // Neighbours are merged by how deep the border between them lies in a halving of the whole ("powersort").
    if !t.runs.is_empty() {
      let top = t.runs.length() - 1
      let (top_start, top_len, _) = t.runs[top]
      let depth = border_depth(top_start, top_len, len, n)
      while t.runs.length() > 1 && t.runs[t.runs.length() - 2].2 > depth {
        let i = t.runs.length() - 2
        self.merge_at(t, a, i)
      }
      let last = t.runs.length() - 1
      let (ls, ll, _) = t.runs[last]
      t.runs[last] = (ls, ll, depth)
    }
    t.runs.push((low, len, 0))
    low = low + len
  }
  while t.runs.length() > 1 {
    let mut i = t.runs.length() - 2
    if i > 0 && t.runs[i - 1].1 < t.runs[i + 1].1 {
      i = i - 1
    }
    self.merge_at(t, a, i)
  }
}

///|
/// How often `n` has to be halved until a cut falls between the middle of a run
/// and that of the one after it.
fn border_depth(start : Int, len : Int, next : Int, n : Int) -> Int {
  let nu = n.to_uint64()
  let mut l = 2UL * start.to_uint64() + len.to_uint64()
  let mut r = l + len.to_uint64() + next.to_uint64()
  let mut depth = 0
  while true {
    depth = depth + 1
    if l >= nu {
      l = l - nu
      r = r - nu
    } else if r >= nu {
      return depth
    }
    l = l << 1
    r = r << 1
  }
  depth
}

///|
/// How far what starts at `low` is in order already; a strictly falling stretch
/// is turned round.
fn Runtime::count_run(
  self : Runtime,
  f : Value,
  a : Array[Value],
  low : Int,
  high : Int,
) -> Int raise Throw {
  if low + 1 == high {
    return 1
  }
  let falls = self.sort_order(f, a[low + 1], a[low]) < 0.0
  let mut at = low + 2
  while at < high && (self.sort_order(f, a[at], a[at - 1]) < 0.0) == falls {
    if (at & 255) == 0 {
      self.poll()
    }
    at = at + 1
  }
  if falls {
    let mut l = low
    let mut r = at - 1
    while l < r {
      let v = a[l]
      a[l] = a[r]
      a[r] = v
      l = l + 1
      r = r - 1
    }
  }
  at - low
}

///|
fn Runtime::insert_sorted(
  self : Runtime,
  f : Value,
  a : Array[Value],
  low : Int,
  start : Int,
  high : Int,
) -> Unit raise Throw {
  let first = if start == low { start + 1 } else { start }
  for i = first; i < high; i = i + 1 {
    if (i & 255) == 0 {
      self.poll()
    }
    let pivot = a[i]
    let mut l = low
    let mut r = i
    while l < r {
      let mid = l + ((r - l) >> 1)
      if self.sort_order(f, pivot, a[mid]) < 0.0 {
        r = mid
      } else {
        l = mid + 1
      }
    }
    let mut k = i
    while k > l {
      a[k] = a[k - 1]
      k = k - 1
    }
    a[l] = pivot
  }
}

///|
fn next_offset(offset : Int, most : Int) -> Int {
  let next = offset * 2 + 1
  if next < most { next } else { most }
}

///|
/// Where `key` goes in the `len` sorted values from `base`, before those equal
/// to it (`left`) or after them. The search starts at `hint` and doubles its steps.
fn Runtime::gallop(
  self : Runtime,
  f : Value,
  a : Array[Value],
  key : Value,
  base : Int,
  len : Int,
  hint : Int,
  left : Bool,
) -> Int raise Throw {
  let mut last = 0
  let mut offset = 1
  // Whether `key` lies to the right of the value at `i`.
  let right = self.beyond(f, a[base + hint], key, left)
  if right {
    let most = len - hint
    while offset < most {
      if !self.beyond(f, a[base + hint + offset], key, left) {
        break
      }
      last = offset
      offset = next_offset(offset, most)
    }
    let clamped = if offset < most { offset } else { most }
    offset = clamped + hint
    last = last + hint + 1
  } else {
    let most = hint + 1
    while offset < most {
      if self.beyond(f, a[base + hint - offset], key, left) {
        break
      }
      last = offset
      offset = next_offset(offset, most)
    }
    offset = if offset < most { offset } else { most }
    // `hint - offset` may be one before the start.
    let from = hint + 1 - offset
    offset = hint - last
    last = from
  }
  while last < offset {
    let mid = last + ((offset - last) >> 1)
    if self.beyond(f, a[base + mid], key, left) {
      last = mid + 1
    } else {
      offset = mid
    }
  }
  offset
}

///|
fn Runtime::beyond(
  self : Runtime,
  f : Value,
  x : Value,
  key : Value,
  left : Bool,
) -> Bool raise Throw {
  if left {
    self.sort_order(f, x, key) < 0.0
  } else {
    !(self.sort_order(f, key, x) < 0.0)
  }
}

///|
fn Runtime::merge_at(
  self : Runtime,
  t : Tim,
  a : Array[Value],
  i : Int,
) -> Unit raise Throw {
  let (from0, la0, _own) = t.runs[i]
  let (base, lb0, border) = t.runs[i + 1]
  t.runs[i] = (from0, la0 + lb0, border)
  let _ = t.runs.remove(i + 1)
  // What is at its place already at either end stays out of it.
  let skip = self.gallop(t.f, a, a[base], from0, la0, 0, false)
  let from = from0 + skip
  let la = la0 - skip
  if la == 0 {
    return
  }
  let lb = self.gallop(t.f, a, a[from + la - 1], base, lb0, lb0 - 1, true)
  if lb == 0 {
    return
  }
  if la <= lb {
    self.merge_low(t, a, from, la, base, lb)
  } else {
    self.merge_high(t, a, from, la, base, lb)
  }
}

///|
fn piece(a : Array[Value], from : Int, n : Int) -> Array[Value] {
  let out : Array[Value] = Array(capacity=n)
  for i = from; i < from + n; i = i + 1 {
    out.push(a[i])
  }
  out
}

///|
/// Merge neighbours, the left one no longer than the right: it is copied out,
/// and the result grows from the left.
fn Runtime::merge_low(
  self : Runtime,
  t : Tim,
  a : Array[Value],
  from : Int,
  left : Int,
  base : Int,
  right : Int,
) -> Unit raise Throw {
  let mut la = left
  let mut lb = right
  let temp = piece(a, from, la)
  let mut dest = from
  let mut i = 0
  let mut j = base
  a[dest] = a[j]
  dest = dest + 1
  j = j + 1
  lb = lb - 1
  let mut wins = 0
  let mut losses = 0
  let mut galloping = false
  let mut again = false
  let mut iter = 0
  while lb > 0 && la > 1 {
    if (iter & 255) == 0 {
      self.poll()
    }
    iter = iter + 1
    if !galloping {
      if self.sort_order(t.f, a[j], temp[i]) < 0.0 {
        a[dest] = a[j]
        j = j + 1
        lb = lb - 1
        losses = losses + 1
        wins = 0
      } else {
        a[dest] = temp[i]
        i = i + 1
        la = la - 1
        wins = wins + 1
        losses = 0
      }
      dest = dest + 1
      let best = if wins > losses { wins } else { losses }
      if lb > 0 && la > 1 && best >= t.gallop {
        galloping = true
        again = true
        t.gallop = t.gallop + 1
      }
      continue
    }
    if !again && wins < SORT_MIN_GALLOP && losses < SORT_MIN_GALLOP {
      t.gallop = t.gallop + 1
      galloping = false
      wins = 0
      losses = 0
      continue
    }
    again = false
    t.gallop = if t.gallop > 1 { t.gallop - 1 } else { 1 }
    wins = self.gallop(t.f, temp, a[j], i, la, 0, false)
    for k = 0; k < wins; k = k + 1 {
      a[dest + k] = temp[i + k]
    }
    dest = dest + wins
    i = i + wins
    la = la - wins
    if la <= 1 {
      break
    }
    a[dest] = a[j]
    dest = dest + 1
    j = j + 1
    lb = lb - 1
    if lb == 0 {
      break
    }
    losses = self.gallop(t.f, a, temp[i], j, lb, 0, true)
    for k = 0; k < losses; k = k + 1 {
      a[dest + k] = a[j + k]
    }
    dest = dest + losses
    j = j + losses
    lb = lb - losses
    if lb == 0 {
      break
    }
    a[dest] = temp[i]
    dest = dest + 1
    i = i + 1
    la = la - 1
  }
  if lb == 0 || la == 0 {
    for k = 0; k < la; k = k + 1 {
      a[dest + k] = temp[i + k]
    }
  } else {
    // The last of the left goes behind all that is left of the right.
    for k = 0; k < lb; k = k + 1 {
      a[dest + k] = a[j + k]
    }
    a[dest + lb] = temp[i]
  }
}

///|
/// The same with the right one shorter, from the right. Ends are exclusive:
/// `i`, `j` and `dest` are one past the next.
fn Runtime::merge_high(
  self : Runtime,
  t : Tim,
  a : Array[Value],
  from : Int,
  left : Int,
  base : Int,
  right : Int,
) -> Unit raise Throw {
  let mut la = left
  let mut lb = right
  let temp = piece(a, base, lb)
  let mut dest = base + lb
  let mut i = from + la
  let mut j = lb
  dest = dest - 1
  i = i - 1
  a[dest] = a[i]
  la = la - 1
  let mut wins = 0
  let mut losses = 0
  let mut galloping = false
  let mut again = false
  let mut iter = 0
  while la > 0 && lb > 1 {
    if (iter & 255) == 0 {
      self.poll()
    }
    iter = iter + 1
    if !galloping {
      dest = dest - 1
      if self.sort_order(t.f, temp[j - 1], a[i - 1]) < 0.0 {
        i = i - 1
        a[dest] = a[i]
        la = la - 1
        wins = wins + 1
        losses = 0
      } else {
        j = j - 1
        a[dest] = temp[j]
        lb = lb - 1
        losses = losses + 1
        wins = 0
      }
      let best = if wins > losses { wins } else { losses }
      if la > 0 && lb > 1 && best >= t.gallop {
        galloping = true
        again = true
        t.gallop = t.gallop + 1
      }
      continue
    }
    if !again && wins < SORT_MIN_GALLOP && losses < SORT_MIN_GALLOP {
      t.gallop = t.gallop + 1
      galloping = false
      wins = 0
      losses = 0
      continue
    }
    again = false
    t.gallop = if t.gallop > 1 { t.gallop - 1 } else { 1 }
    wins = la - self.gallop(t.f, a, temp[j - 1], from, la, la - 1, false)
    for _k = 0; _k < wins; _k = _k + 1 {
      dest = dest - 1
      i = i - 1
      a[dest] = a[i]
    }
    la = la - wins
    if la == 0 {
      break
    }
    dest = dest - 1
    j = j - 1
    a[dest] = temp[j]
    lb = lb - 1
    if lb == 1 {
      break
    }
    losses = lb - self.gallop(t.f, temp, a[i - 1], 0, lb, lb - 1, true)
    for _k = 0; _k < losses; _k = _k + 1 {
      dest = dest - 1
      j = j - 1
      a[dest] = temp[j]
    }
    lb = lb - losses
    if lb <= 1 {
      break
    }
    dest = dest - 1
    i = i - 1
    a[dest] = a[i]
    la = la - 1
  }
  if la == 0 || lb == 0 {
    for _k = 0; _k < lb; _k = _k + 1 {
      dest = dest - 1
      j = j - 1
      a[dest] = temp[j]
    }
  } else {
    // The first of the right goes before all that is left of the left.
    for _k = 0; _k < la; _k = _k + 1 {
      dest = dest - 1
      i = i - 1
      a[dest] = a[i]
    }
    a[dest - 1] = temp[j - 1]
  }
}
